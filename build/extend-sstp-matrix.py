#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Extend the reviewed SSTP release without rebuilding existing packages."""
import argparse
import json
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
PREVIOUS = 'a0de08fa96e0dfe4145a07d62692f819491ebe19'
PREVIOUS_TAG = 'v-sstp-1.0.22-r3-matrix2'
PREVIOUS_HASH = '67b710f6b777a694d6b9f937bedbaa2e2f4ca59487569c68bbaea7163b9089c8'
TAG = 'v-sstp-1.0.22-r3-matrix3'
RELEASE = '24.10.6'
ARCHES = {'mips64_mips64r2': 'malta/be64', 'mips64el_mips64r2': 'malta/le64'}
COLLECT = runpy.run_path(str(ROOT / 'collect-sstp.py'))
STAGE = runpy.run_path(str(ROOT / 'stage-package-feed.py'))


def added_names():
    return {f'sstp-client_1.0.22-r3_{RELEASE}_{arch}.ipk' for arch in ARCHES}


def check_extension(old_targets, old_lock, targets, lock):
    # Only the two previously absent SDKs may be added. No existing SDK
    # digest, target mapping or firmware release may change.
    for arch, target in ARCHES.items():
        if old_targets[RELEASE][arch] is not None or arch in old_lock[RELEASE]:
            raise ValueError('Expected previously unavailable architecture')
        old_targets[RELEASE][arch] = target
        entry = lock[RELEASE][arch]
        if entry['target'] != target:
            raise ValueError('Unexpected new SDK target')
        old_lock[RELEASE][arch] = entry
    if old_targets != targets or old_lock != lock:
        raise ValueError('Existing SSTP build matrix changed')


def check():
    repo = ROOT.parent
    def git(*args):
        return subprocess.check_output(['git', '-C', str(repo), *args], text=True)
    subprocess.run(['git', '-C', str(repo), 'merge-base', '--is-ancestor', PREVIOUS, 'HEAD'], check=True)
    subprocess.run(['git', '-C', str(repo), 'diff', '--exit-code', PREVIOUS, 'HEAD', '--',
                    'build/patches', 'build/prepare-sstp.py', 'build/build-sstp.sh',
                    'build/build-sstp-targets.py', 'build/collect-sstp.py',
                    'build/archive-sstp-source.sh', 'build/fetch-sstp-sdk.py',
                    'build/verify-sdk.py', 'build/ci-architectures.json',
                    'build/ci-install-apt.sh', 'build/keys/zirgozar.pem',
                    'build/keys/openwrt-build-signing.asc', 'LICENSE'], check=True)
    files = ['sstp-sdk-targets.json', 'sstp-sdk-lock.json']
    check_extension(*(json.loads(git('show', PREVIOUS + ':build/' + f)) for f in files),
                    *(json.loads((ROOT / f).read_text()) for f in files))
    print('Existing SSTP build inputs unchanged; exactly two SDKs added')


def build(arch, output, downloads):
    if arch not in ARCHES:
        raise ValueError('Unexpected extension architecture')
    archive = subprocess.check_output(['python3', str(ROOT / 'fetch-sstp-sdk.py'),
                                       RELEASE, arch, '--output-dir', str(downloads)], text=True).strip()
    with tempfile.TemporaryDirectory(prefix='zgz-sstp-extension-') as tmp:
        sdk = Path(tmp)
        subprocess.run(['tar', '-xf', archive, '-C', tmp, '--strip-components=1'], check=True)
        subprocess.run(['sh', str(ROOT / 'build-sstp.sh'), tmp, arch, 'build', RELEASE], check=True)
        name = f'sstp-client_1.0.22-r3_{RELEASE}_{arch}.ipk'
        destination = output / name
        if destination.exists():
            raise ValueError('Duplicate extension package')
        shutil.copyfile(sdk / 'bin/packages' / arch / f'packages/sstp-client_1.0.22-r3_{arch}.ipk', destination)


def reuse(previous, artifacts, output):
    manifest = previous / 'SHA256SUMS'
    if STAGE['digest'](manifest) != PREVIOUS_HASH:
        raise ValueError('Previous SSTP manifest digest mismatch')
    records = STAGE['read_manifest'](manifest)
    expected = COLLECT['expected_assets']()
    old = set().union(*expected.values()) - added_names()
    if len(old) != 81 or set(records) & added_names():
        raise ValueError('Unexpected previous matrix')
    actual = {p.name for p in previous.iterdir() if p.suffix in ('.apk', '.ipk')}
    if actual != old or {n for n in records if n.endswith(('.apk', '.ipk'))} != old:
        raise ValueError('Previous SSTP packages incomplete')
    for name in old:
        p = previous / name
        if p.is_symlink() or not p.is_file() or STAGE['digest'](p) != records[name]:
            raise ValueError('Previous SSTP package checksum mismatch: ' + name)
    # Ensure only the two new build artifacts are present before reusing old bytes.
    actual_new = {p.name for p in artifacts.rglob('*') if p.suffix in ('.apk', '.ipk')}
    if actual_new != added_names():
        raise ValueError('Unexpected extension build artifacts')
    for arch, names in expected.items():
        dest = artifacts / ('zirgozar-packages-' + arch) / 'sstp'
        dest.mkdir(parents=True, exist_ok=True)
        for name in names & old:
            target = dest / name
            if target.exists() or target.is_symlink():
                raise ValueError('Refusing to overwrite an artifact')
            shutil.copyfile(previous / name, target)
    # Preserve the original attestation and checksums to disclose reused bytes.
    shutil.copyfile(manifest, output / 'sstp-previous-SHA256SUMS')
    shutil.copyfile(previous / 'release-provenance.intoto.jsonl', output / 'sstp-previous-provenance.intoto.jsonl')
    (output / 'sstp-reused.json').write_text(json.dumps({
        'tag': PREVIOUS_TAG, 'commit': PREVIOUS, 'manifest_sha256': PREVIOUS_HASH,
        'reused_packages': {name: records[name] for name in sorted(old)},
        'new_packages': sorted(added_names())}, indent=2) + '\n')
    print(f'Reused {len(old)} authenticated packages')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('check')
    b = sub.add_parser('build')
    b.add_argument('arch', choices=sorted(ARCHES))
    b.add_argument('--output', type=Path, required=True)
    b.add_argument('--downloads', type=Path, required=True)
    r = sub.add_parser('reuse')
    for field in ('previous', 'artifacts', 'output'):
        r.add_argument(field, type=Path)
    args = parser.parse_args()
    if args.command == 'check':
        check()
    elif args.command == 'build':
        build(args.arch, args.output, args.downloads)
    else:
        # Authentication is performed in the caller before any bytes are reused.
        reuse(args.previous, args.artifacts, args.output)


if __name__ == '__main__':
    main()
