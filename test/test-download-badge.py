#!/usr/bin/env python3
"""Offline tests for .github/scripts/download_badge.py."""
import importlib.util
import os
import tempfile
import urllib.error
from pathlib import Path

root = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("download_badge", root / ".github/scripts/download_badge.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def run(pages_data):
    with tempfile.TemporaryDirectory() as tmp:
        os.environ["BADGE_PATH"] = str(Path(tmp) / "b" / "downloads.svg")
        os.environ.pop("GITHUB_STEP_SUMMARY", None)
        mod.pages = lambda url: iter(pages_data)
        code = mod.main()
        return code, Path(os.environ["BADGE_PATH"]).read_text()


# no public releases (fresh fork): succeed with a zero badge
code, svg = run([])
assert code == 0 and "Total downloads: 0" in svg

# drafts are skipped, assets are summed across releases
code, svg = run([
    {"draft": True, "assets": [{"download_count": 999}]},
    {"draft": False, "tag_name": "v1", "assets": [{"download_count": 1200}, {"download_count": 34}]},
    {"draft": False, "tag_name": "v2", "assets": []},
])
assert code == 0 and "1,234" in svg

# an API outage keeps going (exit 0) instead of failing the workflow
def boom(url):
    raise urllib.error.URLError("offline")
    yield
mod.pages = boom
with tempfile.TemporaryDirectory() as tmp:
    os.environ["BADGE_PATH"] = str(Path(tmp) / "d.svg")
    assert mod.main() == 0 and Path(os.environ["BADGE_PATH"]).exists()

# corrupt data is still a hard error
try:
    run([{"draft": False, "assets": [{"download_count": -1}]}])
    raise SystemExit("negative count must raise")
except ValueError:
    pass
print("download badge tests passed")
