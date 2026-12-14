# SPDX-License-Identifier: AGPL-3.0-or-later
"""Conservative CI scope selection; uncertainty always selects the full suite."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SMOKE_ARCHES = frozenset(("x86_64", "arm_cortex-a7_neon-vfpv4", "aarch64_generic", "mipsel_24kc"))
SHA = re.compile(r"[0-9a-f]{40}")


def architectures(path):
    values = json.loads(path.read_text(encoding="utf-8"))
    if (not isinstance(values, list) or not values
            or not all(isinstance(v, str) and re.fullmatch(r"[a-z0-9_-]+", v) for v in values)
            or len(values) != len(set(values)) or not SMOKE_ARCHES <= set(values)):
        raise ValueError("Invalid OpenWrt architecture manifest")
    return values


def classify(raw):
    """Use raw NUL-delimited diff entries, including modes; renames are disabled."""
    if not raw or not raw.endswith(b"\0"):
        return "full"
    fields = raw[:-1].split(b"\0")
    if len(fields) % 2:
        return "full"
    categories = set()
    for meta, path in zip(fields[::2], fields[1::2], strict=True):
        parts = meta.split()
        if len(parts) != 5 or parts[0] not in (b":100644", b":000000"):
            return "full"
        if parts[1] not in (b"100644", b"000000") or parts[4] not in (b"A", b"M", b"D"):
            return "full"
        if path in (b"README.md", b"README.en.md") or (path.startswith(b"docs/") and path.endswith(b".md")):
            categories.add("docs")
        elif (path.startswith(b"package/luci-app-zirgozar/root/www/luci-static/resources/")
              and path.endswith((b".js", b".css", b".json"))):
            categories.add("ui")
        else:
            return "full"
    return "ui" if "ui" in categories else "docs"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, timeout=60)


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", path], cwd=ROOT, timeout=30))


def validation_marker(number, base, source, tree):
    """Bind the runner's checked-out merge tree to its PR and both parents."""
    if type(number) is not int or number < 1:
        raise ValueError("Invalid pull request number")
    if not all(SHA.fullmatch(v) for v in (base, source, tree)):
        raise ValueError("Invalid validation revisions")
    payload = f"zirgozar-ci-v1\n{number}\n{base}\n{source}\n{tree}\n"
    return "PR validation v1 " + hashlib.sha256(payload.encode("ascii")).hexdigest()


def pr_validation_marker(number, base, source):
    """Only record evidence if checkout really tested the expected merge."""
    if not number.isascii() or not number.isdecimal() or not SHA.fullmatch(base) or not SHA.fullmatch(source):
        return ""
    try:
        parent1, parent2, tree = git("rev-parse", "HEAD^1", "HEAD^2", "HEAD^{tree}").decode("ascii").splitlines()
        if (parent1, parent2) != (base, source):
            return ""
        return validation_marker(int(number), base, source, tree)
    except (OSError, ValueError, subprocess.SubprocessError):
        return ""


def matches_run(run, pr, repo):
    """Select successful same-repository PR runs for the exact source SHA."""
    # The REST run's pull_requests array can be empty, especially after
    # merging. It is not proof of the tree that was actually checked out.
    return (run.get("status") == "completed" and run.get("conclusion") == "success"
            and run.get("event") == "pull_request" and run.get("head_sha") == pr["head"]["sha"]
            and (run.get("head_repository") or {}).get("full_name") == repo)


def complete_jobs(jobs, arches, marker):
    successful = [j for j in jobs if j.get("status") == "completed" and j.get("conclusion") == "success"]
    names = {j["name"] for j in successful}
    required = {"scope", "test", "security / source-security", "coverage / coverage",
                "parser-fuzzing / fuzz", "parser-fuzzing / clusterfuzzlite",
                "package-feed / staging", "package-feed / native",
                "codeql / analyze (actions)", "codeql / analyze (python)",
                "codeql / analyze (javascript-typescript)"}
    required.update(f"build ({a}, {a})" for a in arches)
    return required <= names and any(
        step.get("name") == marker and step.get("status") == "completed" and step.get("conclusion") == "success"
        for job in successful if job["name"] == "scope"
        for step in (job.get("steps") or [])
    )


