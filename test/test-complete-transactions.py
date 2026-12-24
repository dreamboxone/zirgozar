#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise complete-release transactions with deterministic package-tool fixtures."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import urlopen

BUILD = Path(__file__).resolve().parents[1] / 'build'


def module(name):
    return runpy.run_path(str(BUILD / f'{name}.py'))


def digest(data):
    return hashlib.sha256(data).hexdigest()


def put(path, data=b'fixture'):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


class CompleteTransactions(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name)

    def test_ipk_signature_inventory_and_http_paths(self):
        tool = module('collect-complete-ipk')
        main = tool['main']
        lab = self.work / 'collector'
        put(lab / 'bin/opkg')
        put(lab / 'zgz-sstp' / tool['SSTP'])
        manifest = put(lab / 'zgz-sstp/SHA256SUMS',
                       f"{digest(b'fixture')}  {tool['SSTP']}\n".encode())
        status = (f"Package: kernel\nVersion: {tool['KERNEL']}\nStatus: install ok installed\n\n"
                  'Package: libc\nVersion: 1\nStatus: install hold installed\n\n'
                  'Package: busybox\nVersion: 1\nStatus: install ok installed\n')
        put(self.work / 'root/usr/lib/opkg/status', status.encode())
        put(lab / 'usr/lib/opkg/status')
        feed = 'openwrt_base'
        base = 'https://downloads.openwrt.org/releases/24.10.6/packages/x86_64/base'
        put(self.work / 'root/etc/opkg/distfeeds.conf', f'# comment\nsrc/gz {feed} {base}\n'.encode())
        names = [f'dependency-{number}' for number in range(40)]
        names += ['iptables-mod-tproxy', 'iptables-mod-conntrack-extra']
        entries = [f'Package: {name}\nFilename: ./{name}_1_x86_64.ipk\nSHA256sum: {digest(b"fixture")}'
                   for name in names]
        index = self.work / 'indexes' / feed
        data = '\n\n'.join(entries).encode()
        put(index / 'Packages', data)
        put(index / 'Packages.gz', gzip.compress(data))
        put(index / 'Packages.sig')
        downloads = []

        def run(args, **kwargs):
            if args[0] == 'curl':
                downloads.append(args[-3])
                put(Path(args[-1]))
            elif args[0] == 'chroot':
                cfg = (lab / 'zgz-opkg-local.conf').read_text()
                url = cfg.split(f'src/gz {feed} ')[1].strip()
                for route in ('/missing.ipk', '/%2e%2e/collector/zgz-sstp/SHA256SUMS'):
                    with self.assertRaises(HTTPError) as error:
                        urlopen(url + route, timeout=5)
                    self.assertEqual(error.exception.code, 404)
                for name in [*names, names[0]]:
                    with urlopen(f'{url}/{name}_1_x86_64.ipk', timeout=5) as response:
                        self.assertEqual(response.read(), b'fixture')
            else:
                self.assertEqual(args[-1], str(index / 'Packages.sig'))
            return subprocess.CompletedProcess(args, 0)

        with (patch.object(Path, 'cwd', return_value=self.work),
              patch.dict(main.__globals__, MANIFEST_HASH=digest(manifest.read_bytes())),
              patch.dict(os.environ, ZGZ_DEPS=' '.join(names[:-2])),
              patch.object(subprocess, 'run', side_effect=run)):
            main()
        self.assertEqual(len(downloads), len(names))
        self.assertEqual(len(list((self.work / 'packages').glob('*.ipk'))), len(names) + 1)
        self.assertNotIn('busybox', (lab / 'usr/lib/opkg/status').read_text())

    def test_apk_collection_and_signed_carrier(self):
        collector = module('collect-complete-apk')
        collect = collector['collect']
        builder = collect.__globals__['BUILDER']
        args = argparse.Namespace(
            version='5.10.3-r1', release='25.12.7', target='x86/64',
            arch='x86_64', kernel='6.12.122-1-' + 'a' * 32,
            output=self.work / 'output.apk', apk='apk',
            main=put(self.work / 'main.apk'), sstp=put(self.work / 'client.apk'),
            project_key=put(self.work / 'project.pem'), sign_key=put(self.work / 'sign.pem'),
            official_keys=self.work / 'keys', mirror=self.work / 'mirror',
        )
        put(args.official_keys / 'openwrt.pem')
        put(args.official_keys / 'ignored.txt')
        for feed in collector['feeds'](args):
            put(args.mirror / feed / 'packages.adb')

        def run(*cmd, capture=False, **kwargs):
            cmd = list(cmd)
            if cmd[:2] == ['openssl', 'pkey']:
                shutil.copyfile(args.project_key, cmd[-1])
            elif 'adbdump' in cmd:
                name, version = ('zirgozar', args.version) if cmd[-1] == args.main else ('sstp-client', '1.0.22-r3')
                return (f'dump:\ninfo:\n  name: {name}\n  version: {version}\n  arch: x86_64\n'
                        '  depends: # 1 item\n    - libc\npaths:')
            elif 'mkndx' in cmd or 'mkpkg' in cmd:
                put(cmd[cmd.index('--output') + 1])
            elif 'fetch' in cmd:
                put(cmd[cmd.index('--output') + 1] / 'libc-1.apk')
            elif 'info' in cmd and capture:
                root = cmd[cmd.index('--root') + 1]
                requested = root.parent.name.removeprefix('audit-')
                return 'libc\n' if requested == 'base-audit' else f'{requested}\nlibc\n'
            elif 'list' in cmd:
                versions = {'kernel': '6.12.122~' + 'a' * 32 + '-r1',
                            'zirgozar': args.version, 'sstp-client': '1.0.22-r3'}
                return f'{cmd[-1]}-{versions[cmd[-1]]} installed\n'
            elif 'extract' in cmd:
                destination = cmd[cmd.index('--destination') + 1]
                for name in ('identity', 'packages.tar.gz'):
                    shutil.copyfile(cmd[-1].parent / 'payload' / name, destination / name)
            elif cmd[0] in ('tar', 'cmp'):
                subprocess.run(cmd, check=True)
            return None

        def search(cmd, **kwargs):
            name = cmd[-1]
            return subprocess.CompletedProcess(cmd, int(name == 'openvpn-wolfssl'),
                                               '' if name == 'openvpn-wolfssl' else name, '')

        original_run = subprocess.run
        def subprocess_fixture(cmd, **kwargs):
            return search(cmd, **kwargs) if 'search' in cmd else original_run(cmd, **kwargs)

        with (patch.dict(collect.__globals__, run=run),
              patch.dict(builder['build'].__globals__, run=run),
              patch.object(subprocess, 'run', side_effect=subprocess_fixture)):
            collect(args)
            self.assertTrue(args.output.is_file())
            with self.assertRaisesRegex(ValueError, 'already exists'):
                collect(args)


    def test_inventory_discovery_authentication_and_cli(self):
        target = module('complete-release-targets')
        main = target['main']
        profile = json.dumps(dict(target='x86/64', version_number='25.12.7', arch_packages='x86_64')).encode()
        key = put(self.work / 'official.pem')
        apk = put(self.work / 'apk')
        output = self.work / 'targets.json'

        def fetch(url, destination):
            if url.endswith('/targets/'):
                data = b'<a href="x86/">x86</a>'
            elif url.endswith('/targets/x86/'):
                data = b'<a href="64/">64</a>'
            elif url.endswith('/sha256sums'):
                data = f'{digest(profile)} *profiles.json\n'.encode()
            elif url.endswith('/profiles.json'):
                data = profile
            else:
                data = b'fixture'
            put(destination, data)

        def run(*cmd, capture=False, **kwargs):
            if capture:
                return f"kernel-6.12.122~{'a' * 32}-r1 x86_64 fixture\n"
            return None

        cli = ['targets', '--release', '25.12.7', '--apk', str(apk),
               '--official-key', str(key), '--output', str(output)]
        with patch.dict(main.__globals__, FETCH=fetch, VERIFY=lambda *args: None,
                        OFFICIAL_KEY_HASH=digest(key.read_bytes()), run=run):
            for options in (['--jobs', '0'], ['--release', '24.10.6'], ['--target', '../bad']):
                with patch.object(sys, 'argv', [*cli, *options]), self.assertRaises(SystemExit):
                    main()
            with patch.object(sys, 'argv', cli):
                main()
            rows = json.loads(output.read_text())['targets']
            self.assertEqual(len(rows), 1)
            self.assertEqual(rows[0]['status'], 'authenticated')
            self.assertEqual(rows[0]['target_index_sha256'], digest(b'fixture'))
            with patch.object(sys, 'argv', cli), self.assertRaises(SystemExit):
                main()
            invalid = self.work / 'unsupported.json'
            with patch.object(sys, 'argv', [*cli, '--output', str(invalid), '--target', 'bad/target']):
                with self.assertRaises(SystemExit):
                    main()
            self.assertEqual(json.loads(invalid.read_text())['targets'][0]['status'], 'failed')
            args = argparse.Namespace(release='25.12.7', official_key=key, apk=apk)
            self.assertEqual(target['inspect_target'](args, 'x86/64', set())['status'],
                             'architecture-not-in-build-matrix')

    def test_matrix_build_cli_and_ipk_asset(self):
        matrix = module('complete-release-matrix')
        main = matrix['main']
        version = '5.10.3-r1'
        release = '25.12.7'
        plan = BUILD / f'complete-targets-{release}.json'
        row = next(item for item in matrix['inventory_set'](
            [json.loads(plan.read_text())],
            set(json.loads((BUILD / 'ci-architectures.json').read_text())), version)
                   if item['target'] == 'x86/64')
        args = ['matrix', '--inventory', str(plan), '--version', version]
        main_dir = self.work / 'main'
        sstp_dir = self.work / 'sstp'
        official = self.work / 'official'
        put(main_dir / f'zirgozar-{version}.x86_64.apk')
        put(sstp_dir / f'sstp-client-1.0.22-r3.{release}.x86_64.apk')
        shutil.copytree(BUILD / 'keys', official)
        shared = ['--apk', 'apk', '--project-key', 'public.pem', '--carrier-dir', str(self.work)]
        build = ['build', '--target', 'x86/64', *shared, '--main-dir', str(main_dir),
                 '--sstp-dir', str(sstp_dir), '--official-keys', str(official), '--sign-key', 'private.pem']
        calls = []
        def run(*cmd):
            calls.append(cmd)
        with patch.dict(main.__globals__, run=run):
            with patch.object(sys, 'argv', [*args, *build]):
                main()
            self.assertIn('collect-complete-apk.py', str(calls[0][1]))
            self.assertIn(self.work / row['asset'], calls[0])
            with patch.object(sys, 'argv', [*args, 'plan']), patch('builtins.print') as output:
                main()
            rows = json.loads(output.call_args.args[0])['include']
            self.assertEqual(len(rows), 78)
            self.assertNotIn('zynq/generic', {row['target'] for row in rows})
            for targets in (['missing/target'], ['x86/64', 'x86/64']):
                verify = ['verify', *shared]
                for item in targets:
                    verify.extend(['--target', item])
                with patch.object(sys, 'argv', [*args, *verify]), self.assertRaises(SystemExit):
                    main()

        assets = module('complete-release-assets')
        release_dir = self.work / 'release'
        plans = [json.loads((BUILD / f'complete-targets-{name}.json').read_text())
                 for name in ('25.12.6', release)]
        complete = matrix['inventory_set'](plans, set(json.loads((BUILD / 'ci-architectures.json').read_text())),
                                           version, require_all=True)
        self.assertEqual(assets['rows'](release_dir, version), [])
        put(release_dir / 'COMPLETE_LAYOUT', b'complete-apk-v1\n')
        put(release_dir / 'complete-targets.json', json.dumps({'inventories': plans}).encode())
        for item in complete:
            put(release_dir / item['asset'])
        ipk_name = f'zirgozar-complete-{version}-openwrt-24.10.6-x86_64.tar.gz'
        put(release_dir / ipk_name)
        self.assertEqual(assets['rows'](release_dir, version)[-1]['asset'], ipk_name)
        (release_dir / complete[0]['asset']).unlink()
        with self.assertRaisesRegex(ValueError, 'Incomplete'):
            assets['rows'](release_dir, version)


if __name__ == '__main__':
    unittest.main()
