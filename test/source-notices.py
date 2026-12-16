#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Inventory tracked source headers without modifying the checkout."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess

SOURCE_SUFFIXES = {'.sh', '.py', '.js', '.cjs', '.mjs', '.go', '.awk', '.uc',
                   '.c', '.h', '.cc', '.cpp', '.rs', '.css', '.html', '.lua',
                   '.init', '.hotplug'}


def git(root, *args):
    return subprocess.check_output(['git', *args], cwd=root)


def category(name, first):
    path = Path(name)
    if (path.suffix in SOURCE_SUFFIXES or path.name in {'Makefile', 'Dockerfile'}
            or first.startswith(b'#!') or name.startswith('package/zirgozar/files/zgz-')
            or name.startswith('.github/workflows/') and path.suffix in {'.yml', '.yaml'}):
        return 'source'
    if path.suffix == '.patch':
        return 'patch'
    if path.suffix in {'.json', '.yaml', '.yml', '.toml', '.config'}:
        return 'configuration'
    return 'other'


def notice_header(source):
    header = []
    block_end = None
    for line in source.splitlines()[:160]:
        line = line.strip()
        if block_end:
            header.append(line)
            if block_end in line:
                block_end = None
        elif line.startswith(('/*', '<!--')):
            header.append(line)
            end = '*/' if line.startswith('/*') else '-->'
            if end not in line:
                block_end = end
        elif not line or line.startswith(('#', '//', '--')):
            header.append(line)
        else:
            break
    return '\n'.join(header)


def inventory(root):
    names = sorted(set(git(root, 'ls-files', '-z').decode().split('\0')) - {''})
    counts = Counter()
    records = []
    related = []
    for name in names:
        path = root / name
        if path.is_symlink() or not path.is_file():
            counts['not-regular-file'] += 1
            related.append({'path': name, 'category': 'not-regular-file'})
            continue
        data = path.read_bytes()
        kind = category(name, data[:256])
        counts[kind] += 1
        if kind != 'source':
            if kind in {'patch', 'configuration'}:
                related.append({'path': name, 'category': kind})
            continue
        header = notice_header(data.decode('utf-8', errors='replace'))
        license_ids = re.findall(r'SPDX-License-Identifier:\s*([^\r\n*]+)', header)
        rights = [line for line in header.splitlines()
                  if re.search(r'\b(?:SPDX-FileCopyrightText|Copyright)\b', line, re.I)]
        records.append({'path': name, 'spdx': [item.strip() for item in license_ids],
                        'copyright_notices': rights})
    return {'revision': git(root, 'rev-parse', 'HEAD').decode().strip(),
            'tracked_changes': bool(git(root, 'diff', '--name-only', 'HEAD', '--')),
            'file_categories': dict(counts), 'source_files': records,
            'related_files_for_review': related}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--check', action='store_true', help='Fail if a source header is missing a notice.')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    result = inventory(root)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2, ensure_ascii=False) + '\n')
    files = result['source_files']
    print(f"Tracked source candidates: {len(files)}")
    print(f"Missing header SPDX identifier: {sum(not f['spdx'] for f in files)}")
    print(f"Missing header copyright notice: {sum(not f['copyright_notices'] for f in files)}")
    print('Related patch/configuration files require separate review.')
    print('Header presence is not proof of correct attribution or license compatibility.')
    print(f'Report: {args.output}')
    if args.check:
        missing = [item for item in files if not item['spdx'] or not item['copyright_notices']]
        for item in missing:
            print(f"Missing source notice: {item['path']}")
        if not files or missing:
            raise SystemExit(1)


if __name__ == '__main__':
    main()
