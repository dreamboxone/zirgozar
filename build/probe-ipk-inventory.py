#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Discover authenticated IPK firmware metadata without downloading images.

This report is deliberately not a release approval. Targets without a signed
rootfs archive need another authenticated firmware extraction method.
"""
import argparse
import concurrent.futures
import gzip
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import runpy
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
TARGETS = runpy.run_path(str(HERE / 'complete-release-targets.py'))
COLLECT = runpy.run_path(str(HERE / 'collect-complete-ipk.py'))
FETCH, VERIFY = TARGETS['FETCH'], TARGETS['VERIFY']
RELEASE = '24.10.6'
BASE = f'https://downloads.openwrt.org/releases/{RELEASE}/targets/'


def artifacts(manifest, target):
    prefix = f'openwrt-{RELEASE}-{target.replace("/", "-")}-'
    result = {}
    for key, pattern in (
            ('package_manifest', re.escape(prefix.removesuffix('-')) + r'\.manifest'),
            ('rootfs', re.escape(prefix) + r'(?:[A-Za-z0-9._+-]+-)?rootfs\.tar\.gz'),
            ('imagebuilder', rf'openwrt-imagebuilder-{re.escape(RELEASE)}-{re.escape(target.replace("/", "-"))}\.Linux-x86_64\.tar\.(?:xz|zst)')):
        names = [m[2] for line in manifest.splitlines()
                 if (m := re.fullmatch(r'([a-fA-F0-9]{64}) [ *](.+)', line)) and re.fullmatch(pattern, m[2])]
        if len(names) != len(set(names)):
            raise ValueError('Duplicate signed firmware asset')
        if len(names) == 1:
            result[key] = {'filename': names[0], 'sha256': TARGETS['digest_for'](manifest, names[0])}
        elif len(names) > 1:
            result[key + '_candidates'] = sorted(names)
    return result


def kernel_version(content, arch):
    rows = [COLLECT['fields'](block) for block in content.split('\n\n')]
    kernels = [row for row in rows if row.get('Package') == 'kernel']
    if len(kernels) != 1 or kernels[0].get('Architecture') != arch:
        raise ValueError('Missing or ambiguous target kernel')
    version = kernels[0].get('Version', '')
    if not re.fullmatch(r'\d+\.\d+\.\d+~[a-f0-9]{32,64}-r\d+', version):
        raise ValueError('Invalid target kernel ABI')
    return version


def profile_kernel(data):
    info = data.get('linux_kernel')
    if not isinstance(info, dict):
        raise ValueError('Missing signed profile kernel information')
    version, revision, magic = (info.get(k) for k in ('version', 'release', 'vermagic'))
    if not all(isinstance(v, str) for v in (version, revision, magic)) or not (
            re.fullmatch(r'\d+\.\d+\.\d+', version) and re.fullmatch(r'\d+', revision)
            and re.fullmatch(r'[a-f0-9]{32,64}', magic)):
        raise ValueError('Invalid signed profile kernel information')
    return f'{version}~{magic}-r{revision}'


def kmod_identity(content, arch):
    modules = {}
    exact = r'kernel\s*\(=\s*(\d+\.\d+\.\d+~[a-f0-9]{32,64}-r\d+)\s*\)'
    for block in content.split('\n\n'):
        row = COLLECT['fields'](block)
        name = row.get('Package', '')
        if not name.startswith('kmod-'):
            continue
        if row.get('Architecture') != arch or name in modules:
            raise ValueError(f'Kmod architecture or duplicate record: {name}')
        modules[name] = row.get('Depends', '')
    if not modules:
        raise ValueError('No signed kmod packages')
    direct, dependencies = {}, {}
    for name, value in modules.items():
        clauses = [p.strip() for p in value.split(',') if p.strip()]
        versions = {m[1] for clause in clauses if (m := re.fullmatch(exact, clause))}
        if any(re.match(r'^kernel(?:\s|\(|$)', clause) and not re.fullmatch(exact, clause)
               for clause in clauses) or len(versions) > 1:
            raise ValueError(f'Invalid direct kernel constraint: {name}: {value}')
        if versions:
            direct[name] = versions.pop()
        # A metapackage can inherit its exact ABI through an unconditional
        # dependency on a signed kmod. Never use alternatives or unknown names.
        dependencies[name] = {m[1] for clause in clauses
                              if (m := re.fullmatch(r'(kmod-[A-Za-z0-9_.+-]+)(?:\s*\([^()]+\))?', clause))
                              and m[1] in modules}
    versions = set(direct.values())
    if len(versions) != 1:
        raise ValueError('Missing or ambiguous signed kmod ABI')
    proven = set(direct)
    while True:
        added = {name for name, deps in dependencies.items() if deps & proven} - proven
        if not added:
            break
        proven.update(added)
    if proven != set(modules):
        name = sorted(set(modules)-proven)[0]
        raise ValueError(f'Missing exact kernel dependency: {name}: {modules[name]}')
    return versions.pop()


def signed_index_arch(content):
    arches = {row.get('Architecture') for block in content.split('\n\n')
              if (row := COLLECT['fields'](block)).get('Package')}
    arches -= {'all', 'noarch'}
    if len(arches) != 1 or not all(isinstance(a, str) and re.fullmatch(r'[a-z0-9_-]+', a) for a in arches):
        raise ValueError(f'No unique architecture in signed core index: {arches}')
    return arches.pop()


def kernel_directory(version):
    base, abi = version.split('~', 1)
    magic, revision = abi.rsplit('-r', 1)
    return f'{base}-{revision}-{magic}'


def stock_manifest_kernel(content):
    kernels = [line.split(' - ', 1)[1] for line in content.splitlines()
               if line.startswith('kernel - ')]
    if len(kernels) != 1 or not re.fullmatch(r'\d+\.\d+\.\d+~[a-f0-9]{32,64}-r\d+', kernels[0]):
        raise ValueError('Missing or ambiguous stock manifest kernel ABI')
    return kernels[0]


def kmod_directories(text):
    # The target-directory parser deliberately disallows dots. Kernel ABI
    # directories contain dotted versions, so use their own exact grammar.
    pattern = r'\d+\.\d+\.\d+-\d+-[a-f0-9]{32,64}'
    class Parser(HTMLParser):
        def __init__(self):
            super().__init__()
            self.names = set()

        def handle_starttag(self, tag, attrs):
            if tag != 'a':
                return
            for key, value in attrs:
                if key == 'href' and value and re.fullmatch(pattern + '/', value):
                    self.names.add(value[:-1])
    parser = Parser()
    parser.feed(text)
    return sorted(parser.names)


def signed_index(url, work, usign, keys):
    index, sig = work / 'Packages.gz', work / 'Packages.sig'
    FETCH(url + '/Packages.gz', index)
    FETCH(url + '/Packages.sig', sig)
    plain = work / 'Packages'
    plain.write_bytes(gzip.decompress(index.read_bytes()))
    result = subprocess.run([str(usign), '-V', '-P', str(keys), '-m', str(plain), '-x', str(sig)],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=30)
    if result.returncode:
        raise ValueError(f'Index signature rejected: {url}: {result.stderr.strip()}')
    return plain.read_text()


def inspect(target, arches, usign, keys):
    with tempfile.TemporaryDirectory(prefix='zgz-ipk-inventory-') as tmp:
        work = Path(tmp)
        manifest, signature = work / 'sha256sums', work / 'sha256sums.asc'
        url = BASE + target
        FETCH(url + '/sha256sums', manifest)
        FETCH(url + '/sha256sums.asc', signature)
        VERIFY(manifest, signature)
        text = manifest.read_text()
        profile_data = None
        core = None
        if any(line.split() and line.split()[-1].lstrip('*') == 'profiles.json' for line in text.splitlines()):
            evidence = TARGETS['profile_evidence'](text, RELEASE, target)
            profile = work / 'profiles.json'
            FETCH(url + '/profiles.json', profile)
            arch, evidence = TARGETS['profile_architecture'](profile.read_bytes(), evidence, text, RELEASE, target)
            if 'profiles_sha256' in evidence:
                profile_data = json.loads(profile.read_bytes())
        else:
            # Missing profiles are not proof of unsupported hardware. Derive
            # architecture independently from the authenticated native index.
            # Also require a signed SDK entry identifying this target.
            sdk = TARGETS['SELECT_SDK'](text, RELEASE, target)
            evidence = dict(sdk_filename=sdk, sdk_sha256=TARGETS['digest_for'](text, sdk))
            core = signed_index(url + '/packages', work, usign, keys)
            arch = signed_index_arch(core)
            expected = TARGETS['PROFILELESS_MALTA'].get(target)
            if expected is not None and arch != expected:
                raise ValueError('Signed core index architecture differs from Malta mapping')
        row = dict(release=RELEASE, target=target, arch=arch, **evidence)
        if arch not in arches:
            return dict(row, status='architecture-not-in-build-matrix')
        if core is None:
            core = signed_index(url + '/packages', work, usign, keys)
        core_sha = hashlib.sha256(core.encode()).hexdigest()
        if profile_data is not None and 'linux_kernel' in profile_data:
            kernel = profile_kernel(profile_data)
        elif any(COLLECT['fields'](b).get('Package') == 'kernel' for b in core.split('\n\n')):
            kernel = kernel_version(core, arch)
        elif (stock := artifacts(text, target).get('package_manifest')):
            # A signed checksum for the exact target manifest also identifies
            # its installed kernel. Verify the bytes before using that ABI,
            # and still require the matching signed kmod index below.
            path = work / stock['filename']
            FETCH(url + '/' + stock['filename'], path)
            if hashlib.sha256(path.read_bytes()).hexdigest() != stock['sha256']:
                raise ValueError('Stock manifest checksum mismatch')
            kernel = stock_manifest_kernel(path.read_text())
        else:
            page = work / 'kmods.html'
            FETCH(url + '/kmods/', page)
            candidates = kmod_directories(page.read_text())
            if len(candidates) != 1:
                raise ValueError(f'Expected one ABI-specific kmod directory; found {candidates}; signed core architecture={arch}')
            base, revision, magic = candidates[0].split('-')
            kernel = f'{base}~{magic}-r{revision}'
        kmods = signed_index(url + '/kmods/' + kernel_directory(kernel), work, usign, keys)
        if kmod_identity(kmods, arch) != kernel:
            raise ValueError('Signed kmod index disagrees with expected kernel ABI')
        return dict(row, kernel=kernel, status='authenticated-metadata',
                    core_index_sha256=core_sha,
                    kmods_index_sha256=hashlib.sha256(kmods.encode()).hexdigest(), **artifacts(text, target))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--usign', type=Path, required=True)
    parser.add_argument('--keys', type=Path, required=True, help='Keys from authenticated OpenWrt 24.10.6 rootfs')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--jobs', type=int, default=8)
    parser.add_argument('--previous', type=Path, help='Reuse target names from prior inventory; reauthenticate every row')
    parser.add_argument('--target', action='append', help='Probe specified targets only')
    args = parser.parse_args()
    if not 1 <= args.jobs <= 12 or args.output.exists() or not args.keys.is_dir():
        parser.error('Invalid jobs, output or key directory')
    arches = set(json.loads((HERE / 'ci-architectures.json').read_text()))
    if args.target:
        targets = sorted(set(args.target))
    elif args.previous:
        previous = json.loads(args.previous.read_text())
        if previous.get('release') != RELEASE:
            parser.error('Previous inventory release mismatch')
        targets = sorted({row['target'] for row in previous['targets']})
    else:
        # Directory listings are hints only. Authenticate each actual target.
        with tempfile.TemporaryDirectory(prefix='zgz-ipk-directory-') as tmp:
            page = Path(tmp) / 'index.html'
            FETCH(BASE, page)
            groups = TARGETS['directories'](page.read_text())
            def targets_in(group):
                path = Path(tmp) / (group + '.html')
                FETCH(BASE + group + '/', path)
                return [group + '/' + sub for sub in TARGETS['directories'](path.read_text())]
            with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
                targets = sorted({t for group in pool.map(targets_in, groups) for t in group})
    if not targets or any(not re.fullmatch(r'[a-z0-9_-]+/[a-z0-9_-]+', t) for t in targets):
        parser.error('Invalid target names')
    rows = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        pending = {pool.submit(inspect, t, arches, args.usign.resolve(), args.keys.resolve()): t for t in targets}
        for future in concurrent.futures.as_completed(pending):
            target = pending[future]
            try:
                row = future.result()
            except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
                row = dict(release=RELEASE, target=target, status='failed', error=str(error))
            rows.append(row)
            print(target, row['status'], row.get('arch', ''),
                  'rootfs' if 'rootfs' in row else 'imagebuilder' if 'imagebuilder' in row else '',
                  row.get('error', ''), flush=True)
    report = dict(release=RELEASE, discovery='explicit-targets' if args.target else 'prior-listing' if args.previous else 'directory-listing', targets=sorted(rows, key=lambda x:x['target']))
    with args.output.open('x') as out:
        json.dump(report, out, indent=2)
        out.write('\n')
    print('Inventory:', args.output)
    print('Authenticated metadata:', sum(r['status']=='authenticated-metadata' for r in rows))
    print('Signed rootfs entries:', sum('rootfs' in r for r in rows))
    print('Failed targets:', sum(r['status']=='failed' for r in rows))
    if any(r['status']=='failed' for r in rows):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
