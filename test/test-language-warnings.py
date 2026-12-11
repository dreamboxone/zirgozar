#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Verify the comparison policy and exercise the real linters when supplied."""
import importlib.util
from pathlib import Path
import sys
import tempfile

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
