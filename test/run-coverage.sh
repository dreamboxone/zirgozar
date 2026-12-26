#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# The same scoped source-coverage suites on CI and development hosts.
set -euo pipefail
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo 'Usage: bash test/run-coverage.sh OUTPUT_DIRECTORY [--backend-only]' >&2
    exit 2
fi
mode=${2:-full}
case "$mode" in
    full|--backend-only) ;;
    *) echo "Unknown coverage mode: $mode" >&2; exit 2 ;;
esac
mkdir -p "$1"
out=$(CDPATH='' cd -- "$1" && pwd)
cd "$root"
# Keep the release and actual-router integration tests separate.
(
    cd tools/amnezia
    go test -race -covermode=atomic -coverprofile="$out/amnezia.out" ./...
    go tool cover -func="$out/amnezia.out" | tee "$out/amnezia.txt"
    go tool cover -html="$out/amnezia.out" -o "$out/amnezia.html"
)
# Go profiles count statements per basic block. Enforce the unrounded
# ratio, not the rounded percentage printed by go tool cover.
python3 - "$out/amnezia.out" <<'PY'
import sys
from pathlib import Path

lines = Path(sys.argv[1]).read_text().splitlines()
if not lines or lines[0] != "mode: atomic":
    raise SystemExit("Expected an atomic Go coverage profile")
total = covered = 0
for line in lines[1:]:
    _, statements, hits = line.rsplit(maxsplit=2)
    statements, hits = int(statements), int(hits)
    if statements < 0 or hits < 0:
        raise SystemExit("Invalid Go coverage counters")
    total += statements
    if hits:
        covered += statements
if not total or 100 * covered < 90 * total:
    raise SystemExit(f"Go statement coverage below 90%: {covered}/{total}")
print(f"Go statement coverage gate passed: {covered}/{total} ({100 * covered/total:.2f}%)")
PY
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        printf '## Amnezia Go statement coverage\n\n\x60\x60\x60\n'
        cat "$out/amnezia.txt"
        printf '\x60\x60\x60\n'
    } >> "$GITHUB_STEP_SUMMARY"
fi
export COVERAGE_FILE="$out/python.data"
/usr/bin/python3 -m coverage erase
for test in test/test-sbom.py test/test-ci-scope.py test/test-warning-policy.py \
    test/test-language-warnings.py test/test-package-feed.py test/test-package-feed-index.py \
    test/test-verify-sdk.py test/test-release-inputs.py test/test-upstream-advisories.py \
    test/test-sstp-release.py test/test-sstp-dependency-store.py test/test-complete-apk.py test/test-collect-complete-apk.py     test/test-complete-ci.py test/test-complete-transactions.py test/test-complete-release-matrix.py test/test-complete-release-targets.py test/test-offline-zip-plan.py test/test-universal-release.py test/test-probe-ipk-inventory.py test/test-probe-ipk-stock.py test/test-prepare-ipk-stock-state.py test/test-assemble-offline-zips.py test/test-build-project-repository.py test/test-collect-offline-apk.py test/test-collect-offline-ipk.py; do
    /usr/bin/python3 -m coverage run --append --source=build --branch "$test"
done
/usr/bin/python3 -m coverage report -m | tee "$out/python.txt"
/usr/bin/python3 -m coverage json -o "$out/python.json"
/usr/bin/python3 - "$out/python.json" <<'PY'
import json
import os
import sys
from pathlib import Path

totals = json.loads(Path(sys.argv[1]).read_text())["totals"]
statements, branches = totals["num_statements"], totals["num_branches"]
summary = [
    "## Python build-tool coverage",
    f"Statements: {totals['covered_lines']}/{statements} ({100 * totals['covered_lines']/statements:.2f}%)",
]
if branches:
    summary.append(f"Branches: {totals['covered_branches']}/{branches} ({100 * totals['covered_branches']/branches:.2f}%)")
summary.append("Scope: build/ Python modules, not the entire project.")
report = "\n\n".join(summary) + "\n"
print(report)
if os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as output:
        output.write(report)
for metric, hit, total, target in (
    ("statements", totals["covered_lines"], statements, 90),
    ("branches", totals["covered_branches"], branches, 80),
):
    if total <= 0 or hit * 100 < total * target:
        raise SystemExit(f"Python {metric} coverage below {target}%: {hit}/{total}")
print("Python coverage gates passed: 90% statements, 80% branches.")
PY
python3 test/coverage-parser.py "$out"
if [ "$mode" = full ]; then
    sh test/run-luci-coverage.sh "$out"
else
    echo 'Backend-only coverage selected; LuCI results were not refreshed.'
fi
