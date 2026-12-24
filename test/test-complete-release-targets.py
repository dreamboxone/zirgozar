#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import hashlib
import json
import runpy
from pathlib import Path
import unittest

MODULE = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'build/complete-release-targets.py'))


class TargetInventory(unittest.TestCase):
    def test_listing(self):
        self.assertEqual(MODULE['directories']('<a href="../">up</a><a href="x86/">x</a><a href="ipq40xx/">y</a><a href="https://evil.invalid/">z</a><a href="foo.txt">file</a>'), ['ipq40xx', 'x86'])
        with self.assertRaises(ValueError):
            MODULE['directories']('<a href="../">up</a>')

    def test_digest(self):
        line = 'a' * 64 + '  profiles.json'
        self.assertEqual(MODULE['digest_for'](line, 'profiles.json'), 'a' * 64)
        for text in ('', line + '\n' + line, line.replace('profiles.json', '../profiles.json')):
            with self.assertRaises(ValueError):
                MODULE['digest_for'](text, 'profiles.json')

    def test_profileless_malta(self):
        for target in MODULE['PROFILELESS_MALTA']:
            sdk = f"openwrt-sdk-25.12.7-{target.replace('/', '-')}_gcc-14.3.0_musl.Linux-x86_64.tar.zst"
            manifest = 'a' * 64 + ' *' + sdk
            self.assertEqual(MODULE['profile_evidence'](manifest, '25.12.7', target),
                             {'sdk_filename': sdk, 'sdk_sha256': 'a' * 64})
            for bad in ('', manifest + '\n' + manifest,
                        manifest.replace('25.12.7', '25.12.6'),
                        manifest + '\nbad *profiles.json'):
                with self.assertRaises(ValueError):
                    MODULE['profile_evidence'](bad, '25.12.7', target)

    def test_profile_exception_is_narrow(self):
        manifest = 'a' * 64 + ' *openwrt-sdk-25.12.7-x86-64_gcc-14.3.0_musl.Linux-x86_64.tar.zst'
        with self.assertRaises(ValueError):
            MODULE['profile_evidence'](manifest, '25.12.7', 'x86/64')
        profile = 'b' * 64 + ' *profiles.json'
        self.assertEqual(MODULE['profile_evidence'](profile, '25.12.7', 'malta/be'),
                         {'profiles_sha256': 'b' * 64})
        with self.assertRaises(ValueError):
            MODULE['profile_evidence'](profile + '\n' + profile, '25.12.7', 'malta/be')

    def test_reviewed_profile_mismatch(self):
        target = 'qualcommax/ipq50xx'
        release = '25.12.6'
        profile = json.dumps({'target': target, 'version_number': release,
                              'arch_packages': 'aarch64_cortex-a53'}).encode()
        evidence = {'profiles_sha256': hashlib.sha256(profile).hexdigest()}
        sdk = 'openwrt-sdk-25.12.6-qualcommax-ipq50xx_gcc-14.3.0_musl.Linux-x86_64.tar.zst'
        manifest = evidence['profiles_sha256'] + ' *profiles.json\n' + 'a' * 64 + ' *' + sdk
        check = MODULE['profile_architecture']
        self.assertEqual(check(profile, evidence, manifest, release, target),
                         ('aarch64_cortex-a53', evidence))
        # The mismatching bytes are never parsed or used for architecture.
        fallback = {'sdk_filename': sdk, 'sdk_sha256': 'a' * 64}
        self.assertEqual(check(b'inconsistent', evidence, manifest, release, target),
                         ('aarch64_cortex-a53', fallback))
        for r, t, m in ((release, 'qualcommax/ipq60xx', manifest),
                        ('25.12.7', target, manifest),
                        (release, target, ''),
                        (release, target, manifest + '\n' + manifest),
                        (release, target, manifest.replace('25.12.6', '25.12.7'))):
            with self.assertRaises(ValueError):
                check(b'inconsistent', evidence, m, r, t)

    def test_profile(self):
        good = {'target': 'x86/64', 'version_number': '25.12.7', 'arch_packages': 'x86_64'}
        self.assertEqual(MODULE['profile_identity'](good, '25.12.7', 'x86/64'), 'x86_64')
        for field, value in [('target', 'x86/generic'), ('version_number', '25.12.6'), ('arch_packages', '../bad')]:
            with self.assertRaises(ValueError):
                MODULE['profile_identity'](dict(good, **{field: value}), '25.12.7', 'x86/64')

    def test_kernel(self):
        digest = '4ccadfe0a10b67abfe7925d582844108'
        line = f'kernel-6.12.122~{digest}-r1 x86_64 {{kernel}} (GPL-2.0) [available]'
        self.assertEqual(MODULE['kernel_identity'](line, 'x86_64'), f'6.12.122-1-{digest}')
        for text in ('', line + '\n' + line, line.replace('x86_64', 'aarch64_generic'), line.replace(digest, 'abc'), 'WARNING: invalid index\n' + line):
            with self.assertRaises(ValueError):
                MODULE['kernel_identity'](text, 'x86_64')


if __name__ == '__main__':
    unittest.main()
