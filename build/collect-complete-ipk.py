#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import gzip
import hashlib
import os
import re
import shutil
import subprocess
import threading
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import quote, unquote

SSTP = 'sstp-client_1.0.22-r3_24.10.6_x86_64.ipk'
MANIFEST_HASH = '67b710f6b777a694d6b9f937bedbaa2e2f4ca59487569c68bbaea7163b9089c8'
KERNEL = '6.6.127~50daf8372d971124fb3519e8d87e02ae-r1'


@dataclass(frozen=True)
class Archive:
    name: str
    checksum: str
    url: str
    destination: Path
    partial: Path


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def fields(block):
    return dict(line.split(': ', 1) for line in block.splitlines()
                if ': ' in line and not line.startswith((' ', '\t')))


def essential_status(original):
    selected = {}
    for block in original.split('\n\n'):
        data = fields(block)
        name = data.get('Package')
        if name not in {'kernel', 'libc', 'libgcc', 'libgcc1'}:
            continue
        state = data.get('Status', '').split()
        if len(state) != 3 or state[0] != 'install' or state[2] != 'installed':
            raise ValueError(f'{name}: unexpected Status: {data.get("Status")}')
        if name in selected:
            raise ValueError(f'Duplicate firmware package: {name}')
        if name == 'kernel' and data.get('Version') != KERNEL:
            raise ValueError('Unexpected kernel ABI')
        selected[name] = block
    if not {'kernel', 'libc'} <= selected.keys():
        raise ValueError('Missing essential firmware package metadata')
    return '\n\n'.join(selected.values()) + '\n\n'


