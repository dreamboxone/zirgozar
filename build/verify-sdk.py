#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Select one exact OpenWrt SDK digest and verify the downloaded archive."""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess
import tempfile

OPENWRT_FINGERPRINT = '8A8BC12F46B836C0F9CDB36F1D53D1877742E911'
OPENWRT_KEY = Path(__file__).resolve().parent / 'keys/openwrt-build-signing.asc'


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


def verify_signature(manifest, signature, key=OPENWRT_KEY, fingerprint=OPENWRT_FINGERPRINT):
    """Use only the separately pinned primary key; never import a key from the download."""
    with tempfile.TemporaryDirectory(prefix="zgz-sdk-gpg-") as directory:
        command = ["gpg", "--no-options", "--batch", "--homedir", directory,
                   "--no-auto-key-retrieve"]
        def run(*args):
            result = subprocess.run([*command, *map(str, args)], capture_output=True,
                                    text=True, timeout=30)
            if result.returncode:
                raise ValueError("OpenWrt SDK signature verification failed")
            return result.stdout
        records = run("--with-colons", "--show-keys", key).splitlines()
        primary = []
        waiting = False
        for record in records:
            fields = record.split(":")
            if fields[0] == "pub":
                waiting = True
            elif fields[0] == "fpr" and waiting:
                primary.append(fields[9])
                waiting = False
        if primary != [fingerprint]:
            raise ValueError("OpenWrt signing key fingerprint mismatch")
        run("--import", key)
        status = run("--status-fd", "1", "--verify", signature, manifest)
        signatures = [line.split()[2:] for line in status.splitlines()
                      if line.startswith("[GNUPG:] VALIDSIG ")]
        rejected = {"BADSIG", "ERRSIG", "REVKEYSIG", "EXPKEYSIG", "EXPSIG", "KEYEXPIRED", "SIGEXPIRED"}
        for line in status.splitlines():
            if line.startswith("[GNUPG:] ") and line.split()[1] in rejected:
                raise ValueError("OpenWrt SDK signature is expired, revoked or invalid")
        # VALIDSIG has the signing-key fingerprint, and optionally the
        # primary-key fingerprint at the end for signatures from subkeys.
        if len(signatures) != 1 or len(signatures[0]) < 9:
            raise ValueError("Expected one valid OpenWrt signature")
        signer = signatures[0]
        if (signer[9] if len(signer) > 9 else signer[0]) != fingerprint:
            raise ValueError("OpenWrt SDK signature does not match the pinned key")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("name")
    parser.add_argument("archive", type=Path)
    parser.add_argument("--signature", required=True, type=Path)
    args = parser.parse_args()
    try:
        verify_signature(args.manifest, args.signature)
        digest = verify(args.manifest.read_text(encoding="utf-8"), args.name, args.archive)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"SDK verification failed: {error}\n")
    print(f"{digest}  {args.name}")


if __name__ == "__main__":
    main()
