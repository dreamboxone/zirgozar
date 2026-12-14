#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest

SPEC = importlib.util.spec_from_file_location(
    "verify_sdk", Path(__file__).resolve().parents[1] / "build/verify-sdk.py")
SDK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SDK)
NAME = "openwrt-sdk-test.Linux-x86_64.tar.zst"


class SDKTests(unittest.TestCase):
    def test_exact_name_and_integrity(self):
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "sdk.tar"
            archive.write_bytes(b"fixture")
            digest = hashlib.sha256(b"fixture").hexdigest()
            manifest = f"{digest}  {NAME}\n"
            self.assertEqual(SDK.verify(manifest, NAME, archive), digest)
            self.assertEqual(SDK.verify(f"{digest} *{NAME}\n", NAME, archive), digest)
            for invalid in ("", manifest * 2, f"{digest}  prefix-{NAME}\n",
                            f"{digest}  {NAME}.other\n", f"bad  {NAME}\n"):
                with self.assertRaises(ValueError):
                    SDK.verify(invalid, NAME, archive)
            with self.assertRaises(ValueError):
                SDK.verify(manifest, "../" + NAME, archive)
            archive.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                SDK.verify(manifest, NAME, archive)


if __name__ == "__main__":
    unittest.main()