def main():
    # The caller runs in a private build directory with a fixed layout.
    audit = Path.cwd()
    lab = audit / 'collector'
    manifest = lab / 'zgz-sstp/SHA256SUMS'
    if not (lab / 'bin/opkg').is_file():
        raise ValueError('Missing isolated opkg')
    if digest(manifest) != MANIFEST_HASH:
        raise ValueError('Unexpected SSTP manifest')
    sstp = lab / 'zgz-sstp' / SSTP
    matches = [line.split()[0] for line in manifest.read_text().splitlines()
               if len(line.split()) == 2 and line.split()[1].lstrip('*') == SSTP]
    if matches != [digest(sstp)]:
        raise ValueError('SSTP digest mismatch')

    output = audit / 'packages'
    output.mkdir()
    (lab / 'zgz-cache').mkdir()
    feeds, records = {}, {}
    lists = lab / 'zgz-lists'
    lists.mkdir(exist_ok=True)
    for line in (audit / 'root/etc/opkg/distfeeds.conf').read_text().splitlines():
        items = line.split()
        if not items or items[0] != 'src/gz':
            continue
        _, name, url = items[:3]
        if not re.fullmatch(r'openwrt_[a-z]+', name):
            raise ValueError(f'Invalid feed name: {name}')
        if not url.startswith('https://downloads.openwrt.org/releases/24.10.6/'):
            raise ValueError(f'Unexpected feed: {url}')
        index = audit / 'indexes' / name
        subprocess.run([str(audit / 'sdk/staging_dir/host/bin/usign'), '-V',
                        '-P', str(audit / 'root/etc/opkg/keys'),
                        '-m', str(index / 'Packages'), '-x', str(index / 'Packages.sig')], check=True)
        content = (index / 'Packages').read_bytes()
        if gzip.decompress((index / 'Packages.gz').read_bytes()) != content:
            raise ValueError(f'Index mismatch: {name}')
        shutil.copyfile(index / 'Packages.gz', lists / name)
        shutil.copyfile(index / 'Packages.sig', lists / (name + '.sig'))
        feeds[name] = url.rstrip('/')
        for block in content.decode().split('\n\n'):
            row = fields(block)
            filename, checksum = row.get('Filename'), row.get('SHA256sum')
            if not filename or not checksum:
                continue
            basename = filename.removeprefix('./')
            if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_+.~-]*\.ipk', basename):
                raise ValueError(f'Invalid index filename: {filename}')
            if not re.fullmatch(r'[a-f0-9]{64}', checksum):
                raise ValueError(f'Invalid checksum for {filename}')
            route = f'/{name}/{basename}'
            archive = Archive(row['Package'], checksum, f'{feeds[name]}/{quote(basename)}',
                              output / basename, output / f'{basename}.part')
            if route in records and records[route] != archive:
                raise ValueError(f'Conflicting index entry: {route}')
            records[route] = archive

    status = lab / 'usr/lib/opkg/status'
    restored = essential_status((audit / 'root/usr/lib/opkg/status').read_text())
    status.write_text(restored)
    original_hash = digest(status)
    print('===== ESSENTIAL FIRMWARE METADATA RESTORED =====', flush=True)
    for block in restored.split('\n\n'):
        row = fields(block)
        if row:
            print(row['Package'], row['Version'], row['Status'], flush=True)

    served = set()

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            archive = records.get(unquote(self.path))
            if archive is None:
                self.send_error(404)
                return
            dest = archive.destination
            partial = archive.partial
            try:
                if not dest.exists():
                    subprocess.run(['curl', '-q', '-fsSL', '--retry', '4',
                                    '--connect-timeout', '20', '--max-time', '180',
                                    '--proto', '=https', '--proto-redir', '=https',
                                    archive.url, '-o', str(partial)], check=True)
                    if digest(partial) != archive.checksum:
                        raise ValueError(f'IPK digest mismatch: {dest.name}')
                    partial.replace(dest)
                    print('Authenticated:', dest.name, flush=True)
                if digest(dest) != archive.checksum:
                    raise ValueError(f'Conflicting IPK digest: {dest.name}')
                served.add(archive)
            except Exception as exc:
                partial.unlink(missing_ok=True)
                print('Download failed:', exc, flush=True)
                self.send_error(502)
                return
            self.send_response(200)
            self.send_header('Content-Length', str(dest.stat().st_size))
            self.end_headers()
            with dest.open('rb') as stream:
                shutil.copyfileobj(stream, self.wfile)

        def log_message(self, *_):
            pass

    server = HTTPServer(('127.0.0.1', 0), Handler)
    config = ['dest root /', 'lists_dir ext /zgz-lists', 'option check_signature',
              'arch all 1', 'arch noarch 1', 'arch x86_64 10']
    for name in feeds:
        config.append(f'src/gz {name} http://127.0.0.1:{server.server_port}/{name}')
    (lab / 'zgz-opkg-local.conf').write_text('\n'.join(config) + '\n')
    (lab / 'zgz-conf-empty').mkdir(exist_ok=True)
    env = {key: value for key, value in os.environ.items()
           if not key.lower().endswith('_proxy') and key != 'OFFLINE_ROOT'}
    env['OPKG_CONF_DIR'] = '/zgz-conf-empty'
    aliases = {'libubox': 'libubox20240329', 'nftables': 'nftables-json'}
    deps = [aliases.get(name, name) for name in os.environ['ZGZ_DEPS'].split()]
    deps += ['iptables-mod-tproxy', 'iptables-mod-conntrack-extra']
    if not deps or len(set(deps)) < 40:
        raise ValueError('Incomplete required package list')
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        subprocess.run(['chroot', str(lab), '/bin/opkg', '-f', '/zgz-opkg-local.conf',
                        '--cache', '/zgz-cache', '--download-only',
                        'install', *deps, '/zgz-sstp/' + SSTP], env=env, check=True)
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
        if digest(status) != original_hash:
            raise RuntimeError('Isolated package status changed')
    missing = set(deps) - {archive.name for archive in served}
    if missing:
        raise ValueError(f'Required archives not collected: {sorted(missing)}')
    shutil.copy2(sstp, output / SSTP)
    print('Verified official IPK packages:', len({archive.destination for archive in served}))
    print('Verified SSTP package: 1')
    print('Package directory:', output)
    print('===== IPK BASE COLLECTION COMPLETE =====')


if __name__ == '__main__':
    main()
