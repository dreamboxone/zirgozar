#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Assemble grouped ZIPs from previously authenticated dependency trees.

Native repository indexes and package bytes are preserved. This assembly step
checks the inventory and archive layout; the collector and router installer
must separately verify the native signatures and solve the dependencies.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import tempfile
import zipfile

MAX_ASSET_BYTES = 2 * 1024**3
# Leave room for the Windows extraction directory and ZIP basename.
MAX_MEMBER_PATH = 160


def identity(row):
    release, target, arch, kernel = (row[k] for k in ('release', 'target', 'arch', 'kernel'))
    for value, pattern in ((release, r'\d+\.\d+\.\d+'),
                           (target, r'[a-z0-9_-]+/[a-z0-9_-]+'),
                           (arch, r'[a-z0-9_-]+'),
                           (kernel, r'\d+\.\d+\.\d+(?:-\d+-[0-9a-f]{32,64}|~[0-9a-f]{32,64}-r\d+)')):
        if not re.fullmatch(pattern, value):
            raise ValueError(f'Invalid variant field: {value!r}')
    result = f'{release}-{target.replace("/", "-")}-{arch}-{kernel}'
    if row.get('identity', result) != result:
        raise ValueError('Inconsistent variant identity')
    return result


def inventory(plan):
    if not plan['ipk_full_inventory_verified']:
        raise ValueError('IPK firmware inventory is incomplete')
    if plan.get('missing_sstp_inputs'):
        raise ValueError(f"Missing pinned SSTP release inputs: {plan['missing_sstp_inputs']}")
    names, variants, groups = set(), set(), []
    for row in plan['packages']:
        manager, group = row['manager'], row['group']
        name = f'packages_{manager}_{group}.zip'
        if (manager not in ('apk', 'ipk') or not re.fullmatch(r'[a-z0-9_-]+', group)
                or row['name'] != name or name in names):
            raise ValueError('Invalid or duplicate ZIP group')
        if row['unresolved_architectures']:
            raise ValueError(f'Unresolved architectures in {name}')
        members = row['existing_collector_variants']
        ids = [(identity(member), member['arch']) for member in members]
        if not ids or {arch for _, arch in ids} != set(row['architectures']):
            raise ValueError(f'Incomplete variant set in {name}')
        for variant, _ in ids:
            key = manager, variant
            if key in variants:
                raise ValueError(f'Duplicate variant: {variant}')
            variants.add(key)
        names.add(name)
        groups.append((manager, name, sorted(ids)))
    if {m for m, _, _ in groups} != {'apk', 'ipk'}:
        raise ValueError('Both package managers must be represented')
    return groups


