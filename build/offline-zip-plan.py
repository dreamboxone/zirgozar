#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Plan the public ZIP groups without claiming unverified firmware coverage."""
import json
from pathlib import Path
import runpy
import re

HERE = Path(__file__).resolve().parent

# The ZIP is a container, not a native package architecture. Native packages
# retain their real architecture and are never substituted between members.
ALIASES = {
    'aarch64_cortex-a53': 'aarch64_generic',
    'aarch64_cortex-a53_neon-vfpv4': 'aarch64_generic',
    'aarch64_cortex-a72': 'aarch64_generic',
    'aarch64_cortex-a76': 'aarch64_generic',
    'arm_cortex-a7': 'arm_cortex-a7_neon-vfpv4',
    'arm_cortex-a7_vfpv4': 'arm_cortex-a7_neon-vfpv4',
    'arm_cortex-a5_vfpv4': 'arm_cortex-a7_neon-vfpv4',
    'arm_cortex-a9_neon': 'arm_cortex-a9',
    'arm_cortex-a9_vfpv3-d16': 'arm_cortex-a9',
    'arm_xscale': 'arm_arm926ej-s',
    'mipsel_74kc': 'mipsel_24kc',
    'mips_4kec': 'mips_24kc',
    'mips64_octeonplus': 'mips64_mips64r2',
}


def groups(arches):
    if len(arches) != len(set(arches)):
        raise ValueError('Duplicate architecture in build matrix')
    known = set(arches)
    if not set(ALIASES) <= known or not set(ALIASES.values()) <= known:
        raise ValueError('ZIP alias must be reviewed against the build matrix')
    result = {}
    for arch in sorted(known):
        result.setdefault(ALIASES.get(arch, arch), []).append(arch)
    return dict(sorted(result.items()))


def ipk_inventory(document, arches):
    """Use recorded discovery as a build plan, not as a trust root.

    Every collector still reauthenticates the official manifest and indexes.
    Failed or unreviewed targets remain visible and block publication.
    """
    if document.get('release') != '24.10.6' or document.get('discovery') not in ('prior-listing', 'directory-listing'):
        raise ValueError('Expected full IPK inventory for 24.10.6')
    seen, variants, unavailable = set(), [], []
    complete = True
    for row in document['targets']:
        target = row['target']
        if (row.get('release') != document['release'] or target in seen
                or not re.fullmatch(r'[a-z0-9_-]+/[a-z0-9_-]+', target)):
            raise ValueError('Duplicate or invalid IPK target')
        seen.add(target)
        status = row['status']
        arch = row.get('arch')
        if status == 'architecture-not-in-build-matrix' and arch not in arches and arch:
            unavailable.append(dict(target=target, arch=arch, reason=status))
            continue
        if status == 'failed':
            complete = False
            unavailable.append(dict(target=target, arch=arch, reason=row.get('error', status)))
            continue
        if status != 'authenticated-metadata' or arch not in arches:
            raise ValueError('Unreviewed IPK target: ' + target)
        kernel = row['kernel']
        if not re.fullmatch(r'\d+\.\d+\.\d+~[a-f0-9]{32,64}-r\d+', kernel):
            raise ValueError('Invalid IPK kernel ABI: ' + target)
        stock = row.get('stock_manifest', {})
        expected = f'openwrt-24.10.6-{target.replace("/", "-")}.manifest'
        prefix = re.escape(expected.removesuffix('.manifest'))
        if not re.fullmatch(prefix + r'(?:-[A-Za-z0-9._+-]+)?\.manifest|' + prefix + r'-[A-Za-z0-9._+-]*rootfs\.tar\.gz', stock.get('filename', '')) or not re.fullmatch(r'[a-f0-9]{64}', stock.get('sha256', '')):
            complete = False
            unavailable.append(dict(target=target, arch=arch, reason='Missing signed stock manifest evidence'))
            continue
        variants.append(dict(release=row['release'], target=target, arch=arch, kernel=kernel,
                             identity=f'{row["release"]}-{target.replace("/", "-")}-{arch}-{kernel}'))
    if len(seen) != 90:
        raise ValueError(f'Incomplete IPK target list: {len(seen)}, expected 90')
    return variants, unavailable, complete


