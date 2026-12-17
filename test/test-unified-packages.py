#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
"""Check real package-manager ownership transfer in isolated install roots."""
import argparse
import io
import shutil
from pathlib import Path
import subprocess
import tarfile
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument('--apk', required=True)
parser.add_argument('--apk-public-key', type=Path)
parser.add_argument('--opkg')
parser.add_argument('--arch', required=True)
parser.add_argument('--dist', required=True)
args = parser.parse_args()
ROOT = Path(__file__).resolve().parents[1]
DIST = Path(args.dist).resolve()
version = (ROOT / 'build/packages.inc.sh').read_text().split('VERSION=', 1)[1].splitlines()[0]
revision = (ROOT / 'build/packages.inc.sh').read_text().split('RELEASE=', 1)[1].splitlines()[0]
version += '-r' + revision
ui = 'www/luci-static/resources/zirgozar/i18n.js'
optional_core_files = {
    f'{directory}/{name}'
    for directory, names in (
        ('usr/libexec/zirgozar', ('xray', 'sing-box')),
        ('etc/zirgozar', ('xray-version', 'sing-box-version')),
    )
    for name in names
}

def command(*values):
    result = subprocess.run([str(v) for v in values], capture_output=True, text=True, timeout=120)
    assert result.returncode == 0, (values, result.stdout, result.stderr)
    return result.stdout

def tar_bytes(files):
    output = io.BytesIO()
    with tarfile.open(fileobj=output, mode='w:gz') as archive:
        directories = set()
        for name in files:
            directories.update(str(p) for p in Path(name).parents if str(p) != '.')
        for name in sorted(directories):
            info = tarfile.TarInfo('./' + name + '/')
            info.type = tarfile.DIRTYPE
            info.mode = 0o755
            archive.addfile(info)
        for name, content in files.items():
            info = tarfile.TarInfo('./' + name)
            info.size = len(content)
            info.mode = 0o644
            archive.addfile(info, io.BytesIO(content))
    return output.getvalue()

