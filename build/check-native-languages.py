#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Compile standalone ucode scripts and collect parser lint on fixed fixtures."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from collections import Counter

ROOT = Path(__file__).resolve().parents[1]
PARSER = "package/zirgozar/files/zgz-parse"


def lint_warnings(stderr):
    warnings = []
    for line in stderr.splitlines():
        match = re.match(r"^gawk: (?:.*?:[0-9]+: )?warning: (.*)$", line)
        if match:
            warnings.append(match.group(1))
    return Counter(warnings)


def lint_parser(source, fixture):
    with tempfile.NamedTemporaryFile(mode="wb", suffix=".awk") as file:
        file.write(source)
        file.flush()
        return subprocess.run(["gawk", "--lint", "-f", file.name], input=fixture,
                              capture_output=True, text=True, timeout=45, cwd=ROOT,
                              env=dict(os.environ, LC_ALL="C"))

def main(output):
    output.mkdir(parents=True, exist_ok=True)
    files = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
    compiled = []
    failures = []
    with tempfile.TemporaryDirectory(prefix="zgz-ucode-compile-") as directory:
        for name in files:
            path = ROOT / name
            if not name or not path.is_file() or path.is_symlink():
                continue
            with path.open("rb") as source:
                first = source.readline(256).decode("utf-8", errors="replace").strip()
            if not first.startswith("#!/usr/bin/ucode"):
                continue
            flags = ["-S"] if "-S" in first.split()[1:] else []
            result = subprocess.run(["ucode", *flags, "-c", "-o", str(Path(directory) / "compiled.uc"), str(path)],
                                    capture_output=True, text=True, timeout=45)
            compiled.append(dict(path=name, returncode=result.returncode, stderr=result.stderr))
            if result.returncode:
                failures.append(name)
    assert compiled, "no standalone ucode scripts found"
    fixture = ("vless://11111111-2222-3333-4444-555555555555@192.0.2.1:443?security=none&type=tcp#Lint\n"
               "invalid-test-input\n")
    parser = ROOT / PARSER
    result = lint_parser(parser.read_bytes(), fixture)
    (output / "awk-lint.txt").write_text(result.stderr)
    new_warnings = Counter()
    baseline = os.environ.get("WARNING_BASE", "")
    if baseline:
        source = subprocess.check_output(["git", "show", f"{baseline}:{PARSER}"], cwd=ROOT)
        previous = lint_parser(source, fixture)
        if previous.returncode:
            raise RuntimeError("AWK baseline lint failed")
        new_warnings = lint_warnings(result.stderr) - lint_warnings(previous.stderr)
        (output / "awk-new-warnings.json").write_text(json.dumps(dict(new_warnings), indent=2) + "\n")
    (output / "ucode-compile.json").write_text(json.dumps(compiled, indent=2) + "\n")
    help_result = subprocess.run(["ucode", "-h"], text=True, capture_output=True, timeout=10)
    (output / "versions.txt").write_text(subprocess.check_output(["gawk", "--version"], text=True)
                                          + "ucode source revision: 20eb2ca94a87ffdcc1515aa9b3a974d349addc6a\n"
                                          + help_result.stdout + help_result.stderr)
    summary = (f"## Native language diagnostics\n\nCompiled {len(compiled)} standalone ucode scripts; "
               f"failures: {len(failures)}. GNU awk lint exit: {result.returncode}; "
               f"new AWK warnings: {sum(new_warnings.values())}. "
               "The AWK warning log covers only the fixed fixture.\n")
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as handle:
            handle.write(summary)
    for item in compiled:
        if item["returncode"]:
            print(item["path"], item["stderr"])
    if result.returncode:
        print(result.stderr)
    if new_warnings:
        print("New AWK lint warnings:", dict(new_warnings))
    return int(bool(failures or result.returncode or new_warnings))

if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1])))
