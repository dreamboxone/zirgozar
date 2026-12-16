#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Use independent build roots with identical source and data inputs.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off GOWORK=off GOENV=off GOFLAGS=
export SOURCE_DATE_EPOCH=1700000000
go version
tar --version | head -1
gzip --version | head -1
for copy in first second; do
    mkdir -p "$work/$copy/tools" "$work/$copy/cache"
    cp -R "$root/build" "$root/package" "$work/$copy/"
    cp "$root/LICENSE" "$work/$copy/LICENSE"
    cp -R "$root/tools/amnezia" "$work/$copy/tools/"
    # Synthetic data only. The release workflow separately authenticates the
    # actual Psiphon input; no live data is needed to test repeatability.
    printf '%s\n' 'repeatability fixture; not usable server entries' \
        > "$work/$copy/package/zirgozar/files/psiphon-server-entries"
    for arch in x86_64 arm_cortex-a7_neon-vfpv4; do
        GOCACHE="$work/$copy/cache" ZGZ_WORK="$work/$copy/stage-$arch" \
            sh "$work/$copy/build/build-ipk.sh" "$arch"
    done
    python3 "$work/$copy/build/package-chunks.py" "$work/$copy/dist"
done
for file in "$work/first/dist/"*.ipk; do
    name="$(basename "$file")"
    cmp "$file" "$work/second/dist/$name"
    printf 'Repeatable normalized IPK (%s): ' "$name"
    sha256sum "$file" | cut -d ' ' -f1
done
test "$(find "$work/first/dist" -maxdepth 1 -name '*.ipk' | wc -l)" -eq 3
