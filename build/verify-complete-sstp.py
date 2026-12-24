#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Check the exact supported APK SSTP inputs against the reviewed manifest pin."""
import json
from pathlib import Path
import runpy
import sys

HERE = Path(__file__).resolve().parent
STAGE = runpy.run_path(str(HERE / 'stage-package-feed.py'))


def verify(directory, pin, targets):
    manifest = directory / 'SHA256SUMS'
    if manifest.is_symlink() or STAGE['digest'](manifest) != pin['manifest_sha256']:
        raise ValueError('SSTP manifest checksum mismatch')
    records = STAGE['read_manifest'](manifest)
    expected = {f"sstp-client-{pin['version']}.{release}.{arch}.apk"
                for release in ('25.12.6', '25.12.7')
                for arch, target in targets[release].items() if target}
    actual = {p.name for p in directory.glob('*.apk')}
    if not expected or actual != expected:
        raise ValueError('Incomplete SSTP APK inputs')
    for name in sorted(expected):
        path = directory / name
        if path.is_symlink() or not path.is_file() or STAGE['digest'](path) != records.get(name):
            raise ValueError(f'Invalid SSTP input: {name}')
    return len(expected)


if __name__ == '__main__':
    try:
        count = verify(Path(sys.argv[1]), json.loads((HERE / 'sstp-release.json').read_text()),
                       json.loads((HERE / 'sstp-sdk-targets.json').read_text()))
        print(f'Verified {count} independent SSTP APK inputs')
    except (OSError, ValueError, KeyError) as error:
        sys.exit(str(error))
