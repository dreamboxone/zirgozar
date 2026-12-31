#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Create a signed project repository from authenticated build inputs.

The caller authenticates independently built SSTP and Xray inputs before
calling this tool. Offline and online indexes are deliberately separate:
only the offline repository includes Xray. No private keys are copied out.
"""
import argparse
import gzip
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


def run(*args, cwd=None, capture=False, stdout=None):
    return subprocess.run([str(x) for x in args], cwd=cwd, check=True,
                          stdin=subprocess.DEVNULL, text=True,
                          stdout=subprocess.PIPE if capture else stdout).stdout


def checked_file(path):
    if path.is_symlink() or not path.is_file() or not path.stat().st_size:
        raise ValueError(f'Invalid input file: {path}')
    return path


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def package_spec(args):
    version, arch = args.version, args.arch
    if not re.fullmatch(r'\d+\.\d+\.\d+-r\d+', version) or not re.fullmatch(r'[a-z0-9][a-z0-9_-]*', arch) or arch in ('all', 'noarch'):
        raise ValueError('Invalid application version or native architecture')
    if args.manager not in ('apk', 'ipk') or args.mode not in ('online', 'offline'):
        raise ValueError('Invalid repository mode')
    if (args.mode == 'offline') != bool(args.xray):
        raise ValueError('Xray is required only in the offline repository')
    specs = [('zirgozar', version, 'noarch' if args.manager == 'apk' else 'all', args.main),
             ('zirgozar-native', version, arch, args.native)]
    if args.sstp:
        specs.append(('sstp-client', '1.0.22-r3', arch, args.sstp))
    if args.xray:
        pattern = r'zirgozar-xray-(\d+\.\d+\.\d+-r\d+)\.apk' if args.manager == 'apk' else r'zirgozar-xray_(\d+\.\d+\.\d+-r\d+)_' + re.escape(arch) + r'\.ipk'
        match = re.fullmatch(pattern, args.xray.name)
        if not match:
            raise ValueError('Invalid Xray package filename')
        specs.append(('zirgozar-xray', match[1], arch, args.xray))
    result = {}
    for name, ver, pkgarch, path in specs:
        checked_file(path)
        filename = f'{name}-{ver}.apk' if args.manager == 'apk' else f'{name}_{ver}_{pkgarch}.ipk'
        if name == 'zirgozar' and (args.manager == 'ipk' and args.mode == 'offline'):
            filename = f'luci-app-zirgozar-{ver}.ipk'
        result[filename] = (name, ver, pkgarch, path)
    return result


def ipk_index_check(index, directory, specs):
    entries = {}
    for stanza in index.read_text().strip().split('\n\n'):
        fields = {}
        for line in stanza.splitlines():
            if line.startswith((' ', '\t')):
                continue
            key, sep, value = line.partition(': ')
            if not sep or key in fields:
                raise ValueError('Malformed IPK index')
            fields[key] = value
        filename = fields.get('Filename', '').removeprefix('./')
        if filename not in specs or filename in entries:
            raise ValueError('Unexpected or duplicate IPK index entry')
        name, ver, arch, _ = specs[filename]
        if (fields.get('Package'), fields.get('Version'), fields.get('Architecture'), fields.get('SHA256sum'), fields.get('Size')) != (name, ver, arch, digest(directory / filename), str((directory / filename).stat().st_size)):
            raise ValueError(f'Incorrect signed IPK metadata: {filename}')
        entries[filename] = fields
    if entries.keys() != specs.keys():
        raise ValueError('Incomplete IPK index')


def apk_metadata_check(text, spec):
    name, version, arch, _ = spec
    info = text.partition('\ninfo:\n')[2].partition('\npaths:')[0]
    for key, value in (('name', name), ('version', version), ('arch', arch)):
        if re.findall(rf'^  {key}: (.+)$', info, re.M) != [value]:
            raise ValueError(f'APK metadata mismatch: {name} {key}')


def build(args):
    specs = package_spec(args)
    output = args.output.absolute()
    if output.exists() or output.is_symlink():
        raise ValueError('Output must be a new directory')
    checked_file(args.key)
    checked_file(args.public_key)
    if args.key.resolve() == args.public_key.resolve():
        raise ValueError('Signing and public keys must be distinct')
    with tempfile.TemporaryDirectory(prefix='.project-feed-', dir=output.parent) as temp:
        work = Path(temp)
        directory = work / 'repository'
        directory.mkdir()
        for filename, (_, _, _, path) in specs.items():
            shutil.copyfile(path, directory / filename)
        if args.manager == 'apk':
            keys = work / 'keys'
            keys.mkdir()
            shutil.copyfile(args.public_key, keys / 'zirgozar.pem')
            derived = work / 'derived.pem'
            run('openssl', 'pkey', '-in', args.key, '-pubout', '-out', derived)
            if derived.read_bytes() != args.public_key.read_bytes():
                raise ValueError('APK signing key mismatch')
            for filename, spec in specs.items():
                run(args.apk, '--keys-dir', keys, 'verify', directory / filename)
                apk_metadata_check(run(args.apk, '--keys-dir', keys, 'adbdump', directory / filename, capture=True), spec)
            if args.mode == 'offline':
                (directory / f'zirgozar-{args.version}.apk').unlink()
            index = directory / 'packages.adb'
            run(args.apk, '--keys-dir', keys, 'mkndx', '--sign-key', args.key,
                '--pkgname-spec', '${name}-${version}.apk', '--output', index,
                *sorted(directory.glob('*.apk')))
            checked_file(index)
            run(args.apk, '--keys-dir', keys, 'verify', index)
        else:
            mkhash = shutil.which('mkhash')
            if not mkhash:
                raise ValueError('OpenWrt SDK mkhash must be on PATH')
            index = directory / 'Packages'
            with index.open('wb') as stream:
                run('env', f'MKHASH={mkhash}', 'bash', args.ipkg_index, '.', cwd=directory, stdout=stream)
            ipk_index_check(index, directory, specs)
            if (64 + index.stat().st_size) % 128 in (110, 111):
                with index.open('ab') as stream:
                    stream.write(b'\n\n')
            (directory / 'Packages.gz').write_bytes(gzip.compress(index.read_bytes(), mtime=0))
            signature = directory / 'Packages.sig'
            run(args.usign, '-S', '-m', index, '-s', args.key, '-x', signature)
            checked_file(signature)
            run(args.usign, '-V', '-m', index, '-p', args.public_key, '-x', signature)
            if args.mode == 'offline':
                # The signed index authenticates the main package in the ZIP
                # root. The variant need not carry another copy of that IPK.
                (directory / f'luci-app-zirgozar-{args.version}.ipk').unlink()
        if output.exists() or output.is_symlink():
            raise ValueError('Output appeared during repository build')
        directory.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--manager', choices=('apk', 'ipk'), required=True)
    parser.add_argument('--mode', choices=('online', 'offline'), required=True)
    for name in ('version', 'arch'):
        parser.add_argument('--' + name, required=True)
    for name in ('main', 'native', 'key', 'public-key', 'output'):
        parser.add_argument('--' + name, type=lambda s: Path(s).absolute(), required=True)
    for name in ('sstp', 'xray', 'apk', 'usign', 'ipkg-index'):
        parser.add_argument('--' + name, type=lambda s: Path(s).absolute())
    args = parser.parse_args()
    if (args.manager == 'apk' and not args.apk) or (args.manager == 'ipk' and not (args.usign and args.ipkg_index)):
        parser.error('Native repository tools are required')
    build(args)


if __name__ == '__main__':
    main()