def reusable_run(base, head, repo, arches):
    """Reuse only a reviewed PR's successful checks for the exact merged tree."""
    if not SHA.fullmatch(base) or not SHA.fullmatch(head):
        return None
    tree = git("rev-parse", f"{head}^{{tree}}").decode("ascii").strip()
    for item in api(f"repos/{repo}/commits/{head}/pulls?per_page=100"):
        number = item.get("number")
        if type(number) is not int or number < 1:
            continue
        pr = api(f"repos/{repo}/pulls/{number}")
        source = pr.get("head", {}).get("sha", "")
        if (not pr.get("merged_at") or pr.get("number") != number or pr.get("merge_commit_sha") != head
                or pr.get("base", {}).get("ref") != "master"
                or (pr.get("head", {}).get("repo") or {}).get("full_name") != repo
                or not SHA.fullmatch(source)):
            continue
        marker = validation_marker(number, base, source, tree)
        runs = api(f"repos/{repo}/actions/workflows/release.yml/runs?event=pull_request&status=success&head_sha={source}&per_page=30")
        for run in runs.get("workflow_runs", []):
            run_id = run.get("id")
            if type(run_id) is not int or run_id < 1 or not matches_run(run, pr, repo):
                continue
            jobs = api(f"repos/{repo}/actions/runs/{run_id}/jobs?filter=latest&per_page=100")
            if complete_jobs(jobs.get("jobs", []), arches, marker):
                return run_id
            print(f"PR run {run_id} lacks matching tree evidence or successful required jobs.", file=sys.stderr)
    return None


def select(arches, base, head, force_full, event, ref, repo):
    if force_full or not SHA.fullmatch(base) or not SHA.fullmatch(head):
        return "full", arches, None
    try:
        git("merge-base", "--is-ancestor", base, head)
        scope = classify(git("diff", "--raw", "-z", "--no-renames", "--no-ext-diff", "--ignore-submodules=none", base, head, "--"))
    except (OSError, subprocess.SubprocessError):
        return "full", arches, None
    selected = [a for a in arches if a in SMOKE_ARCHES] if scope == "ui" else arches
    if scope != "docs" and event == "push" and ref == "refs/heads/master":
        try:
            run_id = reusable_run(base, head, repo, selected)
            if run_id:
                return "reuse", selected, run_id
        except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError, AttributeError):
            # Deleted PR refs, missing metadata, and API errors are not evidence.
            print("Prior validation could not be established; running normal checks.", file=sys.stderr)
    return scope, selected, None


def main():
    arches = architectures(ROOT / "build/ci-architectures.json")
    if sys.argv[1:] == ["--architectures"]:
        print("\n".join(arches))
        return
    if sys.argv[1:]:
        raise SystemExit("usage: ci-scope.py [--architectures]")
    mode, selected, run_id = select(arches, os.environ.get("BASE_SHA", ""),
                                    os.environ.get("GITHUB_SHA", ""), os.environ.get("FORCE_FULL") == "true",
                                    os.environ.get("GITHUB_EVENT_NAME", ""), os.environ.get("GITHUB_REF", ""),
                                    os.environ.get("GITHUB_REPOSITORY", ""))
    matrix = json.dumps([{"name": a, "openwrt_arch": a} for a in selected], separators=(",", ":"))
    marker = ""
    if os.environ.get("GITHUB_EVENT_NAME") == "pull_request" and mode in ("full", "ui"):
        marker = pr_validation_marker(os.environ.get("PR_NUMBER", ""), os.environ.get("BASE_SHA", ""),
                                      os.environ.get("PR_HEAD_SHA", ""))
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
        out.write(f"mode={mode}\nmatrix={matrix}\nreuse_run={run_id or ''}\nvalidation_marker={marker}\n")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
        out.write(f"## CI scope: {mode}\n\n")
        if marker:
            out.write(f"{marker}\n\n")
        if run_id:
            out.write(f"Exact merged tree validated by pull-request run {run_id}. Security checks remain active.\n")
        elif mode == "docs":
            out.write("Documentation-only diff; package builds and runtime tests are not applicable.\n")
        else:
            out.write(f"Selected package architectures: {len(selected)} of {len(arches)}.\n")


if __name__ == "__main__":
    main()
