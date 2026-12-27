# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Conservative CI scope selection; uncertainty always selects the full suite."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
SMOKE_ARCHES = frozenset(("x86_64", "arm_cortex-a7_neon-vfpv4", "aarch64_cortex-a53",
                          "mipsel_24kc", "mips_24kc"))
# Only tests which run independently of the packaging matrix may select
# checks-only CI. Packaging, signed SDK, reproducibility and installer
# fixtures are deliberately not included in this allowlist.
CHECKS_ONLY = frozenset((
    b".github/workflows/coverage.yml",
    b"test/coverage-luci.cjs", b"test/coverage-luci.py", b"test/coverage-parser.py",
    b"test/test-ci-scope.py", b"test/test-language-warnings.py",
    b"test/test-warning-policy.py", b"test/test-ui.js",
    b"test/test-ikev2-form.js", b"test/test-server-ui.js",
    b"test/test-balancing-ui.js", b"test/test-checksites.js",
    b"test/test-direct-rules-ui.js", b"test/test-dns-form.js",
    b"test/test-routing-ui.js", b"test/test-subs-ui.js",
    b"test/test-transport-ui.js", b"test/test-amnezia-ui.js",
    b"test/test-wifi-mac-validation.js", b"test/test-home-ui.js",
    b"test/test-status-ui.js", b"test/test-nodes-ui.js", b"test/test-aether-ui.js",
))
DOCS_ONLY = frozenset((b"README.md", b"README.en.md", b"README.ru.md", b"README.zh.md",
                       b"CONTRIBUTING.md",
                       b"GOVERNANCE.md", b"CODE_OF_CONDUCT.md", b"ROADMAP.md",
                       b"SECURITY.md", b"AUDIT.md"))
SHA = re.compile(r"[0-9a-f]{40}")


def architectures(path):
    values = json.loads(path.read_text(encoding="utf-8"))
    if (not isinstance(values, list) or not values
            or not all(isinstance(v, str) and re.fullmatch(r"[a-z0-9_-]+", v) for v in values)
            or len(values) != len(set(values)) or not SMOKE_ARCHES <= set(values)):
        raise ValueError("Invalid OpenWrt architecture manifest")
    return values


def release_architectures(root):
    """Derive application build coverage from the reviewed target policy.

    Keep the independent SSTP and authenticated firmware reference inventory
    intact; it is not the application release build matrix.
    """
    historical = architectures(root / "build/ci-architectures.json")
    policy = json.loads((root / "build/supported-device-targets.json").read_text(encoding="utf-8"))
    if not isinstance(policy, dict) or set(policy) != {"apk", "ipk"}:
        raise ValueError("Invalid supported-device policy")
    selected = set()
    for manager, releases in policy.items():
        if not isinstance(releases, dict) or not releases:
            raise ValueError("Invalid supported-device releases: " + manager)
        for release, targets in releases.items():
            if not re.fullmatch(r"\d+\.\d+\.\d+", release) or not isinstance(targets, dict) or not targets:
                raise ValueError("Invalid supported-device targets: " + release)
            for target, arch in targets.items():
                if not re.fullmatch(r"[a-z0-9_-]+/[a-z0-9_-]+", target) or arch not in historical:
                    raise ValueError("Unknown target architecture: " + target)
                selected.add(arch)
    if not SMOKE_ARCHES <= selected:
        raise ValueError("Supported-device policy lacks required smoke architectures")
    return [arch for arch in historical if arch in selected]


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
        if len(parts) != 5 or not path:
            return "full"
        old, new, status = parts[0], parts[1], parts[4]
        regular = (b"100644", b"100755")
        if not ((status == b"A" and old == b":000000" and new in regular)
                or (status == b"D" and old[1:] in regular and new == b"000000")
                or (status == b"M" and new in regular and old == b":" + new)):
            return "full"
        mode = new if new != b"000000" else old[1:]
        if mode == b"100644" and (path in DOCS_ONLY or
                                   (path.startswith(b"docs/") and path.endswith(b".md"))):
            categories.add("docs")
        elif path in CHECKS_ONLY:
            categories.add("checks")
        elif (mode == b"100644"
              and path.startswith(b"package/luci-app-zirgozar/root/www/luci-static/resources/")
              and path.endswith((b".js", b".css", b".json"))):
            categories.add("ui")
        elif re.fullmatch(rb"package/zirgozar/files/(?:zgz-[a-zA-Z0-9_.-]+|zirgozar(?:-[a-zA-Z0-9_-]+)?\.init|luci\.zirgozar(?:_clients)?)", path):
            categories.add("integration")
        else:
            return "full"
    for category in ("integration", "ui", "checks", "docs"):
        if category in categories:
            return category
    return "full"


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


