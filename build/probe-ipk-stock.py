#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Read exact stock package versions from signed OpenWrt target manifests.

This produces package-state evidence, not an extracted root filesystem or an
approval of dependency closure. It avoids downloading ImageBuilder archives
merely to discover stock package versions.
"""
import argparse
import concurrent.futures
import hashlib
import json
from pathlib import Path
import re
import runpy
import subprocess
import tempfile
import tarfile

HERE = Path(__file__).resolve().parent
PROBE = runpy.run_path(str(HERE / 'probe-ipk-inventory.py'))
RELEASE, BASE = PROBE['RELEASE'], PROBE['BASE']


def parse_manifest(content, kernel):
    packages = {}
    for line in content.splitlines():
        if not line.strip():
            continue
        match = re.fullmatch(r'([A-Za-z0-9][A-Za-z0-9_.+~-]*)\s+-\s+([A-Za-z0-9][A-Za-z0-9.:+~_-]*)', line.strip())
        if not match or match[1] in packages:
            raise ValueError(f'Invalid or duplicate stock manifest entry: {line}')
        packages[match[1]] = match[2]
    if packages.get('kernel') != kernel or 'libc' not in packages:
        raise ValueError('Signed manifest does not match expected kernel/libc')
    if 'dnsmasq' in packages and 'dnsmasq-full' in packages:
        raise ValueError('Ambiguous stock DNS provider')
    return packages


def signed_asset(url, work, name, sums):
    checksum = PROBE['TARGETS']['digest_for'](sums, name)
    path = work / name
    PROBE['FETCH'](url + '/' + name, path)
    with path.open('rb') as stream:
        if hashlib.file_digest(stream, 'sha256').hexdigest() != checksum:
            raise ValueError('Stock asset checksum mismatch: ' + name)
    return path, dict(filename=name, sha256=checksum)


def rootfs_packages(path, kernel):
    # Read the authenticated package database without extracting executable
    # files, links or device nodes from a foreign architecture rootfs.
    with tarfile.open(path, 'r:gz') as archive:
        members = [m for m in archive if m.name.removeprefix('./') == 'usr/lib/opkg/status']
        if len(members) != 1 or not members[0].isfile() or not 0 < members[0].size <= 16*1024**2:
            raise ValueError('Missing or ambiguous stock rootfs package database')
        with archive.extractfile(members[0]) as stream:
            data = stream.read().decode('utf-8')
    records = []
    for block in data.split('\n\n'):
        row = PROBE['COLLECT']['fields'](block)
        if row.get('Status', '').endswith(' installed'):
            records.append(f'{row["Package"]} - {row["Version"]}')
    return parse_manifest('\n'.join(records), kernel)


def stock_artifacts(sums, target):
    prefix = f'openwrt-{RELEASE}-{target.replace("/", "-")}'
    names = [m[1] for line in sums.splitlines()
             if (m := re.fullmatch(r'[a-fA-F0-9]{64} [ *](.+)', line))]
    manifests = sorted(n for n in names if re.fullmatch(re.escape(prefix)+r'(?:-[A-Za-z0-9._+-]+)?\.manifest', n))
    roots = sorted(n for n in names if re.fullmatch(re.escape(prefix)+r'-[A-Za-z0-9._+-]*rootfs\.tar\.gz', n))
    return manifests, roots


def inspect(row):
    if row['release'] != RELEASE or row['status'] != 'authenticated-metadata':
        raise ValueError('Expected authenticated target metadata')
    target, arch, kernel = (row[k] for k in ('target', 'arch', 'kernel'))
    if not re.fullmatch(r'[a-z0-9_-]+/[a-z0-9_-]+', target) or not re.fullmatch(r'[a-z0-9_-]+', arch):
        raise ValueError('Invalid target identity')
    with tempfile.TemporaryDirectory(prefix='zgz-stock-') as tmp:
        work = Path(tmp)
        url = BASE + target
        sums, signature = work / 'sha256sums', work / 'sha256sums.asc'
        PROBE['FETCH'](url + '/sha256sums', sums)
        PROBE['FETCH'](url + '/sha256sums.asc', signature)
        PROBE['VERIFY'](sums, signature)
        text = sums.read_text()
        manifests, roots = stock_artifacts(text, target)
        standard = f'openwrt-{RELEASE}-{target.replace("/", "-")}.manifest'
        # Prefer the exact target manifest, then a signed rootfs. Where only
        # profile manifests exist, accept them only if package state agrees.
        if standard in manifests or len(manifests) == 1:
            name = standard if standard in manifests else manifests[0]
            path, artifact = signed_asset(url, work, name, text)
            packages = parse_manifest(path.read_text(), kernel)
            kind = 'manifest'
        elif len(roots) == 1:
            path, artifact = signed_asset(url, work, roots[0], text)
            packages = rootfs_packages(path, kernel)
            kind = 'rootfs'
        elif manifests:
            states = []
            for name in manifests:
                path, evidence = signed_asset(url, work, name, text)
                states.append((parse_manifest(path.read_text(), kernel), evidence))
            if any(state != states[0][0] for state, _ in states[1:]):
                raise ValueError('Signed profile manifests differ; exact stock state unresolved')
            packages, artifact = states[0]
            kind = 'manifest'
        else:
            raise ValueError(f'No unique signed stock source: manifests={manifests}; rootfs={roots}; signed imagebuilder={row.get("imagebuilder")}')
        return dict(release=RELEASE, target=target, arch=arch, kernel=kernel,
                    status='authenticated-stock-manifest', manifest=artifact,
                    stock_source=kind, packages=packages)


def compare_root(row, root):
    fields = PROBE['COLLECT']['fields']
    packages = {r['Package']: r['Version'] for block in (root / 'usr/lib/opkg/status').read_text().split('\n\n')
                if (r := fields(block)).get('Package') and r.get('Status', '').endswith(' installed')}
    for name in ('kernel', 'libc', 'libgcc', 'libgcc1', 'dnsmasq', 'dnsmasq-full'):
        if packages.get(name) != row['packages'].get(name):
            raise ValueError(f'Stock manifest/rootfs mismatch: {name}: {row["packages"].get(name)} vs {packages.get(name)}')
    return len(packages), len(row['packages'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--inventory', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--target', action='append')
    parser.add_argument('--compare-x86-root', type=Path)
    parser.add_argument('--jobs', type=int, default=6)
    args = parser.parse_args()
    if not 1 <= args.jobs <= 12 or args.output.exists():
        parser.error('Invalid jobs or output')
    report = json.loads(args.inventory.read_text())
    if report['release'] != RELEASE:
        parser.error('Inventory release mismatch')
    candidates = [r for r in report['targets'] if r['status'] == 'authenticated-metadata'
                  and (not args.target or r['target'] in args.target)]
    names = {r['target'] for r in candidates}
    if not candidates or len(names) != len(candidates) or (args.target and names != set(args.target)):
        parser.error('Missing or duplicate authenticated target')
    rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        pending = {pool.submit(inspect, r): r for r in candidates}
        for future in concurrent.futures.as_completed(pending):
            original = pending[future]
            try:
                row = future.result()
                if args.compare_x86_root and row['target'] == 'x86/64':
                    counts = compare_root(row, args.compare_x86_root)
                    print(f'PASS: x86 manifest essential packages match authenticated rootfs ({counts[0]} rootfs / {counts[1]} manifest records)', flush=True)
                print(row['target'], row['status'], 'packages:', len(row['packages']), flush=True)
            except (OSError, ValueError, KeyError, tarfile.TarError, subprocess.SubprocessError) as error:
                row = dict(release=RELEASE, target=original['target'], status='failed', error=str(error))
                print(row['target'], row['status'], row['error'], flush=True)
            rows.append(row)
    with args.output.open('x') as out:
        json.dump(dict(release=RELEASE, targets=sorted(rows, key=lambda x:x['target'])), out, indent=2)
        out.write('\n')
    if any(r['status']=='failed' for r in rows):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
