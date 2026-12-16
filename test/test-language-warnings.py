#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Verify the comparison policy and exercise the real linters when supplied."""
import importlib.util
import json
import os
import subprocess
from pathlib import Path
import sys
import tempfile
from unittest.mock import patch

path = Path(__file__).resolve().parents[1] / "build/check-language-warnings.py"
spec = importlib.util.spec_from_file_location("language_warnings", path)
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)

def finding(**changes):
    return dict(path="file.js", code="no-undef", message="Unknown variable",
                line=4, column=1, source="foo()", fatal=False) | changes

old = finding()
moved = finding(line=12)
assert policy.classify([moved], [old]) == ([], [moved])
assert policy.classify([old, moved], [old]) == ([moved], [old])
assert policy.classify([], [old]) == ([], [])
changed = finding(source="bar()")
assert policy.classify([changed], [old]) == ([changed], [])
fatal = finding(fatal=True)
assert policy.classify([fatal], [fatal]) == ([fatal], [])
manifest = __import__("json").loads((path.parents[1] / "build/reviewed-js-warnings.json").read_text())
reviewed = policy.load_reviewed_findings(manifest)
assert len(reviewed) == len(manifest["findings"]) == 197
assert policy.classify(reviewed, reviewed) == ([], reviewed)
assert policy.classify(reviewed + reviewed[:1], reviewed)[0] == reviewed[:1]
assert policy.classify([dict(reviewed[0], source="changed binding")], reviewed)[0]
print("Language warning policy: movement, duplication, edits, fatal diagnostics and exact review inventory passed")

# Run the real tools in CI. In particular, LuCI's function-body syntax
# must be accepted without hiding genuine syntax or undefined-name errors.
if len(sys.argv) > 1:
    assert len(sys.argv) == 3
    with tempfile.TemporaryDirectory(prefix="zgz-lint-fixtures-") as directory:
        root = Path(directory)
        fixtures = {
            "package/luci-app-zirgozar/valid.js": "'use strict';\n'require view';\nreturn view.extend({});\n",
            "package/luci-app-zirgozar/alias.js": "'use strict';\n'require zirgozar.ui as exampleUI';\nreturn exampleUI.page([]);\n",
            "package/luci-app-zirgozar/no-alias.js": "return exampleUI.page([]);\n",
            "package/luci-app-zirgozar/comment.js": "/* 'require zirgozar.ui as fakeUI'; */\nreturn fakeUI.page([]);\n",
            "package/luci-app-zirgozar/default-name.js": "'require zirgozar.ui';\nreturn zirgozar_ui.page([]);\n",
            "package/luci-app-zirgozar/browser.js": "return [getComputedStyle(document.body), new DecompressionStream('gzip'), structuredClone({})];\n",
            "package/luci-app-zirgozar/undefined.js": "return unknownFixtureName;\n",
            "package/luci-app-zirgozar/node-only.js": "return require('fs');\n",
            "package/luci-app-zirgozar/invalid.js": "const = ;\n",
            "test/valid.js": "if (process.argv.length) return;\n",
            "test/valid.cjs": "module.exports = 1;\n",
            "ordinary.js": "return 1;\n",
            "valid.py": "value = 1\nprint(value)\n",
            "undefined.py": "print(unknown_fixture_name)\n",
            "invalid.py": "def broken(:\n",
        }
        for name, source in fixtures.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(source, encoding="utf-8")
        findings = policy.analyze(root, list(fixtures), sys.argv[1], sys.argv[2])
        by_path = {}
        for item in findings:
            by_path.setdefault(item["path"], []).append(item)
        for name in ("package/luci-app-zirgozar/valid.js", "package/luci-app-zirgozar/alias.js",
                     "package/luci-app-zirgozar/default-name.js", "package/luci-app-zirgozar/browser.js",
                     "test/valid.js", "test/valid.cjs", "valid.py"):
            assert name not in by_path, (name, by_path.get(name))
        for name in ("package/luci-app-zirgozar/undefined.js", "package/luci-app-zirgozar/node-only.js",
                     "package/luci-app-zirgozar/no-alias.js", "package/luci-app-zirgozar/comment.js"):
            assert any(item["code"] == "no-undef" for item in by_path[name]), by_path[name]
        for name in ("package/luci-app-zirgozar/invalid.js", "ordinary.js", "invalid.py"):
            assert any(item["fatal"] for item in by_path[name]), by_path[name]
        assert any(item["code"] == "F821" for item in by_path["undefined.py"])
    print("Real lint fixtures: LuCI and CommonJS returns accepted; genuine syntax and undefined-name errors detected")