def select_device_targets(variants, targets, release):
    """Select only exact reviewed targets; never silently lose one."""
    selected = []
    for target, arch in sorted(targets.items()):
        matches = [row for row in variants if row['release'] == release
                   and row['target'] == target and row['arch'] == arch]
        if len(matches) != 1:
            raise ValueError(f'Missing or ambiguous selected target: {release} {target} {arch}')
        selected.append(matches[0])
    return selected


def device_group(row):
    # Keep Google Wifi separate from the other ipq40xx routers: a user
    # should never download both target-specific kernel package closures.
    if row['target'] == 'ipq40xx/chromium':
        return row['arch'] + '_google_wifi'
    return row['arch']


def plan():
    arches = json.loads((HERE / 'ci-architectures.json').read_text())
    # Validate the existing build manifest independently of the ZIP policy.
    groups(arches)
    # Reuse the reviewed exact APK firmware inventory rather than infer an
    # ABI from a CPU name. Keep the existing unavailable rows visible.
    matrix = runpy.run_path(str(HERE / 'complete-release-matrix.py'))
    release_docs = [json.loads((HERE / ('complete-targets-' + r + '.json')).read_text())
                    for r in matrix['RELEASES']]
    rows = matrix['inventory_set'](release_docs, set(arches), '0.0.0-r1', require_all=True)
    covered = {row['identity'] for row in rows}
    variants = [dict(release=r['release'], target=r['target'], arch=r['arch'],
                     kernel=r['kernel'], identity=r['identity']) for r in rows]
    unavailable = [dict(release=r['release'], target=r['target'], arch=r['arch'],
                        reason=r.get('complete_carrier_exclusion', r['status']))
                   for doc in release_docs for r in doc['targets']
                   if r['arch'] in arches and r.get('identity') not in covered]
    ipk_variants, unavailable_ipk, ipk_complete = ipk_inventory(
        json.loads((HERE / 'ipk-targets-24.10.6.json').read_text()), set(arches))
    policy = json.loads((HERE / 'supported-device-targets.json').read_text())
    # Until the new IPK inventory is authenticated, the draft uses the last
    # recorded exact inventory. Publication of 24.10.8 requires its own data.
    selected = {
        'apk': select_device_targets(variants, policy['apk']['targets'], policy['apk']['release']),
        'ipk': select_device_targets(ipk_variants, policy['ipk']['targets'], '24.10.6'),
    }
    expected_arches = {m: {row['arch'] for row in members} for m, members in selected.items()}
    packages = []
    for manager, rows in selected.items():
        by_group = {}
        for row in rows:
            by_group.setdefault(device_group(row), []).append(row)
        for group, members in sorted(by_group.items()):
            packages.append(dict(name=f'packages_{manager}_{group}.zip',
                                 manager=manager, group=group,
                                 architectures=sorted({row['arch'] for row in members}),
                                 existing_collector_variants=members,
                                 unresolved_architectures=[]))
    variants, ipk_variants = selected['apk'], selected['ipk']
    sstp_targets = json.loads((HERE / 'sstp-sdk-targets.json').read_text())
    # The independent signed SSTP release is pinned. An authenticated target
    # alone does not establish that its SSTP binary exists in that release.
    missing_sstp = sorted({(v['release'], v['arch']) for v in variants + ipk_variants
                           if not sstp_targets[v['release']].get(v['arch'])})
    return dict(packages=packages, unavailable_apk_targets=unavailable,
                missing_sstp_inputs=[dict(release=r, arch=a) for r,a in missing_sstp],
                unavailable_ipk_targets=unavailable_ipk,
                architectures_without_official_target={m: sorted(set(arches)-a) for m,a in expected_arches.items()},
                ipk_full_inventory_verified=ipk_complete)


if __name__ == '__main__':
    print(json.dumps(plan(), indent=2, sort_keys=True))
