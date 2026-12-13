#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Validate index metadata against the actual staged files."""
import hashlib
import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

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

 
class ApkRetrievalTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.directory = self.work / "repository"
        self.directory.mkdir()
        self.index = self.directory / "packages.adb"
        self.index.touch()
        self.arch = "x86_64"
        self.names = ("zirgozar-1.0.0-r1.apk", "luci-app-zirgozar-1.0.0-r1.apk")
        for name in self.names:
            (self.directory / name).write_bytes(name.encode())

    def check(self, mode):
        def fake_run(*args, **kwargs):
            if "fetch" in args:
                output = args[args.index("--output") + 1]
                for name in self.names:
                    if mode == "missing" and name == self.names[0]:
                        continue
                    data = (self.directory / name).read_bytes()
                    (output / name).write_bytes(b"modified" if mode == "changed" else data)
                if mode == "extra":
                    (output / "unexpected.apk").touch()
        with patch.object(MODULE, "run", side_effect=fake_run) as mock:
            MODULE.check_apk_downloads(Path("/fixture/apk"), self.work / "root",
                                       self.index, self.directory, self.work / "keys",
                                       self.arch, self.work)
            self.assertEqual(mock.call_count, 4)
            self.assertIn("add", mock.call_args_list[0].args)
            self.assertIn("--initdb", mock.call_args_list[0].args)
            self.assertIn("update", mock.call_args_list[1].args)
            self.assertNotIn("--initdb", mock.call_args_list[1].args)
            self.assertIn("fetch", mock.call_args_list[2].args)
            self.assertIn("verify", mock.call_args_list[3].args)

    def test_exact_files(self):
        self.check("valid")

    def test_missing_package(self):
        with self.assertRaisesRegex(ValueError, "incorrect packages"):
            self.check("missing")

    def test_changed_package(self):
        with self.assertRaisesRegex(ValueError, "incorrect packages"):
            self.check("changed")

    def test_unexpected_package(self):
        with self.assertRaisesRegex(ValueError, "incorrect packages"):
            self.check("extra")


if __name__ == "__main__":
    unittest.main()
