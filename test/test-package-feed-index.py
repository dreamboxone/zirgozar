#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Validate index metadata against the actual staged files."""
import argparse
import contextlib
import gzip
import hashlib
import json
import runpy
import io
import importlib.util
import subprocess
import sys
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
        for name, arch in (("zirgozar", self.arch),):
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

    def test_sstp_index_identity(self):
        old = self.directory / f"zirgozar_{self.version}_{self.arch}.ipk"
        data = old.read_bytes()
        old.unlink()

        name = f"sstp-client_1.0.22-r3_{self.arch}.ipk"
        (self.directory / name).write_bytes(data)

        text = self.valid.replace("zirgozar", "sstp-client")
        text = text.replace(self.version, "1.0.22-r3")
        self.index.write_text(text)

        MODULE.check_ipk_index(
            self.index, self.directory,
            "1.0.22-r3", self.arch, "sstp-client",
        )

        with self.assertRaises(ValueError):
            MODULE.check_ipk_index(
                self.index, self.directory,
                "1.0.22-r3", self.arch, "zirgozar",
            )

        self.index.write_text(text.replace(
            "Version: 1.0.22-r3", "Version: 1.0.22-r2"
        ))

        with self.assertRaises(ValueError):
            MODULE.check_ipk_index(
                self.index, self.directory,
                "1.0.22-r3", self.arch, "sstp-client",
            )

    def test_dot_prefix(self):
        self.index.write_text(self.valid.replace("Filename: ", "Filename: ./"))
        self.check()

    def test_changed_package(self):
        (self.directory / f"zirgozar_{self.version}_{self.arch}.ipk").write_bytes(b"bad")
        with self.assertRaises(ValueError):
            self.check()

    def test_missing_entry(self):
        self.index.write_text("")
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
        self.names = ("zirgozar-1.0.0-r1.apk",)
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



