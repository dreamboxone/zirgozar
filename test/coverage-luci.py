#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Report V8-observed functions for complete LuCI sources only."""
import json
import os
from pathlib import Path
import sys
from urllib.parse import parse_qs, urlsplit
from urllib.request import url2pathname

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "package/luci-app-zirgozar/root/www/luci-static/resources"

def main(raw, output):
    variants = {}
    for file in raw.glob("coverage-*.json"):
        for script in json.loads(file.read_text())["result"]:
            url = urlsplit(script["url"])
            signature = parse_qs(url.query).get("zgz_coverage")
            if url.scheme != "file" or url.netloc or not signature:
                continue
            path = Path(url2pathname(url.path))
            if not path.is_relative_to(RESOURCES):
                continue
            name = path.relative_to(RESOURCES).as_posix()
            assert path.is_file(), name
            functions = variants.setdefault((name, signature[0]), {})
            for function in script["functions"]:
                extent = function["ranges"][0]
                # Exclude V8's synthetic script and Function wrapper.
                if extent["startOffset"] <= 1:
                    continue
                key = (extent["startOffset"], extent["endOffset"], function["functionName"])
                functions[key] = functions.get(key, 0) + extent["count"]
    assert variants, "no attributable LuCI modules were observed"
    assert any(name == "zirgozar/transport.js" for name, _ in variants), "expected LuCI module is missing"
    rows = []
    for (name, signature), functions in sorted(variants.items()):
        called = sum(count > 0 for count in functions.values())
        rows.append({"module": name, "constructor_signature": signature,
                     "observed_functions": len(functions), "called_functions": called,
                     "uncalled": [{"name": key[2], "start": key[0], "end": key[1]}
                                  for key, count in sorted(functions.items()) if count == 0]})
    measured = sorted({row["module"] for row in rows})
    all_modules = sorted(path.relative_to(RESOURCES).as_posix()
                         for pattern in ("zirgozar/*.js", "view/zirgozar/*.js")
                         for path in RESOURCES.glob(pattern))
    result = {"metric": "V8-observed function records in full-source LuCI evaluations",
              "modules_measured": measured,
              "modules_not_attributed": sorted(set(all_modules) - set(measured)),
              "variants": rows}
    output.mkdir(parents=True, exist_ok=True)
    (output / "luci.json").write_text(json.dumps(result, indent=2) + "\n")
    summary = ["## LuCI JavaScript observed functions", "",
               f"{len(measured)} of {len(all_modules)} source modules have attributable full-source evaluations.",
               "Function records are limited to what V8 observes; nested functions in uncalled functions can be absent.",
               "Partial-source tests, browser-only paths and unmeasured modules are not included. No whole-LuCI percentage is claimed.",
               "", "| Module | Called / observed |", "| --- | ---: |"]
    for row in rows:
        summary.append(f"| {row['module']} | {row['called_functions']} / {row['observed_functions']} |")
    text = "\n".join(summary) + "\n"
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
            file.write(text + "\n")

if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
