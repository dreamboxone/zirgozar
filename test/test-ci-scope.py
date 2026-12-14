# SPDX-License-Identifier: AGPL-3.0-or-later
"""Regression checks for the CI change classifier and exact-tree reuse gate."""

import importlib.util
import json
from pathlib import Path
import subprocess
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
    def test_docs_and_ui(self):
        docs = entry(b"README.md") + entry(b"docs/security/package-feed.md")
        self.assertEqual(ci.classify(docs), "docs")
        self.assertEqual(ci.classify(entry(b"docs/new.md", b"000000", b"100644", b"A")), "docs")
        self.assertEqual(ci.classify(docs + entry(UI)), "ui")
        self.assertEqual(ci.classify(entry(UI)), "ui")

    def test_unknown_changes_fail_full(self):
        for raw in (b"", b"broken", entry(b"docs/link.md", new=b"120000"),
                    entry(b"README.md", new=b"100755"), entry(b"docs/tool.sh"),
                    entry(b".github/workflows/release.yml"), entry(b"build/build-apk.sh"),
                    entry(b"package/zirgozar/files/zgz-dns"),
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


if __name__ == "__main__":
    unittest.main()
