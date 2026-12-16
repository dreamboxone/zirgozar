#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# One invocation of the complete standalone LuCI suite and its coverage reports.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
out=${1:?Usage: sh test/run-luci-coverage.sh OUTPUT_DIRECTORY}
mkdir -p "$out"
out=$(CDPATH='' cd -- "$out" && pwd)
cd "$root"
(cd .github/ci-coverage && npm ci --ignore-scripts --no-audit --no-fund)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/v8" "$work/statements"
node test/test-luci-capture.js
for test in test-ui test-amnezia-ui test-direct-rules-ui test-subs-ui test-wifi-mac-validation \
    test-home-ui test-status-ui test-nodes-ui test-routing-ui test-balancing-ui test-aether-ui \
    test-transport-ui test-ikev2-form test-server-ui test-geoview-ui test-node-labels test-toml \
    test-update-check test-navigation test-i18n test-presets test-status-freshness test-checksites \
    test-other-ui test-client-views test-log-view test-shunt-view test-complete-forms test-dns-form test-info-cache test-l2tp-ui \
    test-bpf test-node-load test-node-picker test-node-save test-stage1-status-details test-shared-ui-actions test-shared-ui-shell test-stage1-maintenance test-aether-scan-lifecycle test-profile-and-account test-mask-editor-actions; do
    NODE_V8_COVERAGE="$work/v8" node --require ./test/coverage-luci.cjs "test/$test.js"
    ZGZ_LUCI_STATEMENTS="$work/statements" node --require ./test/coverage-luci.cjs "test/$test.js"
done
# Exercise the UI and local parser fixtures without starting external cores.
NODE_V8_COVERAGE="$work/v8" RIG_XDRIVE_LIVE=0 node --require ./test/coverage-luci.cjs test/test-xdrive.js
ZGZ_LUCI_STATEMENTS="$work/statements" RIG_XDRIVE_LIVE=0 node --require ./test/coverage-luci.cjs test/test-xdrive.js
python3 test/coverage-luci.py "$work/v8" "$out"
ZGZ_LUCI_STATEMENTS="$work/statements" node test/coverage-luci.cjs "$out/luci-statements.json"
# Compare integer counts, not rounded display percentages.
python3 - "$out/luci-statements.json" <<'PY'
import json
import sys
from pathlib import Path

report = json.loads(Path(sys.argv[1]).read_text())
for metric, target in (("statements", 90), ("branches", 80)):
    counts = report[metric]
    if counts["total"] <= 0 or counts["covered"] * 100 < counts["total"] * target:
        raise SystemExit(f"LuCI {metric} coverage is below {target}%")
print("LuCI coverage gates passed: 90% statements, 80% branches.")
PY
