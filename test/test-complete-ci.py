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

    def test_candidate_workflow_requires_inputs_and_verifies_matrix(self):
        text = (ROOT / '.github/workflows/universal-bundles.yml').read_text()
        plan = text.split('\n  plan:\n',1)[1].split('\n  main:\n',1)[0]
        self.assertIn('gh attestation verify', plan)
        self.assertIn('verify-release-tag.py', plan)
        self.assertIn('build/universal-release.py plan', plan)
        self.assertIn('independent_sstp_assets', plan)
        self.assertIn('shared/ipk-runtime.tar.gz --tools ipk', plan)
        self.assertIn('tar -xzf shared/ipk-runtime.tar.gz -C "$work/ipk-runtime"', plan)
        self.assertIn('"$work/ipk-runtime/bin/usign" -V', plan)
        self.assertIn('tar -xzf shared/ipk-runtime.tar.gz -C shared/ipk', text)
        self.assertNotIn('cp -L "$work/ipk-sdk/staging_dir/host/bin/usign"', plan)
        feed = (ROOT / '.github/workflows/package-feed.yml').read_text()
        self.assertIn('"$sdk/ipk-runtime.tar.gz" --tools ipk', feed)
        self.assertIn('host="$sdk/ipk-runtime/bin"', feed)
        self.assertIn('needs: [plan, main, xray]', text)
        self.assertIn('build/universal-release.py collect', text)
        self.assertIn('build/universal-release.py online', text)
        self.assertIn('build/universal-release.py zip', text)
        self.assertIn('build/universal-release.py stage-feed', text)
        self.assertNotIn('gh release create', text)
        self.assertNotIn('contents: write', text)
        self.assertNotIn('continue-on-error', text)
        release = (ROOT / '.github/workflows/release.yml').read_text()
        self.assertIn('uses: ./.github/workflows/universal-bundles.yml', release)
        self.assertIn("needs.universal-bundles.result == 'success'", release)
        self.assertIn('pattern: universal-zip-*', release)
        self.assertNotIn('pattern: zirgozar-complete-carrier-*', release)
        self.assertLess(release.index('Require exact universal public release layout'), release.index('Attest final release assets'))
        self.assertLess(release.index('Attest final release assets'), release.index('Upload verified assets as a draft only'))
        self.assertLess(release.index('Upload verified assets as a draft only'), release.index('Deploy exact signed online feed'))
        self.assertLess(release.index('Deploy exact signed online feed'), release.index('Publish only the already verified draft'))
        self.assertIn("needs.deploy-feed.result == 'success'", release)
        manual = (ROOT / '.github/workflows/publish-package-feed.yml').read_text()
        self.assertIn('name universal-feed-evidence',manual)
        self.assertIn('cmp evidence/SHA256SUMS evidence/actual',manual)
        self.assertIn('zirgozar-package-feed-publication',manual)
        self.assertIn('zirgozar-package-feed-publication',release)


if __name__ == '__main__':
    unittest.main()
