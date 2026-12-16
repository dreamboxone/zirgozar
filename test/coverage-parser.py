#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Profile the real AWK parser during existing regression and fuzz suites."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PARSER = ROOT / "package/zirgozar/files/zgz-parse"

def main(output):
    output.mkdir(parents=True, exist_ok=True)
    source = PARSER.read_bytes()
    declared = set(re.findall(rb"^\s*function\s+([A-Za-z_][A-Za-z_0-9]*)\s*\(", source, re.M))
    assert declared, "no parser functions found"
    awk = shutil.which("awk")
    gawk = shutil.which("gawk")
    assert awk and gawk, "awk and GNU awk are required"
    with tempfile.TemporaryDirectory(prefix="zgz-coverage-") as directory:
        work = Path(directory)
        profiles = work / "profiles"
        profiles.mkdir()
        wrapper = work / "awk"
        # Only the actual parser is profiled, including the identical copy
        # installed by rig_setup. All unrelated AWK calls use the normal awk.
        wrapper.write_text("""#!/usr/bin/env python3
import os, sys, tempfile
from pathlib import Path
args = sys.argv[1:]
for i, arg in enumerate(args[:-1]):
    if arg == '-f':
        candidate = Path(args[i + 1])
        if candidate.name == 'zgz-parse' and candidate.is_file():
            assert candidate.read_bytes() == Path(os.environ['ZGZ_PROFILE_PARSER']).read_bytes()
            fd, profile = tempfile.mkstemp(dir=os.environ['ZGZ_PROFILE_DIR'], suffix='.prof')
            os.close(fd)
            gawk = os.environ['ZGZ_PROFILE_GAWK']
            os.execv(gawk, [gawk, '--profile=' + profile] + args)
awk = os.environ['ZGZ_PROFILE_AWK']
os.execv(awk, [awk] + args)
""")
        wrapper.chmod(0o755)
        env = dict(os.environ, PATH=f"{work}:{os.environ['PATH']}",
                   ZGZ_PROFILE_PARSER=str(PARSER), ZGZ_PROFILE_DIR=str(profiles),
                   ZGZ_PROFILE_AWK=awk, ZGZ_PROFILE_GAWK=gawk,
                   RIG_ROOT=str(work / "rig"), LC_ALL="C")
        # No downloaded cores: this measures parser regression/shape checks.
        for key in ("RIG_XRAY", "RIG_SINGBOX", "RIG_PATTERNIHA_XRAY"):
            env.pop(key, None)
        for command in (["sh", "test/test-config.sh"], [sys.executable, "test/test-parser-fuzz.py"]):
            subprocess.run(command, cwd=ROOT, env=env, check=True, timeout=240)
        seen = set()
        runs = 0
        pattern = re.compile(rb"^\s*(?:(\d+)\s+)?function\s+([A-Za-z_][A-Za-z_0-9]*)\s*\(", re.M)
        for path in profiles.glob("*.prof"):
            entries = pattern.findall(path.read_bytes())
            assert set(name for _, name in entries) == declared, f"incomplete profile {path.name}"
            seen.update(name for count, name in entries if count and int(count) > 0)
            runs += 1
        assert runs > 0 and {b"do_vless", b"do_vmess", b"do_line"} <= seen, "coverage instrumentation did not observe known parser paths"
        result = {
            "metric": "AWK user-defined functions called at least once",
            "source": str(PARSER.relative_to(ROOT)),
            "suites": ["test-config.sh (no external cores)", "test-parser-fuzz.py"],
            "profiled_invocations": runs,
            "covered_functions": len(seen),
            "total_functions": len(declared),
            "percent": round(100 * len(seen) / len(declared), 2),
            "uncovered_functions": sorted(name.decode() for name in declared - seen),
        }
    (output / "parser.json").write_text(json.dumps(result, indent=2) + "\n")
    summary = (f"## AWK parser function coverage\n\n"
               f"**{result['covered_functions']}/{result['total_functions']} "
               f"({result['percent']}%)** functions called in {runs} profiled invocations.\n\n"
               "This is function-entry coverage, not branch or statement coverage. "
               "BusyBox invocations are still tested but not profiled.\n\n"
               "Uncovered functions: " + ", ".join(result["uncovered_functions"]) + "\n")
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
            file.write(summary + "\n")

if __name__ == "__main__":
    main(Path(sys.argv[1]))
