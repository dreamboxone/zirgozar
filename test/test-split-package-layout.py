#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the candidate universal package layout without using live feeds.

The HEV fixture is a copy of the real cross-compiled helper, not HEV itself.
This test checks package structure, dependency metadata and file ownership;
it does not exercise HEV or claim a usable VPN installation.
"""
import argparse
import io
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ARCHES = {'x86_64': 62, 'aarch64_generic': 183}
HELPERS = ('zgz-amnezia', 'hev-socks5-tproxy')
MAIN_FILES = ('etc/init.d/zirgozar', 'usr/libexec/zgz-router',
              'www/luci-static/resources/view/zirgozar/settings.js',
              'usr/share/luci/menu.d/luci-app-zirgozar.json',
              'usr/share/rpcd/acl.d/luci-app-zirgozar.json')
PREFIX = './usr/libexec/zirgozar/'


def run(*args, cwd=None, env=None, capture=False):
    p = subprocess.run([str(x) for x in args], cwd=cwd, env=env,
                       check=True, text=True, stdout=subprocess.PIPE if capture else None)
    return p.stdout if capture else None


def members(package):
    with tarfile.open(package, 'r:gz') as outer:
        control = outer.extractfile('./control.tar.gz').read()
        data = outer.extractfile('./data.tar.gz').read()
    return (tarfile.open(fileobj=io.BytesIO(control), mode='r:gz'),
            tarfile.open(fileobj=io.BytesIO(data), mode='r:gz'))


def elf_machine(data):
    assert data.startswith(b'\x7fELF') and data[5] == 1
    return struct.unpack_from('<H', data, 18)[0]


def check_ipk(main, native, arch, version):
    controls, payload = members(main)
    with controls as control, payload as data:
        metadata = control.extractfile('./control').read().decode()
        assert 'Package: zirgozar\n' in metadata
        assert 'Architecture: all\n' in metadata
        assert f'zirgozar-native (= {version})' in metadata
        assert 'sstp-client' not in metadata
        assert 'iptables-mod-tproxy' in metadata
        assert 'iptables-mod-conntrack-extra' in metadata
        dependencies = next(line for line in metadata.splitlines()
                            if line.startswith('Depends: '))[len('Depends: '):].split(', ')
        assert dependencies.count('nftables-json') == 1, dependencies
        assert 'nftables' not in dependencies, dependencies
        assert 'nftables-nojson' not in dependencies, dependencies
        assert 'zgz-deps auto' not in control.extractfile('./postinst').read().decode()
        assert 'Replaces: luci-app-zirgozar\n' in metadata
        for name in MAIN_FILES:
            assert data.getmember('./' + name).isfile(), name
        installer = data.getmember('./usr/libexec/zgz-install-online')
        assert installer.mode == 0o755
        assert data.extractfile(installer).read() == (ROOT / 'install.sh').read_bytes()
        for helper in HELPERS:
            link = data.getmember(PREFIX + helper)
            assert link.issym() and link.linkname == 'native/' + helper
            assert PREFIX + 'native/' + helper not in data.getnames()
        for member in data.getmembers():
            if member.isfile():
                assert not data.extractfile(member).read(4).startswith(b'\x7fELF'), member.name
        for config in ('zirgozar', 'zirgozar_server', 'zirgozar_clients'):
            assert data.getmember('./etc/config/' + config).mode == 0o600
    controls, payload = members(native)
    with controls as control, payload as data:
        metadata = control.extractfile('./control').read().decode()
        assert 'Package: zirgozar-native\n' in metadata
        assert f'Architecture: {arch}\n' in metadata
        for helper in HELPERS:
            name = PREFIX + 'native/' + helper
            assert data.getmember(name).mode == 0o755
            assert elf_machine(data.extractfile(name).read(64)) == ARCHES[arch]
        assert not any(n.startswith('./etc/config/') for n in data.getnames())
    print(f'PASS: IPK layout, helper architecture and dependency metadata ({arch})')


def check_apk_transaction(apk, work, keys, key, arch, main, native, version):
    apk = apk.resolve()
    directory = work / ('transaction-' + arch)
    directory.mkdir()
    empty = directory / 'empty'
    empty.mkdir()
    required = run('sh', '-c', '. build/packages.inc.sh; printf %s "$ZGZ_DEPS"',
                   cwd=ROOT, capture=True)
    deps = directory / 'dependencies.apk'
    run(apk, 'mkpkg', '--info', 'name:zgz-test-dependencies',
        '--info', 'version:1-r1', '--info', 'arch:' + arch,
        '--info', 'provides:' + required + ' sstp-client=1.0.22-r3 iptables-mod-tproxy iptables-mod-conntrack-extra',
        '--files', empty, '--sign-key', key, '--output', deps)
    oldroot = directory / 'old-payload'
    oldroot.mkdir()
    for helper in HELPERS:
        path = oldroot / PREFIX / helper
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('legacy helper')
        path.chmod(0o755)
    config = oldroot / 'etc/config/zirgozar'
    config.parent.mkdir(parents=True)
    config.write_text('legacy settings')
    old = directory / 'old.apk'
    run(apk, 'mkpkg', '--info', 'name:zirgozar', '--info', 'version:1-r1',
        '--info', 'arch:' + arch, '--files', oldroot, '--sign-key', key, '--output', old)

    def options(root):
        return [apk, '--root', root, '--arch', arch, '--no-network',
                '--repositories-file', '/dev/null']

    rejected = directory / 'untrusted-root'
    rejected.mkdir()
    result = subprocess.run([str(x) for x in (*options(rejected), 'add', '--no-scripts', '--initdb', deps, native, main)],
                            capture_output=True, text=True, timeout=120)
    assert result.returncode != 0, 'Untrusted signed APKs were accepted'
    assert 'untrusted' in (result.stdout + result.stderr).lower(), result.stderr
    assert not (rejected / 'etc/config/zirgozar').exists()
    for fresh in (True, False):
        root = directory / ('fresh' if fresh else 'upgrade')
        shutil.copytree(keys, root / 'etc/apk/keys')
        opts = options(root)
        if fresh:
            run(*opts, 'add', '--no-scripts', '--initdb', deps, native, main)
        else:
            run(*opts, 'add', '--no-scripts', '--initdb', old)
            (root / 'etc/config/zirgozar').write_text('preserve user settings')
            run(*opts, 'add', '--no-scripts', '--upgrade', deps, native, main)
            assert (root / 'etc/config/zirgozar').read_text() == 'preserve user settings'
        run(*opts, 'info', '-e', 'zirgozar-native', 'zirgozar')
        for helper in HELPERS:
            path = root / PREFIX / helper
            assert path.is_symlink() and path.readlink() == Path('native') / helper
            assert path.stat().st_mode & 0o111
            assert elf_machine(path.read_bytes()[:64]) == ARCHES[arch]
        installed = run(*opts, 'list', '--installed', 'zirgozar', capture=True)
        assert f'zirgozar-{version} ' in installed, installed
    print(f'PASS: trusted APK fresh install and upgrade from legacy file layout ({arch})')


def check_project_repository(apk, work, keys, key, arch, main, native, version):
    directory = work / ('project-repository-' + arch)
    directory.mkdir()
    payload = directory / 'payload'
    payload.mkdir()
    sstp = directory / 'sstp-client-1.0.22-r3.apk'
    xray = directory / 'zirgozar-xray-26.11.9-r1.apk'
    for name, ver, path in (('sstp-client', '1.0.22-r3', sstp),
                            ('zirgozar-xray', '26.11.9-r1', xray)):
        run(apk, 'mkpkg', '--info', 'name:' + name, '--info', 'version:' + ver,
            '--info', 'arch:' + arch, '--files', payload, '--sign-key', key,
            '--output', path)
    for mode in ('online', 'offline'):
        repository = directory / mode
        cmd = [sys.executable, ROOT / 'build/build-project-repository.py',
               '--manager', 'apk', '--mode', mode, '--version', version,
               '--arch', arch, '--main', main, '--native', native, '--sstp', sstp,
               '--key', key, '--public-key', keys / 'test-private.pem',
               '--apk', apk, '--output', repository]
        if mode == 'offline':
            cmd += ['--xray', xray]
        run(*cmd)
        index = repository / 'packages.adb'
        run(apk, '--keys-dir', keys, 'verify', index)
        root = directory / ('root-' + mode)
        shutil.copytree(keys, root / 'etc/apk/keys')
        opts = [apk, '--root', root, '--arch', arch,
                '--repositories-file', '/dev/null', '--no-network']
        run(*opts, 'add', '--no-scripts', '--initdb')
        opts += ['--repository', index.as_uri()]
        run(*opts, 'update')
        downloaded = directory / ('downloads-' + mode)
        downloaded.mkdir()
        names = ['zirgozar-native', 'sstp-client', 'zirgozar' if mode == 'online' else 'zirgozar-xray']
        run(*opts, 'fetch', '--output', downloaded, *names)
        assert {p.name: p.read_bytes() for p in downloaded.iterdir()} == {
            p.name: p.read_bytes() for p in repository.glob('*.apk')}
        assert any(p.name.startswith('zirgozar-xray-') for p in repository.glob('*.apk')) == (mode == 'offline')
    print(f'PASS: authenticated online and offline APK repositories ({arch})')


def fixture_ipk(path, name, version, arch):
    def archive(files):
        data = io.BytesIO()
        with tarfile.open(fileobj=data, mode='w:gz') as tar:
            for filename, content in files.items():
                info = tarfile.TarInfo(filename)
                info.size = len(content)
                tar.addfile(info, io.BytesIO(content))
        return data.getvalue()
    metadata = (f'Package: {name}\nVersion: {version}\nArchitecture: {arch}\n'
                'Description: Repository test fixture\n').encode()
    path.write_bytes(archive({'./debian-binary': b'2.0\n',
                              './control.tar.gz': archive({'./control': metadata}),
                              './data.tar.gz': archive({})}))


def check_ipk_repository(sdk, work, arch, main, native, version):
    directory = work / ('ipk-repository-' + arch)
    directory.mkdir()
    host = sdk / 'staging_dir/host/bin'
    usign = host / 'usign'
    indexer = sdk / 'scripts/ipkg-make-index.sh'
    for tool in (usign, host / 'mkhash', indexer):
        assert tool.is_file(), tool
    key, public = directory / 'private', directory / 'public'
    run(usign, '-G', '-p', public, '-s', key)
    sstp = directory / f'sstp-client_1.0.22-r3_{arch}.ipk'
    xray = directory / f'zirgozar-xray_26.11.9-r1_{arch}.ipk'
    fixture_ipk(sstp, 'sstp-client', '1.0.22-r3', arch)
    fixture_ipk(xray, 'zirgozar-xray', '26.11.9-r1', arch)
    for mode in ('online', 'offline'):
        repository = directory / mode
        cmd = [sys.executable, ROOT / 'build/build-project-repository.py',
               '--manager', 'ipk', '--mode', mode, '--version', version,
               '--arch', arch, '--main', main, '--native', native, '--sstp', sstp,
               '--key', key, '--public-key', public, '--usign', usign,
               '--ipkg-index', indexer, '--output', repository]
        if mode == 'offline':
            cmd += ['--xray', xray]
        run(*cmd, env={**os.environ, 'PATH': str(host) + ':' + os.environ['PATH']})
        run(usign, '-V', '-p', public, '-m', repository / 'Packages',
            '-x', repository / 'Packages.sig')
        filename = f'luci-app-zirgozar-{version}.ipk' if mode == 'offline' else f'zirgozar_{version}_all.ipk'
        signed = (repository / 'Packages').read_text()
        assert any(line in signed.splitlines() for line in ('Filename: ' + filename, 'Filename: ./' + filename))
        assert ('Package: zirgozar-xray' in signed) == (mode == 'offline')
        assert (repository / filename).exists() == (mode == 'online')
    print(f'PASS: authenticated online and offline IPK indexes ({arch})')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apk', type=Path, help='Native OpenWrt SDK APK tool')
    parser.add_argument('--ipk-sdk', type=Path, help='OpenWrt IPK SDK with usign and index tools')
    args = parser.parse_args()
    version = run('sh', '-c', '. build/packages.inc.sh; printf %s "$PKGVER"', cwd=ROOT, capture=True)
    with tempfile.TemporaryDirectory(prefix='zgz-split-test-') as name:
        work = Path(name)
        tree = work / 'source'
        tree.mkdir()
        for dirname in ('build', 'package', 'tools'):
            shutil.copytree(ROOT / dirname, tree / dirname)
        shutil.copyfile(ROOT / 'install.sh', tree / 'install.sh')
        # Substitute only the test copy of the downloader. Release code still
        # verifies the actual HEV archive against the pinned upstream hash.
        (tree / 'build/fetch-hev.sh').write_text('#!/bin/sh\nset -eu\ncp "${2%/*}/zgz-amnezia" "$2"\n')
        env = {**os.environ, 'ZGZ_SPLIT_PACKAGES': '1', 'SOURCE_DATE_EPOCH': '0',
               'ZGZ_WORK': str(work / 'stage'), 'GOTOOLCHAIN': 'local', 'GOPROXY': 'off'}
        if args.apk:
            key = work / 'test-private.pem'
            keys = work / 'keys'
            keys.mkdir()
            run('openssl', 'genpkey', '-quiet', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048', '-out', key)
            run('openssl', 'pkey', '-in', key, '-pubout', '-out', keys / 'test-private.pem')
            env['ZGZ_APK_SIGN_KEY'] = str(key)
        mains = {}
        signed_mains = {}
        for arch in ARCHES:
            run('sh', 'build/build-ipk.sh', arch, cwd=tree, env=env)
            app = tree / 'dist' / f'luci-app-zirgozar-{version}.ipk'
            native = tree / 'dist/dependencies' / arch / f'zirgozar-native_{version}_{arch}.ipk'
            check_ipk(app, native, arch, version)
            mains[arch] = app.read_bytes()
            if args.ipk_sdk:
                check_ipk_repository(args.ipk_sdk.resolve(), work, arch, app, native, version)
            if args.apk:
                run('sh', 'build/build-apk.sh', arch, args.apk.resolve(), cwd=tree, env=env)
                app_apk = tree / 'dist' / f'luci-app-zirgozar-{version}.apk'
                native_apk = tree / 'dist/dependencies' / arch / f'zirgozar-native-{version}.apk'
                for file, expected in ((app_apk, 'noarch'), (native_apk, arch)):
                    run(args.apk, '--keys-dir', keys, 'verify', file)
                    meta = run(args.apk, '--keys-dir', keys, 'adbdump', file, capture=True)
                    assert f'  arch: {expected}\n' in meta, meta
                out = work / f'extract-{arch}'
                out.mkdir()
                run(args.apk, '--keys-dir', keys, 'extract', '--destination', out, '--no-chown', app_apk)
                for name in MAIN_FILES:
                    assert (out / name).is_file(), name
                assert (out / 'usr/libexec/zgz-install-online').read_bytes() == (ROOT / 'install.sh').read_bytes()
                for helper in HELPERS:
                    assert (out / 'usr/libexec/zirgozar' / helper).readlink() == Path('native') / helper
                for path in out.rglob('*'):
                    if path.is_file() and not path.is_symlink():
                        with path.open('rb') as stream:
                            assert stream.read(4) != b'\x7fELF', path
                signed_mains[arch] = app_apk.read_bytes()
                print(f'PASS: signed APK layout ({arch})')
                check_apk_transaction(args.apk, work, keys, key, arch, app_apk, native_apk, version)
                check_project_repository(args.apk.resolve(), work, keys, key, arch, app_apk, native_apk, version)
        assert len(set(mains.values())) == 1, 'Universal IPK changed with build architecture'
        print('PASS: independently built universal IPKs are byte-identical')
        if args.apk:
            assert len(set(signed_mains.values())) == 1, 'Universal APK changed with build architecture'
            print('PASS: independently built signed universal APKs are byte-identical')


if __name__ == '__main__':
    main()
