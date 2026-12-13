#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Exercise the native index builder with disposable packages and signing keys.

Run in a disposable Linux environment using authenticated OpenWrt SDK tools.
No release credentials, network access or production keys are required.
"""
import argparse
import gzip
import importlib.util
import io
import subprocess
import tarfile
import tempfile
from pathlib import Path
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "build_package_feed",
    Path(__file__).resolve().parents[1] / "build/build-package-feed.py")
BUILDER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BUILDER)
VERSION = "1.0.0-r1"
ARCHES = ["x86_64", "arm_cortex-a7_neon-vfpv4"]
NAMES = ["zirgozar", "luci-app-zirgozar"]


def archive(files):
    stream = io.BytesIO()
    with tarfile.open(fileobj=stream, mode="w:gz") as tar:
        for name, data in files.items():
            entry = tarfile.TarInfo(name)
            entry.size = len(data)
            entry.mode = 0o644
            tar.addfile(entry, io.BytesIO(data))
    return stream.getvalue()


def ipk(path, name, arch):
    control = (f"Package: {name}\nVersion: {VERSION}\nArchitecture: {arch}\n"
               "Maintainer: Test fixture\nDescription: Native feed fixture\n")
    if name != "zirgozar":
        control += f"Depends: zirgozar (= {VERSION})\n"
    path.write_bytes(archive({
        "./debian-binary": b"2.0\n",
        "./control.tar.gz": archive({"./control": control.encode()}),
        "./data.tar.gz": archive({f"./usr/share/{name}/fixture": b"fixture\n"}),
    }))


def apk(path, executable, key, work, name, arch):
    payload = work / f"payload-{name}-{arch}"
    target = payload / "usr/share" / name
    target.mkdir(parents=True)
    (target / "fixture").write_text("fixture\n")
    options = [
        "--info", f"name:{name}", "--info", f"version:{VERSION}",
        "--info", f"arch:{arch}", "--info", "description:Native feed fixture",
        "--info", "license:AGPL-3.0-or-later",
    ]
    if name != "zirgozar":
        options += ["--info", f"depends:zirgozar={VERSION}"]
    BUILDER.run(executable, "mkpkg", *options, "--files", payload,
                "--sign-key", key, "--output", path)


def reject(*args):
    try:
        BUILDER.run(*args)
    except subprocess.CalledProcessError:
        return
    raise AssertionError("Native verification unexpectedly accepted an invalid input")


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
    apk(release / f"luci-app-zirgozar-{VERSION}.apk", args.apk,
        apk_key, work, "luci-app-zirgozar", "noarch")
    ipk(release / f"luci-app-zirgozar_{VERSION}_all.ipk", "luci-app-zirgozar", "all")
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

        # A fresh native database must resolve the compatibility package
        # and its dependency from the signed repository, without scripts.
        def install_from(index, label, public_key, expected_success, arch):
            root = work / f"install-{arch}-{label}"
            keys = root / "etc/apk/keys"
            keys.mkdir(parents=True)
            (keys / "zirgozar.pem").write_bytes(public_key.read_bytes())
            command = (
                args.apk, "--root", root, "--arch", arch, "--no-scripts",
                "--no-network", "--repositories-file", "/dev/null",
                "--repository", index.as_uri(), "add", "--initdb",
                "luci-app-zirgozar",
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
    print("Native fixture feed generation, retrieval, APK installation and signature rejection passed.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("apk", "usign", "ipkg-index"):
        parser.add_argument("--" + name, type=lambda s: Path(s).resolve(strict=True),
                            required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="zirgozar-native-fixture-") as temp:
        exercise(args, Path(temp))


if __name__ == "__main__":
    main()
