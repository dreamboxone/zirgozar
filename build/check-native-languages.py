#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Compile standalone ucode scripts and collect parser lint on fixed fixtures."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]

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
    parser = ROOT / "package/zirgozar/files/zgz-parse"
    result = subprocess.run(["gawk", "--lint", "-f", str(parser)], input=fixture,
                            capture_output=True, text=True, timeout=45, cwd=ROOT,
                            env=dict(os.environ, LC_ALL="C"))
    (output / "awk-lint.txt").write_text(result.stderr)
    (output / "ucode-compile.json").write_text(json.dumps(compiled, indent=2) + "\n")
    help_result = subprocess.run(["ucode", "-h"], text=True, capture_output=True, timeout=10)
    (output / "versions.txt").write_text(subprocess.check_output(["gawk", "--version"], text=True)
                                          + "ucode source revision: 20eb2ca94a87ffdcc1515aa9b3a974d349addc6a\n"
                                          + help_result.stdout + help_result.stderr)
    summary = (f"## Native language diagnostics\n\nCompiled {len(compiled)} standalone ucode scripts; "
               f"failures: {len(failures)}. GNU awk lint exit: {result.returncode}. "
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
    return int(bool(failures or result.returncode))

if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1])))
