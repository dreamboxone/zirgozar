#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import runpy
import unittest
from pathlib import Path
from types import SimpleNamespace

collector = runpy.run_path(str(Path(__file__).resolve().parents[1] /
                                'build/collect-complete-apk.py'))
metadata = '''#%SCHEMA: 676B6370
info:
  name: sstp-client
  version: 1.0.22-r3
  arch: x86_64
  depends: # 5 items
    - libc
    - libevent2-7
    - libopenssl3
    - ppp
    - resolveip
  provides: # 1 items
    - sstp-client-any
paths: # 12 items
'''


class CollectTests(unittest.TestCase):
    def test_metadata(self):
        self.assertEqual(collector['package_dependencies'](
            metadata, 'sstp-client', '1.0.22-r3', 'x86_64'),
            ['libc', 'libevent2-7', 'libopenssl3', 'ppp', 'resolveip'])

    def test_wrong_identity(self):
        with self.assertRaises(ValueError):
            collector['package_dependencies'](metadata, 'sstp-client', '1.0.22-r3', 'mips_24kc')

    def test_bad_dependencies(self):
        for text in (metadata.replace('# 5 items', '# 6 items'),
                     metadata.replace('    - ppp', '    - --allow-untrusted')):
            with self.assertRaises(ValueError):
                collector['package_dependencies'](text, 'sstp-client', '1.0.22-r3', 'x86_64')

    def test_native_support_excludes_core_and_base(self):
        self.assertEqual(collector['additional_support'](
            {'libc', 'libopenssl3'}, [{'openvpn-openssl', 'libc', 'kernel', 'liblz4-1'},
                                     {'openvpn-mbedtls', 'liblz4-1', 'libmbedtls21'},
                                     {'haproxy', 'libopenssl3', 'libreadline8'}]),
            ['iptables-mod-conntrack-extra', 'iptables-mod-tproxy', 'liblz4-1',
             'libmbedtls21', 'libreadline8'])

    def test_exact_target_feed(self):
        args = SimpleNamespace(version='5.10.2-r4', release='25.12.7', target='x86/64',
                               arch='x86_64', kernel='6.12.122-1-' + 'a' * 32)
        self.assertEqual(collector['feeds'](args)[1], 'targets/x86/64/kmods/' + args.kernel)
        self.assertEqual(len(collector['feeds'](args)), 8)
        args.target = '../64'
        with self.assertRaises(ValueError):
            collector['feeds'](args)


if __name__ == '__main__':
    unittest.main()
