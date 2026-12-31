#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import argparse
import gzip
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
B = runpy.run_path(str(ROOT / 'build/build-project-repository.py'))
G = B['build'].__globals__


class ProjectRepository(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.a = argparse.Namespace(manager='apk', mode='offline', version='5.10.4-r2', arch='x86_64',
            main=self.file('main.apk'), native=self.file('native.apk'), sstp=self.file('sstp.apk'),
            xray=self.file('zirgozar-xray-26.11.9-r1.apk'), key=self.file('private'), public_key=self.file('public'),
            output=self.root / 'out', apk='apk', usign='usign', ipkg_index='index')
        self.calls = []

    def file(self, name):
        p = self.root / name
        p.write_bytes(name.encode())
        return p

    def fake_run(self, *args, cwd=None, capture=False, stdout=None):
        self.calls.append(args)
        if args[0] == 'openssl':
            Path(args[-1]).write_bytes(self.a.public_key.read_bytes())
        elif 'adbdump' in args:
            name, ver, arch, _ = B['package_spec'](self.a)[Path(args[-1]).name]
            return f'# ADB\ninfo:\n  name: {name}\n  version: {ver}\n  arch: {arch}\npaths:\n'
        elif 'mkndx' in args:
            Path(args[args.index('--output')+1]).write_bytes(b'index')
        elif args[0] == 'env':
            specs = B['package_spec'](self.a)
            for filename, (name, ver, arch, _) in specs.items():
                p = cwd / filename
                stdout.write((f'Package: {name}\nVersion: {ver}\nArchitecture: {arch}\nFilename: ./{filename}\nSHA256sum: {B["digest"](p)}\nSize: {p.stat().st_size}\n\n').encode())
        elif '-S' in args:
            Path(args[-1]).write_bytes(b'signature')

    def build(self):
        with patch.dict(G, {'run': self.fake_run}), patch('shutil.which', return_value='/bin/mkhash'):
            B['build'](self.a)

    def test_apk_modes(self):
        self.build()
        self.assertEqual({p.name for p in self.a.output.iterdir()}, {'packages.adb', 'zirgozar-native-5.10.4-r2.apk', 'sstp-client-1.0.22-r3.apk', 'zirgozar-xray-26.11.9-r1.apk'})
        self.a.mode, self.a.xray, self.a.output = 'online', None, self.root / 'online'
        self.build()
        self.assertIn('zirgozar-5.10.4-r2.apk', {p.name for p in self.a.output.iterdir()})
        self.assertFalse(any('xray' in p.name for p in self.a.output.iterdir()))

    def test_ipk_modes(self):
        self.a.manager = 'ipk'
        self.a.xray = self.file('zirgozar-xray_26.11.9-r1_x86_64.ipk')
        self.build()
        index = gzip.decompress((self.a.output / 'Packages.gz').read_bytes()).decode()
        self.assertIn('Filename: ./luci-app-zirgozar-5.10.4-r2.ipk', index)
        self.assertFalse((self.a.output / 'luci-app-zirgozar-5.10.4-r2.ipk').exists())
        self.a.mode, self.a.xray, self.a.output = 'online', None, self.root / 'online'
        self.build()
        self.assertTrue((self.a.output / 'zirgozar_5.10.4-r2_all.ipk').is_file())
        self.assertFalse(any('xray' in p.name for p in self.a.output.iterdir()))

    def test_invalid_inputs(self):
        for k, v in [('arch', 'all'), ('version', '../bad'), ('manager', 'bad'), ('mode', 'bad'), ('xray', None), ('xray', self.file('bad.apk')), ('native', self.root/'missing'), ('public_key', self.a.key)]:
            with self.subTest(k=k):
                old = getattr(self.a, k)
                setattr(self.a, k, v)
                with self.assertRaises(ValueError):
                    self.build()
                setattr(self.a, k, old)
                self.assertFalse(self.a.output.exists())
        self.build()
        with self.assertRaises(ValueError):
            self.build()

    def test_wrong_apk_metadata_and_key(self):
        with patch.dict(G, {'run': lambda *a, **k: self.fake_run(*a, **k) if 'adbdump' not in a else 'wrong'}):
            with self.assertRaisesRegex(ValueError, 'metadata mismatch'):
                B['build'](self.a)
        def wrong_key(*args, **kwargs):
            Path(args[-1]).write_bytes(b'wrong')
        with patch.dict(G, {'run': wrong_key}):
            with self.assertRaisesRegex(ValueError, 'key mismatch'):
                B['build'](self.a)
        self.assertFalse(self.a.output.exists())

    def test_cli_and_subprocess(self):
        self.assertEqual(B['run'](sys.executable, '-c', 'print("ready")', capture=True), 'ready\n')
        cli = ['build-project-repository.py', '--manager', 'apk', '--mode', 'offline',
               '--version', self.a.version, '--arch', self.a.arch]
        for name in ('main', 'native', 'sstp', 'key', 'public_key', 'output', 'xray', 'apk'):
            cli.extend(['--' + name.replace('_', '-'), str(getattr(self.a, name))])
        with patch.object(sys, 'argv', cli), patch.dict(G, {'build': lambda args: self.assertEqual(args.arch, self.a.arch)}):
            B['main']()
        with patch.object(sys, 'argv', cli[:-2]), self.assertRaises(SystemExit):
            B['main']()

    def test_bad_ipk_index(self):
        self.a.manager = 'ipk'
        self.a.mode, self.a.xray = 'online', None
        specs = B['package_spec'](self.a)
        for filename, (_, _, _, path) in specs.items():
            (self.root / filename).write_bytes(path.read_bytes())
        index = self.root / 'Packages'
        for text in ['broken', 'Filename: unknown.ipk\n', 'Filename: ' + next(iter(specs)) + '\n']:
            index.write_text(text)
            with self.assertRaises(ValueError):
                B['ipk_index_check'](index, self.root, specs)
        with patch('shutil.which', return_value=None):
            with self.assertRaisesRegex(ValueError, 'mkhash'):
                B['build'](self.a)


if __name__ == '__main__':
    unittest.main()
