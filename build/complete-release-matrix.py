#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Plan, build and validate complete APK release assets; never publish them."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
RELEASE = '25.12.7'
RELEASES = ('25.12.6', RELEASE)
COUNTS = (94, 79, 27, 15)
OFFICIAL_HASH = '27d61d827d64ccf2f46dce5f52aec6279404d4a00686dafb22f52f3b4ee675f8'


def checked(pattern, value):
    if not isinstance(value, str) or not re.fullmatch(pattern, value):
        raise ValueError(f'Invalid release field: {value!r}')
    return value


def inventory(data, arches, version):
    checked(r'[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+', version)
    release = data['release']
    if release not in RELEASES or data['discovery'] != 'directory-listing':
        raise ValueError('Expected the complete reviewed firmware inventory')
    rows = data['targets']
    seen, identities, selected = set(), set(), []
    for row in rows:
        target = checked(r'[a-z0-9_-]+/[a-z0-9_-]+', row['target'])
        arch = checked(r'[a-z0-9_-]+', row['arch'])
        if target in seen or row['release'] != release:
            raise ValueError('Duplicate target or inconsistent firmware release')
        seen.add(target)
        status = row['status']
        if status == 'architecture-not-in-build-matrix' and arch not in arches:
            continue
        if status != 'authenticated' or arch not in arches:
            raise ValueError(f'Unresolved target: {target}')
        kernel = checked(r'\d+\.\d+\.\d+-\d+-[0-9a-f]{32,64}', row['kernel'])
        identity = f'{release}-{target.replace("/", "-")}-{arch}-{kernel}'
        if row['identity'] != identity or identity in identities:
            raise ValueError('Inconsistent or duplicate firmware identity')
        identities.add(identity)
        for field in ('target_index_sha256', 'kmods_index_sha256'):
            checked(r'[0-9a-f]{64}', row[field])
        if 'profiles_sha256' in row:
            checked(r'[0-9a-f]{64}', row['profiles_sha256'])
        else:
            if (target not in {'malta/be', 'malta/be64', 'malta/le', 'malta/le64'}
                    and (release, target, arch) != ('25.12.6', 'qualcommax/ipq50xx', 'aarch64_cortex-a53')):
                raise ValueError('Missing signed profile evidence')
            checked(r'[0-9a-f]{64}', row['sdk_sha256'])
            checked(r'openwrt-sdk-[A-Za-z0-9_.+-]+\.tar\.(xz|zst)', row['sdk_filename'])
        selected.append(dict(release=release, target=target, arch=arch, kernel=kernel,
                             identity=identity, asset=f'zirgozar-complete-{version}.{identity}.apk'))
    counts = (len(seen), len(selected), len({r['arch'] for r in selected}), len(seen)-len(selected))
    if counts != COUNTS:
        raise ValueError(f'Incomplete target inventory: {counts}, expected {COUNTS}')
    excluded = set()
    for row in rows:
        reason = row.get('complete_carrier_exclusion')
        if reason is None:
            continue
        if (row['target'] != 'zynq/generic'
                or row['status'] != 'authenticated'
                or reason != 'missing-kmod-ovpn-backports'):
            raise ValueError('Invalid complete carrier exclusion')
        excluded.add(row['target'])
    return sorted(
        (row for row in selected if row['target'] not in excluded),
        key=lambda row: row['target'])


def inventory_set(inventories, arches, version, *, require_all=False):
    seen, rows = set(), []
    for data in inventories:
        release = data['release']
        if release in seen:
            raise ValueError(f'Duplicate firmware inventory: {release}')
        seen.add(release)
        rows.extend(inventory(data, arches, version))
    if not seen or (require_all and seen != set(RELEASES)):
        raise ValueError('Missing required firmware inventory')
    if len({r['asset'] for r in rows}) != len(rows):
        raise ValueError('Duplicate complete carrier asset')
    return sorted(rows, key=lambda row: (row['release'], row['target']))


def file_required(path):
    if path.is_symlink() or not path.is_file() or not path.stat().st_size:
        raise ValueError(f'Missing or invalid input: {path}')
    return path.resolve(strict=True)


def run(*args):
    subprocess.run([str(x) for x in args], check=True, stdin=subprocess.DEVNULL, stdout=sys.stderr)


def expected_identity(row, version):
    return '\n'.join(['complete-apk-v1', version, row['release'], row['target'], row['arch'], row['kernel'], '']).encode('ascii')