def prior_package_run(base, head, repo, arches, number, source, previous):
    """Reuse only prior full package evidence for a checks-only PR update.

    The same PR and base, an ancestor source revision, the exact old merge
    tree, all full-matrix jobs, and an unchanged package-input diff are
    required. The current runtime/security/coverage jobs still run.
    """
    if (not number.isascii() or not number.isdecimal() or int(number) < 1
            or not SHA.fullmatch(source) or not SHA.fullmatch(previous)
            or source == previous):
        return None
    parent1, parent2, tree = git("rev-parse", f"{head}^1", f"{head}^2",
                                 f"{head}^{{tree}}").decode("ascii").splitlines()
    if (parent1, parent2) != (base, source) or not SHA.fullmatch(tree):
        return None
    git("merge-base", "--is-ancestor", previous, source)
    old_tree = git("merge-tree", "--write-tree", base, previous).decode("ascii").strip()
    if not SHA.fullmatch(old_tree):
        return None
    delta = git("diff", "--raw", "-z", "--no-renames", "--no-ext-diff",
                "--ignore-submodules=none", old_tree, tree, "--")
    if classify(delta) not in ("docs", "checks"):
        return None
    marker = validation_marker(int(number), base, previous, old_tree)
    runs = api(f"repos/{repo}/actions/workflows/release.yml/runs?event=pull_request&status=success&head_sha={previous}&per_page=30")
    for run in runs.get("workflow_runs", []):
        run_id = run.get("id")
        if type(run_id) is not int or run_id < 1 or not matches_run(run, {"head": {"sha": previous}}, repo):
            continue
        jobs = api(f"repos/{repo}/actions/runs/{run_id}/jobs?filter=latest&per_page=100")
        if complete_jobs(jobs.get("jobs", []), arches, marker):
            return run_id
    return None


def select(arches, base, head, force_full, event, ref, repo,
           pr_number="", pr_head="", pr_previous=""):
    if force_full or not SHA.fullmatch(base) or not SHA.fullmatch(head):
        return "full", arches, None
    try:
        git("merge-base", "--is-ancestor", base, head)
        scope = classify(git("diff", "--raw", "-z", "--no-renames", "--no-ext-diff", "--ignore-submodules=none", base, head, "--"))
    except (OSError, subprocess.SubprocessError):
        return "full", arches, None
    if scope in ("docs", "checks"):
        return scope, [], None
    if event == "pull_request":
        try:
            run_id = prior_package_run(base, head, repo, arches, pr_number,
                                       pr_head, pr_previous)
            if run_id:
                return "checks", [], run_id
        except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError, AttributeError):
            print("Prior full package validation could not be established; retaining normal scope.", file=sys.stderr)
    # Runtime changes get representative architecture coverage on a PR.
    # A default-branch integration push must still validate every supported
    # architecture, unless an exact full-matrix PR run already proves it.
    if scope == "integration" and event != "pull_request":
        scope = "full"
    selected = [a for a in arches if a in SMOKE_ARCHES] if scope in ("ui", "integration") else arches
    if event == "push" and ref == "refs/heads/master":
        try:
            run_id = reusable_run(base, head, repo, selected)
            if run_id:
                return "reuse", selected, run_id
        except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError, AttributeError):
            # Deleted PR refs, missing metadata, and API errors are not evidence.
            print("Prior validation could not be established; running normal checks.", file=sys.stderr)
    return scope, selected, None


def reusable_tag_tests(head, repo, arches):
    """Keep tag-specific checks and reuse deterministic tests for identical trees."""
    if not SHA.fullmatch(head):
        return None
    try:
        base = git("rev-parse", f"{head}^1").decode("ascii").strip()
        return reusable_run(base, head, repo, arches)
    except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError, AttributeError):
        print("Prior tag test evidence could not be established; running all tests.", file=sys.stderr)
        return None


def main():
    arches = release_architectures(ROOT)
    if sys.argv[1:] == ["--architectures"]:
        print("\n".join(arches))
        return
    if sys.argv[1:]:
        raise SystemExit("usage: ci-scope.py [--architectures]")
    mode, selected, run_id = select(arches, os.environ.get("BASE_SHA", ""),
                                    os.environ.get("GITHUB_SHA", ""), os.environ.get("FORCE_FULL") == "true",
                                    os.environ.get("GITHUB_EVENT_NAME", ""), os.environ.get("GITHUB_REF", ""),
                                    os.environ.get("GITHUB_REPOSITORY", ""),
                                    os.environ.get("PR_NUMBER", ""),
                                    os.environ.get("PR_HEAD_SHA", ""),
                                    os.environ.get("PR_PREVIOUS_SHA", ""))
    matrix = json.dumps([{"name": a, "openwrt_arch": a} for a in selected], separators=(",", ":"))
    marker = ""
    if os.environ.get("GITHUB_EVENT_NAME") == "pull_request" and mode in ("full", "ui", "integration"):
        marker = pr_validation_marker(os.environ.get("PR_NUMBER", ""), os.environ.get("BASE_SHA", ""),
                                      os.environ.get("PR_HEAD_SHA", ""))
    tag_run = ""
    if os.environ.get("GITHUB_REF", "").startswith("refs/tags/v"):
        tag_run = reusable_tag_tests(os.environ.get("GITHUB_SHA", ""),
                                     os.environ.get("GITHUB_REPOSITORY", ""), arches) or ""
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
        reuse_id = run_id if mode == "reuse" else ""
        out.write(f"tag_test_run={tag_run}\n")
        out.write(f"mode={mode}\nmatrix={matrix}\nreuse_run={reuse_id or ''}\nvalidation_marker={marker}\n")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
        out.write(f"## CI scope: {mode}\n\n")
        if marker:
            out.write(f"{marker}\n\n")
        if mode == "reuse" and run_id:
            out.write(f"Exact merged tree validated by pull-request run {run_id}. Security checks remain active.\n")
        elif mode == "checks":
            if run_id:
                out.write(f"Full package matrix previously passed in PR run {run_id}; the verified subsequent diff changes only independent checks or documentation.\n")
            else:
                out.write("Only independent test/coverage files changed.\n")
            out.write("Runtime, coverage, fuzzing and security checks remain active; package builds: 0.\n")
        elif mode == "docs":
            out.write("Documentation-only diff; package builds and runtime tests are not applicable.\n")
        else:
            out.write(f"Selected package architectures: {len(selected)} of {len(arches)}.\n")


if __name__ == "__main__":
    main()
