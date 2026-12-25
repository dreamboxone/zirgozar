#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Validate complete bundle identity and reject unexpected input types."""
import runpy
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

builder = runpy.run_path(str(Path(__file__).resolve().parents[1] /
                              "build/build-complete-apk.py"))


class BundleIdentity(unittest.TestCase):
    def inputs(self, **overrides):
        values = dict(version="5.10.2-r4", release="25.12.7",
                      target="ipq40xx/chromium", arch="arm_cortex-a7_neon-vfpv4",
                      kernel="6.12.122-1-82c6f194f8470c4affe052043c255a90")
        values.update(overrides)
        return SimpleNamespace(**values)

    def test_exact_kernel_version(self):
        self.assertEqual(builder['identity'](self.inputs()),
                         "6.12.122~82c6f194f8470c4affe052043c255a90-r1")

    def test_reject_unsafe_or_unsupported_identity(self):
        for field, value in (("target", "ipq40xx/../chromium"),
                             ("arch", "../../x86_64"), ("kernel", "6.12.122"),
                             ("version", "latest"), ("release", "SNAPSHOT"),
                             ("release", "24.10.6")):
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                builder['identity'](self.inputs(**{field: value}))

    def test_support_inventory(self):
        valid = 'iptables-mod-conntrack-extra\niptables-mod-tproxy\nliblz4-1\n'
        self.assertEqual(builder['support_names'](valid)[-1], 'liblz4-1')
        for invalid in (valid + 'openvpn-openssl\n', valid + '--allow-untrusted\n',
                        valid + 'liblz4-1\n', 'liblz4-1\n'):
            with self.assertRaises(ValueError):
                builder['support_names'](invalid)
        self.assertTrue(builder['is_core_archive']('openvpn-openssl-2.7.10-r1.apk'))
        self.assertTrue(builder['is_core_archive']('haproxy-3.2.28-r1.apk'))
        self.assertFalse(builder['is_core_archive']('liblz4-1-1.10.0-r1.apk'))

    def test_reject_symlink(self):
        with tempfile.TemporaryDirectory() as work:
            directory = Path(work)
            (directory / 'regular.apk').write_bytes(b'package')
            builder['files_only'](directory)
            (directory / 'link.apk').symlink_to('regular.apk')
            with self.assertRaises(ValueError):
                builder['files_only'](directory)




