#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Collect a native dependency closure and build a signed complete carrier."""
import argparse
import os
import re
import runpy
import shutil
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
BUILDER = runpy.run_path(str(HERE / 'build-complete-apk.py'))
FETCH = runpy.run_path(str(HERE / 'fetch-sstp-sdk.py'))['fetch']
run = BUILDER['run']


def feeds(args):
    BUILDER['identity'](args)
    return [f'targets/{args.target}/packages',
            f'targets/{args.target}/kmods/{args.kernel}'] + [
        f'packages/{args.arch}/{feed}' for feed in
        ('base', 'luci', 'packages', 'routing', 'telephony', 'video')]


def package_dependencies(metadata, name, version, arch):
    """Use the signed APK's info block, not a second hand-maintained list."""
    info = metadata.split('\ninfo:\n', 1)[1].split('\npaths:', 1)[0]
    for key, value in (('name', name), ('version', version), ('arch', arch)):
        if re.findall(rf'^  {key}: (.+)$', info, re.M) != [value]:
            raise ValueError(f'Unexpected package {key}: {name}')
    match = re.search(r'^  depends: # (\d+) items?\n((?:    - [^\n]+\n?)+)', info, re.M)
    if not match:
        raise ValueError(f'Missing dependency metadata: {name}')
    deps = re.findall(r'^    - (.+)$', match[2], re.M)
    if len(deps) != int(match[1]) or any(not re.fullmatch(
            r'[A-Za-z0-9_][A-Za-z0-9_.+~-]*(?:[<>=~]+[A-Za-z0-9_.+~-]+)?', d)
            for d in deps):
        raise ValueError(f'Unexpected dependency metadata: {name}')
    return deps


def available(opts, package):
    result = subprocess.run([str(x) for x in (*opts, 'search', '-x', package)],
                            text=True, capture_output=True, stdin=subprocess.DEVNULL)
    if result.returncode == 1 and not result.stdout.strip() and not result.stderr.strip():
        return False
    result.check_returncode()
    return bool(result.stdout.strip())


def installed_names(args, work, keys, paths, source, fetch_opts, requested):
    """Solve independently and authenticate package bytes against captured indexes.

    OpenVPN variants conflict with one another; never solve them together.
    These isolated roots are discarded and no package scripts are executed.
    """
    work.mkdir()
    downloads = work / 'downloaded'
    downloads.mkdir()
    run(*fetch_opts, 'fetch', '--recursive', '--output', downloads, *requested)
    if not any(downloads.iterdir()):
        raise ValueError('Native dependency download returned no packages')
    root = work / 'root'
    shutil.copytree(keys, root / 'etc/apk/keys')
    opts = [args.apk, '--root', root, '--arch', args.arch,
            '--repositories-file', '/dev/null', '--no-network']
    for feed in paths:
        index = work / 'feeds' / feed / 'packages.adb'
        index.parent.mkdir(parents=True)
        shutil.copyfile(source / 'openwrt' / feed / 'packages.adb', index)
        for package in downloads.iterdir():
            if not package.is_file() or package.is_symlink() or not re.fullmatch(
                    r'[A-Za-z0-9_.+~-]+\.apk', package.name):
                raise ValueError('Invalid native package filename')
            os.link(package, index.parent / package.name)
        opts.extend(['--repository', index.as_uri()])
    run(*opts, '--no-scripts', 'add', '--initdb', *requested)
    names = set(run(*opts, 'info', capture=True).splitlines())
    if not names or any(not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.+~-]*', name)
                        for name in names):
        raise ValueError('Invalid installed package inventory')
    return names


def additional_support(base, closures):
    excluded = BUILDER['EXCLUDED_CORES'] | {'kernel', 'zirgozar', 'sstp-client'}
    support = (set().union(*closures) - base - excluded) | BUILDER['SUPPORT_ROOTS']
    return BUILDER['support_names'](''.join(f'{name}\n' for name in sorted(support)))


