#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Build a signed native feed in a new directory; never deploy it."""
import argparse
import gzip
import json
import importlib.util
import shutil
import subprocess
import tempfile
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "stage_package_feed", Path(__file__).with_name("stage-package-feed.py"))
STAGING = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(STAGING)


def run(*args, cwd=None, stdout=None):
    return subprocess.run([str(a) for a in args], cwd=cwd, stdout=stdout,
                          check=True, stdin=subprocess.DEVNULL)


def check_ipk_index(index, directory, version, arch, package_name="zirgozar"):
    entries = {}
    for stanza in index.read_text(encoding="utf-8").strip().split("\n\n"):
        fields = {}
        for line in stanza.splitlines():
            if line.startswith((" ", "\t")):
                continue
            key, sep, value = line.partition(": ")
            if not sep or key in fields:
                raise ValueError("Malformed IPK index")
            fields[key] = value
        name = fields.get("Package")
        if name in entries:
            raise ValueError("Duplicate IPK package")
        entries[name] = fields
    expected = {package_name: arch}
    if set(entries) != set(expected):
        raise ValueError("Incomplete IPK index")
    for name, pkg_arch in expected.items():
        fields = entries[name]
        filename = f"{name}_{version}_{pkg_arch}.ipk"
        package = directory / filename
        if (fields.get("Architecture") != pkg_arch
                or fields.get("Version") != version
                or fields.get("Filename") not in (filename, "./" + filename)
                or fields.get("SHA256sum") != STAGING.digest(package)
                or fields.get("Size") != str(package.stat().st_size)):
            raise ValueError(f"Incorrect IPK index metadata: {name}")


def check_apk_downloads(apk, apk_root, index, directory, keyring, arch, work,
                        package_name="zirgozar"):
    """Resolve and retrieve the actual files through the native repository."""
    options = (apk, "--root", apk_root, "--arch", arch,
               "--repositories-file", "/dev/null", "--repository",
               index.as_uri(), "--no-network")
    # --initdb belongs to apk add, not apk update. Create an empty
    # isolated database without installing packages before fetching the index.
    run(apk, "--root", apk_root, "--arch", arch,
        "--repositories-file", "/dev/null", "--no-network",
        "--no-scripts", "add", "--initdb")
    run(*options, "update")
    downloaded = work / f"apk-download-{arch}"
    downloaded.mkdir()
    run(*options, "fetch", "--output", downloaded,
        package_name)
    expected = {p.name: STAGING.digest(p) for p in directory.glob("*.apk")}
    actual = {p.name: STAGING.digest(p) for p in downloaded.iterdir()
              if p.is_file() and not p.is_symlink()}
    if actual != expected or len(list(downloaded.iterdir())) != len(expected):
        raise ValueError(f"APK repository returned incorrect packages: {arch}")
    run(apk, "--keys-dir", keyring, "verify",
        *sorted(downloaded.glob("*.apk")))


def snapshot_independent_sstp(source, destination, arches):
    source = source.resolve(strict=True)
    pin = json.loads(
        Path(__file__).with_name("sstp-release.json").read_text()
    )

    destination.mkdir()

    for name in ("SHA256SUMS", "release-provenance.intoto.jsonl"):
        path = source / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Invalid SSTP verification input: {name}")
        shutil.copyfile(path, destination / name)

    manifest = destination / "SHA256SUMS"

    if STAGING.digest(manifest) != pin["manifest_sha256"]:
        raise ValueError("Independent SSTP manifest digest mismatch")

    run("gh", "attestation", "verify", manifest,
        "--repo", "dreamboxone/zirgozar",
        "--signer-workflow", pin["signer_workflow"],
        "--source-ref", "refs/tags/" + pin["tag"],
        "--source-digest", pin["commit"],
        "--bundle", destination / "release-provenance.intoto.jsonl")

    expected, _ = STAGING.independent_sstp_assets(source, arches)

    names = set(expected) | {"sstp-client-1.0.22-r3-source.tar.gz"}

    for name in sorted(names):
        shutil.copyfile(source / name, destination / name)

    STAGING.independent_sstp_assets(destination, arches)

    return destination


