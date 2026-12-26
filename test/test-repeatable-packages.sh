#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Compare both package formats for a matrix architecture using real,
# already authenticated public release inputs and a disposable signing key.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
arch="${1:?expected OpenWrt architecture}"
apk="$(realpath "${2:?expected OpenWrt SDK apk binary}")"
test -x "$apk"
input="$root/package/zirgozar/files/psiphon-server-entries"
test -s "$input"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off GOWORK=off GOENV=off GOFLAGS=
unset ZGZ_GO_LDFLAGS
export SOURCE_DATE_EPOCH=1700000000
umask 077
mkdir "$work/keys"
openssl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$work/test-sign.pem"
openssl pkey -in "$work/test-sign.pem" -pubout -out "$work/keys/test-sign.pem"
umask 022
go version
"$apk" --version
printf 'Authenticated public input: '
sha256sum "$input" | cut -d ' ' -f1
for copy in first second; do
    mkdir -p "$work/$copy/tools" "$work/$copy/cache"
    cp -R "$root/build" "$root/package" "$work/$copy/"
    cp "$root/LICENSE" "$root/install.sh" "$work/$copy/"
    cp -R "$root/tools/amnezia" "$work/$copy/tools/"
    if [ "$copy" = second ] && [ "${ZGZ_SPLIT_PACKAGES:-0}" = 1 ]; then
        set -- main native
    else
        set -- both
    fi
    for part in "$@"; do
        package_arch="$arch"
        if [ "$part" = main ]; then package_arch=x86_64; fi
        GOCACHE="$work/$copy/cache" ZGZ_WORK="$work/$copy/ipk-stage" ZGZ_SPLIT_PART="$part" \
            sh "$work/$copy/build/build-ipk.sh" "$package_arch"
        GOCACHE="$work/$copy/cache" ZGZ_WORK="$work/$copy/apk-stage" ZGZ_SPLIT_PART="$part" \
            ZGZ_APK_SIGN_KEY="$work/test-sign.pem" \
            sh "$work/$copy/build/build-apk.sh" "$package_arch" "$apk"
    done
    if [ "${ZGZ_SPLIT_PACKAGES:-0}" != 1 ]; then
        python3 "$work/$copy/build/package-chunks.py" "$work/$copy/dist"
    else
        test "$(find "$work/$copy/dist/dependencies/$arch" -maxdepth 1 -name '*.apk' | wc -l)" -eq 1
        test "$(find "$work/$copy/dist/dependencies/$arch" -maxdepth 1 -name '*.ipk' | wc -l)" -eq 1
    fi
    test "$(find "$work/$copy/dist" -maxdepth 1 -name '*.ipk' | wc -l)" -eq 1
    test "$(find "$work/$copy/dist" -maxdepth 1 -name '*.apk' | wc -l)" -eq 1
    for package in "$work/$copy/dist/"*.apk "$work/$copy/dist/dependencies/$arch/"*.apk; do
        [ -f "$package" ] || continue
        "$apk" --keys-dir "$work/keys" verify "$package"
    done
done
cmp "$work/first/prebuilt/$arch/zgz-amnezia" "$work/second/prebuilt/$arch/zgz-amnezia"
for package in "$work/first/dist/"*.apk "$work/first/dist/"*.ipk; do
    name="$(basename "$package")"
    cmp "$package" "$work/second/dist/$name"
    printf 'Repeatable package (%s/%s): ' "$arch" "$name"
    sha256sum "$package" | cut -d ' ' -f1
done

if [ "${ZGZ_SPLIT_PACKAGES:-0}" = 1 ]; then
    for package in "$work/first/dist/dependencies/$arch/"*.apk "$work/first/dist/dependencies/$arch/"*.ipk; do
        cmp "$package" "$work/second/dist/dependencies/$arch/$(basename "$package")"
    done
fi
