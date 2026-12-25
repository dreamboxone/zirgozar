#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Prepare target package-state metadata for the native x86 OPKG solver.

This directory is NOT a root filesystem. Only the authenticated package
manifest, official feed locations and trusted OpenWrt keyring are represented.
The x86 solver executable and runtime must come from a separate genuine rootfs.
"""
import argparse
import json
from pathlib import Path
import re
import runpy
import shutil
import tempfile

HERE = Path(__file__).resolve().parent
PROBE = runpy.run_path(str(HERE / 'probe-ipk-inventory.py'))
STOCK = runpy.run_path(str(HERE / 'probe-ipk-stock.py'))
RELEASE = PROBE['RELEASE']


def stage_state(metadata, stock, keys, output):
    if metadata.get('status') != 'authenticated-metadata' or stock.get('status') != 'authenticated-stock-manifest':
        raise ValueError('Expected authenticated metadata and stock manifest')
    release, target, arch, kernel = (metadata[k] for k in ('release', 'target', 'arch', 'kernel'))
    if release != RELEASE or any(stock.get(k) != metadata[k] for k in ('release', 'target', 'arch', 'kernel')):
        raise ValueError('Stock identity mismatch')
    if not (re.fullmatch(r'[a-z0-9_-]+/[a-z0-9_-]+', target) and re.fullmatch(r'[a-z0-9_-]+', arch)
            and re.fullmatch(r'\d+\.\d+\.\d+~[a-f0-9]{32,64}-r\d+', kernel)):
        raise ValueError('Invalid target identity')
    if not isinstance(stock.get('packages'), dict):
        raise ValueError('Invalid stock package records')
    text = ''.join(f'{name} - {version}\n' for name, version in stock['packages'].items())
    packages = STOCK['parse_manifest'](text, kernel)
    if packages != stock['packages']:
        raise ValueError('Invalid stock package state')
    if not keys.is_dir() or not any(p.is_file() for p in keys.iterdir()):
        raise ValueError('Missing authenticated OpenWrt keyring')
    if output.exists() or output.is_symlink():
        raise ValueError('Output already exists')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.stock-state-', dir=output.parent) as tmp:
        root = Path(tmp) / 'state'
        (root / 'usr/lib/opkg').mkdir(parents=True)
        (root / 'etc/opkg').mkdir(parents=True)
        shutil.copytree(keys, root / 'etc/opkg/keys')
        (root / 'etc/openwrt_release').write_text(
            f"DISTRIB_RELEASE='{release}'\nDISTRIB_TARGET='{target}'\nDISTRIB_ARCH='{arch}'\n")
        # Do not invent dependency, Provides, file ownership or control
        # metadata absent from the signed stock manifest. Native OPKG must
        # still resolve every nonessential dependency against signed feeds.
        (root / 'usr/lib/opkg/status').write_text(''.join(
            f'Package: {name}\nVersion: {version}\nArchitecture: {arch}\nStatus: install ok installed\n\n'
            for name, version in sorted(packages.items())))
        base = f'https://downloads.openwrt.org/releases/{release}/'
        feeds = {'core': f'targets/{target}/packages',
                 'kmods': f'targets/{target}/kmods/{PROBE["kernel_directory"](kernel)}'}
        feeds.update({name: f'packages/{arch}/{name}' for name in ('base', 'luci', 'packages', 'routing', 'telephony')})
        (root / 'etc/opkg/distfeeds.conf').write_text(''.join(
            f'src/gz openwrt_{name} {base}{path}\n' for name, path in feeds.items()))
        (root / 'stock-evidence.json').write_text(json.dumps({'metadata': metadata, 'stock': stock}, indent=2)+'\n')
        root.rename(output)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--target', required=True)
    p.add_argument('--arch', required=True)
    p.add_argument('--kernel', required=True)
    p.add_argument('--usign', type=Path, required=True)
    p.add_argument('--keys', type=Path, required=True, help='Keys from a separately authenticated stock rootfs')
    p.add_argument('--output', type=Path, required=True)
    args = p.parse_args()
    arches = set(json.loads((HERE / 'ci-architectures.json').read_text()))
    if not re.fullmatch(r'[a-z0-9_-]+/[a-z0-9_-]+', args.target) or args.arch not in arches:
        p.error('Unknown target or architecture')
    # Never trust a checked-in manifest JSON as the authority for package state.
    # Re-authenticate the current official metadata at collection time.
    row = PROBE['inspect'](args.target, arches, args.usign, args.keys)
    if row.get('arch') != args.arch or row.get('kernel') != args.kernel:
        raise ValueError('Signed target identity differs from requested release variant')
    stock = STOCK['inspect'](row)
    stage_state(row, stock, args.keys, args.output)
    print(f'Authenticated stock state: {args.target} {args.arch} {args.kernel}; {len(stock["packages"])} package records')


if __name__ == '__main__':
    main()
