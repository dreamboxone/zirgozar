#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Stage one exact APK firmware variant, keeping original signed indexes.

The native APK solver selects the dependency closure. A second isolated
transaction with networking disabled verifies the downloaded package bytes
against the captured indexes and the expected installed kernel ABI.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import os
from pathlib import Path
import re
import runpy
import shutil
import tempfile
from urllib.parse import unquote, urlsplit

HERE = Path(__file__).resolve().parent
LEGACY = runpy.run_path(str(HERE / 'collect-complete-apk.py'))
REPOSITORY = runpy.run_path(str(HERE / 'build-project-repository.py'))
run, fetch = LEGACY['run'], LEGACY['FETCH']
OFFICIAL_HASH = '27d61d827d64ccf2f46dce5f52aec6279404d4a00686dafb22f52f3b4ee675f8'


def official_dependencies(main, sstp, version, arch):
    deps = LEGACY['package_dependencies']
    main_deps = set(deps(main, 'zirgozar', version, 'noarch'))
    project = {f'zirgozar-native={version}'}
    if sstp:
        project.add('sstp-client=1.0.22-r3')
    if not project <= main_deps:
        raise ValueError('Missing exact native dependencies')
    result = main_deps - project
    if sstp:
        result.update(deps(sstp, 'sstp-client', '1.0.22-r3', arch))
    if not LEGACY['BUILDER']['SUPPORT_ROOTS'] <= result:
        raise ValueError('Missing required transparent proxy dependencies')
    return sorted(result)


def selected_packages(text, urls):
    """Map solver URLs to exact feed-relative filenames, not eight copies."""
    result = {}
    for url in text.splitlines():
        # APK builds can print a local path or a file: URI. Normalize only
        # local sources; remote URLs must match an exact official feed.
        if url.startswith(('file:', '/')):
            local = urlsplit(url)
            if local.netloc or local.query or local.fragment or not local.path.startswith('/'):
                raise ValueError(f'Invalid local package URL: {url}')
            url = Path(unquote(local.path)).as_uri()
        matches = [(feed, url[len(base) + 1:]) for feed, base in urls.items()
                   if url.startswith(base + '/')]
        if len(matches) != 1:
            raise ValueError(f'Unexpected package URL: {url}')
        feed, encoded = matches[0]
        name = unquote(encoded)
        if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.+~-]*\.apk', name):
            raise ValueError(f'Invalid package filename: {name}')
        if LEGACY['BUILDER']['is_core_archive'](name) or re.match(
                r'^(?:xray-core|zirgozar-xray|sing-box|hysteria|zirgozar|sstp-client)-[0-9]', name):
            raise ValueError(f'Unexpected separately managed package: {name}')
        result[(feed, name)] = url
    if not result:
        raise ValueError('Empty native dependency closure')
    return result


