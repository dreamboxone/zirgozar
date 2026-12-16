#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Regression checks for secure transport and server configuration creation."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
files = root / "package/zirgozar/files"
for name in ("zgz-cores", "zgz-delta"):
    source = (files / name).read_text()
    calls = re.findall(r"curl -fsSL[^\n]*", source)
    assert calls, name
    assert all("--proto '=https' --proto-redir '=https' --tlsv1.2" in line for line in calls), name

common = (files / "zgz-common.sh").read_text()
assert 'https://*) set -- --proto "=https" --proto-redir "=https" --tlsv1.2 "$1"' in common
assert 'https://*) set -- "$@" --proto "=https" --proto-redir "=https" --tlsv1.2' in common

init = (files / "zirgozar-server.init").read_text()
start = init.split("start_service() {", 1)[1]
assert start.index("umask 077") < start.index('> "$SCONF.new"')
with tempfile.TemporaryDirectory() as work:
    # Execute the actual permission directive with a permissive inherited umask.
    directive = re.search(r"^\s*umask 077$", start, re.M).group().strip()
    subprocess.run(["sh", "-c", "umask 022; " + directive + "; : > \"$1/server.json.new\"", "sh", work], check=True)
    assert (Path(work) / "server.json.new").stat().st_mode & 0o777 == 0o600

ui = (root / "package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/server.js").read_text()
assert "'PrivateKey = <client-private-key>'" in ui
assert "'wg_client_private_key'" not in ui
assert "'password'" not in ui
print("HTTPS-only core/delta transfer flags and private server staging checks passed")