def verify_carrier(apk, keyring, carrier, row, version):
    carrier = file_required(carrier)
    run(apk, '--keys-dir', keyring, 'verify', carrier)
    with tempfile.TemporaryDirectory(prefix='zgz-release-verify-') as tmp:
        root = Path(tmp)
        run(apk, '--keys-dir', keyring, 'extract', '--destination', root, '--no-chown', carrier)
        if {p.name for p in root.iterdir()} != {'identity', 'packages.tar.gz'}:
            raise ValueError(f'Unexpected carrier payload: {carrier.name}')
        if file_required(root / 'identity').read_bytes() != expected_identity(row, version):
            raise ValueError(f'Carrier identity mismatch: {carrier.name}')
        file_required(root / 'packages.tar.gz')


def verify_set(apk, project_key, directory, rows, version):
    expected = {r['asset'] for r in rows}
    actual = {p.name for p in directory.glob('zirgozar-complete-*.apk')}
    if actual != expected:
        raise ValueError(f'Carrier matrix mismatch: missing={sorted(expected-actual)}, extra={sorted(actual-expected)}')
    with tempfile.TemporaryDirectory(prefix='zgz-release-keys-') as tmp:
        keys = Path(tmp)
        shutil.copyfile(file_required(project_key), keys / 'zirgozar.pem')
        for row in rows:
            verify_carrier(apk, keys, directory / row['asset'], row, version)
    print(f'Verified {len(rows)} signed complete carriers', file=sys.stderr)


def build_one(args, row):
    main = file_required(args.main_dir / f"zirgozar-{args.version}.{row['arch']}.apk")
    sstp = file_required(args.sstp_dir / f"sstp-client-1.0.22-r3.{row['release']}.{row['arch']}.apk")
    official = file_required(args.official_keys / 'openwrt-25.12.pem')
    if hashlib.sha256(official.read_bytes()).hexdigest() != OFFICIAL_HASH:
        raise ValueError('Incorrect OpenWrt public key')
    # Isolate the trusted firmware key; ignore other keys in a host keyring.
    with tempfile.TemporaryDirectory(prefix='zgz-official-key-') as tmp:
        keys = Path(tmp)
        shutil.copyfile(official, keys / official.name)
        run(sys.executable, HERE / 'collect-complete-apk.py',
            '--apk', args.apk, '--main', main, '--sstp', sstp,
            '--official-keys', keys, '--project-key', args.project_key,
            '--sign-key', args.sign_key, '--output', args.carrier_dir / row['asset'],
            '--version', args.version, '--release', row['release'], '--target', row['target'],
            '--arch', row['arch'], '--kernel', row['kernel'])


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--inventory', type=Path, action='append', required=True)
    p.add_argument('--version', required=True)
    sub = p.add_subparsers(dest='mode', required=True)
    sub.add_parser('plan')
    build = sub.add_parser('build')
    build.add_argument('--target', required=True)
    for name in ('apk', 'project-key', 'carrier-dir', 'main-dir', 'sstp-dir', 'official-keys', 'sign-key'):
        build.add_argument('--'+name, type=Path, required=True)
    verify = sub.add_parser('verify')
    verify.add_argument('--target', action='append')
    for name in ('apk', 'project-key', 'carrier-dir'):
        verify.add_argument('--'+name, type=Path, required=True)
    a = p.parse_args()
    try:
        rows = inventory_set([json.loads(path.read_text()) for path in a.inventory],
            set(json.loads((HERE/'ci-architectures.json').read_text())), a.version)
        if a.mode == 'plan':
            print(json.dumps({'include': rows}, separators=(',', ':')))
            return
        if a.mode == 'build':
            selected = [r for r in rows if r['target'] == a.target]
            if len(selected) != 1:
                raise ValueError('Target not in authenticated matrix')
            build_one(a, selected[0])
            return
        if a.target:
            if len(a.target) != len(set(a.target)):
                raise ValueError('Duplicate selected target')
            rows = [r for r in rows if r['target'] in a.target]
            if len(rows) != len(a.target):
                raise ValueError('Unknown selected target')
        verify_set(a.apk, a.project_key, a.carrier_dir, rows, a.version)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        p.exit(1, f'Complete release matrix: {error}\n')


if __name__ == '__main__':
    main()
