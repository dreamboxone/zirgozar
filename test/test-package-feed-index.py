#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Validate index metadata against the actual staged files."""
import hashlib
import importlib.util
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "build_package_feed",
    Path(__file__).resolve().parents[1] / "build/build-package-feed.py")
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class IndexTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.version = "5.9.21-r3"
        self.arch = "x86_64"
        self.index = self.directory / "Packages"
        entries = []
        for name, arch in (("zirgozar", self.arch), ("luci-app-zirgozar", "all")):
            filename = f"{name}_{self.version}_{arch}.ipk"
            data = filename.encode()
            (self.directory / filename).write_bytes(data)
            entries.append(
                f"Package: {name}\nVersion: {self.version}\nArchitecture: {arch}\n"
                f"Filename: {filename}\nSize: {len(data)}\n"
                f"SHA256sum: {hashlib.sha256(data).hexdigest()}\n"
                "Description: Test fixture\n")
        self.valid = "\n".join(entries)
        self.index.write_text(self.valid, encoding="utf-8")

    def check(self):
        MODULE.check_ipk_index(self.index, self.directory, self.version, self.arch)

    def test_valid(self):
        self.check()

    def test_dot_prefix(self):
        self.index.write_text(self.valid.replace("Filename: ", "Filename: ./"))
        self.check()

    def test_changed_package(self):
        (self.directory / f"zirgozar_{self.version}_{self.arch}.ipk").write_bytes(b"bad")
        with self.assertRaises(ValueError):
            self.check()

    def test_missing_entry(self):
        self.index.write_text(self.valid.split("\n\n")[0])
        with self.assertRaises(ValueError):
            self.check()

    def test_duplicate_entry(self):
        self.index.write_text(self.valid + "\n" + self.valid)
        with self.assertRaises(ValueError):
            self.check()

    def test_wrong_architecture(self):
        self.index.write_text(self.valid.replace("Architecture: x86_64", "Architecture: all"))
        with self.assertRaises(ValueError):
            self.check()

    def test_path_escape(self):
        self.index.write_text(self.valid.replace("Filename: ", "Filename: ../"))
        with self.assertRaises(ValueError):
            self.check()


if __name__ == "__main__":
    unittest.main()
