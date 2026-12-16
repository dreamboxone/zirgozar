#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Report public upstream repository advisories without assuming installed versions."""

import argparse
import json
from pathlib import Path
import re
import runpy
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SEVERITIES = {"low", "medium", "high", "critical", "unknown"}


def repositories(root):
    generator = runpy.run_path(str(root / "build/generate-sbom.py"))
    result = {}
    for item in generator["runtime_components"](root, []):
        if not item["bom-ref"].startswith("runtime:core:"):
            continue
        url = item["externalReferences"][0]["url"]
        if not url.startswith("https://github.com/"):
            raise ValueError("Unexpected upstream host")
        repository = url.removeprefix("https://github.com/")
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*", repository):
            raise ValueError("Invalid upstream repository")
        result[item["name"]] = repository
    if not result:
        raise ValueError("Empty upstream inventory")
    return result


def fetch_advisories(repository):
    endpoint = f"repos/{repository}/security-advisories?state=published&per_page=100"
    output = subprocess.check_output(
        ["gh", "api", "--hostname", "github.com", "--paginate", "--slurp",
         "-H", "Accept: application/vnd.github+json",
         "-H", "X-GitHub-Api-Version: 2022-11-28", endpoint],
        text=True, timeout=30, stderr=subprocess.DEVNULL,
    )
    pages = json.loads(output)
    if not isinstance(pages, list) or not pages:
        raise ValueError("Missing advisory pages")
    records = {}
    for page in pages:
        if not isinstance(page, list):
            raise ValueError("Invalid advisory page")
        for item in page:
            if not isinstance(item, dict):
                raise ValueError("Invalid advisory record")
            identifier = item.get("ghsa_id")
            if not isinstance(identifier, str) or not re.fullmatch(
                r"GHSA-[a-z0-9]{4}-[a-z0-9]{4}-[a-z0-9]{4}", identifier
            ):
                raise ValueError("Invalid advisory identifier")
            if item.get("state") != "published":
                raise ValueError("Unexpected advisory state")
            severity = item.get("severity") or "unknown"
            if severity not in SEVERITIES:
                severity = "unknown"
            records[identifier] = {
                "ghsa_id": identifier,
                "severity": severity,
                "url": f"https://github.com/{repository}/security/advisories/{identifier}",
                "vulnerabilities": item.get("vulnerabilities", []),
            }
    return [records[key] for key in sorted(records)]


def collect(upstreams):
    report = []
    for name, repository in sorted(upstreams.items()):
        try:
            advisories = fetch_advisories(repository)
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            report.append({"component": name, "repository": repository,
                           "status": "unavailable", "error": type(error).__name__})
        else:
            report.append({"component": name, "repository": repository,
                           "status": "checked", "advisories": advisories})
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    report = collect(repositories(ROOT))
    args.output.write_text(json.dumps({
        "scope": "public repository advisories; installed versions not evaluated",
        "components": report,
    }, indent=2) + "\n", encoding="utf-8")
    incomplete = False
    for entry in report:
        name = entry["component"]
        if entry["status"] != "checked":
            incomplete = True
            print(f"{name}: advisory lookup unavailable")
            continue
        advisories = entry["advisories"]
        print(f"{name}: {len(advisories)} published advisories")
        for item in advisories:
            print(f"  {item['ghsa_id']} ({item['severity']})")
    print("Published advisories require version and applicability review; absence is not a clean bill of health.")
    return int(incomplete)


if __name__ == "__main__":
    raise SystemExit(main())
