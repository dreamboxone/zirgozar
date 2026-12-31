#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Verify group archive assembly without network or signing secrets."""
import copy
import json
from pathlib import Path
import runpy
import sys
import hashlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'build/assemble-offline-zips.py'
B = runpy.run_path(str(SCRIPT))
VERSION = '5.10.4-r2'


class Assemble(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root / 'source'
        self.output = self.root / 'out'
        self.plan = {'ipk_full_inventory_verified': True, 'packages': []}
        for manager, release, kernel in [('apk', '25.12.7', '6.12.122-1-' + 'a'*32),
                                         ('ipk', '24.10.6', '6.6.127~' + 'b'*32 + '-r1')]:
            variant = dict(release=release, target='x86/64', arch='x86_64', kernel=kernel)
            ident = B['identity'](variant)
            self.plan['packages'].append(dict(manager=manager, group='x86_64',
                name=f'packages_{manager}_x86_64.zip', architectures=['x86_64'],
                existing_collector_variants=[variant], unresolved_architectures=[]))
            directory = self.source / 'common' / manager
            key = 'zirgozar.pem' if manager == 'apk' else 'zirgozar-usign.pub'
            for name in ('install.sh', 'install-key.sh', 'README.txt', key,
                         f'luci-app-zirgozar-{VERSION}.{manager}'):
                self.put(directory / name)
            index = ['packages.adb'] if manager == 'apk' else ['Packages.gz', 'Packages.sig']
            directory = self.source / 'variants' / manager / ident
            for name in index:
                self.put(directory / 'project' / name)
                self.put(directory / 'openwrt' / 'base' / name)
            for name, version in (('zirgozar-native', VERSION), ('sstp-client', '1.0.22-r3'), ('zirgozar-xray', '26.11.9-r1')):
                filename = f'{name}-{version}.apk' if manager == 'apk' else f'{name}_{version}_x86_64.ipk'
                self.put(directory / 'project' / filename)
            self.put(directory / 'openwrt/base' / f'libc-1-r1.{manager}')

    def put(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(path.name.encode())

    def assemble(self):
        B['assemble'](self.source, self.output, self.plan, VERSION)

    def test_round_trip(self):
        self.assemble()
        self.assertEqual({p.name for p in self.output.iterdir()},
                         {'packages_apk_x86_64.zip', 'packages_ipk_x86_64.zip'})
        for row in self.plan['packages']:
            path = self.output / row['name']
            with zipfile.ZipFile(path) as archive:
                self.assertIsNone(archive.testzip())
                self.assertIn(f"luci-app-zirgozar-{VERSION}.{row['manager']}", archive.namelist())
                self.assertLessEqual(max(map(len, archive.namelist())), B['MAX_MEMBER_PATH'])
                identity = B['identity'](row['existing_collector_variants'][0])
                prefix = 'variants/' + B['variant_key'](identity)
                mapping = archive.read(prefix + '/package-map.txt')
                self.assertEqual(archive.read(prefix + '/identity.txt').decode().splitlines(),
                                 [identity, hashlib.sha256(mapping).hexdigest()])
                self.assertEqual(len(mapping.splitlines()), 4)
                for line in mapping.decode().splitlines():
                    digest, relative = line.split(' ')
                    self.assertEqual(archive.read('package-pool/' + digest), Path(relative).name.encode())
                self.assertFalse(any(n.startswith('variants/') and n.endswith(('.apk', '.ipk'))
                                     for n in archive.namelist()))
                self.assertEqual(archive.getinfo('install.sh').external_attr >> 16, 0o100755)
        other = self.root / 'second'
        B['assemble'](self.source, other, self.plan, VERSION)
        for path in self.output.iterdir():
            self.assertEqual(path.read_bytes(), (other / path.name).read_bytes())

    def test_shared_packages_round_trip(self):
        for row in self.plan['packages']:
            manager = row['manager']
            original = row['existing_collector_variants'][0]
            other = dict(original, target='x86/other')
            row['existing_collector_variants'].append(other)
            source = self.source / 'variants' / manager
            shutil.copytree(source / B['identity'](original), source / B['identity'](other))
        self.assemble()
        for row in self.plan['packages']:
            manager = row['manager']
            base = self.root / ('extract-' + manager)
            with zipfile.ZipFile(self.output / row['name']) as archive:
                archive.extractall(base)
                pool = [n for n in archive.namelist() if n.startswith('package-pool/')]
                self.assertEqual(len(pool), 4)
                self.assertEqual(len([n for n in archive.namelist() if n.endswith('/package-map.txt')]), 2)
                for name in pool:
                    self.assertEqual(hashlib.sha256(archive.read(name)).hexdigest(), Path(name).name)
            installer = (ROOT / 'build' / f'install-offline-{manager}.sh').read_text()
            start = installer.index('restore_shared_packages() {')
            end = installer.index('\nrestore_shared_packages\n', start)
            restore = installer[start:end] + '\nrestore_shared_packages\n'
            prelude = """set -eu
fail() { echo "$*" >&2; exit 1; }
valid() { printf '%s\\n' "$1" | grep -Eq "$2"; }
base=$1
variant=$2
identity=$3
compact=1
"""
            for original in row['existing_collector_variants']:
                identity = B['identity'](original)
                variant = base / 'variants' / B['variant_key'](identity)
                args = ['sh', '-c', prelude + restore, 'restore', str(base), str(variant), identity]
                subprocess.run(args, check=True, capture_output=True)
                subprocess.run(args, check=True, capture_output=True)
                reference = self.source / 'variants' / manager / identity
                for path in reference.rglob('*'):
                    if path.is_file():
                        self.assertEqual(path.read_bytes(), (variant / path.relative_to(reference)).read_bytes())
            identity = B['identity'](row['existing_collector_variants'][0])
            variant = base / 'variants' / B['variant_key'](identity)
            args = ['sh', '-c', prelude + restore, 'restore', str(base), str(variant), identity]
            mapping = variant / 'package-map.txt'
            marker = variant / 'identity.txt'
            original_map = mapping.read_bytes()
            first = mapping.read_text().splitlines()[0].split()[0]
            payload = base / 'package-pool' / first
            original_payload = payload.read_bytes()
            payload.unlink()
            self.assertNotEqual(subprocess.run(args, capture_output=True).returncode, 0)
            payload.write_bytes(original_payload)
            mapping.unlink()
            self.assertNotEqual(subprocess.run(args, capture_output=True).returncode, 0)
            mapping.write_bytes(original_map)
            mapping.write_bytes(original_map.splitlines(keepends=True)[0])
            self.assertNotEqual(subprocess.run(args, capture_output=True).returncode, 0)
            def change_map(text, mapping, marker, identity):
                mapping.write_text(text)
                marker.write_text(identity + '\n' + hashlib.sha256(mapping.read_bytes()).hexdigest() + '\n')
            change_map(first + ' ../escape.' + manager + '\n', mapping, marker, identity)
            self.assertNotEqual(subprocess.run(args, capture_output=True).returncode, 0)
            self.assertFalse((base / 'variants' / ('escape.' + manager)).exists())
            change_map(first + ' project/tamper.' + manager + '\n', mapping, marker, identity)
            payload.write_bytes(b'tampered')
            self.assertNotEqual(subprocess.run(args, capture_output=True).returncode, 0)

    def test_long_kernel_paths_are_pooled(self):
        for row in self.plan['packages']:
            identity = B['identity'](row['existing_collector_variants'][0])
            manager = row['manager']
            feed = self.source / 'variants' / manager / identity / 'openwrt/targets/x86/64/kmods' / row['existing_collector_variants'][0]['kernel']
            for name in (['packages.adb'] if manager == 'apk' else ['Packages.gz', 'Packages.sig']):
                self.put(feed / name)
            self.put(feed / ('kmod-crypto-lib-chacha20poly1305-6.12.122-r1.' + manager))
        self.assemble()
        for row in self.plan['packages']:
            with zipfile.ZipFile(self.output / row['name']) as archive:
                self.assertLessEqual(max(map(len, archive.namelist())), 160)
                self.assertFalse(any('kmod-crypto-lib-chacha20poly1305' in n for n in archive.namelist()))
        path = self.root / 'data'
        self.put(path)
        with self.assertRaisesRegex(ValueError, 'Windows-friendly path limit'):
            B['write_zip'](self.root / 'too-long.zip', [('a' * 161, path)])


    def test_invalid_plan(self):
        for mode in ('ipk', 'name', 'duplicate', 'unresolved', 'missing', 'duplicate-variant', 'manager'):
            plan = copy.deepcopy(self.plan)
            row = plan['packages'][0]
            if mode == 'ipk':
                plan['ipk_full_inventory_verified'] = False
            elif mode == 'name':
                row['name'] = 'complete.zip'
            elif mode == 'duplicate':
                plan['packages'].append(copy.deepcopy(row))
            elif mode == 'unresolved':
                row['unresolved_architectures'] = ['arm']
            elif mode == 'missing':
                row['existing_collector_variants'] = []
            elif mode == 'duplicate-variant':
                row['existing_collector_variants'] *= 2
            else:
                plan['packages'].pop()
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                B['inventory'](plan)
        for field in ('release', 'target', 'arch', 'kernel', 'identity'):
            variant = copy.deepcopy(self.plan['packages'][0]['existing_collector_variants'][0])
            variant[field] = '../wrong'
            with self.subTest(field=field), self.assertRaises(ValueError):
                B['identity'](variant)

    def test_reject_incomplete_and_bad_files(self):
        variant = next((self.source / 'variants/apk').iterdir())
        for path in (variant / 'project/packages.adb', variant / 'project/zirgozar-xray-26.11.9-r1.apk', variant / f'project/zirgozar-native-{VERSION}.apk',
                     variant / 'openwrt/base/packages.adb', variant / 'openwrt/base/libc-1-r1.apk',
                     self.source / 'common/apk/install.sh'):
            content = path.read_bytes()
            path.unlink()
            with self.subTest(path=path), self.assertRaises(ValueError):
                self.assemble()
            self.assertFalse(self.output.exists())
            path.write_bytes(content)
        for name in ('bad path', 'empty', 'link'):
            path = variant / name
            if name == 'link':
                path.symlink_to(variant / 'project/packages.adb')
            else:
                path.touch()
            with self.assertRaises(ValueError):
                self.assemble()
            self.assertFalse(self.output.exists())
            path.unlink()
        for name in ('project/private.pem', 'openwrt/base/private.pem', 'openwrt/base/sing-box-1.apk'):
            path = variant / name
            self.put(path)
            with self.assertRaises(ValueError):
                self.assemble()
            path.unlink()
        ipk = next((self.source / 'variants/ipk').iterdir())
        path = ipk / f'project/zirgozar-native_{VERSION}_x86_64.ipk'
        saved = path.read_bytes()
        path.unlink()
        with self.assertRaises(ValueError):
            self.assemble()
        path.write_bytes(saved)
        extra = self.source / 'variants/apk/extra'
        extra.mkdir()
        with self.assertRaises(ValueError):
            self.assemble()
        extra.rmdir()
        variant.rename(variant.with_name('wrong'))
        with self.assertRaises(ValueError):
            self.assemble()
        with self.assertRaises(ValueError):
            B['tree'](variant)

    def test_output_validation(self):
        with self.assertRaises(ValueError):
            B['assemble'](self.source, self.output, self.plan, 'wrong')
        with self.assertRaises(ValueError):
            B['assemble'](self.source, self.source / 'out', self.plan, VERSION)
        self.output.mkdir()
        with self.assertRaises(ValueError):
            self.assemble()
        path = self.root / 'data'
        path.write_bytes(b'123')
        files = [('one', path)]
        with self.assertRaises(ValueError):
            B['write_zip'](self.root / 'test.zip', files * 2)
        with self.assertRaises(ValueError):
            B['write_zip'](self.root / 'test.zip', files, limit=3)
        with self.assertRaises(ValueError):
            B['write_zip'](self.root / 'test.zip', files, limit=4)

    def test_output_race(self):
        original = B['write_zip']
        def writer(path, files):
            original(path, files)
            self.output.mkdir(exist_ok=True)
        with patch.dict(B['assemble'].__globals__, {'write_zip': writer}):
            with self.assertRaisesRegex(ValueError, 'Output appeared'):
                self.assemble()
        self.assertEqual(list(self.output.iterdir()), [])

    def test_cli(self):
        plan = self.root / 'plan.json'
        plan.write_text(json.dumps(self.plan))
        with patch.object(sys, 'argv', [str(SCRIPT), '--source', str(self.source),
            '--output', str(self.output), '--plan', str(plan), '--version', VERSION]):
            runpy.run_path(str(SCRIPT), run_name='__main__')
        self.assertTrue(self.output.is_dir())

    def test_real_plan_inventory_and_publication_gate(self):
        plan = runpy.run_path(str(ROOT / 'build/offline-zip-plan.py'))['plan']()
        self.assertTrue(plan['ipk_full_inventory_verified'])
        self.assertFalse(plan['missing_sstp_inputs'])
        groups = B['inventory'](plan)
        self.assertEqual(len(groups), 16)
        self.assertEqual(sum(len(variants) for _, _, variants in groups), 21)
        incomplete = copy.deepcopy(plan)
        incomplete['ipk_full_inventory_verified'] = False
        with self.assertRaisesRegex(ValueError, 'IPK firmware inventory is incomplete'):
            B['inventory'](incomplete)
        missing_sstp = copy.deepcopy(plan)
        missing_sstp['missing_sstp_inputs'] = [{'release': '24.10.6', 'arch': 'x86_64'}]
        with self.assertRaisesRegex(ValueError, 'Missing pinned SSTP release inputs'):
            B['inventory'](missing_sstp)


if __name__ == '__main__':
    unittest.main()
