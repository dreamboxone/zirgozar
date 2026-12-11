#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Regression tests for the warning ratchet; no shell execution required."""
import importlib.util
from pathlib import Path

path = Path(__file__).resolve().parents[1] / "build/check-shell-warnings.py"
spec = importlib.util.spec_from_file_location("warning_policy", path)
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)

def finding(**changes):
    return dict(file="example.sh", level="warning", code=2086, message="Quote expansion",
                source_line="echo $value", line=4, column=6) | changes

assert policy.shell_type("example", b"#!/bin/sh\n") == "sh"
assert policy.shell_type("example", b"#!/usr/bin/env bash\n") == "bash"
assert policy.shell_type("example.sh", b"# comment\n") == "sh"
assert policy.shell_type("example", b"#!/usr/bin/awk -f\n") is None
old = finding()
moved = finding(line=10)
assert policy.classify([moved], [old]) == ([], [moved])
assert policy.classify([old, moved], [old]) == ([moved], [old])
assert policy.classify([], [old]) == ([], [])
for changed in (finding(source_line="cat $value"), finding(file="other.sh"),
                finding(code=2034), finding(message="Different warning")):
    assert policy.classify([changed], [old]) == ([changed], [])
error = finding(level="error")
assert policy.classify([error], [error]) == ([error], [])
print("Warning policy: movement, duplicates, edited source and unconditional error rejection passed")