# Exercise complete historical/current report generation with real Git
# objects. Linter subprocess output is simulated here; the earlier CI
# fixtures separately run the actual ESLint and Ruff binaries.
with tempfile.TemporaryDirectory(prefix="zgz-language-history-") as work:
    root = Path(work)

    def run_git(*args):
        return subprocess.check_output(["git", *args], cwd=root).strip()

    run_git("init", "-q")
    run_git("config", "user.name", "Warning fixture")
    run_git("config", "user.email", "fixture@example.invalid")
    js_path = root / "file.js"
    py_path = root / "sample.py"
    js_path.write_text("const unused = 1;\n")
    py_path.write_text("print(1)\n")
    (root / "linked.js").symlink_to(js_path)
    run_git("add", ".")
    run_git("commit", "-qm", "base")
    base = run_git("rev-parse", "HEAD").decode()
    review = {"reviewed_base": base, "reasons": {"p": "fixture"},
              "findings": [{"path": "file.js", "line": 1, "column": 7,
                            "name": "unused", "category": "p"}]}
    (root / "build").mkdir()
    (root / "build/reviewed-js-warnings.json").write_text(json.dumps(review))
    output = root / "report"
    summary = root / "summary.txt"
    genuine_check_output = subprocess.check_output

    def version_output(args, **kwargs):
        if args in (["eslint-fixture", "--version"], ["ruff-fixture", "--version"]):
            return "fixture version\n"
        return genuine_check_output(args, **kwargs)

    def diagnostics(command, cwd):
        names = command[command.index("--") + 1:]
        if command[0] == "eslint-fixture":
            assert "--no-inline-config" in command
            records = []
            for name in names:
                code = (cwd / name).read_text().strip()
                binding = code.split()[1]
                records.append({"filePath": str(cwd / name),
                                "messages": [{"ruleId": "no-unused-vars", "line": 1,
                                              "column": 7, "message":
                                              f"'{binding}' is defined but never used."}]})
            return records
        assert command[0] == "ruff-fixture" and "--ignore-noqa" in command
        records = []
        for name in names:
            if (cwd / name).read_text() == "def broken(:\n":
                records.append({"filename": str(cwd / name), "code": "invalid-syntax",
                                "message": "fixture syntax error",
                                "location": {"row": 1, "column": 1}})
        return records

    with patch.object(policy, "ROOT", root), \
            patch.object(policy, "invoke", side_effect=diagnostics), \
            patch.object(policy.subprocess, "check_output", side_effect=version_output), \
            patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": str(summary)}):
        assert policy.main(base, output, "eslint-fixture", "ruff-fixture") == 0
        data = json.loads((output / "warnings.json").read_text())
        assert sorted(data["files"]) == ["file.js", "sample.py"]
        assert data["baseline"] == base and data["head"] == base
        assert len(data["retained_findings"]) == len(data["reviewed_findings"]) == 1
        assert not data["new_findings"] and not data["unreviewed_findings"]
        js_path.write_text("const changed = 1;\n")
        assert policy.main(base, output, "eslint-fixture", "ruff-fixture") == 1
        data = json.loads((output / "warnings.json").read_text())
        assert len(data["new_findings"]) == len(data["unreviewed_findings"]) == 1
        assert not data["retained_findings"] and not data["reviewed_findings"]
        js_path.write_text("const unused = 1;\n")
        py_path.write_text("def broken(:\n")
        assert policy.main(base, output, "eslint-fixture", "ruff-fixture") == 1
        data = json.loads((output / "warnings.json").read_text())
        assert data["new_findings"][0]["fatal"]
        assert data["new_findings"][0]["code"] == "invalid-syntax"
        assert "unreviewed: **1**" in summary.read_text()
        for bad in (dict(review, reviewed_base="not-a-commit"),
                    dict(review, findings=review["findings"] * 2),
                    dict(review, findings=[dict(review["findings"][0], name="incorrect")]),
                    dict(review, findings=[dict(review["findings"][0], category="unknown")])):
            try:
                policy.load_reviewed_findings(bad)
            except ValueError:
                pass
            else:
                raise AssertionError("invalid warning inventory accepted")
        try:
            policy.main("invalid", output, "eslint-fixture", "ruff-fixture")
        except ValueError:
            pass
        else:
            raise AssertionError("invalid baseline accepted")
    for code in (0, 1, 2):
        result = subprocess.CompletedProcess(["fixture"], code, "[]", "fixture stderr")
        with patch.object(policy.subprocess, "run", return_value=result):
            if code < 2:
                assert policy.invoke(["fixture"], root) == []
            else:
                try:
                    policy.invoke(["fixture"], root)
                except RuntimeError:
                    pass
                else:
                    raise AssertionError("lint subprocess failure accepted")
print("Language warning reports, historical review binding and tool failures passed")
