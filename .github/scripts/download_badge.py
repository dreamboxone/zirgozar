#!/usr/bin/env python3
"""Count downloads of every asset in every public release, with pagination.

Never fails the workflow because of missing data: a repository without any
public release (a fresh fork) gets a zero badge, and a transient API problem
keeps the previous badge. Real bugs (bad data shape) still raise.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

DEFAULT_REPO = "dreamboxone/zirgozar"
RETRIES = 4


def notice(level, message):
    print(f"::{level}::{message}")


def fetch(url):
    """GET one page with retries and rate-limit awareness."""
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "zirgozar-downloads"}
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        headers["Authorization"] = "Bearer " + token
    last = None
    for attempt in range(1, RETRIES + 1):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=60) as response:
                return json.load(response), response.headers.get("Link", "")
        except urllib.error.HTTPError as err:
            last = err
            if err.code == 404:
                raise
            retry_after = err.headers.get("Retry-After")
            wait = int(retry_after) if retry_after and retry_after.isdigit() else 2 ** attempt
            if err.code not in (403, 429, 500, 502, 503, 504):
                raise
        except (urllib.error.URLError, TimeoutError) as err:
            last = err
            wait = 2 ** attempt
        if attempt < RETRIES:
            time.sleep(min(wait, 30))
    raise last


def pages(url):
    while url:
        data, link_header = fetch(url)
        if not isinstance(data, list):
            raise ValueError("Expected a GitHub API list")
        yield from data
        url = None
        for link in link_header.split(","):
            if 'rel="next"' in link:
                url = link.split("<", 1)[1].split(">", 1)[0]


def collect(repo):
    """Return (total downloads, number of public releases, per-release rows)."""
    total = 0
    rows = []
    for release in pages(f"https://api.github.com/repos/{repo}/releases?per_page=100"):
        if release.get("draft"):
            continue
        count_sum = 0
        for asset in release.get("assets", []):
            count = asset["download_count"]
            if type(count) is not int or count < 0:
                raise ValueError("Invalid download count")
            count_sum += count
        total += count_sum
        rows.append((release.get("tag_name", "?"), len(release.get("assets", [])), count_sum))
    return total, rows


def badge(total):
    value = f"{total:,}"
    right = max(55, 18 + len(value) * 9)
    width = 102 + right
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="28" role="img" aria-label="Total downloads: {value}">
  <title>Total downloads: {value}</title>
  <g shape-rendering="crispEdges"><path fill="#555" d="M0 0h102v28H0z"/><path fill="#0ea5e9" d="M102 0h{right}v28H102z"/></g>
  <g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11">
    <text x="51" y="18">DOWNLOADS</text><text x="{102 + right / 2}" y="18" font-weight="bold">{value}</text>
  </g>
</svg>
'''


def write_summary(repo, total, rows):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if not path:
        return
    lines = [f"### Downloads for `{repo}`\n", f"**Total: {total:,}** across {len(rows)} public release(s)\n"]
    if rows:
        lines += ["\n| Release | Assets | Downloads |\n|---|---:|---:|\n"]
        lines += [f"| {tag} | {assets} | {count:,} |\n" for tag, assets, count in rows[:20]]
    with open(path, "a", encoding="utf-8") as handle:
        handle.writelines(lines)


def main():
    repo = os.environ.get("GITHUB_REPOSITORY", DEFAULT_REPO)
    target = Path(os.environ.get("BADGE_PATH") or Path(__file__).resolve().parents[1] / "badges" / "downloads.svg")
    target.parent.mkdir(parents=True, exist_ok=True)
    try:
        total, rows = collect(repo)
    except urllib.error.HTTPError as err:
        if err.code == 404:
            notice("warning", f"{repo}: releases endpoint not found; keeping the previous badge")
        else:
            notice("warning", f"GitHub API answered {err.code}; keeping the previous badge")
        if not target.exists():
            target.write_text(badge(0), encoding="utf-8")
        return 0
    except (urllib.error.URLError, TimeoutError) as err:
        notice("warning", f"GitHub API unreachable ({err}); keeping the previous badge")
        if not target.exists():
            target.write_text(badge(0), encoding="utf-8")
        return 0
    if not rows:
        notice("notice", f"{repo} has no public releases yet; badge shows 0")
    target.write_text(badge(total), encoding="utf-8")
    write_summary(repo, total, rows)
    print(f"Total downloads: {total}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
