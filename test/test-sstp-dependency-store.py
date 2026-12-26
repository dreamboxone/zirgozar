#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Offline verification fixtures for the SSTP dependency store."""

import hashlib
import importlib.util
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1] / "build"
spec = importlib.util.spec_from_file_location("store", ROOT / "sstp-dependency-store.py")
STORE = importlib.util.module_from_spec(spec)
spec.loader.exec_module(STORE)
COLLECT = runpy.run_path(str(ROOT / "collect-sstp.py"))
TAG = "v-sstp-1.0.22-r3-matrix3"
COMMIT = "a" * 40


class StoreTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.packages = sorted(set().union(*COLLECT["expected_assets"]().values()))
        names = self.packages + ["sstp-client-1.0.22-r3-source.tar.gz", "sstp-client.cdx.json"]
        for name in names:
            (self.root / name).write_bytes(name.encode())
        self.manifest = self.root / "SHA256SUMS"
        self.manifest.write_text("".join(
            hashlib.sha256((self.root / name).read_bytes()).hexdigest() + "  " + name + "\n"
            for name in names))
        self.digest = hashlib.sha256(self.manifest.read_bytes()).hexdigest()
        for name in STORE.PROOFS:
            (self.root / name).write_text("{}\n")

    def verify(self):
        return STORE.verify(self.root, TAG, COMMIT, self.digest)

    def test_valid_snapshot_and_provenance_binding(self):
        with patch.object(STORE, "run") as run:
            names = self.verify()
            args = run.call_args.args
            self.assertIn("--source-ref", args)
            self.assertIn("refs/tags/" + TAG, args)
            self.assertIn(COMMIT, args)
            self.assertIn(STORE.WORKFLOW, args)
            self.assertEqual(len(names), len(self.packages) + 5)

    def test_wrong_manifest_rejected_before_attestation(self):
        self.manifest.write_text("bad")
        with patch.object(STORE, "run") as run:
            with self.assertRaisesRegex(ValueError, "manifest checksum"):
                self.verify()
            run.assert_not_called()

    def test_corrupted_package_rejected(self):
        (self.root / self.packages[0]).write_bytes(b"changed")
        with patch.object(STORE, "run"):
            with self.assertRaisesRegex(ValueError, "checksum mismatch"):
                self.verify()

    def test_missing_and_unexpected_files_rejected(self):
        path = self.root / self.packages[0]
        path.unlink()
        with patch.object(STORE, "run"):
            with self.assertRaisesRegex(ValueError, "inventory mismatch"):
                self.verify()
        path.write_bytes(path.name.encode())
        (self.root / "unexpected").write_bytes(b"x")
        with patch.object(STORE, "run"):
            with self.assertRaisesRegex(ValueError, "inventory mismatch"):
                self.verify()

    def test_symlink_rejected(self):
        path = self.root / self.packages[0]
        path.unlink()
        path.symlink_to(self.manifest)
        with patch.object(STORE, "run"):
            with self.assertRaisesRegex(ValueError, "Invalid SSTP dependency file"):
                self.verify()

    def test_component_namespace(self):
        self.assertEqual(STORE.branch(TAG), "deps/sstp/" + TAG)
        for value in ("v5.10.4-r1", "../master", "v-sstp-1.0.22-r3/other"):
            with self.assertRaises(ValueError):
                STORE.branch(value)


if __name__ == "__main__":
    unittest.main()
