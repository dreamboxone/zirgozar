#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the SSTP release helpers without network access or SDK builds."""

import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1] / "build"


def module(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / f"{name}.py")
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


TARGETS = module("build-sstp-targets")
COLLECT = module("collect-sstp")
FETCH = module("fetch-sstp-sdk")
PREPARE = module("prepare-sstp")


class SstpHelperTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)


    def test_compilation_resource_policy(self):
        source = (ROOT / "build-sstp.sh").read_text()
        start = source.index("        JOBS=2\n")
        end = source.index("\n        ;;", start)
        script = source[start:end]

        tools = self.root / "tools"
        tools.mkdir()

        commands = {
            "nproc": '#!/bin/sh\nprintf "%s\\n" "$TEST_CPU"\n',
            "awk": '#!/bin/sh\nprintf "%s\\n" "$TEST_MEMORY"\n',
            "make": '#!/bin/sh\nprintf "%s\\n" "$*"\n',
        }

        for name, body in commands.items():
            path = tools / name
            path.write_text(body)
            path.chmod(0o755)

        cases = [
            ("false", "12", "16777216", 2),
            ("true", "2", "16777216", 2),
            ("true", "4", "4194304", 2),
            ("true", "4", "8388607", 2),
            ("true", "4", "8388608", 4),
            ("true", "8", "16777216", 4),
            ("true", "invalid", "16777216", 2),
            ("true", "8", "invalid", 2),
            ("true", "", "", 2),
        ]

        for ci, cpu, memory, jobs in cases:
            with self.subTest(ci=ci, cpu=cpu, memory=memory):
                env = dict(
                    os.environ,
                    PATH=str(tools) + ":" + os.environ["PATH"],
                    GITHUB_ACTIONS=ci,
                    TEST_CPU=cpu,
                    TEST_MEMORY=memory,
                )
                result = subprocess.run(
                    ["sh", "-ec", script],
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=10,
                    check=True,
                )
                self.assertIn(
                    f"SSTP compilation jobs: {jobs}",
                    result.stdout,
                )
                self.assertIn(
                    f"-j{jobs} package/feeds/packages/sstp-client/compile V=s",
                    result.stdout,
                )

    def test_matrix_extension(self):
        extension = module("extend-sstp-matrix")
        import copy
        targets = json.loads((ROOT / "sstp-sdk-targets.json").read_text())
        lock = json.loads((ROOT / "sstp-sdk-lock.json").read_text())
        old_targets, old_lock = copy.deepcopy(targets), copy.deepcopy(lock)
        for arch in extension.ARCHES:
            old_targets[extension.RELEASE][arch] = None
            del old_lock[extension.RELEASE][arch]
        extension.check_extension(copy.deepcopy(old_targets), copy.deepcopy(old_lock), targets, lock)
        bad = copy.deepcopy(lock)
        bad[extension.RELEASE]["x86_64"]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "matrix changed"):
            extension.check_extension(copy.deepcopy(old_targets), copy.deepcopy(old_lock), targets, bad)
        previous, artifacts, output = (self.root / p for p in ("previous", "artifacts", "release"))
        for p in (previous, artifacts, output):
            p.mkdir()
        names = extension.added_names()
        records = []
        for arch, packages in COLLECT.expected_assets().items():
            for name in packages:
                if name in names:
                    dest = artifacts / ("zirgozar-packages-" + arch) / "sstp"
                    dest.mkdir(parents=True, exist_ok=True)
                    (dest / name).write_bytes(b"new package")
                else:
                    (previous / name).write_bytes(name.encode())
                    records.append(extension.STAGE["digest"](previous / name) + "  " + name)
        manifest = previous / "SHA256SUMS"
        manifest.write_text("\n".join(records) + "\n")
        (previous / "release-provenance.intoto.jsonl").write_text("fixture")
        with patch.object(extension, "PREVIOUS_HASH", extension.STAGE["digest"](manifest)):
            victim = next(previous.glob("*.apk"))
            original = victim.read_bytes()
            victim.write_bytes(b"tampered")
            with self.assertRaisesRegex(ValueError, "checksum mismatch"):
                extension.reuse(previous, artifacts, output)
            victim.write_bytes(original)
            extension.reuse(previous, artifacts, output)
        COLLECT.collect(artifacts, output)
        self.assertEqual(len(list(output.glob("*.apk"))) + len(list(output.glob("*.ipk"))), 83)
        receipt = json.loads((output / "sstp-reused.json").read_text())
        self.assertEqual(len(receipt["reused_packages"]), 81)
        self.assertEqual(set(receipt["new_packages"]), names)

    def test_extension_checks_unchanged_inputs(self):
        import copy
        extension = module("extend-sstp-matrix")
        targets = json.loads((ROOT / "sstp-sdk-targets.json").read_text())
        lock = json.loads((ROOT / "sstp-sdk-lock.json").read_text())
        old_targets, old_lock = copy.deepcopy(targets), copy.deepcopy(lock)
        for arch in extension.ARCHES:
            old_targets[extension.RELEASE][arch] = None
            del old_lock[extension.RELEASE][arch]

        with patch.object(extension.subprocess, "run") as run, \
             patch.object(extension.subprocess, "check_output",
                          side_effect=[json.dumps(old_targets), json.dumps(old_lock)]) as show:
            extension.check()
        self.assertEqual(run.call_count, 2)
        self.assertIn("--is-ancestor", run.call_args_list[0].args[0])
        self.assertIn(extension.PREVIOUS, run.call_args_list[0].args[0])
        self.assertIn("--exit-code", run.call_args_list[1].args[0])
        self.assertIn("build/patches", run.call_args_list[1].args[0])
        self.assertTrue(all(call.kwargs["check"] for call in run.call_args_list))
        self.assertEqual(show.call_count, 2)
        with patch.object(extension.subprocess, "run",
                          side_effect=subprocess.CalledProcessError(1, "git")):
            with self.assertRaises(subprocess.CalledProcessError):
                extension.check()

        with self.assertRaisesRegex(ValueError, "previously unavailable"):
            extension.check_extension(copy.deepcopy(targets), copy.deepcopy(lock), targets, lock)
        bad = copy.deepcopy(lock)
        arch = next(iter(extension.ARCHES))
        bad[extension.RELEASE][arch]["target"] = "wrong/target"
        with self.assertRaisesRegex(ValueError, "Unexpected new SDK target"):
            extension.check_extension(copy.deepcopy(old_targets), copy.deepcopy(old_lock), targets, bad)

    def test_extension_build_is_limited_to_missing_packages(self):
        extension = module("extend-sstp-matrix")
        output = self.root / "out"
        output.mkdir()
        downloads = self.root / "downloads"
        archive = self.root / "sdk.tar.zst"

        with patch.object(extension.subprocess, "check_output") as fetch:
            with self.assertRaisesRegex(ValueError, "Unexpected extension architecture"):
                extension.build("x86_64", output, downloads)
            fetch.assert_not_called()

        for arch in extension.ARCHES:
            with self.subTest(arch=arch):
                def fake_run(command, *, arch=arch, **kwargs):
                    self.assertTrue(kwargs["check"])
                    if command[0] == "sh":
                        self.assertEqual(command[3:], [arch, "build", extension.RELEASE])
                        package = (Path(command[2]) / "bin/packages" / arch /
                                   f"packages/sstp-client_1.0.22-r3_{arch}.ipk")
                        package.parent.mkdir(parents=True)
                        package.write_bytes(arch.encode())

                with patch.object(extension.subprocess, "check_output",
                                  return_value=str(archive) + "\n") as fetch, \
                     patch.object(extension.subprocess, "run", side_effect=fake_run) as run:
                    extension.build(arch, output, downloads)
                    self.assertEqual(fetch.call_args.args[0][-4:],
                                     [extension.RELEASE, arch, "--output-dir", str(downloads)])
                    self.assertEqual(run.call_args_list[0].args[0][:3], ["tar", "-xf", str(archive)])
                    self.assertEqual(run.call_count, 2)
                    with self.assertRaisesRegex(ValueError, "Duplicate extension package"):
                        extension.build(arch, output, downloads)
                name = f"sstp-client_1.0.22-r3_{extension.RELEASE}_{arch}.ipk"
                self.assertEqual((output / name).read_bytes(), arch.encode())
        self.assertEqual({p.name for p in output.iterdir()}, extension.added_names())

    def test_extension_cli_dispatch(self):
        extension = module("extend-sstp-matrix")
        arch = next(iter(extension.ARCHES))
        cases = [
            (["check"], "check", ()),
            (["build", arch, "--output", "out", "--downloads", "downloads"],
             "build", (arch, Path("out"), Path("downloads"))),
            (["reuse", "previous", "artifacts", "release"],
             "reuse", (Path("previous"), Path("artifacts"), Path("release"))),
        ]
        for args, function, expected in cases:
            with self.subTest(args=args), patch.object(extension, function) as action, \
                 patch.object(sys, "argv", ["extend-sstp-matrix.py", *args]):
                extension.main()
                action.assert_called_once_with(*expected)

    def test_build_plan_and_cli(self):
        plan = TARGETS.build_plan("x86_64")
        self.assertEqual(len(plan), 3)
        self.assertIn("25.12.7", {release for release, _ in plan})
        with self.assertRaisesRegex(ValueError, "Unknown architecture"):
            TARGETS.build_plan("invalid")
        with patch.object(sys, "argv", ["build-sstp-targets.py", "x86_64", "--plan"]):
            with contextlib.redirect_stdout(io.StringIO()) as output:
                TARGETS.main()
        self.assertIn("x86_64", output.getvalue())
        with patch.object(sys, "argv", ["build-sstp-targets.py", "x86_64"]):
            with self.assertRaises(SystemExit):
                TARGETS.main()

    def test_build_archives_and_duplicate_guard(self):
        output = self.root / "out"
        downloads = self.root / "downloads"
        archives = []
        calls = []

        def fake_check_output(command, **_):
            archive = self.root / "sdk.tar"
            archive.write_bytes(b"sdk")
            archives.append(archive)
            return str(archive) + "\n"

        def fake_run(command, **_):
            calls.append(command)
            if command[0] == "sh":
                sdk = Path(command[2])
                arch = command[3]
                release = command[5]
                packages = sdk / "bin/packages" / arch / "packages"
                packages.mkdir(parents=True)
                if release in ("25.12.6", "25.12.7"):
                    name = f"sstp-client-{TARGETS.VERSION}.apk"
                else:
                    name = f"sstp-client_{TARGETS.VERSION}_{arch}.ipk"
                (packages / name).write_bytes(b"package")

        with patch.object(TARGETS.subprocess, "check_output", side_effect=fake_check_output), \
             patch.object(TARGETS.subprocess, "run", side_effect=fake_run):
            TARGETS.build("x86_64", output, downloads)
            with self.assertRaisesRegex(ValueError, "already exists"):
                TARGETS.build("x86_64", output, downloads)
        self.assertEqual(len(list(output.iterdir())), 3)
        self.assertTrue((output / "sstp-client-1.0.22-r3.25.12.7.x86_64.apk").is_file())
        self.assertTrue(any(c[0] == "tar" for c in calls))
        self.assertTrue(archives)

    def test_collect_matrix_and_rejections(self):
        expected = COLLECT.expected_assets()
        self.assertEqual(len(expected), 30)
        artifacts = self.root / "artifacts"
        output = self.root / "out"
        output.mkdir()
        for arch, names in expected.items():
            source = artifacts / f"zirgozar-packages-{arch}" / "sstp"
            source.mkdir(parents=True)
            for name in names:
                (source / name).write_bytes(b"package")
        COLLECT.collect(artifacts, output)
        self.assertEqual(len(list(output.iterdir())), 83)
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            COLLECT.collect(artifacts, output)
        output2 = self.root / "out2"
        output2.mkdir()
        arch = next(a for a, names in expected.items() if names)
        source = artifacts / f"zirgozar-packages-{arch}" / "sstp"
        name = next(iter(expected[arch]))
        (source / name).write_bytes(b"")
        with self.assertRaisesRegex(ValueError, "Empty"):
            COLLECT.collect(artifacts, output2)
        (source / name).unlink()
        with self.assertRaisesRegex(ValueError, "missing"):
            COLLECT.collect(artifacts, output2)
        (source / name).symlink_to(self.root)
        with self.assertRaisesRegex(ValueError, "Invalid artifact"):
            COLLECT.collect(artifacts, output2)

    def test_sdk_manifest_and_fetch(self):
        release = "25.12.6"
        arch = "x86_64"
        entry = json.loads((ROOT / "sstp-sdk-lock.json").read_text())[release][arch]
        name = entry["filename"]
        digest = entry["sha256"]
        manifest = f"{digest}  {name}\n"
        self.assertEqual(FETCH.select_sdk(manifest, release, entry["target"]), name)
        with self.assertRaisesRegex(ValueError, "exactly one"):
            FETCH.select_sdk("", release, entry["target"])
        with self.assertRaisesRegex(ValueError, "exactly one"):
            FETCH.select_sdk(manifest * 2, release, entry["target"])

        downloaded = []
        def fake_fetch(url, destination):
            downloaded.append(url)
            if url.endswith("/sha256sums"):
                destination.write_text(manifest)
            elif url.endswith("/sha256sums.asc"):
                destination.write_text("signature")
            else:
                destination.write_bytes(b"archive")

        verifier = dict(FETCH.VERIFIER)
        verifier["verify_signature"] = lambda *_: None
        verifier["expected_digest"] = lambda *_: digest
        verifier["verify"] = lambda *_: None
        args = ["fetch-sstp-sdk.py", release, arch, "--output-dir", str(self.root)]
        with patch.object(FETCH, "fetch", side_effect=fake_fetch), \
             patch.object(FETCH, "VERIFIER", verifier), \
             patch.object(sys, "argv", args), \
             contextlib.redirect_stdout(io.StringIO()) as stdout:
            FETCH.main()
            FETCH.main()
        self.assertIn(str(self.root / name), stdout.getvalue())
        self.assertEqual(sum(url.endswith(name) for url in downloaded), 1)
        args = ["fetch-sstp-sdk.py", release, arch, "--metadata-only"]
        with patch.object(FETCH, "fetch", side_effect=fake_fetch), \
             patch.object(FETCH, "VERIFIER", verifier), \
             patch.object(sys, "argv", args), \
             contextlib.redirect_stdout(io.StringIO()) as stdout:
            FETCH.main()
        self.assertIn(digest, stdout.getvalue())
        args = ["fetch-sstp-sdk.py", release, "invalid", "--metadata-only"]
        with patch.object(sys, "argv", args), contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                FETCH.main()

    def test_prepare_recipe(self):
        recipe = self.root / "sstp-client"
        proto = recipe / "files/lib/netifd/proto/sstp.sh"
        proto.parent.mkdir(parents=True)
        proto.write_text("sstp-client \\\n  --cert-warn \\\n  --url address\n")
        makefile = recipe / "Makefile"
        makefile.write_text(
            "PKG_NAME:=sstp-client\n"
            "PKG_VERSION:=1.0.20\n"
            "PKG_RELEASE:=1\n"
            "PKG_HASH:=9150c96c61c71aa3fd0ac7c2b95f60cecb8bf761febb07e00e34794c47eac9fa\n"
            "PKG_SOURCE_URL:=https://old.example/\n"
            "/etc/ppp/chap-secrets\n"
        )
        (recipe / "patches").mkdir()
        secrets = recipe / "files/etc/ppp/chap-secrets"
        secrets.parent.mkdir(parents=True)
        secrets.write_text("unsafe")
        PREPARE.prepare(recipe)
        self.assertIn("PKG_VERSION:=1.0.22", makefile.read_text())
        self.assertNotIn("--cert-warn", proto.read_text())
        self.assertFalse(secrets.exists())
        self.assertTrue((recipe / "patches/300-enforce-tls-verification.patch").is_file())
        makefile.write_text(makefile.read_text().replace("PKG_NAME:=sstp-client", "PKG_NAME:=wrong"))
        with self.assertRaisesRegex(ValueError, "Unsupported upstream"):
            PREPARE.prepare(recipe)

    def test_replace_field_guard(self):
        self.assertEqual(PREPARE.replace_field("PKG_VERSION:=old\n", "PKG_VERSION", "new"),
                         "PKG_VERSION:=new\n")
        with self.assertRaisesRegex(ValueError, "Unexpected recipe field"):
            PREPARE.replace_field("", "PKG_VERSION", "new")


    def test_cli_entrypoints(self):
        cases = [
            ("build-sstp-targets.py", ["x86_64", "--plan"], None),
            ("collect-sstp.py", [str(self.root), str(self.root / "out")], ValueError),
            ("fetch-sstp-sdk.py", ["25.12.6", "invalid", "--metadata-only"], SystemExit),
            ("prepare-sstp.py", [str(self.root / "missing")], FileNotFoundError),
        ]
        for script, args, failure in cases:
            with self.subTest(script=script), patch.object(sys, "argv", [script, *args]), \
                 contextlib.redirect_stdout(io.StringIO()), \
                 contextlib.redirect_stderr(io.StringIO()):
                if failure:
                    with self.assertRaises(failure):
                        runpy.run_path(str(ROOT / script), run_name="__main__")
                else:
                    runpy.run_path(str(ROOT / script), run_name="__main__")

    def test_collect_invalid_layout(self):
        artifacts = self.root / "artifacts"
        output = self.root / "out"
        output.mkdir()
        with self.assertRaisesRegex(ValueError, "Missing architecture"):
            COLLECT.collect(artifacts, output)
        arch = next(iter(COLLECT.expected_assets()))
        directory = artifacts / f"zirgozar-packages-{arch}"
        directory.mkdir(parents=True)
        (directory / "sstp").write_text("not a directory")
        with self.assertRaisesRegex(ValueError, "Invalid SSTP artifact"):
            COLLECT.collect(artifacts, output)
        (directory / "sstp").unlink()
        (directory / "sstp").symlink_to(self.root)
        with self.assertRaisesRegex(ValueError, "Invalid SSTP directory"):
            COLLECT.collect(artifacts, output)

    def test_sdk_fetch_invocation(self):
        path = self.root / "download"
        with patch.object(FETCH.subprocess, "run", return_value=subprocess.CompletedProcess([], 0)) as run:
            FETCH.fetch("https://example.invalid/sdk", path)
        command = run.call_args.args[0]
        self.assertIn("--proto-redir", command)
        self.assertIn("--continue-at", command)
        self.assertEqual(command[-1], "https://example.invalid/sdk")

    def test_sdk_fetch_resumes_then_restarts_on_unsupported_range(self):
        path = self.root / "download"
        sizes = []

        def fake_run(command, **_):
            sizes.append(path.stat().st_size if path.exists() else 0)
            if len(sizes) == 1:
                path.write_bytes(b"partial")
                code = 28
            elif len(sizes) == 2:
                code = 33
            else:
                path.write_bytes(b"complete")
                code = 0
            return subprocess.CompletedProcess(command, code)

        with patch.object(FETCH.subprocess, "run", side_effect=fake_run), \
             patch.object(FETCH.time, "sleep"):
            FETCH.fetch("https://example.invalid/sdk", path)
        self.assertEqual(sizes, [0, 7, 0])
        self.assertEqual(path.read_bytes(), b"complete")

    def test_sdk_fetch_uses_mirror_after_slow_primary(self):
        path = self.root / "download"
        sources = []

        def fake_run(command, **_):
            sources.append(command[-1])
            if len(sources) == 5:
                path.write_bytes(b"complete")
                code = 0
            else:
                code = 28
            return subprocess.CompletedProcess(command, code)

        with patch.object(FETCH.subprocess, "run", side_effect=fake_run), \
             patch.object(FETCH.time, "sleep"):
            FETCH.fetch("https://downloads.openwrt.org/releases/example/sdk.tar.zst", path)
        self.assertEqual(sources[:4], [sources[0]] * 4)
        self.assertEqual(sources[4],
                         "https://mirror.math.princeton.edu/pub/openwrt/releases/example/sdk.tar.zst")

    def test_prepare_rejects_warning_fallback(self):
        recipe = self.root / "recipe"
        proto = recipe / "files/lib/netifd/proto/sstp.sh"
        proto.parent.mkdir(parents=True)
        proto.write_text("sstp-client --cert-warn\n")
        (recipe / "patches").mkdir()
        (recipe / "Makefile").write_text(
            "PKG_NAME:=sstp-client\nPKG_VERSION:=1.0.20\nPKG_RELEASE:=1\n"
            "PKG_HASH:=9150c96c61c71aa3fd0ac7c2b95f60cecb8bf761febb07e00e34794c47eac9fa\n"
            "PKG_SOURCE_URL:=https://old.example/\n"
        )
        with self.assertRaisesRegex(ValueError, "certificate-warning"):
            PREPARE.prepare(recipe)



    def test_build_cli_and_manifest_mismatch(self):
        args = ["build-sstp-targets.py", "x86_64", "--output",
                str(self.root / "out"), "--downloads", str(self.root / "downloads")]
        with patch.object(sys, "argv", args), patch.object(TARGETS, "build") as build:
            TARGETS.main()
        build.assert_called_once()
        manifest = self.root / "sstp-sdk-targets.json"
        lock = self.root / "sstp-sdk-lock.json"
        manifest.write_text(json.dumps({"25.12.6": {"x86_64": "target/name"},
                                        "24.10.6": {"x86_64": None}}))
        lock.write_text(json.dumps({"25.12.6": {"x86_64": {"target": "other/name"}},
                                    "24.10.6": {"x86_64": {}}}))
        with patch.object(TARGETS, "ROOT", self.root):
            with self.assertRaisesRegex(ValueError, "target mismatch"):
                TARGETS.build_plan("x86_64")



if __name__ == "__main__":
    unittest.main()
