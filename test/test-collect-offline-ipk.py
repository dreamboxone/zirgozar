#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the signed IPK collector without executing host OPKG."""
import argparse
import gzip
import hashlib
from http.client import IncompleteRead
import json
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from urllib.request import urlopen
from urllib.error import HTTPError

ROOT = Path(__file__).resolve().parents[1]
MOD = runpy.run_path(str(ROOT / 'build/collect-offline-ipk.py'))
G = MOD['collect'].__globals__


def digest(data):
    return hashlib.sha256(data).hexdigest()


def row(name, version='1-r1', arch='x86_64', data=b'package'):
    return (f'Package: {name}\nVersion: {version}\nArchitecture: {arch}\n'
            f'Filename: ./{name}_{version}_{arch}.ipk\nSHA256sum: {digest(data)}\n\n')


class Collector(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        root = self.work / 'firmware'
        self.kernel = '6.6.127~' + 'a' * 32 + '-r1'
        self.args = argparse.Namespace(firmware_root=root, solver_root=root,
                                       version='5.10.4-r2', release='24.10.6',
                                       target='x86/64', arch='x86_64', kernel=self.kernel,
                                       indexes=self.work / 'indexes', mirror=self.work / 'mirror', cache=None,
                                       output=self.work / 'variant', usign='usign', ipkg_index='index')
        for path in ('etc/opkg/keys', 'usr/lib/opkg', 'bin'):
            (root / path).mkdir(parents=True, exist_ok=True)
        self.release = root / 'etc/openwrt_release'
        self.release.write_text("DISTRIB_RELEASE='24.10.6'\nDISTRIB_TARGET='x86/64'\nDISTRIB_ARCH='x86_64'\n")
        self.status = root / 'usr/lib/opkg/status'
        self.status.write_text(''.join(f'Package: {n}\nVersion: {v}\nStatus: install ok installed\n\n'
                                       for n, v in (('kernel', self.kernel), ('libc', '1-r1'),
                                                    ('libgcc1', '1-r1'), ('dnsmasq', '2-r1'), ('other', '1-r1'))))
        self.config = root / 'etc/opkg/distfeeds.conf'
        base = 'https://downloads.openwrt.org/releases/24.10.6'
        self.config.write_text(f'# stock\nsrc/gz openwrt_core {base}/targets/x86/64/packages\n'
                               f'src/gz openwrt_base {base}/packages/x86_64/base\n')
        (root / 'bin/opkg').write_bytes(b'opkg')
        self.args.mirror.mkdir()
        self.indexes = {'openwrt_core': row('kmod-tun'),
                        'openwrt_base': row('dnsmasq-full') + row('dnsmasq', '2-r1')}
        for feed, content in self.indexes.items():
            directory = self.args.indexes / feed
            directory.mkdir(parents=True)
            (directory / 'Packages.gz').write_bytes(gzip.compress(content.encode()))
            (directory / 'Packages.sig').write_bytes(b'signature')
            for archive in MOD['records_for'](feed, content, self.args.arch).values():
                (self.args.mirror / archive.filename).write_bytes(b'package')
        for field, filename in (('main', 'luci-app-zirgozar-5.10.4-r2.ipk'),
                                ('native', 'zirgozar-native_5.10.4-r2_x86_64.ipk'),
                                ('sstp', 'sstp-client_1.0.22-r3_24.10.6_x86_64.ipk'),
                                ('xray', 'zirgozar-xray_26.12.22-r1_x86_64.ipk'),
                                ('public_key', 'public'), ('key', 'secret')):
            path = self.work / filename
            path.write_bytes(b'project')
            setattr(self.args, field, path)
        self.args.sstp_manifest = self.work / 'SHA256SUMS'
        self.args.sstp_manifest.write_text(f'{digest(b"project")}  {self.args.sstp.name}\n')
        self.pin = self.work / 'pin'
        self.pin.mkdir()
        (self.pin / 'sstp-release.json').write_text(json.dumps({'version': '1.0.22-r3',
                                                              'manifest_sha256': MOD['digest'](self.args.sstp_manifest)}))

    def test_identity(self):
        essential, stock = MOD['firmware'](self.args)
        self.assertIn(self.kernel, essential)
        self.assertNotIn('dnsmasq', essential)
        self.assertNotIn('other', essential)
        self.assertEqual(stock, '2-r1')
        for field, bad in (('release', '24.10.5'), ('target', 'foo/bar'), ('arch', 'all'), ('kernel', 'bad')):
            with patch.object(self.args, field, bad), self.assertRaises(ValueError):
                MOD['firmware'](self.args)
        with patch.object(self.args, 'kernel', self.kernel.replace('a', 'b')), self.assertRaises(ValueError):
            MOD['firmware'](self.args)
        old = self.status.read_text()
        for bad in (old.replace('Status: install ok installed', 'Status: deinstall ok installed', 1), old + old):
            self.status.write_text(bad)
            with self.assertRaises(ValueError):
                MOD['firmware'](self.args)
        self.status.write_text(old.replace('Package: dnsmasq', 'Package: dnsmasq-full'))
        self.assertIsNone(MOD['firmware'](self.args)[1])

    def test_feeds(self):
        good = self.config.read_text()
        self.assertEqual(set(MOD['feed_urls'](self.args)), set(self.indexes))
        extra = good.splitlines()[1].replace('openwrt_core', 'openwrt_kmods').replace('/packages', '/kmods/6.6.127-1-' + 'a' * 32)
        self.config.write_text(good + extra + '\n')
        self.assertIn('openwrt_kmods', MOD['feed_urls'](self.args))
        self.config.write_text(good)
        for bad in (good.replace('https:', 'http:'), good.replace('openwrt_base', 'openwrt_core'),
                    good.replace('/base', '/other'), good.splitlines()[1], good + 'src/gz invalid\n',
                    good + good.splitlines()[1].replace('openwrt_core', 'openwrt_duplicate') + '\n'):
            self.config.write_text(bad)
            with self.assertRaises(ValueError):
                MOD['feed_urls'](self.args)

    def test_index_records(self):
        good = row('kmod-tun')
        self.assertEqual(len(MOD['records_for']('feed', good, 'x86_64')), 1)
        self.assertEqual(len(MOD['records_for']('feed', row('test', arch='all'), 'x86_64')), 1)
        for bad in ('', good.replace('./kmod', '../kmod'), good.replace('x86_64', 'arm'),
                    good.replace('SHA256sum:', 'wrong:'), good + good,
                    good.replace('Package: kmod-tun', 'Package: x/y'), good.replace('Version: 1-r1', 'Version: ?')):
            with self.assertRaises(ValueError):
                MOD['records_for']('feed', bad, 'x86_64')

    def test_sstp_pin(self):
        with patch.dict(G, HERE=self.pin):
            MOD['check_sstp'](self.args)
            with patch.object(self.args, 'release', '24.10.5'), self.assertRaises(ValueError):
                MOD['check_sstp'](self.args)
            self.args.sstp.write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'checksum'):
                MOD['check_sstp'](self.args)
            self.args.sstp_manifest.write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'manifest'):
                MOD['check_sstp'](self.args)

    def test_stage_and_archive(self):
        urls = MOD['feed_urls'](self.args)
        variant = self.work / 'staged'
        directory = variant / 'openwrt/openwrt_core'
        with patch.dict(G, run=lambda *a, **k: None):
            records = MOD['stage_index'](self.args, 'openwrt_core', urls['openwrt_core'], directory)
        archive = next(iter(records.values()))
        dest = MOD['collect_package'](archive, urls, variant, self.args.mirror)
        self.assertEqual(dest.read_bytes(), b'package')
        self.assertEqual(MOD['collect_package'](archive, urls, variant, self.args.mirror), dest)
        dest.write_bytes(b'changed')
        with self.assertRaises(ValueError):
            MOD['collect_package'](archive, urls, variant, self.args.mirror)
        dest.unlink()
        (self.args.mirror / archive.filename).write_bytes(b'changed')
        with self.assertRaises(ValueError):
            MOD['collect_package'](archive, urls, variant, self.args.mirror)
        self.assertFalse(dest.with_suffix('.part').exists())
        for name in ('kernel', 'zirgozar-xray', 'openvpn-openssl'):
            bad = MOD['Archive'](archive.feed, archive.filename, name, archive.version, archive.checksum)
            with self.assertRaises(ValueError):
                MOD['collect_package'](bad, urls, variant, self.args.mirror)
        with patch.dict(G, fetch=lambda u, d: d.write_bytes(b'package')):
            self.assertEqual(MOD['collect_package'](archive, urls, variant, None, self.work / 'empty-cache'), dest)
        dest.unlink()
        (self.args.mirror / archive.filename).write_bytes(b'package')
        self.assertEqual(MOD['collect_package'](archive, urls, variant, None, self.args.mirror), dest)

    def test_stale_cache_falls_back_to_verified_download(self):
        urls = MOD['feed_urls'](self.args)
        variant = self.work / 'staged'
        directory = variant / 'openwrt/openwrt_core'
        directory.mkdir(parents=True)
        archive = next(iter(MOD['records_for']('openwrt_core', row('kmod-tun'), 'x86_64').values()))
        cache = self.work / 'cache'
        cache.mkdir()
        entry = cache / archive.filename
        entry.write_bytes(b'old package')
        calls = []

        def download(url, path):
            calls.append(url)
            path.write_bytes(b'package')

        with patch.dict(G, fetch=download):
            dest = MOD['collect_package'](archive, urls, variant, None, cache)
        self.assertEqual(calls, [urls[archive.feed] + '/' + archive.filename])
        self.assertEqual(dest.read_bytes(), b'package')
        self.assertEqual(entry.read_bytes(), b'old package')
        verified = cache / 'verified' / archive.checksum / archive.filename
        self.assertEqual(verified.read_bytes(), b'package')
        dest.unlink()
        with patch.dict(G, fetch=lambda *_: self.fail('Verified cache must survive a failed solver run')):
            self.assertEqual(MOD['collect_package'](archive, urls, variant, None, cache), dest)
        dest.unlink()
        verified.write_bytes(b'corrupted cache')
        with patch.dict(G, fetch=lambda u, p: p.write_bytes(b'wrong download')):
            with self.assertRaisesRegex(ValueError, 'IPK digest mismatch'):
                MOD['collect_package'](archive, urls, variant, None, cache)
        self.assertFalse(dest.exists())
        self.assertFalse(dest.with_suffix('.part').exists())
        self.assertEqual(verified.read_bytes(), b'corrupted cache')
        entry.write_bytes(b'package')
        with patch.dict(G, fetch=lambda *_: self.fail('Valid cache must not trigger download')):
            self.assertEqual(MOD['collect_package'](archive, urls, variant, None, cache), dest)

    def test_network_index_and_fetch_flags(self):
        urls = MOD['feed_urls'](self.args)
        calls = []
        original_indexes = self.args.indexes
        def fake_fetch(url, dest):
            dest.write_bytes((original_indexes / 'openwrt_core' / dest.name).read_bytes())
        with patch.object(self.args, 'indexes', None), patch.dict(G, fetch=fake_fetch, run=lambda *a: calls.append(a)):
            MOD['stage_index'](self.args, 'openwrt_core', urls['openwrt_core'], self.work / 'remote')
        self.assertEqual(calls[0][:2], ('usign', '-V'))
        with patch.dict(G, run=lambda *a: calls.append(a)):
            MOD['fetch']('https://example.invalid/a', self.work / 'a')
        self.assertIn('--retry-all-errors', calls[-1])
        self.assertEqual(calls[-1][calls[-1].index('--retry-max-time') + 1], '240')

    def simulate(self, failure=None):
        args = self.args
        def run(*cmd, **kwargs):
            if cmd[:2] == ('cp', '-a'):
                shutil.copytree(args.solver_root, cmd[-1], dirs_exist_ok=True)
            elif cmd[0] == 'usign' and failure == 'signature':
                raise subprocess.CalledProcessError(1, cmd)
        def build(project):
            self.assertEqual((project.manager, project.mode), ('ipk', 'offline'))
            project.output.mkdir()
            for src in (args.native, args.sstp, args.xray):
                shutil.copyfile(src, project.output / src.name)
        def opkg(cmd, **kwargs):
            lab = Path(cmd[1])
            if 'compare-versions' in cmd:
                self.assertEqual(cmd[-3:], ['2-r1', '<=', '3-r1'])
                return SimpleNamespace(returncode=0)
            config = (lab / 'zgz-opkg.conf').read_text()
            if '--download-only' in cmd:
                self.assertIn('option http_timeout 600\n', config)
                if failure == 'solver':
                    raise subprocess.CalledProcessError(1, cmd)
                for line in config.splitlines():
                    if line.startswith('src/gz '):
                        _, feed, url = line.split()
                        if failure == 'empty':
                            continue
                        record = next(iter(MOD['records_for'](feed, self.indexes[feed], args.arch).values()))
                        with urlopen(url + '/' + record.filename, timeout=3) as response:
                            if failure == 'disconnect':
                                with self.assertRaises(IncompleteRead):
                                    response.read()
                                raise subprocess.CalledProcessError(255, cmd)
                            self.assertEqual(response.read(), b'package')
                        with self.assertRaises(HTTPError):
                            urlopen(url + '/not-present.ipk', timeout=3)
                if failure == 'status':
                    (lab / 'usr/lib/opkg/status').write_text('changed')
            else:
                self.assertIn('--noaction', cmd)
                self.assertNotIn('src/gz', config)
                self.assertNotIn('http_timeout', config)
                recovery = [arg for arg in cmd if arg.startswith('/zgz-audit/dnsmasq_')]
                if recovery:
                    self.assertEqual(cmd[-1:], recovery)
                    self.assertNotIn('Package: dnsmasq\n', (lab / 'usr/lib/opkg/status').read_text())
                    self.assertIn('Package: other\n', (lab / 'usr/lib/opkg/status').read_text())
                    if failure == 'recovery-plan':
                        raise subprocess.CalledProcessError(1, cmd)
                    if failure == 'recovery-status':
                        (lab / 'usr/lib/opkg/status').write_text('changed')
                elif failure == 'audit-status':
                    (lab / 'usr/lib/opkg/status').write_text('changed')
        original_copy = shutil.copyfileobj

        def copy_stream(source, target, *a, **kw):
            if failure == 'disconnect' and hasattr(target, '_sock'):
                raise BrokenPipeError('Simulated client disconnect')
            return original_copy(source, target, *a, **kw)

        with patch.dict(G, HERE=self.pin, run=run), patch.dict(MOD['REPOSITORY'], build=build), patch.object(subprocess, 'run', opkg), patch.object(shutil, 'copyfileobj', copy_stream):
            if failure:
                with self.assertRaises((ValueError, subprocess.CalledProcessError, HTTPError)):
                    MOD['collect'](args)
                self.assertFalse(args.output.exists())
            else:
                MOD['collect'](args)
                self.assertEqual(len(list((args.output / 'openwrt').rglob('*.ipk'))), 3)
                with self.assertRaisesRegex(ValueError, 'already exists'):
                    MOD['collect'](args)

    def test_recovery_selection(self):
        content = row('dnsmasq-full', '3-r1') + row('dnsmasq', '3-r1')
        records = MOD['records_for']('openwrt_base', content, 'x86_64')
        select = MOD['recovery_archive']
        self.assertEqual(select(records, '2-r1', lambda a, b: (a, b) == ('2-r1', '3-r1')).version, '3-r1')
        with self.assertRaisesRegex(ValueError, 'installed=4-r1'):
            select(records, '4-r1', lambda *_: False)
        exact = MOD['records_for']('openwrt_core', row('dnsmasq', '2-r1'), 'x86_64')
        self.assertEqual(select({**records, **exact}, '2-r1', lambda *_: self.fail('Exact candidate should win')).version, '2-r1')
        with self.assertRaisesRegex(ValueError, 'signed candidates=none'):
            select({}, '2-r1', lambda *_: True)
        with self.assertRaises(ValueError):
            select(MOD['records_for']('openwrt_base', row('dnsmasq', '3-r1'), 'x86_64'), '2-r1', lambda *_: True)
        with self.assertRaises(ValueError):
            select({**records, 'duplicate': records['dnsmasq_3-r1_x86_64.ipk']}, '3-r1', lambda *_: True)

    def test_complete_plan(self):
        self.simulate()

    def test_newer_signed_recovery(self):
        feed = 'openwrt_base'
        self.indexes[feed] = row('dnsmasq-full', '3-r1') + row('dnsmasq', '3-r1')
        (self.args.indexes / feed / 'Packages.gz').write_bytes(gzip.compress(self.indexes[feed].encode()))
        for archive in MOD['records_for'](feed, self.indexes[feed], self.args.arch).values():
            (self.args.mirror / archive.filename).write_bytes(b'package')
        self.simulate()
        self.assertTrue((self.args.output / 'openwrt' / feed / 'dnsmasq_3-r1_x86_64.ipk').is_file())

    def test_client_disconnect_fails_closed(self):
        self.simulate('disconnect')

    def test_fail_closed(self):
        for failure in ('signature', 'solver', 'empty', 'status', 'audit-status', 'recovery-plan', 'recovery-status'):
            with self.subTest(failure=failure):
                self.simulate(failure)
        (self.args.solver_root / 'bin/opkg').unlink()
        with patch.dict(G, HERE=self.pin), self.assertRaisesRegex(ValueError, 'solver'):
            MOD['collect'](self.args)

    def test_cli(self):
        argv = ['collector']
        for field, value in vars(self.args).items():
            if value is None:
                continue
            argv += ['--' + field.replace('_', '-'), str(value)]
        with patch.object(sys, 'argv', argv), patch('os.geteuid', return_value=0), patch.dict(G, collect=lambda a: self.assertEqual(a.kernel, self.kernel)):
            MOD['main']()
        with patch.object(sys, 'argv', argv), patch('os.geteuid', return_value=1000), self.assertRaises(SystemExit):
            MOD['main']()


if __name__ == '__main__':
    unittest.main()
