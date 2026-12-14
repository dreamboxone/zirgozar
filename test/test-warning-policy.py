#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Regression tests for the warning ratchet; no shell execution required."""
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
from unittest.mock import patch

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
runtime = "package/zirgozar/files/"
assert policy.target_shell_type(runtime + "zgz-test", b"#!/bin/sh\n") == "busybox"
assert policy.target_shell_type(runtime + "zirgozar.init", b"#!/bin/sh /etc/rc.common\n") == "busybox"
assert policy.target_shell_type(runtime + "zgz-parse", b"#!/usr/bin/awk -f\n") is None
assert policy.target_shell_type(runtime + "helper", b"#!/usr/bin/env bash\n") is None
assert policy.target_shell_type("test/example.sh", b"#!/bin/sh\n") is None
assert policy.target_shell_type("build/example.sh", b"#!/bin/sh\n") is None
# The separate target scan does not change the original portability scope.
assert policy.shell_type(runtime + "zirgozar.init", b"#!/bin/sh /etc/rc.common\n") is None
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


# Exercise complete report production with an actual temporary Git history.
# ShellCheck diagnostics are fixture data here; the security job separately
# invokes the real scanner and BusyBox interpreter on repository sources.
with tempfile.TemporaryDirectory() as work:
    root = Path(work)

    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root).strip()

    git("init", "-q")
    git("config", "user.name", "Warning fixture")
    git("config", "user.email", "fixture@example.invalid")
    source = root / "example.sh"
    source.write_text("#!/bin/sh\n echo $value\n")
    git("add", "example.sh")
    git("commit", "-qm", "base")
    base = git("rev-parse", "HEAD").decode()
    report = root / "report.json"
    initial = finding(file="example.sh", source_line="echo $value", line=2)

    def diagnostic_fixture(name, source, shell, binary):
        assert name == "example.sh" and shell == "sh" and binary == "shellcheck"
        count = source.count(b"echo $value")
        return [initial | {"line": index + 2} for index in range(count)]

    real_check_output = subprocess.check_output

    def tool_output(args, **kwargs):
        if args == ["shellcheck", "--version"]:
            return "fixture version"
        return real_check_output(args, **kwargs)

    with patch.object(policy, "ROOT", root), \
            patch.object(policy, "diagnostics", side_effect=diagnostic_fixture), \
            patch.object(policy.subprocess, "check_output", side_effect=tool_output):
        assert policy.scan(base, report) == 0
        data = json.loads(report.read_text())
        assert data["scripts_checked"] == 1
        assert len(data["retained_findings"]) == 1 and not data["new_findings"]
        source.write_text("#!/bin/sh\n echo $value\n echo $value\n")
        assert policy.scan(base, report) == 1
        data = json.loads(report.read_text())
        assert len(data["retained_findings"]) == 1 and len(data["new_findings"]) == 1
        source.write_text("#!/bin/sh\n echo fixed\n")
        assert policy.scan(base, report) == 0
        data = json.loads(report.read_text())
        assert not data["new_findings"] and not data["retained_findings"]
        try:
            policy.scan("invalid", report)
        except ValueError:
            pass
        else:
            raise AssertionError("invalid warning baseline accepted")
print("Warning report generation and historical Git comparison passed")