def build(args):
    output = args.output.absolute()
    if output.exists() or output.is_symlink():
        raise ValueError("Output must not exist")
    release = args.release.resolve(strict=True)
    if release in (output.resolve(), *output.resolve().parents):
        raise ValueError("Output must not be inside the release directory")
    # Signing keys are local files, never passed as key contents in arguments.
    apk_key = args.apk_key.resolve(strict=True)
    ipk_key = args.ipk_key.resolve(strict=True)
    ipk_pub = args.ipk_public_key.resolve(strict=True)
    apk_pub = args.apk_public_key.resolve(strict=True)
    if ipk_pub in (apk_key, ipk_key) or apk_pub in (apk_key, ipk_key):
        raise ValueError("Public and private key paths must be distinct")
    for secret in (apk_key, ipk_key):
        if release in secret.parents:
            raise ValueError("Signing keys must be outside the release directory")
    tools = [args.apk, args.usign, args.ipkg_index]
    apk, usign, ipkg_index = [p.resolve(strict=True) for p in tools]
    mkhash = shutil.which("mkhash")
    if mkhash is None:
        raise ValueError("OpenWrt SDK mkhash must be on PATH")
    mkhash = str(Path(mkhash).resolve(strict=True))

    with tempfile.TemporaryDirectory(prefix=".signed-feed-", dir=output.parent) as tmp:
        work = Path(tmp)
        # Work with a private copy of the exact authenticated manifest.
        # The staging helper validates every package against its contents.
        snapshot = work / "release"
        snapshot.mkdir()
        manifest = release / "SHA256SUMS"
        if manifest.is_symlink():
            raise ValueError("Manifest must not be a symlink")
        shutil.copyfile(manifest, snapshot / "SHA256SUMS")
        run("gh", "attestation", "verify", snapshot / "SHA256SUMS",
            "--repo", "dreamboxone/zirgozar", "--signer-workflow",
            "dreamboxone/zirgozar/.github/workflows/release.yml")
        records = STAGING.read_manifest(snapshot / "SHA256SUMS")
        actual = {p.name for p in release.iterdir() if p.name.endswith((".apk", ".ipk"))}
        if actual != {n for n in records if n.endswith((".apk", ".ipk"))}:
            raise ValueError("Unexpected or missing release packages")
        metadata = {"zirgozar.pem"}
        if "COMPLETE_LAYOUT" in records or "complete-targets.json" in records:
            metadata.update({"COMPLETE_LAYOUT", "complete-targets.json"})
        if "sstp-release.json" in records:
            metadata.add("sstp-release.json")
        for name in sorted(actual | metadata):
            source = release / name
            if source.is_symlink() or not source.is_file():
                raise ValueError(f"Invalid release asset: {name}")
            shutil.copyfile(source, snapshot / name)
        feed = work / "feed"
        if "sstp-release.json" in records:
            reference = snapshot / "sstp-release.json"
            if reference.read_bytes() != Path(__file__).with_name(
                    "sstp-release.json").read_bytes():
                raise ValueError("Application SSTP reference differs from reviewed pin")

        supplemental = None
        if getattr(args, "sstp_release", None) is not None:
            supplemental = snapshot_independent_sstp(
                args.sstp_release, work / "independent-sstp", args.arch)
        STAGING.stage(snapshot, feed, args.version, args.arch, supplemental)
        if (feed / "zirgozar.pem").read_bytes() != apk_pub.read_bytes():
            raise ValueError("Release APK key differs from the trusted public key")
        derived = work / "derived.pem"
        run("openssl", "pkey", "-in", apk_key, "-pubout", "-out", derived)
        if derived.read_bytes() != apk_pub.read_bytes():
            raise ValueError("APK signing key does not match the trusted public key")
        keyring = work / "keys"
        keyring.mkdir()
        shutil.copyfile(apk_pub, keyring / "zirgozar.pem")

        for arch in sorted(args.arch):
            apk_dir = feed / "openwrt-25.12" / arch
            packages = sorted(apk_dir.glob("*.apk"))
            run(apk, "--keys-dir", keyring, "verify", *packages)
            run(apk, "--keys-dir", keyring, "mkndx", "--sign-key", apk_key,
                "--pkgname-spec", "${name}-${version}.apk",
                "--output", "packages.adb", *(p.name for p in packages), cwd=apk_dir)
            index = apk_dir / "packages.adb"
            if not index.is_file() or not index.stat().st_size:
                raise ValueError("Missing APK index")
            # Open the repository with only the explicitly trusted public key.
            # Do not use the system package database or permit untrusted indexes.
            apk_root = work / f"apk-root-{arch}"
            root_keys = apk_root / "etc/apk/keys"
            root_keys.mkdir(parents=True)
            shutil.copyfile(apk_pub, root_keys / "zirgozar.pem")
            check_apk_downloads(apk, apk_root, index, apk_dir, keyring,
                                arch, work)

            ipk_dir = feed / "openwrt-24.10" / arch
            index = ipk_dir / "Packages"
            with index.open("wb") as stream:
                run("env", f"MKHASH={mkhash}", "bash", ipkg_index, ".",
                    cwd=ipk_dir, stdout=stream)
            check_ipk_index(index, ipk_dir, args.version, arch)
            # Match OpenWrt's usign SHA-512 padding workaround.
            if (64 + index.stat().st_size) % 128 in (110, 111):
                with index.open("ab") as stream:
                    stream.write(b"\n\n")
            with (ipk_dir / "Packages.gz").open("wb") as compressed:
                with gzip.GzipFile(filename="", mode="wb", fileobj=compressed,
                                   compresslevel=9, mtime=0) as stream:
                    stream.write(index.read_bytes())
            run(usign, "-S", "-m", index, "-s", ipk_key,
                "-x", ipk_dir / "Packages.sig")
            run(usign, "-V", "-m", index, "-p", ipk_pub,
                "-x", ipk_dir / "Packages.sig")
        # Supplemental SSTP feeds are isolated by exact OpenWrt release.
        sstp_work = work / "sstp"
        sstp_work.mkdir()

        for arch in sorted(args.arch):
            for release_version in ("25.12.6", "25.12.7"):
                apk_dir = feed / ("openwrt-" + release_version) / arch

                if apk_dir.is_dir():
                    package = apk_dir / "sstp-client-1.0.22-r3.apk"

                    if not package.is_file():
                        raise ValueError("Missing SSTP APK")

                    run(apk, "--keys-dir", keyring, "verify", package)

                    run(apk, "--keys-dir", keyring, "mkndx",
                        "--sign-key", apk_key,
                        "--pkgname-spec", "${name}-${version}.apk",
                        "--output", "packages.adb",
                        package.name, cwd=apk_dir)

                    index = apk_dir / "packages.adb"

                    if not index.is_file() or not index.stat().st_size:
                        raise ValueError("Missing SSTP APK index")

                    release_work = sstp_work / release_version
                    release_work.mkdir(exist_ok=True)
                    apk_root = release_work / f"apk-root-{arch}"
                    root_keys = apk_root / "etc/apk/keys"
                    root_keys.mkdir(parents=True)
                    shutil.copyfile(apk_pub, root_keys / "zirgozar.pem")

                    check_apk_downloads(
                        apk, apk_root, index, apk_dir,
                        keyring, arch, release_work, "sstp-client",
                    )

            ipk_dir = feed / "openwrt-24.10.6" / arch

            if ipk_dir.is_dir():
                index = ipk_dir / "Packages"

                with index.open("wb") as stream:
                    run("env", f"MKHASH={mkhash}", "bash",
                        ipkg_index, ".", cwd=ipk_dir, stdout=stream)

                check_ipk_index(
                    index, ipk_dir, "1.0.22-r3", arch, "sstp-client",
                )

                if (64 + index.stat().st_size) % 128 in (110, 111):
                    with index.open("ab") as stream:
                        stream.write(b"\n\n")

                with (ipk_dir / "Packages.gz").open("wb") as compressed:
                    with gzip.GzipFile(
                        filename="", mode="wb", fileobj=compressed,
                        compresslevel=9, mtime=0,
                    ) as stream:
                        stream.write(index.read_bytes())

                run(usign, "-S", "-m", index, "-s", ipk_key,
                    "-x", ipk_dir / "Packages.sig")

                run(usign, "-V", "-m", index, "-p", ipk_pub,
                    "-x", ipk_dir / "Packages.sig")

        shutil.copyfile(ipk_pub, feed / "zirgozar-usign.pub")
        if output.exists() or output.is_symlink():
            raise ValueError("Output appeared while building")
        feed.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("release", "output", "apk", "usign", "ipkg-index",
                 "apk-key", "apk-public-key", "ipk-key", "ipk-public-key"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--arch", action="append", required=True)
    parser.add_argument("--sstp-release", type=Path)
    args = parser.parse_args()
    try:
        build(args)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Feed build failed: {error}\n")


if __name__ == "__main__":
    main()
