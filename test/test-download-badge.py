#!/usr/bin/env python3
"""Offline tests for .github/scripts/download_badge.py."""
import contextlib
import importlib.util
import io
import os
import tempfile
import urllib.error
from pathlib import Path

root = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("download_badge", root / ".github/scripts/download_badge.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def quiet_main():
    """Run main() and return (exit code, printed output).

    The script prints ::warning:: / ::notice:: workflow commands. Letting them
    reach the real stdout would turn expected test scenarios (no releases, API
    outage) into annotations on every CI run, so they are captured and checked.
    """
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        code = mod.main()
    return code, out.getvalue()


def run(pages_data):
    with tempfile.TemporaryDirectory() as tmp:
        os.environ["BADGE_PATH"] = str(Path(tmp) / "b" / "downloads.svg")
        os.environ.pop("GITHUB_STEP_SUMMARY", None)
        mod.pages = lambda url: iter(pages_data)
        code, printed = quiet_main()
        return code, Path(os.environ["BADGE_PATH"]).read_text(), printed


# no public releases (fresh fork): succeed with a zero badge
code, svg, printed = run([])
assert code == 0 and "Total downloads: 0" in svg
assert "::notice::" in printed and "no public releases" in printed

# drafts are skipped, assets are summed across releases
code, svg, printed = run([
    {"draft": True, "assets": [{"download_count": 999}]},
    {"draft": False, "tag_name": "v1", "assets": [{"download_count": 1200}, {"download_count": 34}]},
    {"draft": False, "tag_name": "v2", "assets": []},
])
assert code == 0 and "1,234" in svg
assert "::warning::" not in printed and "::notice::" not in printed

# an API outage keeps going (exit 0) instead of failing the workflow
def boom(url):
    raise urllib.error.URLError("offline")
    yield
mod.pages = boom
with tempfile.TemporaryDirectory() as tmp:
    os.environ["BADGE_PATH"] = str(Path(tmp) / "d.svg")
    code, printed = quiet_main()
    assert code == 0 and Path(os.environ["BADGE_PATH"]).exists()
    assert "::warning::GitHub API unreachable" in printed

# corrupt data is still a hard error
try:
    run([{"draft": False, "assets": [{"download_count": -1}]}])
    raise SystemExit("negative count must raise")
except ValueError:
    pass
print("download badge tests passed")
