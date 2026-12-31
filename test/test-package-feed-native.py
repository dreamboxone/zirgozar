#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the native index builder with disposable packages and signing keys.

Run in a disposable Linux environment using authenticated OpenWrt SDK tools.
No release credentials, network access or production keys are required.
"""
import argparse
import gzip
import importlib.util
import io
import os
import runpy
import shutil
import subprocess
import tarfile
import tempfile
from pathlib import Path, PurePosixPath
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "build_package_feed",
    Path(__file__).resolve().parents[1] / "build/build-package-feed.py")
BUILDER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BUILDER)
VERSION = "1.0.0-r1"
ARCHES = ["x86_64", "arm_cortex-a7_neon-vfpv4"]
NAMES = ["zirgozar"]


def archive(files):
    stream = io.BytesIO()
    with tarfile.open(fileobj=stream, mode="w:gz") as tar:
        # opkg expects explicit directory entries before their contents.
        directories = {parent for name in files
                       for parent in PurePosixPath(name).parents
                       if parent != PurePosixPath(".")}
        for directory in sorted(directories, key=lambda p: (len(p.parts), str(p))):
            entry = tarfile.TarInfo(f"./{directory}")
            entry.type = tarfile.DIRTYPE
            entry.mode = 0o755
            tar.addfile(entry)
        for name, data in files.items():
            entry = tarfile.TarInfo(name)
            entry.size = len(data)
            entry.mode = 0o644
            tar.addfile(entry, io.BytesIO(data))
    return stream.getvalue()


def ipk(path, name, arch, version=VERSION):
    control = (f"Package: {name}\nVersion: {version}\nArchitecture: {arch}\n"
               "Maintainer: Test fixture\nDescription: Native feed fixture\n")
    if name != "zirgozar":
        control += f"Depends: zirgozar (= {version})\n"
    metadata = {"./control": control.encode()}
    payload = {f"./usr/share/{name}/fixture": b"fixture\n"}
    if name == "zirgozar":
        metadata["./conffiles"] = b"/etc/zirgozar-feed-fixture.conf\n"
        payload["./etc/zirgozar-feed-fixture.conf"] = f"default {version}\n".encode()
    path.write_bytes(archive({
        "./debian-binary": b"2.0\n",
        "./control.tar.gz": archive(metadata),
        "./data.tar.gz": archive(payload),
    }))


def apk(path, executable, key, work, name, arch, version=VERSION):
    payload = work / f"payload-{name}-{arch}-{version}"
    target = payload / "usr/share" / name
    target.mkdir(parents=True)
    (target / "fixture").write_text("fixture\n")
    if name == "zirgozar":
        config = payload / "etc/zirgozar-feed-fixture.conf"
        config.parent.mkdir()
        config.write_text(f"default {version}\n")
        metadata = payload / "lib/apk/packages"
        metadata.mkdir(parents=True)
        (metadata / "zirgozar.conffiles").write_text("/etc/zirgozar-feed-fixture.conf\n")
        checksum = BUILDER.STAGING.digest(config)
        (metadata / "zirgozar.conffiles_static").write_text(
            f"/etc/zirgozar-feed-fixture.conf {checksum}\n")
    options = [
        "--info", f"name:{name}", "--info", f"version:{version}",
        "--info", f"arch:{arch}", "--info", "description:Native feed fixture",
        "--info", "license:AGPL-3.0-or-later",
    ]
    if name != "zirgozar":
        options += ["--info", f"depends:zirgozar={version}"]
    BUILDER.run(executable, "mkpkg", *options, "--files", payload,
                "--sign-key", key, "--output", path)


def reject(*args):
    try:
        BUILDER.run(*args)
    except subprocess.CalledProcessError:
        return
    raise AssertionError("Native verification unexpectedly accepted an invalid input")


def exercise_apk_upgrade(args, work, source, key, public_key, arch):
    """Upgrade from a second signed index while preserving a modified config."""
    root = work / f"apk-upgrade-{arch}"
    keyring = root / "etc/apk/keys"
    keyring.mkdir(parents=True)
    shutil.copyfile(public_key, keyring / "zirgozar.pem")
    # OpenWrt protects configuration under /etc; use the corresponding
    # explicit apk policy in this otherwise empty test root.
    policy = root / "etc/apk/protected_paths.d"
    policy.mkdir()
    (policy / "fixture.list").write_text("+etc/zirgozar-feed-fixture.conf\n")
    directory = work / f"apk-upgrade-feed-{arch}"
    shutil.copytree(source, directory)
    index = directory / "packages.adb"
    options = (args.apk, "--root", root, "--arch", arch,
               "--no-network", "--repositories-file", "/dev/null",
               "--repository", index.as_uri())
    BUILDER.run(*options, "add", "--no-scripts", "--initdb", "zirgozar")
    config = root / "etc/zirgozar-feed-fixture.conf"
    assert config.read_bytes() == f"default {VERSION}\n".encode()
    config.write_bytes(b"user configuration\n")

    version = "1.0.1-r1"
    for old in directory.glob("*.apk"):
        old.unlink()
    apk(directory / f"zirgozar-{version}.apk", args.apk, key,
        work, "zirgozar", arch, version)
    index.unlink()
    BUILDER.run(args.apk, "--keys-dir", keyring, "mkndx", "--sign-key", key,
                "--pkgname-spec", "${name}-${version}.apk",
                "--output", index, *sorted(directory.glob("*.apk")))
    BUILDER.run(*options, "update")
    BUILDER.run(*options, "upgrade", "--no-scripts")
    installed = subprocess.check_output(
        [str(a) for a in (*options, "info", "-v")], text=True)
    for name in NAMES:
        assert f"{name}-{version}" in installed.splitlines()
    assert config.read_bytes() == b"user configuration\n"
    print(f"Native APK upgrade and configuration preservation passed: {arch}")


def exercise_apk_collection_isolation(args, work):
    """Collect two exact firmware variants with real APK in one shared cwd."""
    work.mkdir()
    collector = runpy.run_path(str(Path(__file__).resolve().parents[1] /
                                    'build/collect-offline-apk.py'))
    collect = collector['collect']
    version, arch = '1.0.0-r1', 'x86_64'
    keys = work / 'keys'
    keys.mkdir()
    for name in ('official', 'project'):
        BUILDER.run('openssl', 'ecparam', '-name', 'prime256v1', '-genkey',
                    '-noout', '-out', keys / (name + '.key'))
        BUILDER.run('openssl', 'pkey', '-in', keys / (name + '.key'),
                    '-pubout', '-out', keys / (name + '.pem'))

    def package(directory, name, ver, pkgarch, signing_key, deps=()):
        directory.mkdir(parents=True, exist_ok=True)
        path = directory / f'{name}-{ver}.apk'
        payload = Path(tempfile.mkdtemp(dir=work))
        data = payload / 'usr/share' / name
        data.mkdir(parents=True)
        (data / 'fixture').write_text(ver + '\n')
        options = ['--info', f'name:{name}', '--info', f'version:{ver}',
                   '--info', f'arch:{pkgarch}', '--info', 'description:Collection fixture',
                   '--info', 'license:AGPL-3.0-or-later']
        if deps:
            options += ['--info', 'depends:' + ' '.join(deps)]
        BUILDER.run(args.apk, 'mkpkg', *options, '--files', payload,
                    '--sign-key', signing_key, '--output', path)
        return path

    project = work / 'project'
    project_key = keys / 'project.key'
    shared = ('libc', 'iptables-mod-tproxy', 'iptables-mod-conntrack-extra')
    main = package(project, 'zirgozar', version, 'noarch', project_key,
                   (*shared, 'kernel', f'zirgozar-native={version}', 'sstp-client=1.0.22-r3'))
    native = package(project, 'zirgozar-native', version, arch, project_key, ('libc',))
    sstp = package(project, 'sstp-client', '1.0.22-r3', arch, project_key, ('libc',))
    xray = package(project, 'zirgozar-xray', '1.0.0-r1', arch, project_key, ('libc',))
    official_key = keys / 'official.key'
    official_pub = keys / 'official.pem'
    common = work / 'common'
    common_packages = [package(common, name, '1.0-r1', arch, official_key) for name in shared]
    cwd = work / 'shared-cwd'
    cwd.mkdir()
    # Native APK skips the URL for an existing same-sized download. A previous
    # variant may have left these package files in the release job's cwd.
    for path in common_packages:
        shutil.copyfile(path, cwd / path.name)
    old_cwd = Path.cwd()
    try:
        os.chdir(cwd)
        for label, target, suffix in (('first', 'x86/64', 'a'), ('second', 'x86/generic', 'b')):
            kernel = '6.12.112-1-' + suffix * 32
            settings = argparse.Namespace(apk=args.apk, version=version, release='25.12.6',
                                          arch=arch, target=target, kernel=kernel,
                                          main=main, native=native, sstp=sstp, xray=xray,
                                          official_key=official_pub, public_key=keys / 'project.pem',
                                          key=project_key, output=work / label, mirror=work / ('mirror-' + label))
            feeds = collector['LEGACY']['feeds'](settings)
            for i, feed in enumerate(feeds):
                directory = settings.mirror / feed
                directory.mkdir(parents=True)
                if i == 0:
                    package(directory, 'kernel', '6.12.112~' + suffix * 32 + '-r1', arch, official_key)
                elif i == 2:
                    for path in common_packages:
                        shutil.copyfile(path, directory / path.name)
                else:
                    package(directory, f'fixture-unused-{i}', '1.0-r1', arch, official_key)
                BUILDER.run(args.apk, '--keys-dir', keys, 'mkndx', '--sign-key', official_key,
                            '--pkgname-spec', '${name}-${version}.apk', '--output',
                            directory / 'packages.adb', *sorted(directory.glob('*.apk')))
            # Trust a disposable official key only inside this isolated fixture.
            with patch.dict(collect.__globals__, OFFICIAL_HASH=BUILDER.STAGING.digest(official_pub)):
                collect(settings)
            for path in common_packages:
                assert (settings.output / 'openwrt' / feeds[2] / path.name).read_bytes() == path.read_bytes()
            kernel_name = 'kernel-6.12.112~' + suffix * 32 + '-r1.apk'
            assert (settings.mirror / feeds[0] / kernel_name).is_file()
            assert not (settings.output / 'openwrt' / feeds[0] / kernel_name).exists()
            assert (settings.output / 'openwrt' / feeds[0] / 'packages.adb').is_file()
            assert (settings.output / 'project' / xray.name).is_file()
            assert (settings.output / 'project/packages.adb').is_file()
            assert not (settings.output / 'project' / main.name).exists()
        assert {p.name for p in cwd.iterdir()} == {p.name for p in common_packages}
    finally:
        os.chdir(old_cwd)
    print('Native APK multi-variant collection isolation passed.')


def exercise_opkg(args, work, source, ipk_key, ipk_pub, wrong_pub):
    """Use the verified x86/64 OpenWrt rootfs, not the host opkg database."""
    fingerprint = subprocess.check_output(
        [str(args.usign), "-F", "-p", str(ipk_pub)], text=True).strip()
    wrong_fingerprint = subprocess.check_output(
        [str(args.usign), "-F", "-p", str(wrong_pub)], text=True).strip()
    for value in (fingerprint, wrong_fingerprint):
        assert len(value) == 16 and all(ch in "0123456789abcdef" for ch in value)

    def prepare(label, key, key_name):
        root = work / f"opkg-{label}"
        root.mkdir()
        BUILDER.run("tar", "-xzf", args.opkg_rootfs, "-C", root)
        config = root / "etc/opkg"
        config.mkdir(exist_ok=True)
        for old in config.glob("*.conf"):
            old.unlink()
        keyring = config / "keys"
        if keyring.exists():
            shutil.rmtree(keyring)
        keyring.mkdir()
        shutil.copyfile(key, keyring / key_name)
        (root / "tmp/lock").mkdir(parents=True, exist_ok=True)
        (root / "tmp/opkg-lists").mkdir(exist_ok=True)
        (root / "etc/opkg.conf").write_text(
            "dest root /\n"
            "lists_dir ext /tmp/opkg-lists\n"
            "arch all 1\narch x86_64 100\n"
            "option check_signature 1\n"
            "src/gz zirgozar_test file:///feed\n")
        shutil.copytree(source, root / "feed")
        return root

    def command(root, *options):
        return ("chroot", root, "/bin/opkg", "-f", "/etc/opkg.conf", *options)

    root = prepare("trusted", ipk_pub, fingerprint)
    BUILDER.run(*command(root, "update"))
    BUILDER.run(*command(root, "install", "zirgozar"))
    for name in NAMES:
        assert (root / "usr/share" / name / "fixture").read_bytes() == b"fixture\n"
    config = root / "etc/zirgozar-feed-fixture.conf"
    assert config.read_bytes() == f"default {VERSION}\n".encode()
    config.write_bytes(b"user configuration\n")

    # Publish a newer fixture into this disposable local repository.
    version = "1.0.1-r1"
    directory = root / "feed"
    for old in directory.glob("*.ipk"):
        old.unlink()
    ipk(directory / f"zirgozar_{version}_x86_64.ipk", "zirgozar", "x86_64", version)
    index = directory / "Packages"
    mkhash = shutil.which("mkhash")
    assert mkhash
    with index.open("wb") as stream:
        BUILDER.run("env", f"MKHASH={mkhash}", "bash", args.ipkg_index, ".",
                    cwd=directory, stdout=stream)
    BUILDER.check_ipk_index(index, directory, version, "x86_64")
    if (64 + index.stat().st_size) % 128 in (110, 111):
        with index.open("ab") as stream:
            stream.write(b"\n\n")
    (directory / "Packages.gz").write_bytes(gzip.compress(index.read_bytes(), mtime=0))
    BUILDER.run(args.usign, "-S", "-m", index, "-s", ipk_key,
                "-x", directory / "Packages.sig")
    BUILDER.run(*command(root, "update"))
    BUILDER.run(*command(root, "upgrade", "zirgozar"))
    status = subprocess.check_output(
        [str(a) for a in command(root, "status", "zirgozar")], text=True)
    assert f"Version: {version}" in status
    assert config.read_bytes() == b"user configuration\n"

    for label, key, key_name in (("wrong-key", wrong_pub, wrong_fingerprint),
                                 ("altered-index", ipk_pub, fingerprint)):
        root = prepare(label, key, key_name)
        if label == "altered-index":
            index = root / "feed/Packages.gz"
            index.write_bytes(gzip.compress(gzip.decompress(index.read_bytes()) + b"\n"))
        # Even if update reports a warning rather than a failure, the
        # rejected index must not permit installation in this fresh root.
        subprocess.run([str(a) for a in command(root, "update")], check=False)
        reject(*command(root, "install", "zirgozar"))
        assert not (root / "usr/share/zirgozar/fixture").exists()

    root = prepare("altered-package", ipk_pub, fingerprint)
    BUILDER.run(*command(root, "update"))
    package = root / "feed" / f"zirgozar_{VERSION}_x86_64.ipk"
    with package.open("ab") as stream:
        stream.write(b"altered")
    reject(*command(root, "install", "zirgozar"))
    assert not (root / "usr/share/zirgozar/fixture").exists()
    print("Native opkg installation, upgrade, conffile preservation and rejection passed.")


def exercise(args, work):
    release = work / "release"
    release.mkdir()
    apk_key, apk_pub = work / "apk.key", work / "zirgozar.pem"
    ipk_key, ipk_pub = work / "ipk.key", work / "ipk.pub"
    BUILDER.run("openssl", "ecparam", "-name", "prime256v1", "-genkey",
                "-noout", "-out", apk_key)
    BUILDER.run("openssl", "pkey", "-in", apk_key, "-pubout", "-out", apk_pub)
    BUILDER.run(args.usign, "-G", "-s", ipk_key, "-p", ipk_pub)
    (release / apk_pub.name).write_bytes(apk_pub.read_bytes())
    for arch in ARCHES:
        apk(release / f"zirgozar-{VERSION}.{arch}.apk", args.apk,
            apk_key, work, "zirgozar", arch)
        ipk(release / f"zirgozar_{VERSION}_{arch}.ipk", "zirgozar", arch)
    manifest = release / "SHA256SUMS"
    manifest.write_text("".join(
        f"{BUILDER.STAGING.digest(p)}  {p.name}\n" for p in sorted(release.iterdir())
    ))
    settings = argparse.Namespace(
        release=release, output=work / "feed", version=VERSION, arch=ARCHES,
        apk=args.apk, usign=args.usign, ipkg_index=args.ipkg_index,
        apk_key=apk_key, apk_public_key=apk_pub,
        ipk_key=ipk_key, ipk_public_key=ipk_pub,
    )
    native_run = BUILDER.run
    attestation_calls = []

    def fixture_run(*command, **kwargs):
        # Only the external attestation call is substituted, in this test
        # process alone. The fixture has no official release attestation.
        if command[:3] == ("gh", "attestation", "verify"):
            attestation_calls.append(command)
            assert Path(command[3]).read_bytes() == manifest.read_bytes()
            return
        return native_run(*command, **kwargs)

    with patch.object(BUILDER, "run", side_effect=fixture_run):
        BUILDER.build(settings)
    assert len(attestation_calls) == 1

    wrong_key, wrong_pub = work / "wrong.key", work / "wrong.pub"
    BUILDER.run(args.usign, "-G", "-s", wrong_key, "-p", wrong_pub)
    wrong_apk_key, wrong_apk_pub = work / "wrong-apk.key", work / "wrong-apk.pem"
    BUILDER.run("openssl", "ecparam", "-name", "prime256v1", "-genkey",
                "-noout", "-out", wrong_apk_key)
    BUILDER.run("openssl", "pkey", "-in", wrong_apk_key,
                "-pubout", "-out", wrong_apk_pub)
    wrong_keyring = work / "wrong-keys"
    wrong_keyring.mkdir()
    (wrong_keyring / "zirgozar.pem").write_bytes(wrong_apk_pub.read_bytes())

    for arch in ARCHES:
        apks = settings.output / "openwrt-25.12" / arch
        ipks = settings.output / "openwrt-24.10" / arch
        assert (apks / "packages.adb").stat().st_size
        assert gzip.decompress((ipks / "Packages.gz").read_bytes()) == (ipks / "Packages").read_bytes()
        reject(args.usign, "-V", "-m", ipks / "Packages",
               "-p", wrong_pub, "-x", ipks / "Packages.sig")
        altered = work / f"altered-{arch}"
        altered.write_bytes((ipks / "Packages").read_bytes() + b"\n")
        reject(args.usign, "-V", "-m", altered,
               "-p", ipk_pub, "-x", ipks / "Packages.sig")
        reject(args.apk, "--keys-dir", wrong_keyring, "verify",
               apks / f"zirgozar-{VERSION}.apk")
        altered_apk = work / f"altered-{arch}.apk"
        package_bytes = (apks / f"zirgozar-{VERSION}.apk").read_bytes()
        altered_apk.write_bytes(b"invalid" + package_bytes)
        trusted = work / f"trusted-{arch}"
        trusted.mkdir()
        (trusted / "zirgozar.pem").write_bytes(apk_pub.read_bytes())
        reject(args.apk, "--keys-dir", trusted, "verify", altered_apk)

        # A fresh native database must install the sole application package
        # from the signed repository, without scripts.
        def install_from(index, label, public_key, expected_success, arch):
            root = work / f"install-{arch}-{label}"
            keys = root / "etc/apk/keys"
            keys.mkdir(parents=True)
            (keys / "zirgozar.pem").write_bytes(public_key.read_bytes())
            command = (
                args.apk, "--root", root, "--arch", arch, "--no-scripts",
                "--no-network", "--repositories-file", "/dev/null",
                "--repository", index.as_uri(), "add", "--initdb",
                "zirgozar",
            )
            if expected_success:
                BUILDER.run(*command)
                for name in NAMES:
                    assert (root / "usr/share" / name / "fixture").read_bytes() == b"fixture\n"
            else:
                reject(*command)
                assert not any((root / "usr/share" / name / "fixture").exists()
                               for name in NAMES)

        index = apks / "packages.adb"
        install_from(index, "trusted", apk_pub, True, arch)
        install_from(index, "wrong-key", wrong_apk_pub, False, arch)
        altered_index = apks / "altered.adb"
        altered_index.write_bytes(b"invalid" + index.read_bytes())
        install_from(altered_index, "altered", apk_pub, False, arch)
        altered_index.unlink()
        exercise_apk_upgrade(args, work, apks, apk_key, apk_pub, arch)
    print("Native fixture feed generation, retrieval, APK installation and signature rejection passed.")
    exercise_apk_collection_isolation(args, work / 'collection-isolation')
    if args.opkg_rootfs:
        exercise_opkg(args, work, settings.output / "openwrt-24.10/x86_64",
                      ipk_key, ipk_pub, wrong_pub)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("apk", "usign", "ipkg-index"):
        parser.add_argument("--" + name, type=lambda s: Path(s).resolve(strict=True),
                            required=True)
    parser.add_argument("--opkg-rootfs", type=lambda s: Path(s).resolve(strict=True))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="zirgozar-native-fixture-") as temp:
        exercise(args, Path(temp))


if __name__ == "__main__":
    main()
