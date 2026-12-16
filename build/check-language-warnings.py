#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Compare scoped JavaScript/Python diagnostics against the same trusted base."""
from collections import Counter
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
INITIAL_BASE = "a41291634ae7896496f26f3075ff6b1ff4141780"

def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)

def classify(current, previous):
    def key(item):
        return tuple(item[k] for k in ("path", "code", "message", "source"))
    counts = Counter(key(item) for item in previous)
    new, retained = [], []
    for item in current:
        fingerprint = key(item)
        if not item["fatal"] and counts[fingerprint]:
            retained.append(item)
            counts[fingerprint] -= 1
        else:
            new.append(item)
    return new, retained

def load_reviewed_findings(manifest):
    # The inventory references immutable source, not a mutable warning baseline.
    # Preserve the full diagnostic report and match exact source fingerprints.
    base = manifest["reviewed_base"]
    if not re.fullmatch(r"[a-f0-9]{40}", base):
        raise ValueError("Invalid reviewed source commit")
    sources = {}
    seen = set()
    reviewed = []
    for item in manifest["findings"]:
        path, line, column, name, category = (
            item[key] for key in ("path", "line", "column", "name", "category"))
        location = (path, line, column)
        if location in seen or category not in manifest["reasons"]:
            raise ValueError(f"Invalid reviewed warning: {location}")
        seen.add(location)
        if path not in sources:
            sources[path] = git("show", f"{base}:{path}").decode("utf-8").splitlines()
        source = sources[path][line - 1]
        if source[column - 1:column - 1 + len(name)] != name:
            raise ValueError(f"Reviewed binding does not match source: {location}")
        if category == "c" and not re.search(r"catch\s*\(\s*" + re.escape(name) + r"\s*\)", source):
            raise ValueError(f"Invalid catch binding review: {location}")
        reviewed.append(dict(path=path, code="no-unused-vars",
                             message=f"'{name}' is defined but never used.",
                             source=source.strip(), line=line, column=column,
                             fatal=False))
    return reviewed

def normalize(root, path, code, message, line, column, fatal=False):
    path = Path(path)
    if not path.is_absolute():
        path = root / path
    relative = path.resolve().relative_to(root.resolve()).as_posix()
    lines = path.read_text(encoding="utf-8").splitlines()
    source = lines[line - 1].strip() if 1 <= line <= len(lines) else ""
    return dict(path=relative, code=code, message=message, line=line,
                column=column, source=source, fatal=fatal)

def invoke(command, cwd):
    result = subprocess.run(command, cwd=cwd, text=True, capture_output=True, timeout=180)
    if result.returncode not in (0, 1):
        raise RuntimeError(f"Lint tool failed ({result.returncode}): {result.stderr}")
    return json.loads(result.stdout)

def analyze(root, names, eslint, ruff):
    findings = []
    js = [name for name in names if name.endswith((".js", ".cjs"))]
    py = [name for name in names if name.endswith(".py")]
    if js:
        records = invoke([eslint, "--config", str(ROOT / "build/eslint-ci.config.mjs"),
                          "--no-ignore", "--no-inline-config", "--format", "json", "--", *js], root)
        assert len(records) == len(js), "ESLint did not report all selected files"
        for record in records:
            for msg in record["messages"]:
                findings.append(normalize(root, record["filePath"], msg["ruleId"] or "parser",
                                          msg["message"], msg.get("line") or 1, msg.get("column") or 1,
                                          bool(msg.get("fatal")) or msg["ruleId"] is None))
    if py:
        records = invoke([ruff, "check", "--isolated", "--no-cache", "--ignore-noqa",
                          "--select", "F,E9,B", "--output-format", "json", "--", *py], root)
        for msg in records:
            loc = msg["location"]
            findings.append(normalize(root, msg["filename"], msg["code"] or "parser", msg["message"],
                                      loc["row"], loc["column"], msg["code"] == "invalid-syntax"))
    return findings

def main(base, output, eslint, ruff):
    if not base or set(base) == {"0"}:
        base = INITIAL_BASE
    if not re.fullmatch(r"[a-f0-9]{40,64}", base):
        raise ValueError("Invalid baseline")
    git("cat-file", "-e", base + "^{commit}")
    historical = {}
    for entry in git("ls-tree", "-r", "-z", base).split(b"\0"):
        if entry:
            meta, name = entry.split(b"\t", 1)
            mode, kind, oid = meta.split()
            if kind == b"blob" and mode in (b"100644", b"100755"):
                historical[os.fsdecode(name)] = oid.decode()
    names = []
    for raw in git("ls-files", "-z").split(b"\0"):
        name = os.fsdecode(raw)
        path = ROOT / name
        if name.endswith((".js", ".cjs", ".py")) and path.is_file() and not path.is_symlink():
            names.append(name)
    assert any(n.endswith(".js") for n in names) and any(n.endswith(".py") for n in names)
    previous_names = [name for name in names if name in historical]
    with tempfile.TemporaryDirectory(prefix="zgz-language-lint-") as directory:
        current_root = Path(directory) / "current"
        previous_root = Path(directory) / "previous"
        for root, selected in ((current_root, names), (previous_root, previous_names)):
            root.mkdir()
            for name in selected:
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes((ROOT / name).read_bytes() if root == current_root
                                   else git("cat-file", "blob", historical[name]))
        current = analyze(current_root, names, eslint, ruff)
        previous = analyze(previous_root, previous_names, eslint, ruff)
        new, retained = classify(current, previous)
    manifest = json.loads((ROOT / "build/reviewed-js-warnings.json").read_text(encoding="utf-8"))
    pending, accepted = classify(current, load_reviewed_findings(manifest))
    output.mkdir(parents=True, exist_ok=True)
    report = dict(baseline=base, head=git("rev-parse", "HEAD").decode().strip(),
                  eslint=subprocess.check_output([eslint, "--version"], text=True).strip(),
                  ruff=subprocess.check_output([ruff, "--version"], text=True).strip(),
                  files=names, new_findings=new, retained_findings=retained,
                  reviewed_findings=accepted, unreviewed_findings=pending)
    (output / "warnings.json").write_text(json.dumps(report, indent=2) + "\n")
    summary = (f"## JavaScript and Python warning policy\n\n"
               f"Checked {len(names)} files. New findings: **{len(new)}**; "
               f"retained findings: **{len(retained)}**. "
               f"Reviewed: **{len(accepted)}**; unreviewed: **{len(pending)}**.\n")
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as handle:
            handle.write(summary)
    for item in new:
        print(f"{item['path']}:{item['line']}:{item['column']} {item['code']} {item['message']}")
    for item in pending:
        print(f"Unreviewed: {item['path']}:{item['line']}:{item['column']} {item['code']} {item['message']}")
    return int(bool(new or pending))

if __name__ == "__main__":
    sys.exit(main(sys.argv[1], Path(sys.argv[2]), sys.argv[3], sys.argv[4]))
