#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Fetch the immutable upstream schemas; validation itself is offline.
set -eu
dest="$1"
mkdir -p "$dest"
base=https://raw.githubusercontent.com/CycloneDX/specification/55343ba19dee1785acf1ce9191540d5fd7b590db/schema
fetch() {
    name="$1"
    expected="$2"
    curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 60 \
        "$base/$name" -o "$dest/$name"
    test "$(git hash-object --no-filters "$dest/$name")" = "$expected"
}
fetch bom-1.6.schema.json d52d4631b42c3c6370bc545e369611327ff6e1c8
fetch spdx.schema.json d081ef979232166476cb25eb4e33edb1f6ba83da
fetch jsf-0.82.schema.json f46bfb1e52731ad1280123ff3e2bd29bd18d4bc2
