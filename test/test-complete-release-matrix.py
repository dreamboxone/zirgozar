#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import copy
import hashlib
import importlib.util
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('matrix', Path(__file__).resolve().parents[1] / 'build/complete-release-matrix.py')
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class Matrix(unittest.TestCase):
    def setUp(self):
        self.counts = patch.object(m, 'COUNTS', (3, 2, 1, 1))
        self.counts.start()
        self.addCleanup(self.counts.stop)
        self.version = '5.10.3-r1'
        self.data = {'release': m.RELEASE, 'discovery': 'directory-listing', 'targets': []}
        for i in range(2):
            target = f'test/sub{i}'
            kernel = f'6.12.122-1-{i:032x}'
            self.data['targets'].append(dict(release=m.RELEASE, target=target, arch='x86_64', kernel=kernel,
                status='authenticated', identity=f'{m.RELEASE}-test-sub{i}-x86_64-{kernel}',
                profiles_sha256='a'*64, target_index_sha256='b'*64, kmods_index_sha256='c'*64))
        self.data['targets'].append(dict(release=m.RELEASE, target='other/sub', arch='other', status='architecture-not-in-build-matrix'))

    def plan(self, data=None):
        return m.inventory(self.data if data is None else data, {'x86_64'}, self.version)

    def test_reviewed_zynq_exclusion(self):
        data = copy.deepcopy(self.data)
        row = data['targets'][0]
        row['target'] = 'zynq/generic'
        row['identity'] = row['identity'].replace(
            'test-sub0', 'zynq-generic')
        self.assertEqual(len(self.plan(data)), 2)

        row['complete_carrier_exclusion'] = (
            'missing-kmod-ovpn-backports')
        self.assertEqual(
            [r['target'] for r in self.plan(data)],
            ['test/sub1'])

        invalid = copy.deepcopy(data)
        invalid['targets'][0]['kmods_index_sha256'] = 'bad'
        with self.assertRaises(ValueError):
            self.plan(invalid)

        invalid = copy.deepcopy(data)
        invalid['targets'][0]['complete_carrier_exclusion'] = 'unknown'
        with self.assertRaises(ValueError):
            self.plan(invalid)

        invalid = copy.deepcopy(data)
        invalid['targets'][1]['complete_carrier_exclusion'] = (
            'missing-kmod-ovpn-backports')
        with self.assertRaises(ValueError):
            self.plan(invalid)

        invalid = copy.deepcopy(data)
        invalid['targets'][2]['complete_carrier_exclusion'] = (
            'missing-kmod-ovpn-backports')
        with self.assertRaises(ValueError):
            self.plan(invalid)

    def test_exact_identity_names(self):
        rows = self.plan()
        self.assertEqual(len(rows), 2)
        self.assertEqual(len({r['asset'] for r in rows}), 2)
        for row in rows:
            self.assertEqual(row['asset'], f"zirgozar-complete-{self.version}.{row['identity']}.apk")

    def test_both_release_inventories(self):
        old = copy.deepcopy(self.data)
        old['release'] = '25.12.6'
        for row in old['targets']:
            row['release'] = old['release']
            if 'identity' in row:
                row['identity'] = row['identity'].replace(m.RELEASE, old['release'], 1)
        rows = m.inventory_set([old, self.data], {'x86_64'}, self.version, require_all=True)
        self.assertEqual(len(rows), 4)
        self.assertEqual(len({r['asset'] for r in rows}), 4)
        for inventories in ([old], [old, old], []):
            with self.assertRaises(ValueError):
                m.inventory_set(inventories, {'x86_64'}, self.version, require_all=True)

    def test_ipq50xx_sdk_evidence_is_release_specific(self):
        data = copy.deepcopy(self.data)
        data['release'] = '25.12.6'
        for row in data['targets']:
            row['release'] = data['release']
            if 'identity' in row:
                row['identity'] = row['identity'].replace(m.RELEASE, data['release'], 1)
        row = data['targets'][0]
        row['target'] = 'qualcommax/ipq50xx'
        row['arch'] = 'aarch64_cortex-a53'
        row['identity'] = f"25.12.6-qualcommax-ipq50xx-{row['arch']}-{row['kernel']}"
        del row['profiles_sha256']
        row['sdk_sha256'] = 'd'*64
        row['sdk_filename'] = 'openwrt-sdk-25.12.6-qualcommax-ipq50xx.tar.zst'
        with patch.object(m, 'COUNTS', (3, 2, 2, 1)):
            self.assertEqual(len(m.inventory(data, {'x86_64', row['arch']}, self.version)), 2)
            row['target'] = 'qualcommax/ipq60xx'
            row['identity'] = row['identity'].replace('ipq50xx', 'ipq60xx')
            with self.assertRaisesRegex(ValueError, 'Missing signed profile evidence'):
                m.inventory(data, {'x86_64', row['arch']}, self.version)

    def test_build_uses_firmware_specific_sstp(self):
        row = self.plan()[0]
        row['release'] = '25.12.6'
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            main = root / f'zirgozar-{self.version}.x86_64.apk'
            sstp = root / 'sstp-client-1.0.22-r3.25.12.6.x86_64.apk'
            official = root / 'openwrt-25.12.pem'
            for path in (main, sstp, official):
                path.write_bytes(b'fixture')
            args = SimpleNamespace(main_dir=root, sstp_dir=root, official_keys=root,
                                   version=self.version, apk=root/'apk', project_key=root/'public',
                                   sign_key=root/'private', carrier_dir=root)
            digest = hashlib.sha256(official.read_bytes()).hexdigest()
            with patch.object(m, 'OFFICIAL_HASH', digest), patch.object(m, 'run') as command:
                m.build_one(args, row)
                called = command.call_args.args
                self.assertEqual(called[called.index('--sstp')+1], sstp)
                self.assertEqual(called[called.index('--release')+1], '25.12.6')
                sstp.unlink()
                with self.assertRaisesRegex(ValueError, 'Missing or invalid input'):
                    m.build_one(args, row)

    def test_reject_incomplete_duplicate_or_failed(self):
        for change in ('missing', 'duplicate', 'failed', 'mismatch', 'selected', 'outside', 'hash'):
            with self.subTest(change=change):
                data = copy.deepcopy(self.data)
                rows = data['targets']
                if change == 'missing': rows.pop()
                if change == 'duplicate': rows[1] = rows[0]
                if change == 'failed': rows[0]['status'] = 'failed'
                if change == 'mismatch': rows[0]['identity'] += 'x'
                if change == 'selected': data['discovery'] = 'selected'
                if change == 'outside': rows[2]['arch'] = 'x86_64'
                if change == 'hash': rows[0]['target_index_sha256'] = 'bad'
                with self.assertRaises(ValueError): self.plan(data)

    def test_verify_before_extract_and_exact_payload(self):
        row = self.plan()[0]
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            carrier = directory / row['asset']
            carrier.write_bytes(b'carrier')
            calls = []
            def run(*cmd):
                calls.append(cmd)
                if 'extract' in cmd:
                    root = cmd[cmd.index('--destination')+1]
                    (root/'identity').write_bytes(m.expected_identity(row, self.version))
                    (root/'packages.tar.gz').write_bytes(b'archive')
            with patch.object(m, 'run', side_effect=run):
                m.verify_carrier('apk', directory, carrier, row, self.version)
                self.assertIn('verify', calls[0])
                self.assertIn('extract', calls[1])
                with self.assertRaisesRegex(ValueError, 'identity mismatch'):
                    m.verify_carrier('apk', directory, carrier, self.plan()[1], self.version)
            with patch.object(m, 'run', side_effect=ValueError('bad signature')) as call:
                with self.assertRaisesRegex(ValueError, 'bad signature'):
                    m.verify_carrier('apk', directory, carrier, row, self.version)
                self.assertEqual(call.call_count, 1)

    def test_verify_set_missing_or_extra(self):
        rows = self.plan()
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            key = directory/'key.pem'
            key.write_bytes(b'key')
            with patch.object(m, 'verify_carrier') as call:
                with self.assertRaisesRegex(ValueError, 'matrix mismatch'):
                    m.verify_set('apk', key, directory, rows, self.version)
                for row in rows: (directory/row['asset']).write_bytes(b'carrier')
                m.verify_set('apk', key, directory, rows, self.version)
                self.assertEqual(call.call_count, 2)
                (directory/'zirgozar-complete-extra.apk').write_bytes(b'extra')
                with self.assertRaisesRegex(ValueError, 'matrix mismatch'):
                    m.verify_set('apk', key, directory, rows, self.version)


if __name__ == '__main__': unittest.main()