class BuildOrchestrationTest(unittest.TestCase):
    """Use real staging, hashing and publication; simulate only external tools."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.release = self.root / "release"
        self.release.mkdir()
        self.version = "1.0.0-r1"
        self.arch = "x86_64"
        self.output = self.root / "feed"
        self.args = argparse.Namespace(release=self.release, output=self.output,
                                       version=self.version, arch=[self.arch])
        for name in ("apk", "usign", "ipkg_index", "apk_key", "apk_public_key",
                     "ipk_key", "ipk_public_key"):
            path = self.root / name
            path.write_bytes(name.encode())
            setattr(self.args, name, path)
        (self.release / "zirgozar.pem").write_bytes(self.args.apk_public_key.read_bytes())
        for name in (f"zirgozar-{self.version}.{self.arch}.apk",
                     f"zirgozar_{self.version}_{self.arch}.ipk"):
            (self.release / name).write_bytes(name.encode())
        self.manifest = self.release / "SHA256SUMS"
        self.manifest.write_text("".join(
            f"{MODULE.STAGING.digest(p)}  {p.name}\n" for p in sorted(self.release.iterdir())))
        self.calls = []
        self.failure = ""
        self.mkhash = self.root / "mkhash"
        self.mkhash.touch()

    def external(self, *args, cwd=None, stdout=None):
        self.calls.append(args)
        if args[:2] == ("gh", "attestation"):
            if self.failure == "attestation":
                raise subprocess.CalledProcessError(1, ["gh"])
            self.assertEqual(args[2], "verify")
            if "--bundle" in args:
                if self.failure == "sstp-attestation":
                    raise subprocess.CalledProcessError(1, ["gh"])
                self.assertEqual(
                    args[args.index("--source-digest") + 1],
                    self.pin["commit"],
                )
                self.assertEqual(
                    args[args.index("--source-ref") + 1],
                    "refs/tags/" + self.pin["tag"],
                )
                self.assertEqual(
                    args[args.index("--signer-workflow") + 1],
                    self.pin["signer_workflow"],
                )
            else:
                self.assertEqual(
                    args[-1],
                    "dreamboxone/zirgozar/.github/workflows/release.yml",
                )
        elif args[:2] == ("openssl", "pkey"):
            Path(args[-1]).write_bytes(b"wrong" if self.failure == "derived-key"
                                       else self.args.apk_public_key.read_bytes())
        elif "mkndx" in args:
            self.assertIn("--sign-key", args)
            self.assertEqual(args[args.index("--sign-key") + 1], self.args.apk_key)
            if self.failure != "missing-index":
                (cwd / "packages.adb").write_bytes(b"simulated native index")
        elif "fetch" in args:
            dest = args[args.index("--output") + 1]
            repo = Path(args[args.index("--repository") + 1].removeprefix("file://")).parent
            for package in repo.glob("*.apk"):
                (dest / package.name).write_bytes(package.read_bytes())
        elif args[0] == "env":
            entries = []
            for package in sorted(cwd.glob("*.ipk")):
                filename = package.name
                name, version, arch = package.stem.split("_", 2)
                entries.append(f"Package: {name}\nVersion: {version}\nArchitecture: {arch}\n"
                               f"Filename: {filename}\nSize: {package.stat().st_size}\n"
                               f"SHA256sum: {MODULE.STAGING.digest(package)}\n")
            index = "\n".join(entries)
            # Exercise the actual OpenWrt padding rule with valid extra metadata.
            index += "Description: " + "x" * ((110 - 64 - len(index) - len("Description: \n")) % 128) + "\n"
            stdout.write(index.encode())
        elif "-S" in args:
            Path(args[args.index("-x") + 1]).write_bytes(b"simulated signature")
        elif "-V" in args:
            if self.failure == "signature":
                raise subprocess.CalledProcessError(1, ["usign"])
            self.assertEqual(args[args.index("-p") + 1], self.args.ipk_public_key)
            if self.failure == "race":
                self.output.mkdir()
                (self.output / "sentinel").write_bytes(b"existing")
        elif "verify" in args or "add" in args or "update" in args:
            self.assertNotIn("--allow-untrusted", args)
        else:
            self.fail(f"unexpected external command: {args}")

    def build(self):
        with patch.object(MODULE.shutil, "which", return_value=str(self.mkhash)), \
                patch.object(MODULE, "run", side_effect=self.external):
            MODULE.build(self.args)

    def test_build_and_publish(self):
        before = {p.name: p.read_bytes() for p in self.release.iterdir()}
        self.build()
        self.assertEqual(before, {p.name: p.read_bytes() for p in self.release.iterdir()})
        self.assertEqual((self.output / "zirgozar-usign.pub").read_bytes(),
                         self.args.ipk_public_key.read_bytes())
        ipk = self.output / "openwrt-24.10" / self.arch
        apk = self.output / "openwrt-25.12" / self.arch
        index = (ipk / "Packages").read_bytes()
        self.assertTrue(index.endswith(b"\n\n\n"))
        self.assertEqual(gzip.decompress((ipk / "Packages.gz").read_bytes()), index)
        self.assertTrue((ipk / "Packages.sig").is_file())
        self.assertTrue((apk / "packages.adb").is_file())
        self.assertEqual({p.name for p in self.output.iterdir()},
                         {"zirgozar.pem", "zirgozar-usign.pub", "openwrt-25.12", "openwrt-24.10"})
        self.assertFalse(list(self.root.glob(".signed-feed-*")))
        self.assertEqual(self.calls[0][:3], ("gh", "attestation", "verify"))

    def test_rejects_bad_inputs_before_signing(self):
        original = self.args.output
        self.args.output = self.release / "nested"
        with self.assertRaisesRegex(ValueError, "inside the release"):
            self.build()
        self.args.output = original
        self.args.ipk_public_key = self.args.apk_key
        with self.assertRaisesRegex(ValueError, "distinct"):
            self.build()
        self.args.ipk_public_key = self.root / "ipk_public_key"
        self.args.ipk_key = self.release / "secret"
        self.args.ipk_key.touch()
        with self.assertRaisesRegex(ValueError, "outside the release"):
            self.build()
        self.args.ipk_key = self.root / "ipk_key"
        with patch.object(MODULE.shutil, "which", return_value=None):
            with self.assertRaisesRegex(ValueError, "mkhash"):
                MODULE.build(self.args)
        self.assertEqual(self.calls, [])
        self.assertFalse(self.output.exists())

    def test_failed_build_never_publishes(self):
        for failure, error in (("attestation", subprocess.CalledProcessError),
                               ("derived-key", ValueError), ("missing-index", ValueError),
                               ("signature", subprocess.CalledProcessError)):
            with self.subTest(failure=failure):
                self.failure = failure
                with self.assertRaises(error):
                    self.build()
                self.assertFalse(self.output.exists())
                self.assertFalse(list(self.root.glob(".signed-feed-*")))
        self.failure = "race"
        with self.assertRaisesRegex(ValueError, "Output appeared"):
            self.build()
        self.assertEqual((self.output / "sentinel").read_bytes(), b"existing")

    def test_manifest_and_asset_rejection(self):
        data = self.manifest.read_bytes()
        self.manifest.unlink()
        target = self.root / "external"
        target.write_bytes(data)
        self.manifest.symlink_to(target)
        with self.assertRaisesRegex(ValueError, "Manifest must not be a symlink"):
            self.build()
        self.manifest.unlink()
        self.manifest.write_bytes(data)
        extra = self.release / "extra.apk"
        extra.touch()
        with self.assertRaisesRegex(ValueError, "Unexpected or missing"):
            self.build()
        extra.unlink()
        package = next(self.release.glob("*.apk"))
        content = package.read_bytes()
        package.unlink()
        target.write_bytes(content)
        package.symlink_to(target)
        with self.assertRaisesRegex(ValueError, "Invalid release asset"):
            self.build()
        package.unlink()
        package.write_bytes(b"altered")
        with self.assertRaisesRegex(ValueError, "Checksum mismatch"):
            self.build()
        package.write_bytes(content)
        self.args.apk_public_key.write_bytes(b"untrusted")
        with self.assertRaisesRegex(ValueError, "differs from"):
            self.build()
        self.assertFalse(self.output.exists())

    def test_cli_failure_and_success(self):
        argv = ["build-package-feed.py", "--release", str(self.release),
                "--output", str(self.output), "--version", self.version, "--arch", self.arch]
        for name in ("apk", "usign", "ipkg_index", "apk_key", "apk_public_key",
                     "ipk_key", "ipk_public_key"):
            argv.extend(["--" + name.replace("_", "-"), str(getattr(self.args, name))])
        with patch.object(sys, "argv", argv), \
                patch.object(MODULE.shutil, "which", return_value=str(self.mkhash)), \
                patch.object(MODULE, "run", side_effect=self.external):
            MODULE.main()
            errors = io.StringIO()
            with contextlib.redirect_stderr(errors), self.assertRaises(SystemExit) as failure:
                MODULE.main()
            self.assertEqual(failure.exception.code, 1)
            self.assertIn("Output must not exist", errors.getvalue())

    def prepare_independent_feed(self):
        collector = runpy.run_path(str(
            Path(MODULE.__file__).with_name("collect-sstp.py")
        ))
        expected = collector["expected_assets"]()

        self.args.arch = sorted(expected)
        directory = self.root / "independent"
        directory.mkdir()

        for arch, names in expected.items():
            for name in (
                f"zirgozar-{self.version}.{arch}.apk",
                f"zirgozar_{self.version}_{arch}.ipk",
            ):
                (self.release / name).write_bytes(name.encode())

            for name in names:
                (directory / name).write_bytes(name.encode())

        source = directory / "sstp-client-1.0.22-r3-source.tar.gz"
        source.write_bytes(b"corresponding source fixture")

        manifest = directory / "SHA256SUMS"
        manifest.write_text("".join(
            f"{MODULE.STAGING.digest(p)}  {p.name}\n"
            for p in sorted(directory.iterdir())
        ))

        (directory / "release-provenance.intoto.jsonl").write_text(
            '{"fixture":true}\n'
        )

        self.pin = json.loads(
            Path(MODULE.__file__).with_name("sstp-release.json").read_text()
        )
        self.pin["manifest_sha256"] = MODULE.STAGING.digest(manifest)

        reference = json.dumps(self.pin) + "\n"
        (self.root / "sstp-release.json").write_text(reference)
        (self.release / "sstp-release.json").write_text(reference)

        self.refresh_application_manifest()
        self.args.sstp_release = directory

        return directory

    def refresh_application_manifest(self):
        self.manifest.write_text("".join(
            f"{MODULE.STAGING.digest(p)}  {p.name}\n"
            for p in sorted(self.release.iterdir())
            if p.name != "SHA256SUMS"
        ))

    def build_independent(self):
        with patch.object(
            MODULE, "__file__", str(self.root / "build-package-feed.py")
        ):
            self.build()

    def test_independent_feed_complete_matrix(self):
        self.prepare_independent_feed()
        self.build_independent()

        apk = list(self.output.glob("openwrt-25.12.6/*/*.apk"))
        ipk = list(self.output.glob("openwrt-24.10.6/*/*.ipk"))

        self.assertEqual(len(apk), 27)
        self.assertEqual(len(ipk), 29)
        self.assertTrue(
            {"mips64_mips64r2", "mips64el_mips64r2"}
            <= {package.parent.name for package in ipk}
        )

        extra_apk = list(self.output.glob("openwrt-25.12.7/*/*.apk"))
        self.assertEqual(len(extra_apk), 27)
        for package in apk + extra_apk:
            self.assertTrue(
                (package.parent / "packages.adb").is_file()
            )

        for package in ipk:
            index = (package.parent / "Packages").read_bytes()
            self.assertTrue(index.endswith(b"\n\n\n"))
            self.assertEqual(
                gzip.decompress(
                    (package.parent / "Packages.gz").read_bytes()
                ),
                index,
            )
            self.assertTrue(
                (package.parent / "Packages.sig").is_file()
            )

        attestations = [
            call for call in self.calls
            if call[:3] == ("gh", "attestation", "verify")
        ]
        self.assertEqual(len(attestations), 2)
        self.assertIn("--bundle", attestations[1])

    def test_independent_feed_rejects_manifest_tampering(self):
        directory = self.prepare_independent_feed()

        with (directory / "SHA256SUMS").open("a") as stream:
            stream.write("modified\n")

        with self.assertRaisesRegex(ValueError, "manifest digest mismatch"):
            self.build_independent()

        self.assertFalse(self.output.exists())

    def test_independent_feed_rejects_missing_provenance(self):
        directory = self.prepare_independent_feed()
        (directory / "release-provenance.intoto.jsonl").unlink()

        with self.assertRaisesRegex(ValueError, "verification input"):
            self.build_independent()

        self.assertFalse(self.output.exists())

    def test_independent_feed_rejects_failed_attestation(self):
        self.prepare_independent_feed()
        self.failure = "sstp-attestation"

        with self.assertRaises(subprocess.CalledProcessError):
            self.build_independent()

        self.assertFalse(self.output.exists())

    def test_independent_feed_rejects_modified_reference(self):
        self.prepare_independent_feed()
        (self.release / "sstp-release.json").write_text("{}")
        self.refresh_application_manifest()

        with self.assertRaisesRegex(ValueError, "differs from reviewed pin"):
            self.build_independent()

        self.assertFalse(self.output.exists())

    def test_independent_feed_requires_dependency(self):
        self.prepare_independent_feed()
        self.args.sstp_release = None

        with self.assertRaisesRegex(ValueError, "source required"):
            self.build_independent()

        self.assertFalse(self.output.exists())

    def test_subprocess_wrapper(self):
        with patch.object(MODULE.subprocess, "run") as call:
            MODULE.run(Path("/fixture/tool"), "verify", cwd=self.root)
            call.assert_called_once_with(["/fixture/tool", "verify"], cwd=self.root,
                                         stdout=None, check=True, stdin=subprocess.DEVNULL)


if __name__ == "__main__":
    unittest.main()
