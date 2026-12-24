#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Validate complete carriers as release assets, never as native feed packages."""
import json
from pathlib import Path
import runpy
import sys

HERE = Path(__file__).resolve().parent
MATRIX = runpy.run_path(str(HERE / 'complete-release-matrix.py'))


def rows(directory, version):
    marker = directory / 'COMPLETE_LAYOUT'
    inventory = directory / 'complete-targets.json'
    actual = {p.name for p in directory.glob('zirgozar-complete-*.apk')}
    if not marker.exists() and not inventory.exists() and not actual:
        return []
    if marker.is_symlink() or marker.read_bytes() != b'complete-apk-v1\n':
        raise ValueError('Incorrect complete layout marker')
    MATRIX['file_required'](inventory)
    planned = MATRIX['inventory_set'](json.loads(inventory.read_text())['inventories'],
        set(json.loads((HERE / 'ci-architectures.json').read_text())), version, require_all=True)
    if actual != {row['asset'] for row in planned}:
        raise ValueError('Incomplete or unexpected complete carrier assets')
    for row in planned:
        MATRIX['file_required'](directory / row['asset'])
    ipk = directory / f'zirgozar-complete-{version}-openwrt-24.10.6-x86_64.tar.gz'
    if ipk.exists():
        MATRIX['file_required'](ipk)
        planned.append(dict(asset=ipk.name, release='24.10.6', target='x86/64',
                            arch='x86_64', kernel='6.6.127-1-50daf8372d971124fb3519e8d87e02ae'))
    return planned


if __name__ == '__main__':
    try:
        print(f'Complete release carriers: {len(rows(Path(sys.argv[1]), sys.argv[2]))}')
    except (OSError, ValueError, KeyError) as error:
        sys.exit(str(error))