class ApkRuntimeTests(__import__("unittest").TestCase):
    def setUp(self):
        import runpy
        import tempfile
        from pathlib import Path
        from unittest.mock import patch

        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)

        self.root = Path(temp.name)
        self.host = self.root / "host"
        self.output = self.root / "runtime.tar.gz"
        self.script = (
            Path(__file__).resolve().parents[1]
            / "build" / "bundle-apk-runtime.py"
        )

        self.module = runpy.run_path(str(self.script))
        self.bundle = self.module["bundle"]

        (self.host / "bin").mkdir(parents=True)
        (self.host / "lib").mkdir()

        for name in ("apk", ".apk.bin"):
            path = self.host / "bin" / name
            path.write_bytes(b"executable fixture")
            path.chmod(0o755)

        for name in (
            "ld-linux-x86-64.so.2",
            "runas.so",
            "libc.so.6",
            "libdep.so.1",
            "libLLVM.so.21.1",
        ):
            path = self.host / "lib" / name
            path.write_bytes(b"library fixture")
            path.chmod(0o755)

        (self.host / "lib" / "libdep.so").symlink_to(
            "libdep.so.1"
        )

        self.dependencies = {
            ".apk.bin": ["libdep.so", "libc.so.6"],
            "runas.so": ["libc.so.6"],
            "libdep.so.1": ["libc.so.6"],
        }

        def readelf(args, **kwargs):
            self.assertEqual(args[:2], ["readelf", "-d"])
            self.assertTrue(kwargs["text"])
            name = Path(args[-1]).name
            return "\\n".join(
                f"0x0001 (NEEDED) Shared library: [{dep}]"
                for dep in self.dependencies.get(name, [])
            )

        patcher = patch(
            "subprocess.check_output",
            side_effect=readelf,
        )
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_portable_runtime_archive(self):
        import tarfile

        self.bundle(self.host, self.output)

        self.assertTrue(self.output.is_file())

        with tarfile.open(self.output, "r:gz") as archive:
            names = set(archive.getnames())

            for name in (
                "bin/apk",
                "bin/.apk.bin",
                "lib/ld-linux-x86-64.so.2",
                "lib/runas.so",
                "lib/libc.so.6",
                "lib/libdep.so",
            ):
                self.assertIn(name, names)

            self.assertNotIn(
                "lib/libLLVM.so.21.1", names
            )

            self.assertEqual(
                archive.getmember("bin/apk").mode & 0o111,
                0o111,
            )

            self.assertEqual(
                archive.getmember("bin/.apk.bin").mode & 0o111,
                0o111,
            )

            self.assertTrue(
                archive.getmember("lib/libdep.so").isfile()
            )

    def test_portable_ipk_runtime_archive(self):
        import tarfile

        for name in ("usign", ".usign.bin", "mkhash", ".mkhash.bin"):
            path = self.host / "bin" / name
            path.write_bytes(b"executable fixture")
            path.chmod(0o755)
        self.dependencies[".usign.bin"] = ["libdep.so"]
        self.dependencies[".mkhash.bin"] = ["libc.so.6"]
        self.bundle(self.host, self.output, ("usign", "mkhash"))
        with tarfile.open(self.output, "r:gz") as archive:
            names = set(archive.getnames())
            for name in ("bin/usign", "bin/.usign.bin", "bin/mkhash",
                         "bin/.mkhash.bin", "lib/ld-linux-x86-64.so.2",
                         "lib/runas.so", "lib/libc.so.6", "lib/libdep.so"):
                self.assertIn(name, names)
                self.assertTrue(archive.getmember(name).isfile())
                self.assertTrue(archive.getmember(name).mode & 0o111)
            self.assertNotIn("bin/apk", names)
            self.assertNotIn("lib/libLLVM.so.21.1", names)
        (self.host / "bin" / ".mkhash.bin").unlink()
        with self.assertRaises(AssertionError):
            self.bundle(self.host, self.output, ("usign", "mkhash"))
        # Also support a directly executable ELF tool in the SDK.
        (self.host / "bin" / "mkhash").write_bytes(b"\x7fELFfixture")
        self.dependencies["mkhash"] = ["libc.so.6"]
        self.bundle(self.host, self.output, ("usign", "mkhash"))
        with tarfile.open(self.output, "r:gz") as archive:
            self.assertIn("bin/mkhash", archive.getnames())
            self.assertNotIn("bin/.mkhash.bin", archive.getnames())

    def test_reject_invalid_library_name(self):
        for name in ("../escape.so", "/tmp/escape.so", ".."):
            with self.subTest(name=name):
                self.dependencies[".apk.bin"] = [name]

                with self.assertRaisesRegex(
                    ValueError, "Invalid library name"
                ):
                    self.bundle(self.host, self.output)

    def test_reject_library_outside_sdk(self):
        outside = self.root / "outside.so"
        outside.write_bytes(b"outside fixture")

        (self.host / "lib" / "escape.so").symlink_to(
            outside
        )

        self.dependencies[".apk.bin"] = ["escape.so"]

        with self.assertRaisesRegex(
            ValueError, "Library escapes SDK"
        ):
            self.bundle(self.host, self.output)

    def test_reject_non_file_library(self):
        (self.host / "lib" / "directory.so").mkdir()

        self.dependencies[".apk.bin"] = ["directory.so"]

        with self.assertRaisesRegex(
            ValueError, "Invalid library"
        ):
            self.bundle(self.host, self.output)

    def test_reject_missing_library(self):
        self.dependencies[".apk.bin"] = ["missing.so"]

        with self.assertRaises(FileNotFoundError):
            self.bundle(self.host, self.output)

    def test_reject_missing_executable(self):
        (self.host / "bin" / ".apk.bin").unlink()

        with self.assertRaises(AssertionError):
            self.bundle(self.host, self.output)

    def test_command_line_interface(self):
        import runpy
        import sys
        from unittest.mock import patch

        with patch.object(
            sys,
            "argv",
            [
                str(self.script),
                str(self.host),
                str(self.output),
            ],
        ):
            runpy.run_path(
                str(self.script),
                run_name="__main__",
            )

        self.assertTrue(self.output.is_file())


if __name__ == '__main__':
    unittest.main()
