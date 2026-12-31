#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Check exact firmware closure staging and rejection of unsafe inputs."""
import argparse
import hashlib
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
MOD = runpy.run_path(str(ROOT / 'build/collect-offline-apk.py'))
collect = MOD['collect']


def metadata(name, version, arch, deps):
    return (f'dump:\ninfo:\n  name: {name}\n  version: {version}\n  arch: {arch}\n'
            f'  depends: # {len(deps)} items\n' + ''.join(f'    - {dep}\n' for dep in deps) + 'paths:')


class CollectOfflineAPK(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.args = argparse.Namespace(apk='apk', version='5.10.4-r2', release='25.12.6',
                                       target='x86/64', arch='x86_64', kernel='6.12.112-1-' + 'a' * 32,
                                       output=self.work / 'variant', mirror=None)
        for name, file in (('main', 'main.apk'), ('native', 'native.apk'), ('sstp', 'sstp.apk'),
                           ('xray', 'zirgozar-xray-26.12.22-r1.apk'), ('official_key', 'official.pem'),
                           ('public_key', 'project.pem'), ('key', 'private.pem')):
            path = self.work / file
            path.write_bytes(b'fixture')
            setattr(self.args, name, path)
        self.paths = MOD['LEGACY']['feeds'](self.args)
        self.base = f'https://downloads.openwrt.org/releases/{self.args.release}'
        self.urls = {feed: f'{self.base}/{feed}' for feed in self.paths}
        self.main = metadata('zirgozar', self.args.version, 'noarch',
                             ['libc', 'zirgozar-native=' + self.args.version, 'sstp-client=1.0.22-r3',
                              'iptables-mod-tproxy', 'iptables-mod-conntrack-extra'])
        self.sstp = metadata('sstp-client', '1.0.22-r3', self.args.arch, ['libc', 'ppp'])

    def test_dependency_metadata(self):
        deps = MOD['official_dependencies'](self.main, self.sstp, self.args.version, self.args.arch)
        self.assertEqual(deps, ['iptables-mod-conntrack-extra', 'iptables-mod-tproxy', 'libc', 'ppp'])
        without_sstp = self.main.replace('    - sstp-client=1.0.22-r3\n', '').replace('# 5 items', '# 4 items')
        self.assertEqual(MOD['official_dependencies'](without_sstp, None, self.args.version, self.args.arch),
                         ['iptables-mod-conntrack-extra', 'iptables-mod-tproxy', 'libc'])
        for bad in (self.main.replace('zirgozar-native=5.10.4-r2', 'zirgozar-native'),
                    self.main.replace('iptables-mod-tproxy', 'other'),
                    self.main.replace('noarch', 'x86_64')):
            with self.assertRaises(ValueError):
                MOD['official_dependencies'](bad, self.sstp, self.args.version, self.args.arch)

    def test_package_urls(self):
        first = self.urls[self.paths[0]] + '/kernel-1.apk'
        second = self.urls[self.paths[1]] + '/kmod-%2B-1.apk'
        self.assertEqual(MOD['selected_packages'](first + '\n' + second, self.urls),
                         {(self.paths[0], 'kernel-1.apk'): first, (self.paths[1], 'kmod-+-1.apk'): second})
        for bad in ('', 'https://other.invalid/file.apk', first + '?x=1',
                    self.urls[self.paths[0]] + '/%2e%2e/pkg.apk',
                    self.urls[self.paths[0]] + '/openvpn-openssl-1.apk',
                    self.urls[self.paths[0]] + '/zirgozar-xray-1.apk'):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                MOD['selected_packages'](bad, self.urls)

    def test_local_package_urls(self):
        urls = {'base': 'file:///tmp/feeds/base'}
        expected = {('base', 'libc-1.apk'): 'file:///tmp/feeds/base/libc-1.apk'}
        for url in ('file:/tmp/feeds/base/libc-1.apk', '/tmp/feeds/base/libc-1.apk'):
            self.assertEqual(MOD['selected_packages'](url, urls), expected)
        for url in ('file://remote/tmp/feeds/base/libc-1.apk', 'file:relative.apk',
                    'file:///tmp/feeds/base/libc-1.apk?extra'):
            with self.assertRaises(ValueError):
                MOD['selected_packages'](url, urls)

    def execute(self, *, mismatch=False, mirror=False, bad_key=False, repeated=False, reuse=False, stale=False):
        args = self.args
        calls = []
        downloads = []
        package = 'kernel-6.12.112-r1.apk'
        selected = self.urls[self.paths[0]] + '/' + package
        shared_package = 'libc-1.apk'
        shared_feed = self.paths[2]
        shared_url = self.urls[shared_feed] + '/' + shared_package
        if mirror:
            args.mirror = self.work / 'mirror'
            for feed in self.paths:
                path = args.mirror / feed
                path.mkdir(parents=True)
                (path / 'packages.adb').write_bytes(b'index')
            (args.mirror / self.paths[0] / package).write_bytes(b'package')
            selected = (args.mirror / self.paths[0] / package).as_uri()
            (args.mirror / shared_feed / shared_package).write_bytes(b'dependency')
            shared_url = (args.mirror / shared_feed / shared_package).as_uri()

        fetch_dirs = []
        if repeated:
            # Reproduce native APK's existing-file shortcut in a shared cwd.
            # It runs before --url printing, including with --simulate.
            (self.work / shared_package).write_bytes(b'downloaded')

        def run(*cmd, capture=False):
            calls.append(cmd)
            if 'adbdump' in cmd:
                return self.main if cmd[-1] == args.main else self.sstp
            if 'fetch' in cmd:
                if not repeated:
                    return selected + '\n' + shared_url + '\n'
                directory = Path(cmd[cmd.index('--output') + 1]) if '--output' in cmd else self.work
                fetch_dirs.append(directory)
                self.assertIn('--simulate', cmd)
                self.assertEqual(list(directory.iterdir()), [])
                result = [selected]
                if not (directory / shared_package).exists():
                    result.append(self.urls[shared_feed] + '/' + shared_package)
                return '\n'.join(result) + '\n'
            if 'add' in cmd and '--initdb' in cmd and cmd[-1].startswith('kernel='):
                self.assertEqual(len(list(args.output.parent.glob('.offline-apk-*/variant/openwrt/**/kernel-*.apk'))), 1)
            if 'add' in cmd and 'zirgozar-xray=26.12.22-r1' in cmd:
                self.assertEqual(list(args.output.parent.glob('.offline-apk-*/variant/openwrt/**/kernel-*.apk')), [])
            if 'list' in cmd:
                versions = {'kernel': '6.12.112~' + args.kernel.rsplit('-', 1)[1] + '-r1', 'zirgozar': args.version,
                            'zirgozar-native': args.version, 'sstp-client': '1.0.22-r3',
                            'zirgozar-xray': '26.12.22-r1'}
                return f'{cmd[-1]}-{versions[cmd[-1]] if not mismatch else "wrong"} installed\n'
            return None

        def fetch(url, destination):
            self.assertTrue(url.startswith(self.base + '/'))
            downloads.append(url)
            destination.write_bytes(b'downloaded')

        def project(p):
            self.assertEqual((p.manager, p.mode), ('apk', 'offline'))
            p.output.mkdir()
            (p.output / 'packages.adb').write_bytes(b'project index')

        key_hash = hashlib.sha256(args.official_key.read_bytes()).hexdigest()
        with patch.dict(collect.__globals__, run=run, fetch=fetch,
                        OFFICIAL_HASH='wrong' if bad_key else key_hash), \
                patch.dict(MOD['REPOSITORY'], build=project):
            if mismatch or bad_key:
                with self.assertRaises(ValueError):
                    collect(args)
                self.assertFalse(args.output.exists())
                return
            collect(args)
            with self.assertRaisesRegex(ValueError, 'already exists'):
                collect(args)
            if reuse:
                first = args.output
                args.previous = first
                args.output = self.work / 'second-variant'
                if stale:
                    (first / 'openwrt' / shared_feed / 'packages.adb').write_bytes(b'stale')
                downloads.clear()
                collect(args)
                self.assertEqual(shared_url in downloads, stale)
                self.assertEqual(sum('add' in cmd and '--no-network' in cmd
                                     and 'zirgozar-xray=26.12.22-r1' in cmd for cmd in calls), 2)
            if repeated:
                first = args.output
                args.output = self.work / 'second-variant'
                args.target = 'x86/generic'
                args.kernel = '6.12.112-1-' + 'b' * 32
                self.paths = MOD['LEGACY']['feeds'](args)
                self.urls = {feed: f'{self.base}/{feed}' for feed in self.paths}
                selected = self.urls[self.paths[0]] + '/' + package
                collect(args)
                self.assertEqual(len(fetch_dirs), 2)
                self.assertNotEqual(fetch_dirs[0], fetch_dirs[1])
                for variant in (first, args.output):
                    self.assertTrue((variant / 'openwrt' / shared_feed / shared_package).is_file())
                self.assertEqual((self.work / shared_package).read_bytes(), b'downloaded')
        self.assertEqual([path.name for path in args.output.rglob('*.apk')], [shared_package])
        self.assertEqual(len(list((args.output / 'openwrt').rglob('packages.adb'))), 8)
        audit = next(c for c in calls if 'zirgozar-xray=26.12.22-r1' in c)
        self.assertIn('--no-network', audit)
        self.assertIn('--no-scripts', audit)
        self.assertIn('zirgozar-native=5.10.4-r2', audit)

    def test_collect_remote(self):
        self.execute()

    def test_reuses_prior_native_archive_with_matching_signed_index(self):
        self.execute(reuse=True)

    def test_refetches_prior_native_archive_with_changed_index(self):
        self.execute(reuse=True, stale=True)

    def test_collect_local(self):
        self.execute(mirror=True)

    def test_collect_repeated_variants_with_shared_working_directory(self):
        self.execute(repeated=True)

    def test_cli_and_root_guard(self):
        argv = ['collector']
        for field in ('apk', 'main', 'native', 'sstp', 'xray', 'official_key',
                      'public_key', 'key', 'output', 'version', 'release', 'target', 'arch', 'kernel'):
            argv += ['--' + field.replace('_', '-'), str(getattr(self.args, field))]
        with patch.object(sys, 'argv', argv), patch('os.geteuid', return_value=0), \
                patch.dict(MOD['main'].__globals__, collect=lambda args: self.assertEqual(args.version, self.args.version)):
            MOD['main']()
        with patch.object(sys, 'argv', argv), patch('os.geteuid', return_value=1000), self.assertRaises(SystemExit):
            MOD['main']()

    def test_fail_closed(self):
        self.execute(bad_key=True)
        self.execute(mismatch=True)


if __name__ == '__main__':
    unittest.main()
