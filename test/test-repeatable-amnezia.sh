#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Compare independent builds of the same Go helper, not whole signed releases.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off GOWORK=off GOENV=off GOFLAGS=
go version
for copy in first second; do
    mkdir -p "$work/$copy/build" "$work/$copy/tools" "$work/$copy/cache"
    cp "$root/build/build-amnezia.sh" "$work/$copy/build/"
    cp -R "$root/tools/amnezia" "$work/$copy/tools/"
    for arch in x86_64 arm_cortex-a7_neon-vfpv4; do
        GOCACHE="$work/$copy/cache" sh "$work/$copy/build/build-amnezia.sh" "$arch"
    done
done
for arch in x86_64 arm_cortex-a7_neon-vfpv4; do
    one="$work/first/prebuilt/$arch/zgz-amnezia"
    two="$work/second/prebuilt/$arch/zgz-amnezia"
    cmp "$one" "$two"
    printf 'Repeatable Go helper (%s): ' "$arch"
    sha256sum "$one" | cut -d ' ' -f1
done
