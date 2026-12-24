#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Inventory stable APK firmware identities using authenticated OpenWrt metadata.

Directory listings are discovery hints only. A supported entry requires a signed
firmware manifest, its exact profiles.json (or a signed SDK entry for
explicitly reviewed exceptions), and signed target and kmod indexes.
No router is accessed; native package inspection uses disposable APK roots.
"""
import argparse
import concurrent.futures
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
FETCHER = runpy.run_path(str(HERE / 'fetch-sstp-sdk.py'))
FETCH = FETCHER['fetch']
VERIFY = FETCHER['VERIFIER']['verify_signature']
SELECT_SDK = FETCHER['select_sdk']
PART = r'[A-Za-z0-9_-]+'
OFFICIAL_KEY_HASH = '27d61d827d64ccf2f46dce5f52aec6279404d4a00686dafb22f52f3b4ee675f8'  # gitleaks:allow -- SHA-256 of the public OpenWrt signing key


# Malta produces SDKs but may not publish profiles.json. These architecture
# mappings are checked against the signed kernel index below.
PROFILELESS_MALTA = {
    'malta/be': 'mips_24kc',
    'malta/be64': 'mips64_mips64r2',
    'malta/le': 'mipsel_24kc',
    'malta/le64': 'mips64el_mips64r2',
}


# The 25.12.6 ipq50xx profile has been observed to disagree with its
# signed manifest on two mirrors. Do not consume the inconsistent profile.
# Require the signed SDK entry and independently match the architecture
# against the authenticated target kernel index, as for profile-less Malta.
PROFILE_MISMATCH_SDK = {
    ('25.12.6', 'qualcommax/ipq50xx'): 'aarch64_cortex-a53',
}


def profile_architecture(profiles, evidence, manifest, release, target):
    if hashlib.sha256(profiles).hexdigest() == evidence['profiles_sha256']:
        return profile_identity(json.loads(profiles), release, target), evidence
    arch = PROFILE_MISMATCH_SDK.get((release, target))
    if arch is None:
        raise ValueError('Firmware profile checksum mismatch')
    sdk = SELECT_SDK(manifest, release, target)
    return arch, {'sdk_filename': sdk, 'sdk_sha256': digest_for(manifest, sdk)}


def profile_evidence(manifest, release, target):
    # Never use the exception for a malformed or duplicate profile entry.
    if any(line.split() and line.split()[-1].lstrip('*') == 'profiles.json'
           for line in manifest.splitlines()):
        return {'profiles_sha256': digest_for(manifest, 'profiles.json')}
    if target not in PROFILELESS_MALTA:
        raise ValueError('Missing signed profiles.json checksum')
    sdk = SELECT_SDK(manifest, release, target)
    return {'sdk_filename': sdk, 'sdk_sha256': digest_for(manifest, sdk)}


class Directory(HTMLParser):
    def __init__(self):
        super().__init__()
        self.names = set()

    def handle_starttag(self, tag, attrs):
        if tag != 'a':
            return
        for key, value in attrs:
            if key == 'href' and value and re.fullmatch(PART + '/', value):
                self.names.add(value[:-1])


def directories(text):
    parser = Directory()
    parser.feed(text)
    if not parser.names:
        raise ValueError('No valid target directories discovered')
    return sorted(parser.names)


def digest_for(manifest, filename):
    matches = []
    for line in manifest.splitlines():
        match = re.fullmatch(r'([a-fA-F0-9]{64}) [ *](.+)', line)
        if match and match[2] == filename:
            matches.append(match[1].lower())
    if len(matches) != 1:
        raise ValueError(f'Expected exactly one signed checksum for {filename}')
    return matches[0]


def profile_identity(data, release, target):
    if data.get('target') != target or data.get('version_number') != release:
        raise ValueError('Firmware profile identity mismatch')
    arch = data.get('arch_packages')
    if not isinstance(arch, str) or not re.fullmatch(PART, arch):
        raise ValueError('Missing or invalid package architecture')
    return arch


def kernel_identity(listing, arch):
    matches = []
    for line in listing.splitlines():
        match = re.fullmatch(r'kernel-(\d+\.\d+\.\d+)~([0-9a-f]{32,64})-r(\d+) '
                             + re.escape(arch) + r' .+', line)
        if match:
            matches.append(f'{match[1]}-{match[3]}-{match[2]}')
        elif line.strip():
            raise ValueError(f'Unexpected kernel listing: {line}')
    if len(matches) != 1:
        raise ValueError('Expected exactly one kernel ABI in the signed target index')
    return matches[0]


def run(*args, capture=False):
    return subprocess.run([str(x) for x in args], check=True, text=True,
                          stdout=subprocess.PIPE if capture else None,
                          stdin=subprocess.DEVNULL, timeout=120).stdout


def inspect_target(args, target, known_arches):
    base = f'https://downloads.openwrt.org/releases/{args.release}/targets/{target}'
    with tempfile.TemporaryDirectory(prefix='zgz-target-') as tmp:
        work = Path(tmp)
        manifest, signature = work / 'sha256sums', work / 'sha256sums.asc'
        FETCH(base + '/sha256sums', manifest)
        FETCH(base + '/sha256sums.asc', signature)
        VERIFY(manifest, signature)
        contents = manifest.read_text()
        evidence = profile_evidence(contents, args.release, target)
        if 'profiles_sha256' in evidence:
            profiles = work / 'profiles.json'
            FETCH(base + '/profiles.json', profiles)
            arch, evidence = profile_architecture(
                profiles.read_bytes(), evidence, contents, args.release, target)
            if 'sdk_filename' in evidence:
                print(f'{target}: inconsistent profile discarded; using signed SDK and kernel index evidence', flush=True)
        else:
            arch = PROFILELESS_MALTA[target]
        if arch not in known_arches:
            return {'release': args.release, 'target': target, 'arch': arch,
                    'status': 'architecture-not-in-build-matrix'}
        index = work / 'packages.adb'
        FETCH(base + '/packages/packages.adb', index)
        root = work / 'root'
        keys = root / 'etc/apk/keys'
        keys.mkdir(parents=True)
        shutil.copyfile(args.official_key, keys / 'openwrt-25.12.pem')
        run(args.apk, '--keys-dir', keys, 'verify', index)
        opts = [args.apk, '--root', root, '--arch', arch, '--repositories-file', '/dev/null', '--no-network']
        run(*opts, '--no-scripts', 'add', '--initdb')
        opts += ['--repository', index.as_uri()]
        listing = run(*opts, 'list', '--available', 'kernel', capture=True)
        kernel = kernel_identity(listing, arch)
        kmods = work / 'kmods.adb'
        FETCH(base + f'/kmods/{kernel}/packages.adb', kmods)
        run(args.apk, '--keys-dir', keys, 'verify', kmods)
        identity = f'{args.release}-{target.replace("/", "-")}-{arch}-{kernel}'
        return {'release': args.release, 'target': target, 'arch': arch, 'kernel': kernel,
                'identity': identity, 'status': 'authenticated',
                **evidence,
                'target_index_sha256': hashlib.sha256(index.read_bytes()).hexdigest(),
                'kmods_index_sha256': hashlib.sha256(kmods.read_bytes()).hexdigest()}


def discover(release):
    base = f'https://downloads.openwrt.org/releases/{release}/targets/'
    with tempfile.TemporaryDirectory(prefix='zgz-target-list-') as tmp:
        page = Path(tmp) / 'index.html'
        FETCH(base, page)
        groups = directories(page.read_text())
        result = []
        for group in groups:
            FETCH(base + group + '/', page)
            result.extend(group + '/' + sub for sub in directories(page.read_text()))
        return sorted(set(result))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--release', required=True)
    p.add_argument('--apk', type=Path, required=True)
    p.add_argument('--official-key', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--target', action='append', help='Limit to explicitly named targets')
    p.add_argument('--jobs', type=int, default=6)
    args = p.parse_args()
    if not re.fullmatch(r'25\.12\.\d+', args.release):
        p.error('Only stable 25.12 APK firmware is inventoried here')
    if not 1 <= args.jobs <= 12:
        p.error('Choose 1–12 inspection workers')
    if args.output.exists():
        p.error('Output must not already exist')
    if hashlib.sha256(args.official_key.read_bytes()).hexdigest() != OFFICIAL_KEY_HASH:
        p.error('OpenWrt APK public key differs from the verified release key')
    args.apk = args.apk.resolve(strict=True)
    args.official_key = args.official_key.resolve(strict=True)
    arches = set(json.loads((HERE / 'ci-architectures.json').read_text()))
    targets = sorted(set(args.target)) if args.target else discover(args.release)
    if not targets or any(not re.fullmatch(PART + '/' + PART, t) for t in targets):
        p.error('Invalid target inventory')
    print(f'Inspecting {len(targets)} firmware targets', flush=True)
    rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futures = {pool.submit(inspect_target, args, t, arches): t for t in targets}
        for future in concurrent.futures.as_completed(futures):
            target = futures[future]
            try:
                row = future.result()
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                row = {'release': args.release, 'target': target, 'status': 'failed', 'error': str(error)}
            rows.append(row)
            print(f'{target}: {row["status"]} {row.get("identity", row.get("arch", row.get("error", "")))}', flush=True)
    rows.sort(key=lambda x: x['target'])
    report = {'release': args.release, 'discovery': 'selected' if args.target else 'directory-listing',
              'targets': rows}
    with args.output.open('x') as out:
        json.dump(report, out, indent=2)
        out.write('\n')
    failed = sum(r['status'] == 'failed' for r in rows)
    authenticated = sum(r['status'] == 'authenticated' for r in rows)
    print(f'Authenticated: {authenticated}; outside architecture matrix: {len(rows)-authenticated-failed}; failed: {failed}')
    if failed or not authenticated:
        p.exit(1, 'Target inventory is incomplete; inspect the report before release.\n')


if __name__ == '__main__':
    main()
