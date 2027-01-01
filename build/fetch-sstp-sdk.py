#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Retrieve the authenticated OpenWrt SDK for an SSTP build."""

import argparse
import json
from pathlib import Path
import re
import runpy
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parent
VERIFIER = runpy.run_path(str(ROOT / "verify-sdk.py"))


def fetch(url, destination):
    alternate = None
    prefix = "https://downloads.openwrt.org/releases/"
    if url.startswith(prefix):
        alternate = "https://mirror.math.princeton.edu/pub/openwrt/releases/" + url[len(prefix):]
    for attempt in range(12):
        source = alternate if alternate and attempt >= 4 else url
        result = subprocess.run([
            "curl", "-q", "-fsSL",
            "--proto", "=https",
            "--proto-redir", "=https",
            "--tlsv1.2",
            "--http1.1",
            "--continue-at", "-",
            "--connect-timeout", "20",
            "--max-time", "180",
            "-o", str(destination),
            source,
        ], check=False, timeout=240)
        if result.returncode == 0:
            return
        if result.returncode in (22, 33) and destination.exists():
            # A range-unaware mirror may reject resumption or return HTTP 416.
            destination.unlink(missing_ok=True)
        if attempt < 11:
            time.sleep(5)
    raise subprocess.CalledProcessError(result.returncode, result.args)


def select_sdk(manifest, release, target):
    prefix = f"openwrt-sdk-{release}-{target.replace('/', '-')}_gcc-"

    pattern = re.compile(
        re.escape(prefix)
        + r"[A-Za-z0-9._+-]+\.Linux-x86_64\.tar\.(?:xz|zst)"
    )

    names = []

    for line in manifest.splitlines():
        match = re.fullmatch(r"[a-fA-F0-9]{64} [ *](.+)", line)
        if match and pattern.fullmatch(match[1]):
            names.append(match[1])

    if len(names) != 1:
        raise ValueError("Expected exactly one matching SDK")

    return names[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release", choices=("25.12.6", "25.12.7", "24.10.6"))
    parser.add_argument("arch")

    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--metadata-only", action="store_true")
    mode.add_argument("--output-dir", type=Path)

    args = parser.parse_args()

    try:
        targets = json.loads(
            (ROOT / "sstp-sdk-targets.json").read_text()
        )

        target = targets[args.release].get(args.arch)

        if not target:
            raise ValueError("No supported official SDK for this architecture")

        if not re.fullmatch(r"[a-z0-9_-]+/[a-z0-9_-]+", target):
            raise ValueError("Invalid SDK target")

        lock = json.loads(
            (ROOT / "sstp-sdk-lock.json").read_text()
        )

        entry = lock.get(args.release, {}).get(args.arch)

        if not entry or entry.get("target") != target:
            raise ValueError("Missing or incompatible SDK lock entry")

        base = (
            "https://downloads.openwrt.org/releases/"
            f"{args.release}/targets/{target}"
        )

        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)

            manifest = work / "sha256sums"
            signature = work / "sha256sums.asc"

            fetch(base + "/sha256sums", manifest)
            fetch(base + "/sha256sums.asc", signature)

            VERIFIER["verify_signature"](manifest, signature)

            contents = manifest.read_text(encoding="utf-8")
            name = select_sdk(contents, args.release, target)
            digest = VERIFIER["expected_digest"](contents, name)

            if name != entry.get("filename"):
                raise ValueError("SDK filename differs from lock file")

            if digest != entry.get("sha256"):
                raise ValueError("SDK checksum differs from lock file")

            if args.metadata_only:
                print(f"{digest}  {name}")
                return

            output = args.output_dir.resolve()
            output.mkdir(parents=True, exist_ok=True)
            archive = output / name

            if archive.is_file() and not archive.is_symlink():
                try:
                    VERIFIER["verify"](contents, name, archive)
                except ValueError:
                    pass
                else:
                    print(archive)
                    return

            with tempfile.TemporaryDirectory(dir=output) as temp:
                candidate = Path(temp) / name

                fetch(base + "/" + name, candidate)

                VERIFIER["verify"](contents, name, candidate)

                candidate.replace(archive)

            print(archive)

    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"SDK retrieval failed: {error}\n")


if __name__ == "__main__":
    main()
