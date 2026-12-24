#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Stage native feed inputs from an independently authenticated release.

This tool does not sign, publish, or modify an existing feed. Before calling
it, verify SHA256SUMS against the official GitHub build attestation.
"""
import argparse
import hashlib
import re
import runpy
import shutil
import tempfile
from pathlib import Path


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def read_manifest(path):
    records = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64}) [ *]([A-Za-z0-9_.+-]+)", line)
        if not match or match[2] in records or match[2] in {".", ".."}:
            raise ValueError("Invalid or duplicate checksum entry")
        records[match[2]] = match[1]
    return records


def sstp_feed_assets(arches, records):
    source = "sstp-client-1.0.22-r3-source.tar.gz"

    # Historical releases did not distribute supplemental SSTP packages.
    if source not in records:
        return {}

    collector = runpy.run_path(
        str(Path(__file__).with_name("collect-sstp.py"))
    )
    expected = collector["expected_assets"]()

    if set(arches) != set(expected):
        raise ValueError("Incomplete SSTP architecture matrix")

    result = {}

    for arch, names in expected.items():
        for name in names:
            if name.endswith(".apk"):
                match = re.fullmatch(
                    r"sstp-client-1\.0\.22-r3\.(25\.12\.[67])\."
                    + re.escape(arch) + r"\.apk", name,
                )
                if not match:
                    raise ValueError("Invalid SSTP APK asset")
                destination = (
                    Path("openwrt-" + match[1]) / arch
                    / "sstp-client-1.0.22-r3.apk"
                )
            elif name.endswith(".ipk"):
                destination = (
                    Path("openwrt-24.10.6") / arch
                    / f"sstp-client_1.0.22-r3_{arch}.ipk"
                )
            else:
                raise ValueError("Unsupported SSTP package format")

            result[name] = destination

    return result


def independent_sstp_assets(directory, arches):
    records = read_manifest(directory / "SHA256SUMS")
    source = "sstp-client-1.0.22-r3-source.tar.gz"
    expected = sstp_feed_assets(arches, records)

    if not expected or source not in records:
        raise ValueError("Missing independent SSTP inventory")

    recorded = {
        name for name in records
        if name.startswith("sstp-client")
        and name.endswith((".apk", ".ipk"))
    }

    actual = {
        path.name for path in directory.iterdir()
        if path.name.endswith((".apk", ".ipk"))
    }

    if recorded != set(expected) or actual != set(expected):
        raise ValueError("Independent SSTP matrix mismatch")

    for name in sorted(set(expected) | {source}):
        path = directory / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Invalid SSTP asset: {name}")
        if digest(path) != records[name]:
            raise ValueError(f"Checksum mismatch: {name}")

    return expected, records


def stage(release, output, version, arches, sstp_release=None):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+", version):
        raise ValueError("Invalid package version")
    if not arches or len(arches) != len(set(arches)):
        raise ValueError("Expected a nonempty, unique architecture list")
    if any(not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", a)
           or a in {"all", "noarch"} for a in arches):
        raise ValueError("Invalid architecture")
    release = release.resolve(strict=True)
    output = output.absolute()
    if output.exists() or output.is_symlink():
        raise ValueError("Output must not exist")
    if release == output.resolve() or release in output.resolve().parents:
        raise ValueError("Output must not be inside the release directory")
    records = read_manifest(release / "SHA256SUMS")
    if "sstp-release.json" in records:
        reference = release / "sstp-release.json"
        if (reference.is_symlink() or not reference.is_file()
                or digest(reference) != records[reference.name]):
            raise ValueError("Invalid independent SSTP reference")
        if sstp_release is None:
            raise ValueError("Independent SSTP source required")
    expected = {"zirgozar.pem"}
    for arch in arches:
        expected.update({f"zirgozar-{version}.{arch}.apk",
                         f"zirgozar_{version}_{arch}.ipk"})
    supplemental = sstp_feed_assets(arches, records)
    expected.update(supplemental)
    packages = {n for n in records if n.endswith((".apk", ".ipk"))}
    # Complete carriers are extract-only archives, not native feed entries.
    complete = runpy.run_path(str(Path(__file__).with_name("complete-release-assets.py")))["rows"](release, version)
    carriers = {row["asset"] for row in complete}
    if complete:
        for name in sorted(carriers | {"COMPLETE_LAYOUT", "complete-targets.json"}):
            path = release / name
            if path.is_symlink() or not path.is_file() or digest(path) != records.get(name):
                raise ValueError(f"Invalid complete release asset: {name}")
    if packages != (expected - {"zirgozar.pem"}) | carriers:
        raise ValueError("Release packages do not match the expected matrix")
    actual_packages = {p.name for p in release.iterdir()
                       if p.name.endswith((".apk", ".ipk"))}
    if actual_packages != packages:
        raise ValueError("Unexpected or missing package files")

    supplemental_root = release
    supplemental_records = records

    if sstp_release is not None:
        if supplemental:
            raise ValueError("Mixed embedded and independent SSTP sources")
        supplemental_root = sstp_release.resolve(strict=True)
        supplemental, supplemental_records = independent_sstp_assets(
            supplemental_root, arches)

    # Assemble in a sibling temporary directory. Never expose a partial tree.
    with tempfile.TemporaryDirectory(prefix=".feed-", dir=output.parent) as tmp:
        root = Path(tmp) / "feed"
        root.mkdir()

        def copy_checked(name, dest, base=release, manifest=records):
            src = base / name
            if src.is_symlink() or not src.is_file() or name not in manifest:
                raise ValueError(f"Missing or invalid asset: {name}")
            shutil.copyfile(src, dest)
            if digest(dest) != manifest[name]:
                raise ValueError(f"Checksum mismatch: {name}")

        copy_checked("zirgozar.pem", root / "zirgozar.pem")
        for arch in sorted(arches):
            apk = root / "openwrt-25.12" / arch
            ipk = root / "openwrt-24.10" / arch
            apk.mkdir(parents=True)
            ipk.mkdir(parents=True)
            copy_checked(f"zirgozar-{version}.{arch}.apk",
                         apk / f"zirgozar-{version}.apk")
            copy_checked(f"zirgozar_{version}_{arch}.ipk",
                         ipk / f"zirgozar_{version}_{arch}.ipk")
        for name, relative in sorted(supplemental.items()):
            destination = root / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            copy_checked(name, destination, supplemental_root, supplemental_records)

        if output.exists() or output.is_symlink():
            raise ValueError("Output appeared while staging")
        root.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--release", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--arch", required=True, action="append")
    parser.add_argument("--sstp-release", type=Path)
    args = parser.parse_args()
    try:
        stage(args.release, args.output, args.version, args.arch, args.sstp_release)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Feed staging failed: {error}\n")


if __name__ == "__main__":
    main()