def collect(args):
    paths = feeds(args)
    output = args.output.resolve()
    if output.exists():
        raise ValueError('Output already exists')
    if args.mirror and not args.mirror.is_dir():
        raise ValueError('Missing local mirror')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='zgz-collect-', dir=output.parent) as temp:
        work = Path(temp)
        project = work / 'project-keys'
        project.mkdir()
        shutil.copyfile(args.project_key, project / 'zirgozar.pem')
        public = work / 'public.pem'
        run('openssl', 'pkey', '-in', args.sign_key, '-pubout', '-out', public)
        if public.read_bytes() != args.project_key.read_bytes():
            raise ValueError('Signing key does not match project key')
        for path in (args.main, args.sstp):
            run(args.apk, '--keys-dir', project, 'verify', path)
        deps = sorted(set(package_dependencies(run(
            args.apk, '--keys-dir', project, 'adbdump', args.main, capture=True),
            'zirgozar', args.version, args.arch) + package_dependencies(run(
            args.apk, '--keys-dir', project, 'adbdump', args.sstp, capture=True),
            'sstp-client', '1.0.22-r3', args.arch)))
        source = work / 'source'
        source.mkdir()
        shutil.copyfile(args.main, source / f'zirgozar-{args.version}.apk')
        sstp_dir = source / 'sstp'
        sstp_dir.mkdir()
        sstp = sstp_dir / 'sstp-client-1.0.22-r3.apk'
        shutil.copyfile(args.sstp, sstp)
        run(args.apk, '--keys-dir', project, 'mkndx', '--sign-key', args.sign_key,
            '--pkgname-spec', '${name}-${version}.apk', '--output',
            sstp_dir / 'packages.adb', sstp)
        root = work / 'root'
        keys = root / 'etc/apk/keys'
        keys.mkdir(parents=True)
        for key in args.official_keys.glob('*.pem'):
            if key.is_file() and not key.is_symlink() and key.name != 'zirgozar.pem':
                shutil.copyfile(key, keys / key.name)
        if not list(keys.iterdir()):
            raise ValueError('Missing official keyring')
        opts = [args.apk, '--root', root, '--arch', args.arch,
                '--repositories-file', '/dev/null']
        run(*opts, '--no-network', '--no-scripts', 'add', '--initdb')
        if args.mirror:
            opts.append('--no-network')
        base = f'https://downloads.openwrt.org/releases/{args.release}'
        for feed in paths:
            index = source / 'openwrt' / feed / 'packages.adb'
            index.parent.mkdir(parents=True)
            if args.mirror:
                origin = args.mirror.resolve() / feed / 'packages.adb'
                shutil.copyfile(origin, index)
                url = origin.as_uri()
            else:
                url = f'{base}/{feed}/packages.adb'
                FETCH(url, index)
            run(args.apk, '--keys-dir', keys, 'verify', index)
            opts.extend(['--repository', url])
        run(*opts, 'update')
        base_names = installed_names(args, work / 'base-audit', keys, paths, source, opts, deps)
        closures = []
        for name in ('openvpn-openssl', 'openvpn-mbedtls', 'openvpn-wolfssl', 'haproxy',
                     *sorted(BUILDER['SUPPORT_ROOTS'])):
            if not available(opts, name):
                if name in ('openvpn-mbedtls', 'openvpn-wolfssl'):
                    print(f'Optional core variant unavailable: {name}')
                    continue
                raise ValueError(f'Required native support source unavailable: {name}')
            names = installed_names(args, work / f'audit-{name}', keys, paths, source, opts, [name])
            if name not in names:
                raise ValueError(f'Native package was not installed: {name}')
            closures.append(names)
        support = additional_support(base_names, closures)
        (source / 'support-packages').write_text(''.join(f'{name}\n' for name in support),
                                                 encoding='ascii')
        print('Additional native support:', ' '.join(support), flush=True)
        downloaded = work / 'downloaded'
        downloaded.mkdir()
        run(*opts, 'fetch', '--recursive', '--output', downloaded, *deps, *support)
        packages = sorted(downloaded.iterdir())
        if not packages or any(not p.is_file() or p.is_symlink() or not re.fullmatch(
                r'[A-Za-z0-9_.+~-]+\.apk', p.name) for p in packages):
            raise ValueError('Invalid or empty package closure')
        if any(BUILDER['is_core_archive'](p.name) for p in packages):
            raise ValueError('Native core binaries are not bundle members')
        for feed in paths:
            destination = source / 'openwrt' / feed
            for package in packages:
                os.link(package, destination / package.name)
        # The existing builder performs a real, offline, script-free APK
        # transaction against the captured signed indexes before signing.
        # If a remote feed changed during collection, that transaction fails.
        build_args = argparse.Namespace(**vars(args))
        build_args.source = source
        BUILDER['build'](build_args)
        print(f'Collected {len(packages)} official packages plus signed SSTP and Zirgozar')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('apk', 'main', 'sstp', 'official-keys', 'project-key', 'sign-key', 'output'):
        parser.add_argument('--' + name, type=lambda s: Path(s).resolve(), required=True)
    for name in ('version', 'release', 'target', 'arch', 'kernel'):
        parser.add_argument('--' + name, required=True)
    parser.add_argument('--mirror', type=Path, help='Existing authenticated local repository tree')
    args = parser.parse_args()
    if os.geteuid() != 0:
        parser.error('Run in an isolated root build environment')
    collect(args)


if __name__ == '__main__':
    main()