def checked_file(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size == 0:
        raise ValueError(f'Missing or invalid archive member: {path}')
    return path


def tree(directory):
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError(f'Missing variant directory: {directory}')
    files = []
    for path in sorted(directory.rglob('*')):
        if path.is_symlink():
            raise ValueError(f'Symbolic link in archive inputs: {path}')
        if path.is_dir():
            continue
        relative = path.relative_to(directory)
        if any(not re.fullmatch(r'[A-Za-z0-9_.+~-]+', part) for part in relative.parts):
            raise ValueError(f'Invalid archive member path: {relative}')
        files.append((relative.as_posix(), checked_file(path)))
    return files


def common_files(source, manager, version):
    directory = source / 'common' / manager
    key = 'zirgozar.pem' if manager == 'apk' else 'zirgozar-usign.pub'
    expected = {'install.sh', 'install-key.sh', 'README.txt', key,
                f'luci-app-zirgozar-{version}.{manager}'}
    files = tree(directory)
    if {name for name, _ in files} != expected:
        raise ValueError(f'Unexpected common ZIP members: {manager}')
    return files


def variant_files(source, manager, variant, arch, version):
    directory = source / 'variants' / manager / variant
    files = tree(directory)
    names = {name for name, _ in files}
    # The per-variant project repository contains the architecture-specific
    # helper and Xray. Official dependencies retain their signed indexes.
    project = 'project/'
    required = {project + 'packages.adb'} if manager == 'apk' else {
        project + 'Packages.gz', project + 'Packages.sig'}
    if not required <= names:
        raise ValueError(f'Missing project repository index: {variant}')
    if manager == 'apk':
        exact = {f'project/zirgozar-native-{version}.apk'}
        legacy_sstp = 'project/sstp-client-1.0.22-r3.apk'
    else:
        exact = {f'project/zirgozar-native_{version}_{arch}.ipk'}
        legacy_sstp = f'project/sstp-client_1.0.22-r3_{arch}.ipk'
    if not exact <= names:
        raise ValueError(f'Missing exact project dependencies: {variant}')
    xray = {n for n in names if re.fullmatch(
        rf'project/zirgozar-xray[-_][A-Za-z0-9_.+~-]+\.{manager}', n)}
    if len(xray) != 1:
        raise ValueError(f'Missing or ambiguous Xray: {variant}')
    allowed = required | exact | xray | {legacy_sstp}
    if manager == 'ipk':
        allowed.add('project/Packages')
    official = {}
    for name in names - allowed:
        path = Path(name)
        if not name.startswith('openwrt/') or len(path.parts) < 3:
            raise ValueError(f'Unexpected member: {name}')
        index_names = {'packages.adb'} if manager == 'apk' else {'Packages', 'Packages.gz', 'Packages.sig'}
        if path.name not in index_names and not re.fullmatch(
                rf'[A-Za-z0-9_.+~-]+\.{manager}', path.name):
            raise ValueError(f'Unexpected official member: {name}')
        if re.fullmatch(r'(?:kernel|xray-core|zirgozar-xray|sing-box|hysteria|haproxy|openvpn-(?:openssl|mbedtls|wolfssl))[-_][0-9].*\.(?:apk|ipk)', path.name):
            raise ValueError(f'Unexpected additional core: {name}')
        official.setdefault(path.parent, set()).add(path.name)
    index = {'packages.adb'} if manager == 'apk' else {'Packages.gz', 'Packages.sig'}
    if not official or any(not index <= members for members in official.values()):
        raise ValueError(f'Missing official repository: {variant}')
    if not any(n.endswith('.' + manager) for members in official.values() for n in members):
        raise ValueError(f'Missing system dependencies: {variant}')
    return [(f'variants/{variant}/{name}', path) for name, path in files]


def package_digest(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def variant_key(identity):
    return 'v' + hashlib.sha256(identity.encode('ascii')).hexdigest()[:16]


def compact_packages(files, temporary):
    """Use short variant paths and pool every native archive, not just duplicates."""
    packages = {}
    identities = {}
    maps = {}
    result = []
    for name, path in files:
        if not name.startswith('variants/'):
            result.append((name, path))
            continue
        _, identity, relative = name.split('/', 2)
        key = variant_key(identity)
        if identities.setdefault(key, identity) != identity:
            raise ValueError('Short variant identity collision')
        if relative in ('identity.txt', 'package-map.txt'):
            raise ValueError('Reserved variant metadata path')
        if relative.endswith(('.apk', '.ipk')):
            digest = package_digest(path)
            packages.setdefault(digest, path)
            maps.setdefault(key, []).append((relative, digest))
        else:
            result.append((f'variants/{key}/{relative}', path))
    for digest, path in sorted(packages.items()):
        result.append((f'package-pool/{digest}', path))
    for key, identity in sorted(identities.items()):
        entries = maps.get(key)
        if not entries:
            raise ValueError('Missing variant package inventory')
        path = temporary / (key + '.map')
        path.write_text(''.join(f'{digest} {relative}\n' for relative, digest in sorted(entries)),
                        encoding='ascii')
        marker = temporary / (key + '.identity')
        marker.write_text(f'{identity}\n{package_digest(path)}\n', encoding='ascii')
        result.extend(((f'variants/{key}/package-map.txt', path),
                       (f'variants/{key}/identity.txt', marker)))
    return result


def write_zip(output, files, limit=MAX_ASSET_BYTES):
    # Reject duplicate input paths before compacting them.
    names = [name for name, _ in files]
    if len(set(names)) != len(names):
        raise ValueError('Duplicate ZIP member')
    with tempfile.TemporaryDirectory(prefix='zgz-package-pool-') as tmp:
        compact = compact_packages(files, Path(tmp))
        write_zip_members(output, compact, limit)


def write_zip_members(output, files, limit):
    # Native packages and their indexes are already compressed. Store them
    # unchanged, without ZIP64 or a second compression pass.
    names = [name for name, _ in files]
    if len(set(names)) != len(names):
        raise ValueError('Duplicate ZIP member')
    if any(len(name) > MAX_MEMBER_PATH for name in names):
        raise ValueError('ZIP member exceeds Windows-friendly path limit')
    if sum(path.stat().st_size for _, path in files) >= limit:
        raise ValueError('ZIP exceeds the release asset size limit')
    with zipfile.ZipFile(output, 'x', compression=zipfile.ZIP_STORED, allowZip64=False) as archive:
        for name, path in sorted(files):
            info = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o100755 if name.endswith('.sh') else 0o100644) << 16
            with path.open('rb') as src, archive.open(info, 'w') as dst:
                shutil.copyfileobj(src, dst, 1024 * 1024)
    if output.stat().st_size >= limit:
        raise ValueError('ZIP exceeds the release asset size limit')


def assemble(source, output, plan, version):
    if not re.fullmatch(r'\d+\.\d+\.\d+-r\d+', version):
        raise ValueError('Invalid release version')
    groups = inventory(plan)
    source = source.resolve(strict=True)
    output = output.absolute()
    if output.exists() or output.is_symlink() or source in output.resolve().parents:
        raise ValueError('Output must be a new directory outside the staged input')
    common = {manager: common_files(source, manager, version) for manager in ('apk', 'ipk')}
    for manager in common:
        expected = {v for m, _, variants in groups if m == manager for v, _ in variants}
        actual = {p.name for p in (source / 'variants' / manager).iterdir()}
        if expected != actual:
            raise ValueError(f'Unexpected or missing staged variants: {manager}')
    # Do not publish a partial group if any member fails.
    with tempfile.TemporaryDirectory(prefix='.offline-zips-', dir=output.parent) as temp:
        directory = Path(temp) / 'release'
        directory.mkdir()
        for manager, name, variants in groups:
            files = list(common[manager])
            for variant, arch in variants:
                files.extend(variant_files(source, manager, variant, arch, version))
            write_zip(directory / name, files)
        if output.exists() or output.is_symlink():
            raise ValueError('Output appeared during assembly')
        directory.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('source', 'output', 'plan'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--version', required=True)
    args = parser.parse_args()
    assemble(args.source, args.output, json.loads(args.plan.read_text()), args.version)


if __name__ == '__main__':
    main()
