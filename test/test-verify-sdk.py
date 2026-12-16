#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import contextlib
import hashlib
import importlib.util
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "verify_sdk", Path(__file__).resolve().parents[1] / "build/verify-sdk.py")
SDK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SDK)
NAME = "openwrt-sdk-test.Linux-x86_64.tar.zst"


class SDKTests(unittest.TestCase):
    def test_cli_requires_authenticated_manifest_and_matching_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            manifest = root / "sha256sums"
            signature = root / "sha256sums.asc"
            archive = root / NAME
            archive.write_bytes(b"fixture")
            digest = hashlib.sha256(b"fixture").hexdigest()
            manifest.write_text(f"{digest}  {NAME}\n", encoding="utf-8")
            argv = ["verify-sdk.py", str(manifest), NAME, str(archive),
                    "--signature", str(signature)]

            with patch.object(sys, "argv", argv), patch.object(SDK, "verify_signature") as verify:
                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    SDK.main()
                verify.assert_called_once_with(manifest, signature)
                self.assertEqual(output.getvalue(), f"{digest}  {NAME}\n")

                archive.write_bytes(b"modified")
                output = io.StringIO()
                errors = io.StringIO()
                with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
                    with self.assertRaises(SystemExit) as failure:
                        SDK.main()
                self.assertEqual(failure.exception.code, 1)
                self.assertIn("SHA-256 mismatch", errors.getvalue())
                self.assertEqual(output.getvalue(), "")

                verify.side_effect = ValueError("untrusted manifest")
                errors = io.StringIO()
                with patch.object(SDK, "verify") as check_archive, contextlib.redirect_stderr(errors):
                    with self.assertRaises(SystemExit) as failure:
                        SDK.main()
                self.assertEqual(failure.exception.code, 1)
                self.assertIn("untrusted manifest", errors.getvalue())
                check_archive.assert_not_called()

    def test_pinned_key_and_signature(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            # Verify the checked-in trust anchor's actual fingerprint.
            record = subprocess.check_output(
                ["gpg", "--no-options", "--batch", "--homedir", directory,
                 "--with-colons", "--show-keys", str(SDK.OPENWRT_KEY)], text=True)
            self.assertIn("fpr:::::::::" + SDK.OPENWRT_FINGERPRINT + ":", record)
            cmd = ["gpg", "--no-options", "--batch", "--homedir", directory]
            subprocess.run([*cmd, "--pinentry-mode", "loopback", "--passphrase", "",
                            "--quick-generate-key", "SDK Fixture <sdk@example.invalid>",
                            "ed25519", "sign", "1d"], check=True, capture_output=True)
            records = subprocess.check_output([*cmd, "--with-colons", "--list-keys"], text=True)
            fingerprint = next(line.split(":")[9] for line in records.splitlines()
                               if line.startswith("fpr:"))
            key, manifest, signature = root / "key.asc", root / "sha256sums", root / "sha256sums.asc"
            key.write_bytes(subprocess.check_output([*cmd, "--armor", "--export", fingerprint]))
            manifest.write_text("test manifest\n")
            subprocess.run([*cmd, "--armor", "--detach-sign", "--output", str(signature),
                            str(manifest)], check=True, capture_output=True)
            SDK.verify_signature(manifest, signature, key, fingerprint)
            with self.assertRaises(ValueError):
                SDK.verify_signature(manifest, signature, key, SDK.OPENWRT_FINGERPRINT)
            with self.assertRaises(ValueError):
                SDK.verify_signature(manifest, signature)
            manifest.write_text("tampered manifest\n")
            with self.assertRaises(ValueError):
                SDK.verify_signature(manifest, signature, key, fingerprint)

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
