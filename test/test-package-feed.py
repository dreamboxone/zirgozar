#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Unit tests for package-feed staging; no production signing keys required."""
import contextlib
import hashlib
import importlib.util
import io
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "stage_package_feed",
    Path(__file__).resolve().parents[1] / "build/stage-package-feed.py",
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class FeedStagingTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.release = self.root / "release"
        self.release.mkdir()
        self.output = self.root / "feed"
        self.version = "5.9.21-r3"
        self.arches = ["x86_64", "arm_cortex-a7_neon-vfpv4"]
        self.names = ["zirgozar.pem"]
        for arch in self.arches:
            self.names += [f"zirgozar-{self.version}.{arch}.apk",
                           f"zirgozar_{self.version}_{arch}.ipk"]
        for name in self.names:
            (self.release / name).write_bytes(name.encode())
        self.write_manifest()

    def write_manifest(self):
        lines = []
        for name in self.names:
            value = hashlib.sha256((self.release / name).read_bytes()).hexdigest()
            lines.append(f"{value}  {name}\n")
        (self.release / "SHA256SUMS").write_text("".join(lines), encoding="utf-8")

    def stage(self):
        MODULE.stage(self.release, self.output, self.version, self.arches)

    def test_layout(self):
        with patch.object(sys, "argv", self.cli_args()):
            MODULE.main()
        self.assertEqual((self.output / "zirgozar.pem").read_bytes(),
                         (self.release / "zirgozar.pem").read_bytes())
        for arch in self.arches:
            apk = self.output / "openwrt-25.12" / arch
            ipk = self.output / "openwrt-24.10" / arch
            self.assertEqual(len(list(apk.iterdir())), 1)
            self.assertEqual(len(list(ipk.iterdir())), 1)
            self.assertEqual((apk / f"zirgozar-{self.version}.apk").read_bytes(),
                             (self.release / f"zirgozar-{self.version}.{arch}.apk").read_bytes())
            self.assertTrue((ipk / f"zirgozar_{self.version}_{arch}.ipk").is_file())

    def test_compatibility_asset_rejected(self):
        name = f"luci-app-zirgozar-{self.version}.apk"
        self.names.append(name)
        (self.release / name).write_bytes(b"obsolete package")
        self.write_manifest()
        with self.assertRaisesRegex(ValueError, "expected matrix"):
            self.stage()
        self.assertFalse(self.output.exists())

    def test_modified_package_rejected(self):
        (self.release / self.names[-1]).write_bytes(b"modified")
        errors = io.StringIO()
        with patch.object(sys, "argv", self.cli_args()), contextlib.redirect_stderr(errors):
            with self.assertRaises(SystemExit) as failure:
                MODULE.main()
        self.assertEqual(failure.exception.code, 1)
        self.assertIn("Feed staging failed: Checksum mismatch", errors.getvalue())
        self.assertFalse(self.output.exists())

    def cli_args(self):
        return ["stage-package-feed.py", "--release", str(self.release),
                "--output", str(self.output), "--version", self.version,
                "--arch", self.arches[0], "--arch", self.arches[1]]

    def test_incomplete_matrix_rejected(self):
        self.arches.pop()
        with self.assertRaisesRegex(ValueError, "expected matrix"):
            self.stage()
        self.assertFalse(self.output.exists())

    def test_missing_package_rejected(self):
        (self.release / self.names[-1]).unlink()
        with self.assertRaises(ValueError):
            self.stage()
        self.assertFalse(self.output.exists())

    def test_duplicate_checksum_rejected(self):
        manifest = self.release / "SHA256SUMS"
        manifest.write_text(manifest.read_text() * 2)
        with self.assertRaisesRegex(ValueError, "duplicate"):
            self.stage()
        self.assertFalse(self.output.exists())

    def test_symlink_rejected(self):
        name = self.names[-1]
        path = self.release / name
        contents = path.read_bytes()
        path.unlink()
        target = self.root / "external"
        target.write_bytes(contents)
        path.symlink_to(target)
        with self.assertRaisesRegex(ValueError, "invalid asset"):
            self.stage()
        self.assertFalse(self.output.exists())

    def prepare_sstp_release(self):
        collector = runpy.run_path(str(
            Path(MODULE.__file__).with_name("collect-sstp.py")
        ))
        expected = collector["expected_assets"]()

        self.arches = list(expected)

        self.names = [
            "zirgozar.pem",
            "sstp-client-1.0.22-r3-source.tar.gz",
        ]

        supplemental = []

        for arch, names in expected.items():
            self.names.extend([
                f"zirgozar-{self.version}.{arch}.apk",
                f"zirgozar_{self.version}_{arch}.ipk",
            ])
            supplemental.extend(sorted(names))

        self.assertEqual(len(supplemental), 79)
        self.names.extend(supplemental)

        for name in self.names:
            (self.release / name).write_bytes(name.encode())

        self.write_manifest()
        return supplemental

    def test_sstp_release_layout(self):
        self.prepare_sstp_release()
        self.stage()

        apk = list(self.output.glob("openwrt-25.12.6/*/*.apk"))
        ipk = list(self.output.glob("openwrt-24.10.6/*/*.ipk"))

        self.assertEqual(len(apk), 25)
        self.assertEqual(len(list(self.output.glob("openwrt-25.12.7/*/*.apk"))), 27)
        self.assertEqual(len(ipk), 27)

        self.assertFalse(list(
            self.output.glob("openwrt-25.12/*/sstp-client*")
        ))
        self.assertFalse(list(
            self.output.glob("openwrt-24.10/*/sstp-client*")
        ))

    def test_incomplete_sstp_release_rejected(self):
        names = self.prepare_sstp_release()
        self.names.remove(names[0])
        (self.release / names[0]).unlink()
        self.write_manifest()

        with self.assertRaisesRegex(ValueError, "expected matrix"):
            self.stage()

        self.assertFalse(self.output.exists())

    def test_modified_sstp_package_rejected(self):
        names = self.prepare_sstp_release()
        (self.release / names[0]).write_bytes(b"modified")

        with self.assertRaisesRegex(ValueError, "Checksum mismatch"):
            self.stage()

        self.assertFalse(self.output.exists())

    def prepare_independent_sstp(self):
        names = self.prepare_sstp_release()
        directory = self.root / "independent-sstp"
        directory.mkdir()

        manifest = self.release / "SHA256SUMS"
        (directory / "SHA256SUMS").write_bytes(manifest.read_bytes())

        for name in names + ["sstp-client-1.0.22-r3-source.tar.gz"]:
            (self.release / name).rename(directory / name)
            self.names.remove(name)

        self.write_manifest()
        return directory, names

    def test_new_release_requires_independent_sstp(self):
        directory, _ = self.prepare_independent_sstp()
        name = "sstp-release.json"
        (self.release / name).write_text('{"fixture":true}')
        self.names.append(name)
        self.write_manifest()

        with self.assertRaisesRegex(ValueError, "source required"):
            self.stage()

        MODULE.stage(self.release, self.output,
                     self.version, self.arches, directory)

        self.assertEqual(len(list(
            self.output.glob("openwrt-25.12.6/*/*.apk"))), 25)
        self.assertEqual(len(list(
            self.output.glob("openwrt-25.12.7/*/*.apk"))), 27)

    def test_independent_sstp_layout(self):
        directory, _ = self.prepare_independent_sstp()

        MODULE.stage(self.release, self.output,
                     self.version, self.arches, directory)

        self.assertEqual(len(list(
            self.output.glob("openwrt-25.12.6/*/*.apk"))), 25)
        self.assertEqual(len(list(
            self.output.glob("openwrt-25.12.7/*/*.apk"))), 27)

        self.assertEqual(len(list(
            self.output.glob("openwrt-24.10.6/*/*.ipk"))), 27)

    def test_independent_sstp_tampering(self):
        directory, names = self.prepare_independent_sstp()
        (directory / names[0]).write_bytes(b"modified")

        with self.assertRaisesRegex(ValueError, "Checksum mismatch"):
            MODULE.stage(self.release, self.output,
                         self.version, self.arches, directory)

        self.assertFalse(self.output.exists())

    def test_independent_sstp_missing_package(self):
        directory, names = self.prepare_independent_sstp()
        (directory / names[0]).unlink()

        with self.assertRaisesRegex(ValueError, "matrix mismatch"):
            MODULE.stage(self.release, self.output,
                         self.version, self.arches, directory)

        self.assertFalse(self.output.exists())

    def test_independent_sstp_modified_source(self):
        directory, _ = self.prepare_independent_sstp()

        (directory / "sstp-client-1.0.22-r3-source.tar.gz").write_bytes(b"modified")

        with self.assertRaisesRegex(ValueError, "Checksum mismatch"):
            MODULE.stage(self.release, self.output,
                         self.version, self.arches, directory)

        self.assertFalse(self.output.exists())

    def test_existing_feed_preserved(self):
        self.output.mkdir()
        sentinel = self.output / "previous"
        sentinel.write_bytes(b"working")
        with self.assertRaisesRegex(ValueError, "must not exist"):
            self.stage()
        self.assertEqual(sentinel.read_bytes(), b"working")


if __name__ == "__main__":
    unittest.main()
