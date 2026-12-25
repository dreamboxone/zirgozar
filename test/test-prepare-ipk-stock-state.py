#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import argparse
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
MOD = runpy.run_path(str(ROOT / 'build/prepare-ipk-stock-state.py'))
COLLECT = runpy.run_path(str(ROOT / 'build/collect-offline-ipk.py'))


class State(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.keys = self.root / 'keys'
        self.keys.mkdir()
        (self.keys / 'key').write_text('fixture')
        self.out = self.root / 'state'
        self.row = dict(release='24.10.6', target='ipq40xx/chromium', arch='arm_cortex-a7_neon-vfpv4',
                        kernel='6.6.127~'+'a'*32+'-r1', status='authenticated-metadata')
        self.stock = dict(self.row, status='authenticated-stock-manifest', packages={
            'kernel': self.row['kernel'], 'libc': '1.2.5-r4', 'libgcc1': '13.3.0-r4',
            'dnsmasq': '2.90-r4', 'other': '1-r1'})

    def test_collector_contract(self):
        MOD['stage_state'](self.row, self.stock, self.keys, self.out)
        args = argparse.Namespace(firmware_root=self.out, **self.row)
        essential, dns = COLLECT['firmware'](args)
        self.assertIn(self.row['kernel'], essential)
        self.assertIn('Package: libc', essential)
        self.assertNotIn('Package: other', essential)
        self.assertEqual(dns, '2.90-r4')
        feeds = COLLECT['feed_urls'](args)
        self.assertEqual(len(feeds), 7)
        self.assertTrue(feeds['openwrt_kmods'].endswith('/6.6.127-1-'+'a'*32))
        self.assertEqual((self.out/'etc/opkg/keys/key').read_text(), 'fixture')
        self.assertFalse((self.out/'bin/opkg').exists())
        with self.assertRaises(ValueError):
            MOD['stage_state'](self.row, self.stock, self.keys, self.out)

    def test_reject_mismatch_and_invalid_manifest(self):
        for stock in (dict(self.stock, target='x86/64'), dict(self.stock, status='failed'),
                      dict(self.stock, packages={'libc': '1-r1'}),
                      dict(self.stock, packages=dict(self.stock['packages'], **{'bad\nname': '1-r1'}))):
            with self.assertRaises(ValueError):
                MOD['stage_state'](self.row, stock, self.keys, self.out)
            self.assertFalse(self.out.exists())

    def test_authentication_required(self):
        import sys
        argv = ['state', '--target', self.row['target'], '--arch', self.row['arch'],
                '--kernel', self.row['kernel'], '--usign', '/fixture/usign', '--keys', str(self.keys), '--output', str(self.out)]
        g = MOD['main'].__globals__
        with patch.object(sys, 'argv', argv), patch.dict(g['PROBE'], inspect=lambda *a: self.row), patch.dict(g['STOCK'], inspect=lambda r: self.stock):
            MOD['main']()
        self.assertTrue(self.out.is_dir())
        shutil = __import__('shutil')
        shutil.rmtree(self.out)
        with patch.object(sys, 'argv', argv), patch.dict(g['PROBE'], inspect=lambda *a: dict(self.row, kernel='wrong')), patch.dict(g['STOCK'], inspect=lambda r: self.fail('unexpected manifest read')):
            with self.assertRaises(ValueError): MOD['main']()
        self.assertFalse(self.out.exists())


if __name__ == '__main__':
    unittest.main()
