#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Collect exactly the expected SSTP release artifacts."""

import argparse
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent
VERSION = "1.0.22-r3"


def expected_assets():
    targets = json.loads(
        (ROOT / "sstp-sdk-targets.json").read_text()
    )
    arches = json.loads(
        (ROOT / "ci-architectures.json").read_text()
    )

    result = {arch: set() for arch in arches}

    for release, entries in targets.items():
        if set(entries) != set(arches):
            raise ValueError("SSTP architecture manifest mismatch")

        for arch, target in entries.items():
            if target is None:
                continue

            if release in ("25.12.6", "25.12.7"):
                name = f"sstp-client-{VERSION}.{release}.{arch}.apk"
            elif release == "24.10.6":
                name = f"sstp-client_{VERSION}_{release}_{arch}.ipk"
            else:
                raise ValueError("Unsupported OpenWrt release")

            result[arch].add(name)

    return result


def collect(artifacts, output):
    expected = expected_assets()
    pending = []

    for arch, names in expected.items():
        directory = artifacts / f"zirgozar-packages-{arch}"
        source = directory / "sstp"

        if not directory.is_dir() or directory.is_symlink():
            raise ValueError(f"Missing architecture artifact: {arch}")

        if source.is_symlink():
            raise ValueError(f"Invalid SSTP directory: {arch}")

        actual = set()

        if source.exists():
            if not source.is_dir():
                raise ValueError(f"Invalid SSTP artifact: {arch}")

            for path in source.iterdir():
                if path.is_symlink() or not path.is_file():
                    raise ValueError(f"Invalid artifact: {path}")

                actual.add(path.name)

        if actual != names:
            raise ValueError(
                f"{arch}: missing={names - actual}; "
                f"unexpected={actual - names}"
            )

        for name in sorted(names):
            src = source / name
            dst = output / name

            if not src.stat().st_size:
                raise ValueError(f"Empty package: {name}")

            if dst.exists() or dst.is_symlink():
                raise ValueError(f"Duplicate package: {name}")

            pending.append((src, dst))

    # Validate the entire matrix before copying any package.
    for src, dst in pending:
        shutil.copyfile(src, dst)

    print(f"Collected {len(pending)} SSTP packages")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    collect(args.artifacts, args.output)
