#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Verify the comparison policy without installing or running the linters."""
import importlib.util
from pathlib import Path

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
print("Language warning policy: movement, duplication, edits and fatal diagnostics passed")
