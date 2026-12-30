#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Collect one IPK firmware variant using signed feeds and native OPKG.

Inputs are extracted, authenticated target and x86_64 solver root filesystems,
original feed indexes and already built project packages. The solver runs in a
private chroot, with only a loopback package server; a second local-only plan
checks the resulting closure. No host package database is used.
"""
import argparse
import gzip
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import tempfile
import threading
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import quote, unquote

HERE = Path(__file__).resolve().parent
LEGACY = runpy.run_path(str(HERE / 'collect-complete-ipk.py'))
REPOSITORY = runpy.run_path(str(HERE / 'build-project-repository.py'))
STAGE = runpy.run_path(str(HERE / 'stage-package-feed.py'))
run, digest, fields = REPOSITORY['run'], LEGACY['digest'], LEGACY['fields']


@dataclass(frozen=True)
class Archive:
    feed: str
    filename: str
    name: str
    version: str
    checksum: str


def firmware(args):
    root = args.firmware_root
    release = (root / 'etc/openwrt_release').read_text()
    for key, value, pattern in (
            ('RELEASE', args.release, r'\d+\.\d+\.\d+'),
            ('TARGET', args.target, r'[a-z0-9_-]+/[a-z0-9_-]+'),
            ('ARCH', args.arch, r'[a-z0-9_-]+')):
        if not re.fullmatch(pattern, value) or re.findall(
                rf"^DISTRIB_{key}='([^']+)'$", release, re.M) != [value]:
            raise ValueError(f'Firmware {key} mismatch')
    if not re.fullmatch(r'\d+\.\d+\.\d+~[a-f0-9]{32,64}-r\d+', args.kernel):
        raise ValueError('Invalid kernel ABI')
    status = {}
    for block in (root / 'usr/lib/opkg/status').read_text().split('\n\n'):
        row = fields(block)
        name = row.get('Package')
        if name not in {'kernel', 'libc', 'libgcc', 'libgcc1', 'dnsmasq'}:
            continue
        state = row.get('Status', '').split()
        if len(state) != 3 or state[0] != 'install' or state[2] != 'installed' or name in status:
            raise ValueError(f'Invalid firmware package state: {name}')
        status[name] = (row, block)
    if not {'kernel', 'libc'} <= status.keys() or status['kernel'][0].get('Version') != args.kernel:
        raise ValueError('Missing or incompatible firmware kernel/libc')
    essential = '\n\n'.join(block for name, (_, block) in status.items() if name != 'dnsmasq') + '\n\n'
    stock = status.get('dnsmasq', ({}, ''))[0].get('Version')
    return essential, stock


def feed_urls(args):
    base = f'https://downloads.openwrt.org/releases/{args.release}/'
    urls = {}
    kernel_base, abi = args.kernel.split('~', 1)
    abi_hash, revision = abi.rsplit('-r', 1)
    kmods = f'targets/{args.target}/kmods/{kernel_base}-{revision}-{abi_hash}'
    for line in (args.firmware_root / 'etc/opkg/distfeeds.conf').read_text().splitlines():
        parts = line.split()
        if not parts or parts[0].startswith('#'):
            continue
        if len(parts) != 3 or parts[0] != 'src/gz':
            raise ValueError('Unexpected firmware feed configuration')
        _, name, url = parts
        path = url.removeprefix(base)
        if (not re.fullmatch(r'openwrt_[a-z0-9_]+', name) or name in urls or
                not url.startswith(base) or path not in {
                    f'targets/{args.target}/packages', kmods,
                    *(f'packages/{args.arch}/{f}' for f in ('base', 'luci', 'packages', 'routing', 'telephony', 'video'))}):
            raise ValueError(f'Unexpected official feed: {url}')
        urls[name] = url
    if not {base + f'targets/{args.target}/packages', base + f'packages/{args.arch}/base'} <= set(urls.values()):
        raise ValueError('Required official feeds missing')
    if len(set(urls.values())) != len(urls):
        raise ValueError('Duplicate official feed URL')
    return urls


def records_for(feed, content, arch):
    result = {}
    for block in content.split('\n\n'):
        row = fields(block)
        if not row:
            continue
        filename = row.get('Filename', '').removeprefix('./')
        checksum = row.get('SHA256sum', '')
        name, version = row.get('Package', ''), row.get('Version', '')
        if (not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.+~-]*\.ipk', filename)
                or not re.fullmatch(r'[a-f0-9]{64}', checksum)
                or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.+~-]*', name)
                or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.:+~_-]*', version)
                or row.get('Architecture') not in (arch, 'all', 'noarch') or filename in result):
            raise ValueError(f'Invalid official index record: {feed}/{filename}')
        result[filename] = Archive(feed, filename, name, version, checksum)
    if not result:
        raise ValueError(f'Empty index: {feed}')
    return result


def check_sstp(args):
    if not args.sstp and not args.sstp_manifest:
        return
    if not args.sstp or not args.sstp_manifest:
        raise ValueError('SSTP requires both the package and its manifest')
    pin = json.loads((HERE / 'sstp-release.json').read_text())
    expected = f"sstp-client_{pin['version']}_{args.release}_{args.arch}.ipk"
    if args.sstp.name != expected or digest(args.sstp_manifest) != pin['manifest_sha256']:
        raise ValueError('Incorrect SSTP input identity or manifest')
    if STAGE['read_manifest'](args.sstp_manifest).get(expected) != digest(args.sstp):
        raise ValueError('SSTP checksum mismatch')


def fetch(url, dest):
    run('curl', '-q', '-fsSL', '--retry', '4', '--retry-all-errors',
        '--connect-timeout', '20', '--max-time', '180', '--retry-max-time', '240',
        '--proto', '=https',
        '--proto-redir', '=https', url, '-o', dest)


def stage_index(args, feed, url, directory):
    directory.mkdir(parents=True)
    for name in ('Packages.gz', 'Packages.sig'):
        dest = directory / name
        if args.indexes:
            shutil.copyfile(args.indexes / feed / name, dest)
        else:
            fetch(url + '/' + name, dest)
    index = directory / 'Packages'
    index.write_bytes(gzip.decompress((directory / 'Packages.gz').read_bytes()))
    run(args.usign, '-V', '-P', args.firmware_root / 'etc/opkg/keys',
        '-m', index, '-x', directory / 'Packages.sig')
    return records_for(feed, index.read_text(), args.arch)


def collect_package(archive, urls, variant, mirror, cache=None):
    if re.fullmatch(r'(?:kernel|zirgozar(?:-native|-xray)?|sstp-client|xray-core|sing-box|hysteria\d*|haproxy|openvpn-.*)', archive.name):
        raise ValueError(f'Unexpected core or firmware package: {archive.name}')
    dest = variant / 'openwrt' / archive.feed / archive.filename
    if not dest.exists():
        partial = dest.with_suffix('.part')
        try:
            if mirror:
                shutil.copyfile(mirror / archive.filename, partial)
            else:
                verified = cache / 'verified' / archive.checksum / archive.filename if cache else None
                for cached in (verified, cache / archive.filename if cache else None):
                    if cached is not None and cached.is_file():
                        shutil.copyfile(cached, partial)
                        if digest(partial) == archive.checksum:
                            break
                        print(f'Ignoring cache entry with mismatched digest: {archive.filename}', flush=True)
                        partial.unlink()
                if not partial.exists():
                    fetch(urls[archive.feed] + '/' + quote(archive.filename), partial)
                if verified is not None and digest(partial) == archive.checksum:
                    # Keep verified downloads across solver failures; never overwrite
                    # a legacy filename with a different version of its contents.
                    verified.parent.mkdir(parents=True, exist_ok=True)
                    with tempfile.NamedTemporaryFile(dir=verified.parent, delete=False) as handle:
                        staged = Path(handle.name)
                    try:
                        shutil.copyfile(partial, staged)
                        staged.replace(verified)
                    finally:
                        staged.unlink(missing_ok=True)
            if digest(partial) != archive.checksum:
                raise ValueError(f'IPK digest mismatch: {archive.filename}')
            partial.rename(dest)
        finally:
            partial.unlink(missing_ok=True)
    if digest(dest) != archive.checksum:
        raise ValueError(f'Conflicting IPK digest: {archive.filename}')
    return dest


def recovery_archive(records, stock, not_older):
    """Prefer exact stock; otherwise use a matching, non-older signed DNS pair."""
    candidates = [a for a in records.values() if a.name == 'dnsmasq']
    exact = [a for a in candidates if a.version == stock]
    if len(exact) == 1:
        return exact[0]
    if not exact:
        full = {(a.feed, a.version) for a in records.values() if a.name == 'dnsmasq-full'}
        compatible = [a for a in candidates if (a.feed, a.version) in full
                      and not_older(stock, a.version)]
        if len(compatible) == 1:
            return compatible[0]
    available = ', '.join(f'{a.feed}:{a.version}' for a in candidates) or 'none'
    raise ValueError(f'No unique compatible DNS recovery package: installed={stock}; signed candidates={available}')


def collect(args):
    essential, stock = firmware(args)
    urls = feed_urls(args)
    check_sstp(args)
    output = args.output.resolve()
    if output.exists() or args.output.is_symlink():
        raise ValueError('Output already exists')
    if not (args.solver_root / 'bin/opkg').is_file():
        raise ValueError('Missing native solver executable')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.offline-ipk-', dir=output.parent) as temp:
        work = Path(temp)
        variant = work / 'variant'
        variant.mkdir()
        project = argparse.Namespace(**vars(args))
        project.manager, project.mode, project.output = 'ipk', 'offline', variant / 'project'
        REPOSITORY['build'](project)
        lab = work / 'solver'
        lab.mkdir()
        run('cp', '-a', str(args.solver_root) + '/.', lab)
        for name in ('zgz-project', 'zgz-lists', 'zgz-cache', 'zgz-empty', 'zgz-audit'):
            (lab / name).mkdir()
        run('chroot', lab, '/bin/mkdir', '-p', '/var/lock')
        project_files = [args.main, *sorted(project.output.glob('*.ipk'))]
        for path in project_files:
            shutil.copyfile(path, lab / 'zgz-project' / path.name)
        local_project = ['/zgz-project/' + p.name for p in project_files]
        status = lab / 'usr/lib/opkg/status'
        status.write_text(essential)
        initial = digest(status)
        records = {}
        for feed, url in urls.items():
            directory = variant / 'openwrt' / feed
            for filename, archive in stage_index(args, feed, url, directory).items():
                records[f'/{feed}/{filename}'] = archive
            shutil.copyfile(directory / 'Packages.gz', lab / 'zgz-lists' / feed)
            shutil.copyfile(directory / 'Packages.sig', lab / 'zgz-lists' / (feed + '.sig'))
        selected = {}

        def materialize(archive):
            previous = selected.get(archive.name)
            if previous is not None and previous != archive:
                raise ValueError(f'Multiple candidates: {archive.name}')
            dest = collect_package(archive, urls, variant, args.mirror, args.cache)
            selected[archive.name] = archive
            return dest

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                archive = records.get(unquote(self.path))
                if archive is None:
                    self.send_error(404)
                    return
                try:
                    dest = materialize(archive)
                except (OSError, ValueError, subprocess.SubprocessError) as error:
                    print(f'Download failed: {error}', flush=True)
                    self.send_error(502)
                    return
                try:
                    self.send_response(200)
                    self.send_header('Content-Length', str(dest.stat().st_size))
                    self.end_headers()
                    with dest.open('rb') as stream:
                        shutil.copyfileobj(stream, self.wfile)
                except (BrokenPipeError, ConnectionResetError):
                    # A client timeout must still fail OPKG's transaction. The
                    # fully authenticated archive is available for the next run.
                    print(f'Local OPKG client disconnected: {archive.filename}', flush=True)

            def log_message(self, *_):
                pass

        # Check recovery before the expensive native dependency download. Stable
        # OpenWrt feeds may no longer contain the version shipped in rootfs.
        recovery = None
        if stock:
            def not_older(old, new):
                return subprocess.run(['chroot', str(lab), '/bin/opkg', 'compare-versions',
                                       old, '<=', new], check=False).returncode == 0

            recovery = recovery_archive(records, stock, not_older)
            print(f'DNS recovery: firmware={stock}, signed package={recovery.version}', flush=True)
            materialize(recovery)

        server = HTTPServer(('127.0.0.1', 0), Handler)
        config = ['dest root /', 'lists_dir ext /zgz-lists', 'option check_signature',
                  'arch all 1', 'arch noarch 1', f'arch {args.arch} 10']
        # curl can spend up to 240 seconds retrying, plus its final 180-second
        # attempt. Allow the local wget client enough time to receive a verified file.
        online = [*config, 'option http_timeout 600', *(f'src/gz {feed} http://127.0.0.1:{server.server_port}/{feed}' for feed in urls)]
        (lab / 'zgz-opkg.conf').write_text('\n'.join(online) + '\n')
        env = {k: v for k, v in os.environ.items() if not k.lower().endswith('_proxy') and k != 'OFFLINE_ROOT'}
        env['OPKG_CONF_DIR'] = '/zgz-empty'
        command = ['chroot', str(lab), '/bin/opkg', '-f', '/zgz-opkg.conf']
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            subprocess.run([*command, '--cache', '/zgz-cache', '--download-only', 'install', *local_project], env=env, check=True)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()
        if digest(status) != initial or not any(name != 'dnsmasq' for name in selected):
            raise ValueError('Native dependency resolution failed or changed package status')
        if recovery is not None and recovery.version != stock:
            full = selected.get('dnsmasq-full')
            if full is None or (full.feed, full.version) != (recovery.feed, recovery.version):
                raise ValueError('DNS recovery does not match the selected signed replacement')
        local_official = []
        for name, archive in sorted(selected.items()):
            if name == 'dnsmasq':
                continue
            dest = variant / 'openwrt' / archive.feed / archive.filename
            shutil.copyfile(dest, lab / 'zgz-audit' / archive.filename)
            local_official.append('/zgz-audit/' + archive.filename)
        # No repository entries, no remote server, no script execution.
        (lab / 'zgz-opkg.conf').write_text('\n'.join(config) + '\n')
        shutil.rmtree(lab / 'zgz-lists')
        (lab / 'zgz-lists').mkdir()
        subprocess.run([*command, '--noaction', 'install', *local_official, *local_project], env=env, check=True)
        if digest(status) != initial:
            raise ValueError('Offline plan changed isolated package status')
        if recovery is not None:
            # Independently plan recovery against the original firmware status
            # without stock DNS. No feeds or replacement DNS may satisfy it.
            dest = variant / 'openwrt' / recovery.feed / recovery.filename
            shutil.copyfile(dest, lab / 'zgz-audit' / recovery.filename)
            original = (args.firmware_root / 'usr/lib/opkg/status').read_text()
            status.write_text('\n\n'.join(block for block in original.split('\n\n')
                                          if fields(block).get('Package') != 'dnsmasq') + '\n')
            recovery_status = digest(status)
            subprocess.run([*command, '--noaction', 'install', '/zgz-audit/' + recovery.filename],
                           env=env, check=True)
            if digest(status) != recovery_status:
                raise ValueError('DNS recovery plan changed isolated package status')
            status.write_text(essential)
        if output.exists() or output.is_symlink():
            raise ValueError('Output appeared during collection')
        variant.rename(output)
        print(f'Authenticated offline IPK variant: {output} ({len(selected)} official packages)')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sstp', type=Path)
    parser.add_argument('--sstp-manifest', type=Path)
    for name in ('main', 'native', 'xray', 'key', 'public-key',
                 'usign', 'ipkg-index', 'firmware-root', 'solver-root', 'output'):
        parser.add_argument('--' + name, type=lambda s: Path(s).absolute(), required=True)
    for name in ('version', 'release', 'target', 'arch', 'kernel'):
        parser.add_argument('--' + name, required=True)
    parser.add_argument('--indexes', type=Path, help='Previously captured original signed indexes by feed name')
    source = parser.add_mutually_exclusive_group()
    source.add_argument('--mirror', type=Path, help='Local flat directory of all official package archives')
    source.add_argument('--cache', type=Path, help='Reuse local archives, verifying against signed indexes; download missing archives')
    args = parser.parse_args()
    if os.geteuid() != 0:
        parser.error('Run in an isolated root build environment')
    collect(args)


if __name__ == '__main__':
    main()
