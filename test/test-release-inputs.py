#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Offline regression fixtures for release compression and authenticated inputs."""
import base64
import contextlib
import gzip
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zlib

ROOT = Path(__file__).resolve().parents[1]


def module(name, filename):
    spec = importlib.util.spec_from_file_location(name, ROOT / "build" / filename)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


CHUNKS = module("package_chunks", "package-chunks.py")
PSIPHON = module("fetch_psiphon", "fetch-psiphon-entries.py")


def tar_bytes(members):
    output = io.BytesIO()
    with tarfile.open(fileobj=output, mode="w:gz") as archive:
        for name, value in members.items():
            entry = tarfile.TarInfo(name)
            entry.size = len(value)
            entry.mtime = 12345
            archive.addfile(entry, io.BytesIO(value))
    return output.getvalue()


class PackageChunksTests(unittest.TestCase):
    def test_ranges_cover_input_exactly(self):
        data = (b"a" * CHUNKS.MIN_CHUNK + CHUNKS.BOUNDARY +
                b"z" * (CHUNKS.MAX_CHUNK + 3))
        ranges = list(CHUNKS.boundaries(data))
        self.assertEqual(ranges[0], (0, CHUNKS.MIN_CHUNK + 2))
        self.assertEqual(ranges[-1][1], len(data))
        self.assertEqual(b"".join(data[start:end] for start, end in ranges), data)
        self.assertTrue(all(0 < end - start <= CHUNKS.MAX_CHUNK for start, end in ranges))
        self.assertEqual(list(CHUNKS.boundaries(b"")), [])
        self.assertEqual(zlib.decompress(CHUNKS.compress_ranges(data, -15), -15), data)
        self.assertEqual(gzip.decompress(CHUNKS.compress_ranges(data, 31)), data)

    def test_normalize_both_formats_and_index(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            content = (b"payload" * 10000) + CHUNKS.BOUNDARY + b"tail"
            apk = root / "example.apk"
            compressor = zlib.compressobj(6, zlib.DEFLATED, -15)
            apk.write_bytes(b"ADBd" + compressor.compress(content) + compressor.flush())
            data = tar_bytes({"payload": content})
            control = tar_bytes({"control": b"metadata"})
            ipk = root / "example.ipk"
            ipk.write_bytes(tar_bytes({"./debian-binary": b"2.0\n",
                                       "./data.tar.gz": data, "./control.tar.gz": control}))
            CHUNKS.normalize(apk)
            CHUNKS.normalize(ipk)
            self.assertEqual(zlib.decompress(apk.read_bytes()[4:], -15), content)
            with tarfile.open(ipk, "r:gz") as archive:
                self.assertEqual(archive.extractfile("./debian-binary").read(), b"2.0\n")
                self.assertEqual(gzip.decompress(archive.extractfile("./data.tar.gz").read()),
                                 gzip.decompress(data))
                self.assertEqual(archive.extractfile("./control.tar.gz").read(), control)
                self.assertTrue(all(entry.mtime == 0 for entry in archive))
            for path in (apk, ipk):
                original = path.read_bytes()
                index = CHUNKS.index(path)
                self.assertEqual(index["sha256"], hashlib.sha256(original).hexdigest())
                self.assertEqual(index["size"], len(original))
                for offset, size, digest in index["chunks"]:
                    self.assertEqual(hashlib.sha256(original[offset:offset + size]).hexdigest(), digest)
                CHUNKS.normalize(path)
                self.assertEqual(path.read_bytes(), original)
            with patch.object(sys, "argv", ["package-chunks.py", str(root), "--index-only"]):
                CHUNKS.main()
            self.assertEqual(json.loads((root / "example.apk.chunks.json").read_text()), CHUNKS.index(apk))
            marker = root / "unrelated.txt"
            marker.write_bytes(b"untouched")
            snapshots = {path: path.read_bytes() for path in (apk, ipk)}
            with patch.object(sys, "argv", ["package-chunks.py", str(root)]):
                CHUNKS.main()
            for path, before in snapshots.items():
                self.assertEqual(path.read_bytes(), before)
                self.assertEqual(json.loads(path.with_name(path.name + ".chunks.json").read_text()),
                                 CHUNKS.index(path))
            self.assertEqual(marker.read_bytes(), b"untouched")
            self.assertFalse(marker.with_name(marker.name + ".chunks.json").exists())
            with patch.object(sys, "argv", ["package-chunks.py", str(root), "--wrong"]):
                with self.assertRaises(SystemExit):
                    CHUNKS.main()
            apk.write_bytes(b"bad")
            with self.assertRaises(ValueError):
                CHUNKS.normalize(apk)
            apk.write_bytes(b"")
            with self.assertRaises(ValueError):
                CHUNKS.index(apk)

    def test_ipk_rejects_nonregular_outer_entry(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "unsafe.ipk"
            with tarfile.open(path, "w:gz") as archive:
                entry = tarfile.TarInfo("link")
                entry.type = tarfile.SYMTYPE
                entry.linkname = "/outside"
                archive.addfile(entry)
            before = path.read_bytes()
            with self.assertRaises(ValueError):
                CHUNKS.normalize(path)
            self.assertEqual(path.read_bytes(), before)


class PsiphonTests(unittest.TestCase):
    def test_real_signature_and_rejection(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            private = root / "fixture.pem"
            subprocess.run(["openssl", "genpkey", "-quiet", "-algorithm", "RSA",
                            "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(private)], check=True)
            public = subprocess.check_output(["openssl", "pkey", "-in", str(private),
                                              "-pubout", "-outform", "DER"])
            key = base64.b64encode(public).decode()
            data = "\n".join(f"synthetic-entry-{n}" for n in range(50)) + "\n"
            entries = root / "input"
            entries.write_text(data)
            signature = subprocess.check_output(["openssl", "dgst", "-sha256", "-sign",
                                                  str(private), str(entries)])
            envelope = dict(data=data, signingPublicKeyDigest=base64.b64encode(
                hashlib.sha256(key.encode()).digest()).decode(),
                signature=base64.b64encode(signature).decode())

            def packed(**overrides):
                return zlib.compress(json.dumps(envelope | overrides).encode())

            output = root / "verified"
            with patch.object(PSIPHON, "SIGNING_KEY", key):
                self.assertEqual(PSIPHON.verify_list(packed(), output), 50)
                self.assertEqual(output.read_text(), data)
                # Mock only the download. Signature verification and atomic replacement
                # still use the real implementation and the temporary fixture key.
                with patch.object(sys, "argv", ["fetch-psiphon-entries.py", str(output)]):
                    with patch.object(PSIPHON.urllib.request, "urlopen", return_value=io.BytesIO(packed())) as download:
                        stdout = io.StringIO()
                        with contextlib.redirect_stdout(stdout):
                            PSIPHON.main()
                        download.assert_called_once_with(PSIPHON.LIST_URL, timeout=30)
                        self.assertEqual(stdout.getvalue(), "Verified 50 Psiphon server entries\n")
                    with patch.object(PSIPHON, "DOWNLOAD_LIMIT", 4), patch.object(
                            PSIPHON.urllib.request, "urlopen", return_value=io.BytesIO(b"12345")):
                        with self.assertRaisesRegex(SystemExit, "exceeds the size limit"):
                            PSIPHON.main()
                    self.assertEqual(output.read_text(), data)
                    with patch.object(PSIPHON.urllib.request, "urlopen", side_effect=OSError("offline")):
                        with self.assertRaisesRegex(OSError, "offline"):
                            PSIPHON.main()
                    self.assertEqual(output.read_text(), data)
                for invalid in (packed()[:-2], packed() + b"trailing",
                                packed(signingPublicKeyDigest=base64.b64encode(b"wrong").decode()),
                                packed(data="one"), packed(signature="!")):
                    with self.assertRaises((ValueError, zlib.error)):
                        PSIPHON.verify_list(invalid, output)
                    self.assertEqual(output.read_text(), data)
                with self.assertRaises(subprocess.CalledProcessError):
                    PSIPHON.verify_list(packed(data=data.replace("entry", "tampered")), output)
                self.assertEqual(output.read_text(), data)
                with patch.object(sys, "argv", ["fetch-psiphon-entries.py"]):
                    with self.assertRaises(SystemExit):
                        PSIPHON.main()


if __name__ == "__main__":
    unittest.main()
