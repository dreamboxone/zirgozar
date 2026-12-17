#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Inventory ShellCheck warning-level findings and reject new occurrences."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
INITIAL_BASE = "3ea0de455c7f6868e67c66e379c8fa267158e597"

def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)

def shell_type(name, source):
    first = source.split(b"\n", 1)[0].decode("utf-8", errors="replace")
    if first.startswith("#!"):
        if first.endswith(("/sh", "/ash", "env sh", "env ash")):
            return "sh"
        if first.endswith(("/bash", "env bash")):
            return "bash"
    return "sh" if name.endswith(".sh") else None

def target_shell_type(name, source):
    """The shipped OpenWrt scripts use BusyBox ash, including rc.common init scripts."""
    if not name.startswith("package/zirgozar/files/"):
        return None
    first = source.split(b"\n", 1)[0].decode("utf-8", errors="replace")
    if first == "#!/bin/sh /etc/rc.common" or shell_type(name, source) == "sh":
        return "busybox"
    return None

def diagnostics(name, source, shell, binary="shellcheck"):
    # Identical stdin invocation for base and head. Do not execute source,
    # load user configuration or follow source directives outside the file.
    result = subprocess.run(
        [binary, "--norc", "--format=json", "--severity=warning", "--shell=" + shell, "-"],
        input=source, capture_output=True, cwd=ROOT, timeout=60,
    )
    if result.returncode not in (0, 1):
        raise RuntimeError(f"ShellCheck failed for {name}: {result.stderr.decode(errors='replace')}")
    findings = json.loads(result.stdout)
    assert isinstance(findings, list)
    lines = source.decode("utf-8", errors="replace").split("\n")
    for item in findings:
        item["file"] = name
        line = item["line"]
        assert 1 <= line <= len(lines), (name, line)
        item["source_line"] = lines[line - 1].strip()
    return findings

def fingerprint(item):
    return (item["file"], item["level"], item["code"], item["message"], item["source_line"])

def classify(current, previous):
    counts = Counter(fingerprint(item) for item in previous)
    new, retained = [], []
    for item in current:
        key = fingerprint(item)
        if item["level"] != "error" and counts[key]:
            counts[key] -= 1
            retained.append(item)
        else:
            new.append(item)
    return new, retained

def scan(base, output, target_busybox=False, binary="shellcheck"):
    select_shell = target_shell_type if target_busybox else shell_type
    profile = "OpenWrt BusyBox" if target_busybox else "POSIX/Bash portability"
    version = subprocess.check_output([binary, "--version"], text=True).strip()
    if not base or set(base) == {"0"}:
        base = INITIAL_BASE
    if not re.fullmatch(r"[a-f0-9]{40,64}", base):
        raise ValueError("Invalid warning baseline revision")
    git("cat-file", "-e", base + "^{commit}")
    # Read regular blobs only; a historical symlink is not shell source.
    historical = {}
    for entry in git("ls-tree", "-r", "-z", base).split(b"\0"):
        if not entry:
            continue
        meta, name = entry.split(b"\t", 1)
        mode, kind, object_id = meta.split()
        if kind == b"blob" and mode in (b"100644", b"100755"):
            historical[os.fsdecode(name)] = object_id.decode()
    new, retained = [], []
    checked = 0
    for raw_name in git("ls-files", "-z").split(b"\0"):
        if not raw_name:
            continue
        name = os.fsdecode(raw_name)
        path = ROOT / name
        if not path.is_file() or path.is_symlink():
            continue
        source = path.read_bytes()
        shell = select_shell(name, source)
        if not shell:
            continue
        checked += 1
        if target_busybox:
            # Parse the source in the actual shell family without executing it.
            subprocess.run(["busybox", "ash", "-n"], input=source, check=True, timeout=30)
        current = diagnostics(name, source, shell, binary)
        if not current:
            continue
        previous = []
        if name in historical:
            old = git("cat-file", "blob", historical[name])
            old_shell = select_shell(name, old)
            if old_shell == shell:
                previous = current if old == source else diagnostics(name, old, old_shell, binary)
        added, remaining = classify(current, previous)
        new.extend(added)
        retained.extend(remaining)
    if not checked:
        raise RuntimeError("No shell scripts were checked")
    report = {"baseline": base, "head": git("rev-parse", "HEAD").decode().strip(),
              "profile": profile, "shellcheck_version": version,
              "scripts_checked": checked, "new_findings": new, "retained_findings": retained}
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2, ensure_ascii=True) + "\n")
    summary = (f"## ShellCheck warning policy: {profile}\n\n"
               f"Checked {checked} scripts at warning severity. "
               f"New findings: **{len(new)}**; retained findings: **{len(retained)}**.\n\n"
               "Existing findings are inventoried, not certified safe. Errors always fail.\n")
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as handle:
            handle.write(summary)
    for item in new:
        print(f"{item['file']}:{item['line']}:{item['column']}: "
              f"{item['level']} SC{item['code']}: {item['message']}")
    return int(bool(new))

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    parser.add_argument("output", type=Path)
    parser.add_argument("--busybox-shellcheck", metavar="BINARY",
                        help="additional OpenWrt-specific scan using a BusyBox-aware ShellCheck")
    args = parser.parse_args()
    sys.exit(scan(args.base, args.output, bool(args.busybox_shellcheck),
                  args.busybox_shellcheck or "shellcheck"))