def collect(args):
    paths = LEGACY['feeds'](args)
    kernel = LEGACY['BUILDER']['identity'](args)
    output = args.output.resolve()
    if output.exists() or args.output.is_symlink():
        raise ValueError('Output already exists')
    if hashlib.sha256(args.official_key.read_bytes()).hexdigest() != OFFICIAL_HASH:
        raise ValueError('Incorrect OpenWrt public key')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.offline-apk-', dir=output.parent) as temp:
        work = Path(temp)
        variant = work / 'variant'
        variant.mkdir()
        keys = work / 'keys'
        keys.mkdir()
        shutil.copyfile(args.official_key, keys / 'openwrt-25.12.pem')
        project_keys = work / 'project-keys'
        project_keys.mkdir()
        shutil.copyfile(args.public_key, project_keys / 'zirgozar.pem')
        project_paths = [args.main, args.native, args.xray]
        if args.sstp:
            project_paths.append(args.sstp)
        for path in project_paths:
            run(args.apk, '--keys-dir', project_keys, 'verify', path)
        main_meta = run(args.apk, '--keys-dir', project_keys, 'adbdump', args.main, capture=True)
        sstp_meta = run(args.apk, '--keys-dir', project_keys, 'adbdump', args.sstp, capture=True) if args.sstp else None
        deps = official_dependencies(main_meta, sstp_meta, args.version, args.arch)
        project_args = argparse.Namespace(**vars(args))
        project_args.manager, project_args.mode = 'apk', 'offline'
        project_args.output = variant / 'project'
        REPOSITORY['build'](project_args)
        root = work / 'solver'
        shutil.copytree(keys, root / 'etc/apk/keys')
        opts = [args.apk, '--root', root, '--arch', args.arch,
                '--repositories-file', '/dev/null']
        run(*opts, '--no-network', 'add', '--no-scripts', '--initdb')
        base = f'https://downloads.openwrt.org/releases/{args.release}'
        urls = {}
        indexes = {}
        for feed in paths:
            index = variant / 'openwrt' / feed / 'packages.adb'
            index.parent.mkdir(parents=True)
            if args.mirror:
                origin = args.mirror.resolve() / feed
                shutil.copyfile(origin / 'packages.adb', index)
                url = origin.as_uri()
            else:
                url = f'{base}/{feed}'
                fetch(url + '/packages.adb', index)
            run(args.apk, '--keys-dir', keys, 'verify', index)
            urls[feed] = url
            indexes[feed] = index
            opts.extend(['--repository', url + '/packages.adb'])
        if args.mirror:
            opts.append('--no-network')
        run(*opts, 'update')
        # APK 3 fetch --url normally also downloads into its output directory.
        # It omits even the URL when a same-sized file already exists there.
        # Multiple firmware variants share a process working directory in CI,
        # so use an empty per-variant directory even in simulation mode.
        # Only the explicit HTTPS fetch below writes the package files.
        download_dir = work / 'downloaded'
        download_dir.mkdir()
        packages = selected_packages(run(*opts, 'fetch', '--recursive', '--simulate',
                                         '--url', '--output', download_dir, *deps,
                                         capture=True), urls)
        previous = getattr(args, 'previous', None)
        reusable = set()
        if previous:
            for feed, index in indexes.items():
                cached = previous / 'openwrt' / feed / 'packages.adb'
                if cached.is_file() and not cached.is_symlink() and cached.read_bytes() == index.read_bytes():
                    reusable.add(feed)
        def stage_package(item):
            (feed, name), url = item
            dest = variant / 'openwrt' / feed / name
            if args.mirror:
                shutil.copyfile(args.mirror.resolve() / feed / name, dest)
            else:
                cached = previous / 'openwrt' / feed / name if feed in reusable else None
                if cached and cached.is_file() and not cached.is_symlink():
                    shutil.copyfile(cached, dest)
                else:
                    fetch(url, dest)

        with ThreadPoolExecutor(max_workers=4) as pool:
            for _ in pool.map(stage_package, sorted(packages.items())):
                pass
        audit = work / 'audit'
        shutil.copytree(keys, audit / 'etc/apk/keys')
        shutil.copyfile(args.public_key, audit / 'etc/apk/keys/zirgozar.pem')
        offline = [args.apk, '--root', audit, '--arch', args.arch,
                   '--repositories-file', '/dev/null', '--no-network']
        for index in [*indexes.values(), variant / 'project/packages.adb']:
            offline.extend(['--repository', index.as_uri()])
        # Model the kernel that is already installed on the router. Resolve
        # it from the signed firmware indexes, then remove its archive before
        # testing the offline transaction and publishing the variant.
        kernel_archives = [variant / 'openwrt' / feed / name for feed, name in packages
                           if re.fullmatch(r'kernel-[0-9].*\.apk', name)]
        if len(kernel_archives) != 1:
            raise ValueError('Expected exactly one kernel archive for the audit root')
        run(*offline, 'add', '--no-scripts', '--initdb', 'kernel=' + kernel)
        kernel_archives[0].unlink()
        project_versions = {'zirgozar-native': args.version,
                            'zirgozar-xray': args.xray.name.removeprefix('zirgozar-xray-').removesuffix('.apk')}
        if args.sstp:
            project_versions['sstp-client'] = '1.0.22-r3'
        run(*offline, 'add', '--no-scripts', args.main,
            *(f'{name}={version}' for name, version in project_versions.items()))
        checked_versions = dict(project_versions, kernel=kernel, zirgozar=args.version)
        for name, version in checked_versions.items():
            listing = run(*offline, 'list', '--installed', name, capture=True)
            if not any(line.startswith(f'{name}-{version} ') for line in listing.splitlines()):
                raise ValueError(f'Incorrect installed identity: {name}')
        if output.exists() or output.is_symlink():
            raise ValueError('Output appeared during collection')
        variant.rename(output)
        print(f'Authenticated offline APK variant: {output} ({len(packages)} official packages)')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sstp', type=Path)
    for name in ('apk', 'main', 'native', 'xray', 'official-key', 'public-key', 'key', 'output'):
        parser.add_argument('--' + name, type=lambda s: Path(s).absolute(), required=True)
    for name in ('version', 'release', 'target', 'arch', 'kernel'):
        parser.add_argument('--' + name, required=True)
    parser.add_argument('--mirror', type=Path, help='Existing local mirror of the exact signed official feeds')
    parser.add_argument('--previous', type=Path, help='Prior variant whose archives are checked by the offline transaction')
    args = parser.parse_args()
    if os.geteuid() != 0:
        parser.error('Run in an isolated root build environment')
    collect(args)


if __name__ == '__main__':
    main()
