#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Check offline ZIP planning and release inputs before publication."""
import importlib.util
import json
from pathlib import Path
import re
import runpy
import subprocess
import unittest
from contextlib import redirect_stdout
from io import StringIO

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'build/offline-zip-plan.py'
spec = importlib.util.spec_from_file_location('offline_zip_plan', SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class OfflinePlan(unittest.TestCase):
    def test_groups_partition_all_architectures(self):
        arches = json.loads((ROOT / 'build/ci-architectures.json').read_text())
        groups = module.groups(arches)
        self.assertEqual(len(groups), 17)
        self.assertEqual(sorted(a for members in groups.values() for a in members), sorted(arches))
        self.assertIn('aarch64_cortex-a53', groups['aarch64_generic'])
        self.assertIn('arm_cortex-a7', groups['arm_cortex-a7_neon-vfpv4'])
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            module.groups(arches + [arches[0]])
        with self.assertRaisesRegex(ValueError, 'alias'):
            module.groups([a for a in arches if a != 'aarch64_generic'])

    def test_inventory_and_unresolved_variants(self):
        plan = module.plan()
        rows = plan['packages']
        self.assertLessEqual(len(rows), 34)
        arches = set(json.loads((ROOT / 'build/ci-architectures.json').read_text()))
        for manager in ('apk', 'ipk'):
            covered = {a for row in rows if row['manager'] == manager for a in row['architectures']}
            self.assertEqual(covered | set(plan['architectures_without_official_target'][manager]), arches)
            self.assertFalse(covered & set(plan['architectures_without_official_target'][manager]))
        self.assertEqual(len({r['name'] for r in rows}), len(rows))
        for row in rows:
            self.assertEqual(row['name'], f"packages_{row['manager']}_{row['group']}.zip")
            selected = row['existing_collector_variants']
            self.assertEqual(set(row['unresolved_architectures']), set(row['architectures']) - {v['arch'] for v in selected})
            for variant in selected:
                self.assertIn(variant['arch'], row['architectures'])
        apk = [v for r in rows if r['manager'] == 'apk' for v in r['existing_collector_variants']]
        self.assertEqual(len(apk), len({v['identity'] for v in apk}))
        self.assertEqual({v['release'] for v in apk}, {'25.12.6', '25.12.7'})
        self.assertTrue(any(v['target'] == 'ipq40xx/chromium' for v in apk))
        self.assertTrue(any(v['target'] == 'zynq/generic' for v in plan['unavailable_apk_targets']))
        ipk = [v for r in rows if r['manager'] == 'ipk' for v in r['existing_collector_variants']]
        document = json.loads((ROOT / 'build/ipk-targets-24.10.6.json').read_text())
        expected, unavailable, complete = module.ipk_inventory(document, set(json.loads((ROOT / 'build/ci-architectures.json').read_text())))
        policy = json.loads((ROOT / 'build/supported-device-targets.json').read_text())
        for release, targets in policy['apk'].items():
            self.assertEqual({v['target']: v['arch'] for v in apk if v['release'] == release}, targets)
        self.assertIn(
            '25.12.6-mediatek-filogic-aarch64_cortex-a53-6.12.112-1-f0a7348f9cb959e1bf4d0447669b031e',
            {v['identity'] for v in apk},
        )
        self.assertEqual(plan['missing_sstp_inputs'], [])
        self.assertEqual({v['target']: v['arch'] for v in ipk}, policy['ipk']['24.10.6'])
        self.assertEqual({v['identity'] for v in ipk},
                         {v['identity'] for v in expected if v['target'] in policy['ipk']['24.10.6']})
        for manager in ('apk', 'ipk'):
            google = next(r for r in rows if r['manager'] == manager and r['group'].endswith('_google_wifi'))
            self.assertEqual([v['target'] for v in google['existing_collector_variants']], ['ipq40xx/chromium'])
            generic = next(r for r in rows if r['manager'] == manager and r['group'] == 'arm_cortex-a7_neon-vfpv4')
            self.assertEqual([v['target'] for v in generic['existing_collector_variants']], ['ipq40xx/generic'])
        with self.assertRaisesRegex(ValueError, 'Missing or ambiguous selected target'):
            module.select_device_targets([], policy['apk']['25.12.7'], '25.12.7')
        self.assertEqual(plan['unavailable_ipk_targets'], unavailable)
        self.assertEqual(plan['ipk_full_inventory_verified'], complete)
        self.assertEqual(len(ipk), 10)
        self.assertEqual(len(apk), 12)
        self.assertEqual(len(rows), 16)
        self.assertTrue(any(v['target'] == 'ipq40xx/chromium' for v in ipk))
        self.assertTrue(any(v['target'] == 'x86/64' for v in ipk))
        self.assertEqual({v['release'] for v in ipk}, {'24.10.6'})

    def test_ipk_inventory_fails_closed(self):
        document = json.loads((ROOT / 'build/ipk-targets-24.10.6.json').read_text())
        arches = set(json.loads((ROOT / 'build/ci-architectures.json').read_text()))
        with self.assertRaisesRegex(ValueError, 'Incomplete IPK'):
            module.ipk_inventory(dict(document, targets=document['targets'][:-1]), arches)
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            module.ipk_inventory(dict(document, targets=document['targets'] + [document['targets'][0]]), arches)
        row = next(r for r in document['targets'] if r['status'] == 'authenticated-metadata')
        row.pop('stock_manifest')
        variants, unavailable, complete = module.ipk_inventory(document, arches)
        self.assertFalse(complete)
        self.assertNotIn(row['target'], {v['target'] for v in variants})
        self.assertTrue(any(r['target'] == row['target'] for r in unavailable))

    def test_cli_json(self):
        output = StringIO()
        with redirect_stdout(output):
            runpy.run_path(str(SCRIPT), run_name='__main__')
        self.assertEqual(json.loads(output.getvalue()), module.plan())

    def test_release_version_and_exact_notes(self):
        build = (ROOT / 'build/packages.inc.sh').read_text()
        version = re.search(r'^VERSION=(\d+\.\d+\.\d+)$', build, re.M).group(1)
        revision = re.search(r'^RELEASE=(\d+)$', build, re.M).group(1)
        makefile = (ROOT / 'package/zirgozar/Makefile').read_text()
        self.assertIn(f'PKG_VERSION:={version}\n', makefile)
        self.assertIn(f'PKG_RELEASE:={revision}\n', makefile)
        ui = (ROOT / 'package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/ui.js').read_text()
        self.assertIn(f"var BUILD = '{version}-r{revision}';", ui)
        tag = f'v{version}-r{revision}'
        for lang in ('en', 'fa'):
            self.assertTrue((ROOT / '.github/release-notes' / f'{tag}.{lang}.md').read_text().strip())
        result = subprocess.run(['sh', 'build/release-notes.sh', tag], cwd=ROOT, check=True, text=True, capture_output=True)
        self.assertIn('## فارسی', result.stdout)
        self.assertIn('## English', result.stdout)


if __name__ == '__main__':
    unittest.main()
