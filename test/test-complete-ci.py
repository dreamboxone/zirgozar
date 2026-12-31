#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Check independent input verification and candidate build ordering."""
import hashlib
from unittest.mock import patch
from pathlib import Path
import runpy
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
VERIFY = runpy.run_path(str(ROOT / 'build/verify-complete-sstp.py'))['verify']


class CompleteCI(unittest.TestCase):
    def test_exact_input_set_and_hashes(self):
        with tempfile.TemporaryDirectory() as work:
            directory = Path(work)
            asset = directory / 'sstp-client-1.0.22-r3.25.12.7.x86_64.apk'
            asset.write_bytes(b'package')
            manifest = directory / 'SHA256SUMS'
            older = directory / 'sstp-client-1.0.22-r3.25.12.6.x86_64.apk'
            older.write_bytes(b'older package')
            manifest.write_text(''.join(hashlib.sha256(p.read_bytes()).hexdigest() + '  ' + p.name + '\n'
                                        for p in (asset, older)))
            pin = {'version': '1.0.22-r3', 'manifest_sha256': hashlib.sha256(manifest.read_bytes()).hexdigest()}
            targets = {release: {'x86_64': 'x86/64', 'other': None}
                       for release in ('25.12.6', '25.12.7')}
            self.assertEqual(VERIFY(directory, pin, targets), 2)
            older.unlink()
            with self.assertRaises(ValueError):
                VERIFY(directory, pin, targets)
            older.write_bytes(b'older package')
            asset.write_bytes(b'changed')
            with self.assertRaises(ValueError):
                VERIFY(directory, pin, targets)
            asset.unlink()
            with self.assertRaises(ValueError):
                VERIFY(directory, pin, targets)

    def test_complete_assets_are_not_optional_when_present(self):
        module = runpy.run_path(str(ROOT / 'build/complete-release-assets.py'))
        rows = module['rows']
        with tempfile.TemporaryDirectory() as work:
            directory = Path(work)
            self.assertEqual(rows(directory, '5.10.3-r1'), [])
            (directory / 'COMPLETE_LAYOUT').write_bytes(b'complete-apk-v1\n')
            (directory / 'complete-targets.json').write_text('{"inventories": []}')
            asset = directory / 'zirgozar-complete-test.apk'
            with patch.dict(rows.__globals__['MATRIX'], {'inventory_set': lambda *args, **kwargs: [{'asset': asset.name}]}):
                with self.assertRaises(ValueError):
                    rows(directory, '5.10.3-r1')
                asset.write_bytes(b'carrier')
                self.assertEqual(rows(directory, '5.10.3-r1'), [{'asset': asset.name}])
                (directory / 'zirgozar-complete-extra.apk').write_bytes(b'extra')
                with self.assertRaises(ValueError):
                    rows(directory, '5.10.3-r1')

    def test_candidate_workflow_signs_and_verifies_architecture_bundles(self):
        text = (ROOT / '.github/workflows/universal-bundles.yml').read_text()
        self.assertIn('verify-release-tag.py', text)
        self.assertIn('"$work/ipk-runtime.tar.gz" --tools ipk', text)
        self.assertIn('"$usign" -V -m portable/PORTABLE-SHA256SUMS', text)
        for command in ('stage-main', 'stage-portable', 'stage-architecture-zips'):
            self.assertIn('build/universal-release.py ' + command, text)
        for obsolete in ('universal-release.py collect', 'build-offline-xray.sh', 'universal-release.py stage-feed',
                         'gh release create', 'contents: write', 'continue-on-error'):
            self.assertNotIn(obsolete, text)
        release = (ROOT / '.github/workflows/release.yml').read_text()
        self.assertIn('uses: ./.github/workflows/universal-bundles.yml', release)
        self.assertIn('name: architecture-zips', release)
        self.assertIn("needs.windows-extraction.result == 'success'", release)
        self.assertIn('universal-release.py verify-portable', release)
        self.assertLess(release.index('Require exact universal public release layout'), release.index('Attest final release assets'))
        self.assertLess(release.index('Attest final release assets'), release.index('Upload verified assets as a draft only'))
        self.assertLess(release.index('Upload verified assets as a draft only'), release.index('Publish only the already verified draft'))
        manual = (ROOT / '.github/workflows/publish-package-feed.yml').read_text()
        self.assertIn('name universal-feed-evidence', manual)
        self.assertIn('cmp evidence/SHA256SUMS evidence/actual', manual)
        self.assertIn('zirgozar-package-feed-publication', manual)
        self.assertIn('zirgozar-package-feed-publication', release)


if __name__ == '__main__':
    unittest.main()
