#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Select one exact OpenWrt SDK digest and verify the downloaded archive."""
import argparse
import hashlib
from pathlib import Path
import re


def expected_digest(manifest, name):
    if not re.fullmatch(r"openwrt-sdk-[A-Za-z0-9._+-]+\.Linux-x86_64\.tar\.(xz|zst)", name):
        raise ValueError("Invalid SDK filename")
    matches = []
    for line in manifest.splitlines():
        # GNU sha256sum format: two spaces, or space and binary marker.
        match = re.fullmatch(r"([0-9a-fA-F]{64}) [ *](.+)", line)
        if match and match[2] == name:
            matches.append(match[1].lower())
    if len(matches) != 1:
        raise ValueError("Expected exactly one SDK checksum")
    return matches[0]


def verify(manifest, name, archive):
    expected = expected_digest(manifest, name)
    digest = hashlib.sha256()
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != expected:
        raise ValueError("OpenWrt SDK SHA-256 mismatch")
    return expected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("name")
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    try:
        digest = verify(args.manifest.read_text(encoding="utf-8"), args.name, args.archive)
    except (OSError, ValueError) as error:
        parser.exit(1, f"SDK verification failed: {error}\n")
    print(f"{digest}  {args.name}")


if __name__ == "__main__":
    main()
