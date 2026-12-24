#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Validate complete bundle identity and reject unexpected input types."""
import runpy
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

builder = runpy.run_path(str(Path(__file__).resolve().parents[1] /
                              "build/build-complete-apk.py"))


class BundleIdentity(unittest.TestCase):
    def inputs(self, **overrides):
        values = dict(version="5.10.2-r4", release="25.12.7",
                      target="ipq40xx/chromium", arch="arm_cortex-a7_neon-vfpv4",
                      kernel="6.12.122-1-82c6f194f8470c4affe052043c255a90")
        values.update(overrides)
        return SimpleNamespace(**values)

    def test_exact_kernel_version(self):
        self.assertEqual(builder['identity'](self.inputs()),
                         "6.12.122~82c6f194f8470c4affe052043c255a90-r1")

    def test_reject_unsafe_or_unsupported_identity(self):
        for field, value in (("target", "ipq40xx/../chromium"),
                             ("arch", "../../x86_64"), ("kernel", "6.12.122"),
                             ("version", "latest"), ("release", "SNAPSHOT"),
                             ("release", "24.10.6")):
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                builder['identity'](self.inputs(**{field: value}))

    def test_support_inventory(self):
        valid = 'iptables-mod-conntrack-extra\niptables-mod-tproxy\nliblz4-1\n'
        self.assertEqual(builder['support_names'](valid)[-1], 'liblz4-1')
        for invalid in (valid + 'openvpn-openssl\n', valid + '--allow-untrusted\n',
                        valid + 'liblz4-1\n', 'liblz4-1\n'):
            with self.assertRaises(ValueError):
                builder['support_names'](invalid)
        self.assertTrue(builder['is_core_archive']('openvpn-openssl-2.7.10-r1.apk'))
        self.assertTrue(builder['is_core_archive']('haproxy-3.2.28-r1.apk'))
        self.assertFalse(builder['is_core_archive']('liblz4-1-1.10.0-r1.apk'))

    def test_reject_symlink(self):
        with tempfile.TemporaryDirectory() as work:
            directory = Path(work)
            (directory / 'regular.apk').write_bytes(b'package')
            builder['files_only'](directory)
            (directory / 'link.apk').symlink_to('regular.apk')
            with self.assertRaises(ValueError):
                builder['files_only'](directory)


if __name__ == '__main__':
    unittest.main()
