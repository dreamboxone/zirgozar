#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Package the SDK APK tool with its required host runtime."""

import argparse
import re
import shutil
import subprocess
import tarfile
import tempfile
from pathlib import Path


def needed(path):
    output = subprocess.check_output(
        ["readelf", "-d", str(path)],
        text=True,
    )
    return re.findall(
        r"\(NEEDED\).*?\[([^\]]+)\]",
        output,
    )


def bundle(host, output):
    host = host.resolve(strict=True)
    lib = (host / "lib").resolve(strict=True)
    output = output.resolve()

    with tempfile.TemporaryDirectory() as work:
        root = Path(work)

        (root / "bin").mkdir()
        (root / "lib").mkdir()

        for name in ("apk", ".apk.bin"):
            source = host / "bin" / name
            assert source.is_file(), source
            shutil.copy2(source, root / "bin" / name)

        pending = [
            "ld-linux-x86-64.so.2",
            "runas.so",
            *needed(host / "bin" / ".apk.bin"),
        ]

        copied = set()

        while pending:
            name = pending.pop()

            if name in copied:
                continue

            if (
                Path(name).name != name
                or name in ("", ".", "..")
            ):
                raise ValueError(f"Invalid library name: {name}")

            source = lib / name
            real = source.resolve(strict=True)

            if not real.is_relative_to(lib):
                raise ValueError(f"Library escapes SDK: {source}")

            if not real.is_file():
                raise ValueError(f"Invalid library: {source}")

            shutil.copy2(real, root / "lib" / name)

            copied.add(name)
            pending.extend(needed(real))

        output.parent.mkdir(parents=True, exist_ok=True)

        with tarfile.open(output, "w:gz") as archive:
            archive.add(root / "bin", arcname="bin")
            archive.add(root / "lib", arcname="lib")

        print("Bundled runtime libraries:")
        for name in sorted(copied):
            print(name)

        print(f"Archive: {output}")
        print(f"Bytes: {output.stat().st_size}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sdk_host", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    bundle(args.sdk_host, args.output)
