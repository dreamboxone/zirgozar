# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Regression checks for the CI change classifier and exact-tree reuse gate."""

import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

source = Path(__file__).resolve().parents[1] / "build/ci-scope.py"
spec = importlib.util.spec_from_file_location("ci_scope", source)
ci = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ci)
BASE, HEAD, SOURCE, TREE = "a" * 40, "b" * 40, "c" * 40, "d" * 40
REPO = "dreamboxone/zirgozar"
ARCHES = sorted(ci.SMOKE_ARCHES | {"riscv64_riscv64"})
UI = b"package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/settings.js"


def entry(path, old=b"100644", new=b"100644", status=b"M"):
    return b":" + old + b" " + new + b" 1234567 2345678 " + status + b"\0" + path + b"\0"


class ScopeTests(unittest.TestCase):
    def test_release_checks_explicit_tag_dependencies(self):
        workflow = (source.parents[1] / ".github/workflows/release.yml").read_text()
        release = workflow.split("\n  release:\n", 1)[1].split("\n    steps:", 1)[0]
        self.assertIn("needs: [scope, build, package-feed, softfloat, universal-bundles, draft-release, deploy-feed]", release)
        self.assertIn("!cancelled() && startsWith(github.ref, 'refs/tags/v')", release)
        for job in ("scope", "build", "package-feed", "softfloat", "universal-bundles", "draft-release", "deploy-feed"):
            self.assertIn(f"needs.{job}.result == 'success'", release)
        self.assertIn("needs.scope.outputs.mode == 'full'", release)
        publisher = (source.parents[1] / ".github/goreleaser.yml").read_text()
        self.assertNotIn("replace_existing_artifacts: true", publisher)


    def test_universal_release_transfers_only_required_solver_inputs(self):
        workflow = (source.parents[1] / ".github/workflows/universal-bundles.yml").read_text()
        plan = workflow.split("\n  plan:\n", 1)[1].split("\n  main:\n", 1)[0]
        xray = workflow.split("\n  xray:\n", 1)[1].split("\n  collect:\n", 1)[0]
        collect = workflow.split("\n  collect:\n", 1)[1].split("\n  zip:\n", 1)[0]
        self.assertNotIn("universal-shared-inputs", workflow)
        self.assertIn("name: universal-apk-runtime\n          path: shared/apk-runtime.tar.gz", plan)
        self.assertIn("name: universal-ipk-runtime", plan)
        self.assertIn("            shared/ipk-runtime.tar.gz\n            shared/opkg-rootfs.tar.gz\n            shared/ipk/ipkg-make-index.sh", plan)
        self.assertIn("name: universal-sstp-inputs", plan)
        self.assertIn("            shared/sstp/SHA256SUMS\n            shared/sstp/*.apk\n            shared/sstp/*.ipk", plan)
        self.assertIn("gh attestation verify shared/sstp/SHA256SUMS", plan)
        self.assertIn("independent_sstp_assets", plan)
        self.assertIn("name: universal-apk-runtime\n          path: shared", xray)
        self.assertNotIn("universal-ipk-runtime", xray)
        self.assertNotIn("universal-sstp-inputs", xray)
        for manager in ("apk", "ipk"):
            self.assertIn("if: ${{ matrix.manager == '" + manager + "' }}\n        with:\n          name: universal-" + manager + "-runtime\n          path: shared", collect)
        self.assertIn("name: universal-sstp-inputs\n          path: shared/sstp", collect)
        extract = collect.split('case "$MANAGER" in', 1)[1].split("esac", 1)[0]
        apk, ipk = extract.split("ipk)", 1)
        self.assertIn("tar -xzf shared/apk-runtime.tar.gz", apk)
        self.assertNotIn("ipk-runtime.tar.gz", apk)
        self.assertNotIn("opkg-rootfs.tar.gz", apk)
        self.assertIn("tar -xzf shared/ipk-runtime.tar.gz", ipk)
        self.assertIn("sudo tar -xzf shared/opkg-rootfs.tar.gz", ipk)
        self.assertNotIn("apk-runtime.tar.gz", ipk)
        self.assertIn("993e47c0a35d38ee", ipk)
        self.assertIn("build/universal-release.py collect", collect)
        self.assertIn("build/universal-release.py online", collect)

    def test_application_release_excludes_sstp(self):
        workflow = (source.parents[1] / ".github/workflows/release.yml").read_text()
        for forbidden in (
            "Build security-patched SSTP release packages",
            "dist/sstp/*.apk",
            "dist/sstp/*.ipk",
            "build/collect-sstp.py artifacts release",
            "build/archive-sstp-source.sh release",
        ):
            self.assertNotIn(forbidden, workflow)

        self.assertNotIn("cp build/sstp-release.json release/", workflow)
        self.assertIn("build/universal-release.py verify --directory release", workflow)
        self.assertIn("--verify-tag --draft", workflow)
        self.assertIn("--draft=false --latest", workflow)
        self.assertIn("Verify pinned SSTP compatibility", workflow)

    def test_independent_sstp_workflow(self):
        root = source.parents[1]
        app = (root / ".github/workflows/release.yml").read_text()
        sstp = (root / ".github/workflows/release-sstp.yml").read_text()

        self.assertIn("tags: [ 'v[0-9]*' ]", app)
        self.assertIn("tags: [ 'v-sstp-*' ]", sstp)
        self.assertNotIn("gh release create", sstp)
        self.assertIn("build/sstp-dependency-store.py publish release", sstp)
        self.assertIn("--custom-trusted-root", sstp)
        self.assertIn("--source-digest", sstp)
        self.assertIn("build/collect-sstp.py", sstp)
        self.assertIn("build/archive-sstp-source.sh", sstp)
        self.assertIn("Verify signed SSTP release tag", sstp)

    def test_sstp_dependency_storage_is_separate_from_app_releases(self):
        root = source.parents[1]
        migration = (root / ".github/workflows/migrate-sstp-dependencies.yml").read_text()
        self.assertIn("branches: [master]", migration)
        self.assertIn("build/sstp-dependency-store.py migrate", migration)
        for name in ("universal-bundles.yml", "complete-apk.yml", "publish-package-feed.yml"):
            workflow = (root / ".github/workflows" / name).read_text()
            self.assertIn("build/sstp-dependency-store.py fetch", workflow)
        app = (root / ".github/workflows/release.yml").read_text()
        self.assertIn("python3 test/test-sstp-dependency-store.py", app)

    def test_sstp_independent_build_and_sdk_cache(self):
        workflow = (source.parents[1] / ".github/workflows/release-sstp.yml").read_text()
        native = workflow.split("\n  native:\n", 1)[1].split("\n  build:\n", 1)[0]
        build = workflow.split("\n  build:\n", 1)[1].split("\n  release:\n", 1)[0]
        release = workflow.split("\n  release:\n", 1)[1]
        self.assertIn("uses: ./.github/workflows/package-feed.yml", native)
        self.assertIn("    needs: scope\n", build)
        self.assertIn("    needs: [scope, security, native, build]\n", release)
        self.assertNotIn("continue-on-error", build + release)
        self.assertNotIn("secrets.", build)
        self.assertNotIn("contents: write", build)
        self.assertIn("actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9", build)
        self.assertIn("actions/cache/restore@55cc8345863c7cc4c66a329aec7e433d2d1c52a9", release)
        self.assertIn("steps.plan.outputs.required == 'true'", build)
        self.assertIn("${{ matrix.arch }}-${{ hashFiles('build/sstp-sdk-lock.json', 'build/sstp-sdk-targets.json') }}", build)
        self.assertIn("-x86_64-${{ hashFiles('build/sstp-sdk-lock.json', 'build/sstp-sdk-targets.json') }}", release)
        self.assertNotIn("restore-keys:", build + release)
        for job in (build, release):
            self.assertIn("path: ${{ runner.temp }}/sstp-downloads", job)
        self.assertIn('--downloads "$RUNNER_TEMP/sstp-downloads"', build)
        self.assertIn('--output-dir "$RUNNER_TEMP/sstp-downloads"', release)
        self.assertIn('python3 build/fetch-sstp-sdk.py', release)
        self.assertIn('python3 build/build-sstp-targets.py "$SSTP_ARCH"', build)
        self.assertNotIn('dist/sstp', build.split('name: Cache authenticated SDK archives', 1)[1].split('name: Build patched SSTP packages', 1)[0])

    @staticmethod
    def release_step(name):
        workflow = (source.parents[1] / ".github/workflows/release.yml").read_text()
        block = workflow.split(
            f"      - name: {name}\n", 1
        )[1].split("        run: |\n", 1)[1]
        lines = []
        for line in block.splitlines():
            if line.strip() and not line.startswith("          "):
                break
            lines.append(line[10:])
        return "\n".join(lines)

    def test_parallel_provenance_is_fail_closed(self):
        script = self.release_step("Verify and retain signed release provenance")
        for mode in ("valid", "failed"):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                assets = root / "release"
                tools = root / "bin"
                calls = root / "calls"
                for directory in (assets, tools, calls):
                    directory.mkdir()
                names = {f"package-{i}.apk" for i in range(12)}
                for name in names:
                    (assets / name).write_text(name)
                bundle = root / "bundle.json"
                bundle.write_text('{"fixture":true}\n')
                gh = tools / "gh"
                gh.write_text("""#!/usr/bin/env python3
import os
from pathlib import Path
import sys
if sys.argv[1:3] == ["attestation", "trusted-root"]:
    print('{"fixture":true}')
    sys.exit(0)

assert sys.argv[1:3] == ["attestation", "verify"]
name = Path(sys.argv[3]).name
assert sys.argv[4:] == [
    "--repo", os.environ["GITHUB_REPOSITORY"],
    "--signer-workflow",
    os.environ["GITHUB_REPOSITORY"] + "/.github/workflows/release.yml",
    "--source-ref", os.environ["GITHUB_REF"],
    "--bundle", os.environ["RUNNER_TEMP"] + "/release-provenance.intoto.jsonl",
    "--custom-trusted-root",
    os.environ["RUNNER_TEMP"] + "/sigstore-trusted-root.jsonl"
]
(Path(os.environ["CALLS"]) / name).touch()
if os.environ["MODE"] == "failed" and name == "package-5.apk":
    sys.exit(1)
""")
                gh.chmod(0o755)
                env = dict(
                    os.environ,
                    PATH=str(tools) + ":" + os.environ["PATH"],
                    RUNNER_TEMP=str(root),
                    GITHUB_REPOSITORY=REPO,
                    GITHUB_REF="refs/tags/v0.0.0-r1",
                    BUNDLE_PATH=str(bundle),
                    CALLS=str(calls),
                    MODE=mode,
                )
                result = subprocess.run(
                    ["bash", "-c", script], cwd=root, env=env,
                    capture_output=True, text=True, timeout=30
                )
                self.assertEqual({p.name for p in calls.iterdir()}, names)
                self.assertEqual(result.returncode == 0, mode == "valid")
                for name in ("release-provenance.intoto.jsonl",
                             "release-provenance.sigstore.json"):
                    self.assertEqual((root / "evidence" / name).exists(), mode == "valid")

    def test_supplemental_assets_are_reused_without_publication(self):
        workflow = (source.parents[1] / ".github/workflows/release.yml").read_text()
        soft = workflow.split("\n  softfloat:\n", 1)[1].split("\n  universal-bundles:\n", 1)[0]
        self.assertIn('tag=v5.10.4-r1', soft)
        self.assertIn('git diff --exit-code', soft)
        self.assertIn('gh attestation verify previous/SHA256SUMS', soft)
        self.assertIn('expected <= names and expected <= records.keys()', soft)
        self.assertNotIn('gh release create', soft)
        self.assertNotIn('name: zirgozar-softfloat', workflow)


    def test_authenticated_shared_sdk(self):
        import hashlib
        import shutil
        import tarfile

        producer = self.release_step("Authenticate shared SDK archive")
        bundler = self.release_step("Bundle only the authenticated APK runtime")
        consumer = self.release_step("Verify and extract shared APK runtime")

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fixture = root / "fixture"
            fixture.mkdir()

            home = root / "gnupg"
            home.mkdir(mode=0o700)

            gpg = ["gpg", "--no-options", "--batch",
                   "--homedir", str(home)]

            subprocess.run(
                gpg + ["--pinentry-mode", "loopback", "--passphrase", "",
                       "--quick-generate-key",
                       "SDK Fixture <sdk@example.invalid>",
                       "ed25519", "sign", "1d"],
                check=True, capture_output=True, timeout=30
            )

            records = subprocess.check_output(
                gpg + ["--with-colons", "--list-keys"], text=True
            )
            fingerprint = next(
                line.split(":")[9] for line in records.splitlines()
                if line.startswith("fpr:")
            )

            key = subprocess.check_output(
                gpg + ["--armor", "--export", fingerprint]
            )

            name = (
                "openwrt-sdk-25.12.5-ipq40xx-generic_"
                "gcc-14.3.0_musl.Linux-x86_64.tar.xz"
            )

            binary = root / "apk"
            binary.write_text('#!/bin/sh\necho fixture-apk\n')
            binary.chmod(0o755)

            archive = fixture / name

            with tarfile.open(archive, "w:xz") as tar:
                tar.add(binary, arcname="sdk/staging_dir/host/bin/apk")

            payload = archive.read_bytes()
            digest = hashlib.sha256(payload).hexdigest()

            manifest = fixture / "sha256sums"
            manifest.write_text(f"{digest}  {name}\n")

            subprocess.run(
                gpg + ["--armor", "--detach-sign", "--output",
                       str(fixture / "sha256sums.asc"), str(manifest)],
                check=True, capture_output=True, timeout=30
            )

            tools = root / "tools"
            tools.mkdir()

            curl = tools / "curl"
            curl.write_text("""#!/usr/bin/env python3
import os
from pathlib import Path
import sys

args = sys.argv[1:]
url = args[-1]
fixture = Path(os.environ["SDK_FIXTURE"])
name = os.environ["SDK_NAME"]
mode = os.environ["SDK_MODE"]

with open(os.environ["SDK_CALLS"], "a") as log:
    log.write(url + "\\n")

if url.endswith("/"):
    print('<a href="' + name + '">SDK</a>')
    sys.exit(0)

destination = Path(args[args.index("-o") + 1])
filename = url.rsplit("/", 1)[-1]

if filename == "sha256sums.asc" and mode == "bad-signature":
    destination.write_text("invalid signature")
elif filename == name and mode == "bad-download":
    destination.write_bytes(b"corrupted archive")
else:
    destination.write_bytes((fixture / filename).read_bytes())
""")
            curl.chmod(0o755)

            verifier = (source.parent / "verify-sdk.py").read_text()
            old_fingerprint = "8A8BC12F46B836C0F9CDB36F1D53D1877742E911"
            self.assertEqual(verifier.count(old_fingerprint), 1)
            verifier = verifier.replace(old_fingerprint, fingerprint)

            for mode in ("missing", "valid", "corrupted",
                         "bad-signature", "bad-download",
                         "bad-transfer"):

                with self.subTest(mode=mode):
                    work = root / mode
                    work.mkdir()

                    keys = work / "build/keys"
                    keys.mkdir(parents=True)
                    (keys / "openwrt-build-signing.asc").write_bytes(key)
                    (work / "build/verify-sdk.py").write_text(verifier)
                    (work / "build/bundle-apk-runtime.py").write_text(
                        "import sys, tarfile\n"
                        "from pathlib import Path\n"
                        "with tarfile.open(sys.argv[2], 'w:gz') as archive:\n"
                        "    archive.add(Path(sys.argv[1]) / 'bin', arcname='bin')\n"
                    )

                    cache = work / "apk-sdk-cache"
                    cache.mkdir()

                    if mode in ("valid", "bad-signature"):
                        (cache / "sdk.tar").write_bytes(payload)
                    elif mode == "corrupted":
                        (cache / "sdk.tar").write_bytes(b"corrupted")

                    calls = work / "calls"
                    env = dict(
                        os.environ,
                        PATH=str(tools) + ":" + os.environ["PATH"],
                        RUNNER_TEMP=str(work),
                        OPENWRT_RELEASE="25.12.5",
                        SDK_TARGET="ipq40xx/generic",
                        SDK_FIXTURE=str(fixture),
                        SDK_NAME=name,
                        SDK_MODE=mode,
                        SDK_CALLS=str(calls),
                        GITHUB_ENV=str(work / "github-env"),
                        GITHUB_OUTPUT=str(work / "github-output"),
                    )

                    result = subprocess.run(
                        ["bash", "-c", producer],
                        cwd=work, env=env, capture_output=True,
                        text=True, timeout=30
                    )

                    transfer = work / "apk-sdk-transfer"

                    if mode in ("bad-signature", "bad-download"):
                        self.assertNotEqual(result.returncode, 0)
                        self.assertFalse((transfer / "name").exists())
                        continue

                    self.assertEqual(result.returncode, 0, result.stderr)

                    downloads = sum(
                        line.endswith("/" + name)
                        for line in calls.read_text().splitlines()
                    )

                    self.assertEqual(downloads, 0 if mode == "valid" else 1)

                    self.assertEqual(
                        (transfer / "name").read_bytes(),
                        (name + "\n").encode()
                    )

                    self.assertFalse((transfer / "sdk.tar").exists())
                    result = subprocess.run(
                        ["bash", "-c", bundler],
                        cwd=work, env=env, capture_output=True, text=True, timeout=30
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    env["RUNTIME_SHA256"] = (work / "github-output").read_text().strip().split("=", 1)[1]
                    shutil.copytree(transfer, work / "sdk-transfer")
                    if mode == "bad-transfer":
                        (work / "sdk-transfer/runtime.tar.gz").write_bytes(b"bad")

                    result = subprocess.run(
                        ["bash", "-c", consumer],
                        cwd=work, env=env, capture_output=True,
                        text=True, timeout=30
                    )

                    if mode in ("bad-transfer"):
                        self.assertNotEqual(result.returncode, 0)
                        self.assertFalse((work / "apk-runtime").exists())
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn("fixture-apk", result.stdout)

    def test_all_readme_languages_are_documentation_only(self):
        names = (b"README.md", b"README.en.md", b"README.ru.md", b"README.zh.md")
        raw = b"".join(entry(name) for name in names)
        for name in names:
            with self.subTest(name=name):
                self.assertEqual(ci.classify(entry(name)), "docs")
                self.assertEqual(ci.classify(entry(name, new=b"120000")), "full")
                self.assertEqual(ci.classify(entry(name, new=b"100755")), "full")
        self.assertEqual(ci.classify(raw), "docs")
        self.assertEqual(ci.classify(raw + entry(b"build/build-apk.sh")), "full")
        for event, ref in (("pull_request", "refs/pull/180/merge"),
                           ("push", "refs/heads/master")):
            with patch.object(ci, "git", side_effect=[b"", raw]):
                self.assertEqual(ci.select(ARCHES, BASE, HEAD, False, event, ref, REPO),
                                 ("docs", [], None))
        self.assertEqual(ci.select(ARCHES, BASE, HEAD, True, "push",
                                   "refs/tags/v1", REPO), ("full", ARCHES, None))

    def test_docs_and_ui(self):
        docs = entry(b"README.md") + entry(b"docs/security/package-feed.md")
        self.assertEqual(ci.classify(docs), "docs")
        self.assertEqual(ci.classify(entry(b"docs/new.md", b"000000", b"100644", b"A")), "docs")
        self.assertEqual(ci.classify(docs + entry(UI)), "ui")
        self.assertEqual(ci.classify(entry(UI)), "ui")

    def test_checks_integration_and_package_boundaries(self):
        checks = entry(b".github/workflows/coverage.yml") + entry(b"test/test-language-warnings.py")
        runtime = entry(b"package/zirgozar/files/zgz-dns")
        init = entry(b"package/zirgozar/files/zirgozar.init", b"100755", b"100755")
        self.assertEqual(ci.classify(checks), "checks")
        self.assertEqual(ci.classify(checks + entry(UI)), "ui")
        self.assertEqual(ci.classify(checks + runtime), "integration")
        self.assertEqual(ci.classify(init), "integration")
        self.assertEqual(ci.classify(entry(b"package/zirgozar/files/luci.zirgozar")), "integration")
        for name in (b"zirgozar-server.init", b"luci.zirgozar_clients"):
            self.assertEqual(ci.classify(entry(b"package/zirgozar/files/" + name, b"100755", b"100755")), "integration")
        for name in (b"zirgozarXinit", b"luciXzirgozar", b"zirgozar.init.bak", b"luci.zirgozar_extra"):
            self.assertEqual(ci.classify(entry(b"package/zirgozar/files/" + name)), "full")
        self.assertEqual(ci.classify(entry(b"test/test-repeatable-packages.sh")), "full")
        self.assertEqual(ci.classify(entry(b"test/test-unified-packages.py")), "full")
        self.assertEqual(ci.classify(entry(b"build/ci-scope.py")), "full")
        self.assertEqual(ci.classify(entry(b"build/ci-architectures.json")), "full")
        self.assertEqual(ci.classify(entry(b"build/supported-device-targets.json")), "full")
        self.assertEqual(ci.classify(entry(UI, new=b"100755")), "full")
        self.assertEqual(ci.classify(entry(b"test/test-ui.js", new=b"120000")), "full")
        with patch.object(ci, "git", side_effect=[b"", checks]):
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, False, "pull_request", "refs/pull/1/merge", REPO), ("checks", [], None))
        with patch.object(ci, "git", side_effect=[b"", runtime]):
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, False, "pull_request", "refs/pull/1/merge", REPO), ("integration", sorted(ci.SMOKE_ARCHES), None))
        with patch.object(ci, "git", side_effect=[b"", runtime]), patch.object(ci, "reusable_run", return_value=None):
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, False, "push", "refs/heads/master", REPO), ("full", ARCHES, None))
        with patch.object(ci, "git", side_effect=[b"", entry(b"README.md")]):
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, False, "pull_request", "refs/pull/1/merge", REPO), ("docs", [], None))
        with patch.object(ci, "git") as git:
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, True, "push", "refs/tags/v1", REPO), ("full", ARCHES, None))
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, True, "workflow_dispatch", "refs/heads/master", REPO), ("full", ARCHES, None))
            git.assert_not_called()

    def test_unknown_changes_fail_full(self):
        for raw in (b"", b"broken", entry(b"docs/link.md", new=b"120000"),
                    entry(b"README.md", new=b"100755"), entry(b"docs/tool.sh"),
                    entry(b".github/workflows/release.yml"), entry(b"build/build-apk.sh"),
                    entry(b"package/zirgozar/files/zirgozar.config"),
                    entry(b"README.md", status=b"R100"),
                    entry(b"docs/a.md") + entry(b"tools/amnezia/main.go"),
                    entry(UI) + entry(b"package/luci-app-zirgozar/Makefile")):
            with self.subTest(raw=raw):
                self.assertEqual(ci.classify(raw), "full")

    def test_actual_git_diff(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            def run(*args):
                return subprocess.check_output(["git", *args], cwd=root, stderr=subprocess.DEVNULL).strip()
            run("init", "-q")
            run("config", "user.name", "CI test")
            run("config", "user.email", "ci@example.invalid")
            (root / "README.md").write_text("before\n")
            (root / "runtime.sh").write_text("old\n")
            run("add", ".")
            run("commit", "-qm", "base")
            base = run("rev-parse", "HEAD").decode()
            (root / "README.md").write_text("after\n")
            run("commit", "-qam", "docs")
            with patch.object(ci, "ROOT", root):
                raw = ci.git("diff", "--raw", "-z", "--no-renames", "--no-ext-diff", "--ignore-submodules=none", base, "HEAD", "--")
                self.assertEqual(ci.classify(raw), "docs")
                (root / "runtime.sh").rename(root / "renamed.md")
                run("add", "-A")
                run("commit", "-qm", "rename")
                raw = ci.git("diff", "--raw", "-z", "--no-renames", base, "HEAD", "--")
                self.assertEqual(ci.classify(raw), "full")

    def test_native_feed_does_not_compile_sstp(self):
        root = source.parents[1]
        feed = (root / ".github/workflows/package-feed.yml").read_text()
        for name in ("package-feed.yml", "release.yml", "release-sstp.yml"):
            with self.subTest(workflow=name):
                workflow = (root / ".github/workflows" / name).read_text()
                self.assertNotIn("build_sstp", workflow)
        self.assertNotIn("build/build-sstp.sh", feed)
        self.assertNotIn("build/build-sstp-targets.py", feed)
        self.assertIn("python3 test/test-package-feed-native.py", feed)
        self.assertIn("python3 test/test-package-feed.py", feed)
        self.assertIn("sha256sum --check", feed)
        release = (root / ".github/workflows/release-sstp.yml").read_text()
        self.assertIn("python3 build/build-sstp-targets.py", release)
        self.assertIn("python3 build/extend-sstp-matrix.py build", release)
        self.assertIn("Verify signed SSTP provenance", release)
        self.assertNotIn("build_sstp", source.read_text())

    def test_manifest(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "arches.json"
            path.write_text(json.dumps(ARCHES))
            self.assertEqual(ci.architectures(path), ARCHES)
            for bad in ([], ARCHES + [ARCHES[0]], ["x86_64"], ARCHES + ["bad arch"]):
                path.write_text(json.dumps(bad))
                with self.assertRaises(ValueError):
                    ci.architectures(path)

    def test_full_and_fallback(self):
        with patch.object(ci, "git") as git:
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, True, "push", "refs/heads/master", REPO), ("full", ARCHES, None))
            git.assert_not_called()
            git.side_effect = subprocess.CalledProcessError(1, "git")
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, False, "pull_request", "refs/pull/1/merge", REPO), ("full", ARCHES, None))
        with patch.object(ci, "git", side_effect=[b"", entry(UI)]), patch.object(ci, "reusable_run", side_effect=OSError):
            self.assertEqual(ci.select(ARCHES, BASE, HEAD, False, "push", "refs/heads/master", REPO), ("ui", sorted(ci.SMOKE_ARCHES), None))

    def test_pr_validation_marker(self):
        marker = ci.validation_marker(1, BASE, SOURCE, TREE)
        self.assertNotEqual(marker, ci.validation_marker(2, BASE, SOURCE, TREE))
        self.assertNotEqual(marker, ci.validation_marker(1, HEAD, SOURCE, TREE))
        self.assertNotEqual(marker, ci.validation_marker(1, BASE, HEAD, TREE))
        self.assertNotEqual(marker, ci.validation_marker(1, BASE, SOURCE, HEAD))
        with patch.object(ci, "git", return_value=f"{BASE}\n{SOURCE}\n{TREE}\n".encode()):
            self.assertEqual(ci.pr_validation_marker("1", BASE, SOURCE), marker)
            self.assertEqual(ci.pr_validation_marker("1", HEAD, SOURCE), "")
            self.assertEqual(ci.pr_validation_marker("1", BASE, HEAD), "")
        with patch.object(ci, "git", side_effect=subprocess.CalledProcessError(1, "git")):
            self.assertEqual(ci.pr_validation_marker("1", BASE, SOURCE), "")

    def test_prior_full_package_evidence(self):
        previous = "e" * 40
        old_tree = "f" * 40
        cumulative = entry(b"build/build-apk.sh")
        delta = entry(b"test/test-ui.js")
        run = {"id": 123, "status": "completed", "conclusion": "success",
               "event": "pull_request", "head_sha": previous,
               "head_repository": {"full_name": REPO}}
        marker = ci.validation_marker(1, BASE, previous, old_tree)
        names = ["scope", "test", "security / source-security", "coverage / coverage",
                 "parser-fuzzing / fuzz", "parser-fuzzing / clusterfuzzlite",
                 "package-feed / staging", "package-feed / native",
                 "codeql / analyze (actions)", "codeql / analyze (python)",
                 "codeql / analyze (javascript-typescript)"]
        names += [f"build ({a}, {a})" for a in ARCHES]
        jobs = [{"name": n, "status": "completed", "conclusion": "success"} for n in names]
        jobs[0]["steps"] = [{"name": marker, "status": "completed", "conclusion": "success"}]
        def selection(change, recorded_jobs, recorded_run=run, checked_base=BASE):
            responses = [b"", cumulative, f"{checked_base}\n{SOURCE}\n{TREE}\n".encode(),
                         b"", old_tree.encode(), change]
            with patch.object(ci, "git", side_effect=responses), patch.object(
                    ci, "api", side_effect=[{"workflow_runs": [recorded_run]}, {"jobs": recorded_jobs}]):
                return ci.select(ARCHES, BASE, HEAD, False, "pull_request", "refs/pull/1/merge",
                                 REPO, "1", SOURCE, previous)
        self.assertEqual(selection(delta, jobs), ("checks", [], 123))
        self.assertEqual(selection(delta, jobs[:-1]), ("full", ARCHES, None))
        self.assertEqual(selection(entry(UI), jobs), ("full", ARCHES, None))
        self.assertEqual(selection(entry(b"build/build-apk.sh"), jobs), ("full", ARCHES, None))
        self.assertEqual(selection(delta, jobs, dict(run, conclusion="failure")), ("full", ARCHES, None))
        self.assertEqual(selection(delta, jobs, checked_base=HEAD), ("full", ARCHES, None))
        jobs[0]["steps"][0]["name"] = ci.validation_marker(2, BASE, previous, old_tree)
        self.assertEqual(selection(delta, jobs), ("full", ARCHES, None))

    def test_reuse_requires_exact_success(self):
        pr = {"number": 1, "head": {"sha": SOURCE, "repo": {"full_name": REPO}},
              "base": {"ref": "master"}, "merged_at": "2026-01-01", "merge_commit_sha": HEAD}
        run = {"id": 123, "status": "completed", "conclusion": "success", "event": "pull_request",
               "head_sha": SOURCE, "head_repository": {"full_name": REPO}, "pull_requests": []}
        marker = ci.validation_marker(1, BASE, SOURCE, TREE)
        names = ["scope", "test", "security / source-security", "coverage / coverage", "parser-fuzzing / fuzz",
                 "parser-fuzzing / clusterfuzzlite", "package-feed / staging", "package-feed / native",
                 "codeql / analyze (actions)", "codeql / analyze (python)", "codeql / analyze (javascript-typescript)"]
        names += [f"build ({a}, {a})" for a in ARCHES]
        jobs = [{"name": n, "status": "completed", "conclusion": "success"} for n in names]
        evidence = {"name": marker, "status": "completed", "conclusion": "success"}
        jobs[0]["steps"] = [evidence]
        self.assertTrue(ci.matches_run(run, pr, REPO))
        self.assertFalse(ci.matches_run(dict(run, head_sha=HEAD), pr, REPO))
        self.assertFalse(ci.matches_run(dict(run, conclusion="failure"), pr, REPO))
        self.assertFalse(ci.matches_run(dict(run, head_repository={"full_name": "other/repo"}), pr, REPO))
        self.assertTrue(ci.complete_jobs(jobs, ARCHES, marker))
        self.assertFalse(ci.complete_jobs(jobs[:-1], ARCHES, marker))
        self.assertFalse(ci.complete_jobs(jobs, ARCHES, ci.validation_marker(1, BASE, SOURCE, HEAD)))
        self.assertFalse(ci.complete_jobs([dict(j, conclusion="skipped") if j["name"] == "test" else j for j in jobs], ARCHES, marker))
        responses = [[{"number": 1}], pr, {"workflow_runs": [run]}, {"jobs": jobs}]
        with patch.object(ci, "api", side_effect=responses), patch.object(ci, "git", return_value=TREE.encode()):
            self.assertEqual(ci.reusable_run(BASE, HEAD, REPO, ARCHES), 123)
        with patch.object(ci, "api", side_effect=responses), patch.object(ci, "git", return_value=HEAD.encode()):
            self.assertIsNone(ci.reusable_run(BASE, HEAD, REPO, ARCHES))
        jobs[0]["steps"] = []
        self.assertFalse(ci.complete_jobs(jobs, ARCHES, marker))
        jobs[0]["steps"] = [dict(evidence, conclusion="skipped")]
        self.assertFalse(ci.complete_jobs(jobs, ARCHES, marker))


    def test_release_matrix_matches_device_policy(self):
        root = source.parents[1]
        selected = ci.release_architectures(root)
        self.assertEqual(set(selected), {
            "aarch64_cortex-a53", "arm_cortex-a7_neon-vfpv4", "arm_cortex-a9",
            "arm_cortex-a9_vfpv3-d16", "mipsel_24kc", "mips_24kc", "x86_64",
        })
        self.assertEqual(len(selected), 7)
        self.assertEqual(len(ci.architectures(root / "build/ci-architectures.json")), 30)

    def test_scope_output_contract(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            (root / "build").mkdir()
            (root / "build/ci-architectures.json").write_text(json.dumps(ARCHES))
            (root / "build/supported-device-targets.json").write_text(json.dumps({
                "apk": {"release": "25.12.7", "targets": {"fixture/" + a: a for a in ARCHES}},
                "ipk": {"release": "24.10.6", "targets": {"fixture/" + a: a for a in ARCHES}},
            }))
            output, summary = root / "output", root / "summary"
            env = {"GITHUB_OUTPUT": str(output), "GITHUB_STEP_SUMMARY": str(summary),
                   "GITHUB_EVENT_NAME": "pull_request", "PR_NUMBER": "1",
                   "BASE_SHA": BASE, "GITHUB_SHA": HEAD, "PR_HEAD_SHA": SOURCE}
            marker = ci.validation_marker(1, BASE, SOURCE, TREE)
            with patch.object(ci, "ROOT", root), \
                    patch.object(sys, "argv", ["ci-scope.py"]), \
                    patch.dict(os.environ, env, clear=True), \
                    patch.object(ci, "pr_validation_marker", return_value=marker):
                for mode, selected, reused in (("full", ARCHES, None),
                                                ("integration", sorted(ci.SMOKE_ARCHES), None),
                                                ("checks", [], 123),
                                                ("checks", [], None),
                                                ("docs", [], None),
                                                ("reuse", ARCHES, 123)):
                    with self.subTest(mode=mode, reused=reused):
                        output.write_text("")
                        summary.write_text("")
                        with patch.object(ci, "select", return_value=(mode, selected, reused)):
                            ci.main()
                        fields = dict(line.split("=", 1) for line in output.read_text().splitlines())
                        self.assertEqual(fields["mode"], mode)
                        self.assertEqual(json.loads(fields["matrix"]),
                                         [{"name": a, "openwrt_arch": a} for a in selected])
                        self.assertEqual(fields["reuse_run"], "123" if mode == "reuse" else "")
                        self.assertEqual(fields["validation_marker"],
                                         marker if mode in ("full", "integration") else "")
                        self.assertIn(f"CI scope: {mode}", summary.read_text())
                        if mode == "checks":
                            self.assertIn("package builds: 0", summary.read_text())
                            if reused:
                                self.assertIn("PR run 123", summary.read_text())


if __name__ == "__main__":
    unittest.main()
