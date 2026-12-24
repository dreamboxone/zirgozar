#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/build/packages.inc.sh"
main=$(realpath "$1")
output=$(realpath -m "$2")
test -f "$main"
test "$(basename "$main")" = "zirgozar_${PKGVER}_x86_64.ipk"
test ! -e "$output"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
base=https://downloads.openwrt.org/releases/24.10.6
get() {
    curl -q -fsSL --retry 4 --proto '=https' --proto-redir '=https' "$1" -o "$2"
}

sdk=$(python3 "$root/build/fetch-sstp-sdk.py" 24.10.6 x86_64 --output-dir "${ZGZ_IPK_SDK_CACHE:-$work/downloads}")
mkdir "$work/sdk" "$work/root" "$work/indexes"
tar -xf "$sdk" -C "$work/sdk" --strip-components=1
get "$base/targets/x86/64/openwrt-24.10.6-x86-64-rootfs.tar.gz" "$work/rootfs.tar.gz"
printf '%s  %s\n' 01b2b505f32316b3061a457cd872dbad5516bed06b4e731bf5b726f9a9e9c43b "$work/rootfs.tar.gz" | sha256sum -c -
tar -xzf "$work/rootfs.tar.gz" -C "$work/root"
while read -r type name url rest; do
    [ "$type" = src/gz ] || continue
    case "$url" in "$base"/*) ;; *) exit 1 ;; esac
    index="$work/indexes/$name"
    mkdir "$index"
    get "$url/Packages.gz" "$index/Packages.gz"
    get "$url/Packages.sig" "$index/Packages.sig"
    gzip -dc "$index/Packages.gz" > "$index/Packages"
done < "$work/root/etc/opkg/distfeeds.conf"

lab=$(mktemp -d "$work/collector.XXXXXX")
cp -a "$work/root/." "$lab/"
mkdir -p "$lab/zgz-sstp" "$lab/var/lock"
sstp='sstp-client_1.0.22-r3_24.10.6_x86_64.ipk'
gh release download v-sstp-1.0.22-r3-matrix2 --repo dreamboxone/zirgozar \
    --pattern "$sstp" --pattern SHA256SUMS --dir "$lab/zgz-sstp"
export ZGZ_DEPS
python3 "$root/build/collect-complete-ipk.py" "$work" "$lab" "$lab/zgz-sstp/SHA256SUMS"

mkdir "$work/payload" "$work/payload/rollback"
mv "$(cat "$lab/verified-ipk-path")" "$work/payload/packages"
cp "$main" "$work/payload/packages/"
rollback=dnsmasq_2.93-r1_x86_64.ipk
digest=ef71d1792f625d8c414c1872f53b9096e0c12758f7b65d10f4b9a23a7b823355
awk -v file="$rollback" -v hash="$digest" '
    BEGIN { RS=""; FS="\n" }
    { f=h=0; for (i=1; i<=NF; i++) {
        if ($i=="Filename: " file) f=1
        if ($i=="SHA256sum: " hash) h=1
    } if (f && h) found++ }
    END { exit(found != 1) }
' "$work/indexes/openwrt_base/Packages"
cd "$work/payload"
get "$base/packages/x86_64/base/$rollback" "rollback/$rollback"
printf '%s  %s\n' "$digest" "rollback/$rollback" | sha256sum -c -
sha256sum packages/*.ipk rollback/*.ipk > SHA256SUMS
tar --sort=name --format=gnu --mtime="@${SOURCE_DATE_EPOCH:-0}" \
    --numeric-owner --owner=0 --group=0 -cf - SHA256SUMS packages rollback |
    gzip -n > "$work/complete.tar.gz"
mv "$work/complete.tar.gz" "$output"