with tempfile.TemporaryDirectory(prefix='zgz-unified-managers-') as directory:
    work = Path(directory)
    def old_package(name, manager, package_version='1-r1'):
        files = {'etc/config/zirgozar': b'original settings\n'} if name == 'zirgozar' else {ui: b'old interface\n'}
        if package_version != '1-r1':
            files[ui] = (ROOT / 'package/luci-app-zirgozar/root' / ui).read_bytes()
        path = work / f'{name}-{package_version}.{manager}'
        if manager == 'apk':
            stage = work / (name + '-stage')
            for filename, content in files.items():
                target = stage / filename
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(content)
            command(args.apk, 'mkpkg', '--info', 'name:' + name, '--info', 'version:' + package_version,
                    '--info', 'arch:' + args.arch, '--files', stage, '--output', path)
        else:
            control = f'Package: {name}\nVersion: {package_version}\nArchitecture: {args.arch}\nDescription: migration fixture\n'
            controls = {'control': control.encode()}
            if name == 'zirgozar':
                controls['conffiles'] = b'/etc/config/zirgozar\n'
            path.write_bytes(tar_bytes({'debian-binary': b'2.0\n', 'data.tar.gz': tar_bytes(files),
                                       'control.tar.gz': tar_bytes(controls)}))
        return path

    # All dependencies are supplied by a local test-only package; no feeds or
    # host services are used. Actual archive scripts are deliberately disabled.
    deps = (ROOT / 'build/packages.inc.sh').read_text().split('ZGZ_DEPS="', 1)[1].split('"', 1)[0]
    empty = work / 'empty'
    empty.mkdir()
    dependency = work / 'dependencies.apk'
    command(args.apk, 'mkpkg', '--info', 'name:zgz-test-dependencies', '--info', 'version:1-r1',
            '--info', 'arch:' + args.arch, '--info', 'provides:' + deps, '--files', empty, '--output', dependency)
    main_apk = DIST / f'zirgozar-{version}.apk'
    assert {p.name for p in DIST.glob('*.apk')} == {main_apk.name}
    assert {p.name for p in DIST.glob('*.ipk')} == {f'zirgozar_{version}_{args.arch}.ipk'}
    query_prefix = [args.apk, '--root', work / 'apk-root', '--arch', args.arch, '--no-network']
    prefix = [*query_prefix, '--allow-untrusted', '--no-scripts']
    command(*prefix, '--initdb', 'add', dependency, old_package('zirgozar', 'apk'),
            old_package('luci-app-zirgozar', 'apk'))
    config = work / 'apk-root/etc/config/zirgozar'
    config.write_text('user settings preserved\n')
    command(*prefix, 'add', '--upgrade', main_apk)
    assert (work / 'apk-root' / ui).read_bytes() == (ROOT / 'package/luci-app-zirgozar/root' / ui).read_bytes()
    assert config.read_text() == 'user settings preserved\n'
    # Check ownership immediately after the real upgrade, not only after a
    # later fixture overwrites the UI. Replaces may leave legacy metadata.
    installed = command(*query_prefix, 'info')
    if 'luci-app-zirgozar' in installed.splitlines():
        command(*prefix, 'del', 'luci-app-zirgozar')
    assert (work / 'apk-root' / ui).read_bytes() == (ROOT / 'package/luci-app-zirgozar/root' / ui).read_bytes()
    assert config.read_text() == 'user settings preserved\n'
    command(*prefix, 'add', '--upgrade', old_package('zirgozar', 'apk', '9999-r1'))
    assert (work / 'apk-root' / ui).exists(), 'Later main-only upgrade must retain UI'
    print('PASS: real apk split-to-unified upgrade, settings and ownership after old UI package removal')
    print('PASS: a subsequent main-only upgrade keeps the migrated UI')
    fresh_root = work / 'apk-fresh'
    fresh = [args.apk, '--root', fresh_root, '--arch', args.arch, '--no-scripts', '--no-network']
    release_key = (ROOT / 'build/keys/zirgozar.pem').read_bytes()
    if args.apk_public_key:
        keys = fresh_root / 'etc/apk/keys'
        keys.mkdir(parents=True)
        fixture_key = work / 'test-dependencies.pem'
        command('openssl', 'genpkey', '-quiet', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048',
                '-out', fixture_key)
        command('openssl', 'pkey', '-in', fixture_key, '-pubout', '-out', keys / fixture_key.name)
        command(args.apk, 'adbsign', '--allow-untrusted', '--sign-key', fixture_key, dependency)
        rejected = subprocess.run([str(v) for v in (*fresh, '--initdb', 'add', dependency, main_apk)],
                                  capture_output=True, text=True, timeout=120)
        assert rejected.returncode != 0 and 'UNTRUSTED signature' in rejected.stderr, rejected.stderr
        key_name = 'zirgozar.pem' if args.apk_public_key.read_bytes() == release_key else 'zirgozar-build.pem'
        shutil.copyfile(args.apk_public_key, keys / key_name)
    else:
        fresh.append('--allow-untrusted')
    command(*fresh, '--initdb', 'add', dependency, main_apk)
    assert (fresh_root / 'etc/apk/keys/zirgozar.pem').read_bytes() == release_key
    assert (work / 'apk-fresh' / ui).exists()
    hev = fresh_root / 'usr/libexec/zirgozar/hev-socks5-tproxy'
    assert hev.stat().st_mode & 0o111
    assert (fresh_root / 'usr/share/zirgozar/hev.LICENSE').read_bytes() == (
        ROOT / 'package/zirgozar/files/hev.LICENSE').read_bytes()
    for config in ('zirgozar', 'zirgozar_server', 'zirgozar_clients'):
        assert (fresh_root / 'etc/config' / config).stat().st_mode & 0o777 == 0o600
    for filename in optional_core_files:
        assert not (work / 'apk-fresh' / filename).exists(), filename
    print('PASS: real apk fresh installation needs only the main application package')

    with tarfile.open(DIST / f'zirgozar_{version}_{args.arch}.ipk', 'r:gz') as outer:
        with tarfile.open(fileobj=io.BytesIO(outer.extractfile('./control.tar.gz').read()), mode='r:gz') as controls:
            assert b'Replaces: luci-app-zirgozar' in controls.extractfile('./control').read()
        with tarfile.open(fileobj=io.BytesIO(outer.extractfile('./data.tar.gz').read()), mode='r:gz') as payload:
            assert payload.extractfile('./' + ui).read() == (ROOT / 'package/luci-app-zirgozar/root' / ui).read_bytes()
            for config in ('zirgozar', 'zirgozar_server', 'zirgozar_clients'):
                assert payload.getmember('./etc/config/' + config).mode == 0o600
            assert optional_core_files.isdisjoint(name.removeprefix('./') for name in payload.getnames())
            name = './usr/libexec/zirgozar/hev-socks5-tproxy'
            assert payload.getmember(name).mode & 0o111
            assert payload.extractfile(name).read() == hev.read_bytes()
            assert payload.extractfile('./usr/share/zirgozar/hev.LICENSE').read() == (
                fresh_root / 'usr/share/zirgozar/hev.LICENSE').read_bytes()
    print('PASS: IPK contains complete UI and replacement metadata, without bundled cores')
    if args.opkg:
        opkg_root = work / 'opkg-root'
        opkg_root.mkdir()
        (opkg_root / 'var/lock').mkdir(parents=True)
        config_file = work / 'opkg.conf'
        config_file.write_text(f'dest root /\narch all 1\narch {args.arch} 100\n')
        dependency_ipk = work / 'dependencies.ipk'
        control = ('Package: zgz-test-dependencies\nVersion: 1-r1\nArchitecture: all\n'
                   'Description: isolated dependency fixture\nProvides: ' + ', '.join(deps.split()) + '\n')
        dependency_ipk.write_bytes(tar_bytes({'debian-binary': b'2.0\n', 'data.tar.gz': tar_bytes({}),
                                            'control.tar.gz': tar_bytes({'control': control.encode()})}))
        opkg = [args.opkg, '--offline-root', opkg_root, '--conf', config_file]
        command(*opkg, 'install', dependency_ipk)
        output = command(*opkg, 'install', old_package('zirgozar', 'ipk'), old_package('luci-app-zirgozar', 'ipk'))
        config = opkg_root / 'etc/config/zirgozar'
        assert config.exists(), (output, [str(p.relative_to(opkg_root)) for p in opkg_root.rglob('*')])
        config.write_text('user settings preserved\n')
        output = command(*opkg, 'install', DIST / f'zirgozar_{version}_{args.arch}.ipk')
        assert (opkg_root / ui).read_bytes() == (ROOT / 'package/luci-app-zirgozar/root' / ui).read_bytes(), output
        assert config.read_text() == 'user settings preserved\n'
        installed = command(*opkg, 'list-installed')
        if any(line.startswith('luci-app-zirgozar - ') for line in installed.splitlines()):
            command(*opkg, 'remove', 'luci-app-zirgozar')
        assert (opkg_root / ui).read_bytes() == (ROOT / 'package/luci-app-zirgozar/root' / ui).read_bytes()
        assert config.read_text() == 'user settings preserved\n'
        command(*opkg, 'install', old_package('zirgozar', 'ipk', '9999-r1'))
        assert (opkg_root / ui).read_bytes() == (ROOT / 'package/luci-app-zirgozar/root' / ui).read_bytes()
        print('PASS: real opkg split-to-unified upgrade, settings and ownership after old UI package removal')
