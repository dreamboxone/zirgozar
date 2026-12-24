#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Build SSTP packages using authenticated, architecture-specific SDKs."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
VERSION = "1.0.22-r3"


def build_plan(arch):
    targets = json.loads(
        (ROOT / "sstp-sdk-targets.json").read_text()
    )
    lock = json.loads(
        (ROOT / "sstp-sdk-lock.json").read_text()
    )

    plan = []

    for release, entries in targets.items():
        if arch not in entries:
            raise ValueError(f"Unknown architecture: {arch}")

        target = entries[arch]

        if target is None:
            continue

        entry = lock[release][arch]

        if entry["target"] != target:
            raise ValueError("SDK target mismatch")

        plan.append((release, entry))

    return plan


def build(arch, output, downloads):
    output.mkdir(parents=True, exist_ok=True)

    for release, _ in build_plan(arch):
        print(f"Building SSTP: {release} / {arch}", flush=True)

        archive = Path(subprocess.check_output([
            "python3", str(ROOT / "fetch-sstp-sdk.py"),
            release, arch,
            "--output-dir", str(downloads),
        ], text=True).strip())

        with tempfile.TemporaryDirectory(
            prefix="zgz-sstp-sdk-"
        ) as directory:

            sdk = Path(directory)

            subprocess.run([
                "tar", "-xf", str(archive),
                "-C", str(sdk),
                "--strip-components=1",
            ], check=True)

            subprocess.run([
                "sh", str(ROOT / "build-sstp.sh"),
                str(sdk), arch, "build", release,
            ], check=True)

            packages = sdk / "bin/packages" / arch / "packages"

            if release in ("25.12.6", "25.12.7"):
                source = packages / f"sstp-client-{VERSION}.apk"
                name = f"sstp-client-{VERSION}.{release}.{arch}.apk"
            elif release == "24.10.6":
                source = packages / f"sstp-client_{VERSION}_{arch}.ipk"
                name = f"sstp-client_{VERSION}_{release}_{arch}.ipk"
            else:
                raise ValueError("Unsupported release")

            destination = output / name

            if destination.exists():
                raise ValueError(f"Output already exists: {name}")

            shutil.copyfile(source, destination)

            print(f"Built: {destination}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("arch")
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--downloads", type=Path)

    args = parser.parse_args()

    plan = build_plan(args.arch)

    if args.plan:
        for release, entry in plan:
            print(release, args.arch, entry["target"])
        return

    if not args.output or not args.downloads:
        parser.error("--output and --downloads are required")

    build(args.arch, args.output.resolve(), args.downloads.resolve())


if __name__ == "__main__":
    main()
