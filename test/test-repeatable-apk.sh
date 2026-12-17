#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Compare complete signed APK artifacts using the same disposable test key.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
apk="$(realpath "${1:-${APK_BIN:-}}")"
test -x "$apk"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off GOWORK=off GOENV=off GOFLAGS=
export SOURCE_DATE_EPOCH=1700000000
umask 077
mkdir "$work/keys"
openssl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$work/test-sign.pem"
openssl pkey -in "$work/test-sign.pem" -pubout -out "$work/keys/test-sign.pem"
umask 022
go version
"$apk" --version
for copy in first second; do
    mkdir -p "$work/$copy/tools" "$work/$copy/cache" "$work/$copy/results"
    cp -R "$root/build" "$root/package" "$work/$copy/"
    cp "$root/LICENSE" "$work/$copy/LICENSE"
    cp -R "$root/tools/amnezia" "$work/$copy/tools/"
    # Identical synthetic input; never use a user's account or release key.
    printf '%s\n' 'repeatability fixture; not usable server entries' \
        > "$work/$copy/package/zirgozar/files/psiphon-server-entries"
    for arch in x86_64 arm_cortex-a7_neon-vfpv4; do
        GOCACHE="$work/$copy/cache" ZGZ_WORK="$work/$copy/stage-$arch" \
            ZGZ_APK_SIGN_KEY="$work/test-sign.pem" \
            sh "$work/$copy/build/build-apk.sh" "$arch" "$apk"
        python3 "$work/$copy/build/package-chunks.py" "$work/$copy/dist"
        mkdir "$work/$copy/results/$arch"
        for package in "$work/$copy/dist/"*.apk; do
            "$apk" --keys-dir "$work/keys" verify "$package"
            mv "$package" "$work/$copy/results/$arch/"
        done
        rm -rf "$work/$copy/dist"
        test "$(find "$work/$copy/results/$arch" -maxdepth 1 -name '*.apk' | wc -l)" -eq 2
    done
done
for arch in x86_64 arm_cortex-a7_neon-vfpv4; do
    for package in "$work/first/results/$arch/"*.apk; do
        name="$(basename "$package")"
        cmp "$package" "$work/second/results/$arch/$name"
        printf 'Repeatable signed normalized APK (%s/%s): ' "$arch" "$name"
        sha256sum "$package" | cut -d ' ' -f1
    done
done
# The compatibility APK is architecture-independent within one signed build.
for copy in first second; do
    for package in "$work/$copy/results/x86_64/"luci-app-*.apk; do
        cmp "$package" "$work/$copy/results/arm_cortex-a7_neon-vfpv4/$(basename "$package")"
    done
done
