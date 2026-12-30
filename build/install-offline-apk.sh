#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Run from the extracted architecture ZIP. No external repositories are used.
set -eu
umask 077
fail() { printf 'Offline installation: %s\n' "$*" >&2; exit 1; }
valid() { [ "$(printf '%s\n' "$1" | wc -l)" = 1 ] && printf '%s\n' "$1" | grep -Eq "$2"; }
mode=install
case "$#" in
    0) : ;;
    1) case "$1" in --plan) mode=plan ;; --dependencies-only) mode=deps ;; *) fail 'Invalid option' ;; esac ;;
    *) fail 'Usage: sh install.sh [--plan|--dependencies-only]' ;;
esac
[ "$(id -u)" = 0 ] || fail 'Run as root'
base=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
case "$base" in *[!A-Za-z0-9_./+~-]*) fail 'Extract into a directory without spaces or special characters' ;; esac
[ -r /etc/openwrt_release ] || fail 'OpenWrt is required'
field() { sed -n "s/^$1='\([^']*\)'$/\1/p" /etc/openwrt_release; }
release=$(field DISTRIB_RELEASE)
target=$(field DISTRIB_TARGET)
arch=$(field DISTRIB_ARCH)
valid "$release" '^25\.12\.[0-9]+$' || fail 'Unsupported firmware'
valid "$target" '^[a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+$' || fail 'Invalid target'
valid "$arch" '^[a-zA-Z0-9_-]+$' || fail 'Invalid architecture'
command -v apk >/dev/null || fail 'APK package manager required'
listing=$(apk --no-network list --installed kernel) || fail 'Cannot identify installed kernel'
kernel=$(printf '%s\n' "$listing" | sed -n 's/^kernel-\([0-9.]*\)~\([0-9a-f]*\)-r\([0-9]*\) .*/\1-\3-\2/p')
valid "$kernel" '^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-[0-9a-f]{32,64}$' || fail 'Cannot identify exact kernel ABI'
[ "$(uname -r)" = "${kernel%%-*}" ] || fail 'Running kernel differs from installed kernel'
identity="$release-$(printf '%s' "$target" | tr / -)-$arch-$kernel"
short=$(printf '%s' "$identity" | sha256sum | cut -c1-16)
valid "$short" '^[0-9a-f]{16}$' || fail 'Cannot derive variant identity'
variant="$base/variants/v$short"
compact=1
# Accept the previous layout for existing extracted bundles.
if [ ! -e "$variant" ] && [ ! -L "$variant" ]; then
    variant="$base/variants/$identity"
    compact=0
fi
[ -d "$variant" ] && [ ! -L "$variant" ] && [ ! -L "$base/variants" ] || fail "No matching firmware and kernel in this ZIP: $identity"
# Restore only the selected variant's shared package bytes. Never mix ABIs.
# Native signatures and dependency checks below still authenticate the result.
restore_shared_packages() {
    map="$variant/package-map.txt"
    if [ "$compact" = 1 ]; then
        marker="$variant/identity.txt"
        [ -s "$marker" ] && [ ! -L "$marker" ] || fail 'Missing variant identity file; extract the entire ZIP'
        [ "$(wc -l < "$marker")" -eq 2 ] || fail 'Invalid variant identity file'
        [ "$(sed -n '1p' "$marker")" = "$identity" ] || fail 'Variant identity mismatch'
        map_hash=$(sed -n '2p' "$marker")
        valid "$map_hash" '^[0-9a-f]{64}$' || fail 'Invalid package inventory digest'
        [ -s "$map" ] && [ ! -L "$map" ] || fail 'Missing package inventory; extract the entire ZIP'
        printf '%s  %s\n' "$map_hash" "$map" | sha256sum -c - >/dev/null || fail 'Package inventory incomplete or damaged'
    else
        [ ! -e "$map" ] && [ ! -L "$map" ] && return 0
    fi
    [ -s "$map" ] && [ ! -L "$map" ] || fail 'Invalid shared package map'
    pool="$base/package-pool"
    [ -d "$pool" ] && [ ! -L "$pool" ] || fail 'Missing shared package pool'
    [ ! -L "$base/variants" ] || fail 'Invalid variant root'
    links=$(find "$variant" -type l -print) || fail 'Cannot inspect variant'
    [ -z "$links" ] || fail 'Symbolic link in selected variant'
    while IFS=' ' read -r hash rel extra; do
        valid "$hash" '^[0-9a-f]{64}$' || fail 'Invalid shared package digest'
        [ -z "$extra" ] && valid "$rel" '^[A-Za-z0-9_.+~/-]+$' || fail 'Invalid shared package path'
        case "/$rel/" in */./*|*/../*|*//*) fail 'Invalid shared package path' ;; esac
        case "$rel" in project/*.apk|openwrt/*.apk) ;; *) fail 'Unexpected shared package path' ;; esac
        source="$pool/$hash"
        destination="$variant/$rel"
        [ -s "$source" ] && [ ! -L "$source" ] || fail "Missing archive payload: $rel; extract and transfer the entire ZIP"
        printf '%s  %s\n' "$hash" "$source" | sha256sum -c - >/dev/null || fail 'Shared package digest mismatch'
        [ -d "${destination%/*}" ] || fail 'Missing package repository directory'
        if [ -e "$destination" ] || [ -L "$destination" ]; then
            [ -f "$destination" ] && [ ! -L "$destination" ] || fail 'Invalid existing package'
            printf '%s  %s\n' "$hash" "$destination" | sha256sum -c - >/dev/null || fail 'Existing shared package differs'
        else
            ln "$source" "$destination" || fail 'Cannot restore shared package'
        fi
    done < "$map"
}
restore_shared_packages
set -- "$base"/luci-app-zirgozar-*.apk
[ "$#" = 1 ] && [ -f "$1" ] && [ ! -L "$1" ] || fail 'Expected exactly one application APK'
main=$1
version=${main##*/}; version=${version#luci-app-zirgozar-}; version=${version%.apk}
valid "$version" '^[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+$' || fail 'Invalid application version'
project="$variant/project"
native="$project/zirgozar-native-$version.apk"
sstp="$project/sstp-client-1.0.22-r3.apk"
[ -e "$sstp" ] || [ -L "$sstp" ] || sstp=''
set -- "$project"/zirgozar-xray-*.apk
[ "$#" = 1 ] && [ -f "$1" ] && [ ! -L "$1" ] || fail 'Expected exactly one Xray APK'
xray=$1
work=$(mktemp -d /tmp/zgz-offline.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/project" "$work/official" "$work/keys"
# Pin the same independently distributed public keys as the online installer.
verify_hash() { printf '%s  %s\n' "$1" "$2" | sha256sum -c - >/dev/null; }
project_hash=5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5
official_hash=27d61d827d64ccf2f46dce5f52aec6279404d4a00686dafb22f52f3b4ee675f8
verify_hash "$project_hash" "$base/zirgozar.pem" || fail 'Project public key rejected'
if [ -e /etc/apk/keys/zirgozar.pem ] || [ -L /etc/apk/keys/zirgozar.pem ]; then
    [ ! -L /etc/apk/keys/zirgozar.pem ] && verify_hash "$project_hash" /etc/apk/keys/zirgozar.pem || fail 'Existing project key rejected'
fi
cp "$base/zirgozar.pem" "$work/project/zirgozar.pem"
official=/rom/etc/apk/keys/openwrt-25.12.pem
[ -f "$official" ] || official=/etc/apk/keys/openwrt-25.12.pem
verify_hash "$official_hash" "$official" || fail 'Official public key rejected'
cp "$official" "$work/official/openwrt-25.12.pem"
cp "$work/project/zirgozar.pem" "$work/official/openwrt-25.12.pem" "$work/keys/"
for path in "$main" "$native" ${sstp:+"$sstp"} "$xray" "$project/packages.adb"; do
    [ -s "$path" ] && [ ! -L "$path" ] || fail "Missing or invalid package: $path"
    apk --keys-dir "$work/project" verify "$path" || fail 'Project signature rejected'
done
# Validate identity from signed package metadata, not just filenames.
metadata() {
    dump=$(apk --keys-dir "$work/project" adbdump "$1") || return 1
    printf '%s\n' "$dump" | sed -n '/^info:/,/^paths:/p'
}
check_meta() {
    meta=$(metadata "$1") || fail 'Cannot read package metadata'
    [ "$(printf '%s\n' "$meta" | sed -n 's/^  name: //p')" = "$2" ] &&
    [ "$(printf '%s\n' "$meta" | sed -n 's/^  arch: //p')" = "$3" ] &&
    [ "$(printf '%s\n' "$meta" | sed -n 's/^  version: //p')" = "$4" ] || fail 'Package metadata mismatch'
}
check_meta "$main" zirgozar noarch "$version"
check_meta "$native" zirgozar-native "$arch" "$version"
[ -z "$sstp" ] || check_meta "$sstp" sstp-client "$arch" 1.0.22-r3
xversion=${xray##*/}; xversion=${xversion#zirgozar-xray-}; xversion=${xversion%.apk}
valid "$xversion" '^[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+$' || fail 'Invalid Xray version'
check_meta "$xray" zirgozar-xray "$arch" "$xversion"
installed_version() {
    installed=$(apk --no-network list --installed "$1") || return 1
    printf '%s\n' "$installed" | awk -v prefix="$1-" 'index($1,prefix)==1 { print substr($1,length(prefix)+1) }'
}
not_downgrade() {
    current=$(installed_version "$1") || fail 'Cannot inspect installed version'
    [ -n "$current" ] || return 0
    comparison=$(apk version -t "$current" "$2") || fail 'Cannot compare package versions'
    case "$comparison" in
        '<'|'=') : ;;
        '>') fail "Refusing to downgrade $1" ;;
        *) fail 'Invalid package version comparison' ;;
    esac
}
not_downgrade zirgozar "$version"
not_downgrade zirgozar-native "$version"
if [ -n "$sstp" ]; then
    not_downgrade sstp-client 1.0.22-r3
    if [ "$(installed_version sstp-client)" = 1.0.22-r3 ]; then
        sstpc --version 2>/dev/null | grep -Fxq 'Zirgozar TLS policy: 1' || fail 'Installed SSTP policy differs'
    fi
fi
set -- --keys-dir "$work/keys" --repositories-file /dev/null --no-network --no-cache
for feed in "targets/$target/packages" "targets/$target/kmods/$kernel" \
    "packages/$arch/base" "packages/$arch/luci" "packages/$arch/packages" \
    "packages/$arch/routing" "packages/$arch/telephony" "packages/$arch/video"; do
    index="$variant/openwrt/$feed/packages.adb"
    [ -s "$index" ] && [ ! -L "$index" ] || fail "Missing repository: $feed"
    apk --keys-dir "$work/official" verify "$index" || fail 'Official repository signature rejected'
    set -- "$@" --repository "file://$index"
done
set -- "$@" --repository "file://$project/packages.adb"
if [ "$mode" = deps ]; then
    # Resolve exactly the dependency expressions in the signed universal APK.
    meta=$(metadata "$main") || fail 'Cannot read dependency metadata'
    deps=$(printf '%s\n' "$meta" | awk '
        /^  depends: # [0-9]+ items?/ { active=1; next }
        active && /^    - / { sub(/^    - /, ""); print; next }
        active { exit }
    ')
    [ -n "$deps" ] || fail 'Missing dependency metadata'
    set -- "$@" add "$native" ${sstp:+"$sstp"}
    for dep in $deps; do
        valid "$dep" '^[A-Za-z0-9_][A-Za-z0-9_.+~-]*(=[A-Za-z0-9_.+~-]+)?$' || fail 'Invalid dependency expression'
        set -- "$@" "$dep"
    done
else
    set -- "$@" add "$main" "$native" ${sstp:+"$sstp"}
fi
private_xray=/usr/libexec/zirgozar/offline-xray/xray
# Only another version of the private package can satisfy this installation.
# A system xray-core package can stay installed alongside it.
current_xray=$(installed_version zirgozar-xray) || fail 'Cannot inspect private Xray version'
if [ -n "$current_xray" ]; then
    comparison=$(apk version -t "$current_xray" "$xversion") || fail 'Cannot compare Xray versions'
else
    comparison='<'
fi
case "$comparison" in
    '<'|'=') set -- "$@" "$xray" ;;
    '>') [ -x "$private_xray" ] || fail 'Newer private Xray executable missing' ;;
    *) fail 'Invalid Xray version comparison' ;;
esac
# Keep the optional transport packages that earlier releases installed.
for dep in iptables-mod-tproxy iptables-mod-conntrack-extra ppp xl2tpd ppp-mod-pppol2tp kmod-l2tp kmod-pppol2tp ppp-mod-pptp kmod-mppe libopenssl-legacy strongswan-default strongswan-swanctl strongswan-mod-openssl strongswan-mod-eap-identity strongswan-mod-eap-md5 strongswan-mod-eap-mschapv2 strongswan-mod-md4 strongswan-mod-md5 kmod-xfrm-interface kmod-crypto-gcm kmod-crypto-seqiv wireguard-tools kmod-wireguard; do
    if apk --no-network info -e "$dep" >/dev/null 2>&1; then set -- "$@" "$dep"; fi
done
printf 'Firmware: %s; target: %s; architecture: %s; kernel: %s\n' "$release" "$target" "$arch" "$kernel"
apk "$@" --simulate || fail 'Offline dependency resolution failed'
[ "$mode" != plan ] || exit 0
# Register trust only after signature checks and a successful solver plan.
sh "$base/install-key.sh" --file "$base/zirgozar.pem" || fail 'Cannot register project key'
apk "$@" || fail 'Native offline transaction failed'
apk --no-network info -e zirgozar-native >/dev/null || fail 'Missing native helper package'
[ -x "$private_xray" ] || fail 'Private Xray executable missing'
if [ -n "$sstp" ]; then
    apk --no-network info -e sstp-client >/dev/null || fail 'Missing SSTP package'
    sstpc --version 2>/dev/null | grep -Fxq 'Zirgozar TLS policy: 1' || fail 'SSTP policy verification failed'
fi
if [ "$mode" = deps ]; then
    printf 'Dependencies installed. Upload %s in LuCI.\n' "${main##*/}"
else
    [ "$(cat /etc/zirgozar/version)" = "$version" ] || fail 'Installed application version mismatch'
    [ -x /usr/libexec/zirgozar/hev-socks5-tproxy ] && [ -x /usr/libexec/zirgozar/zgz-amnezia ] || fail 'Missing executable helper'
    if [ "$(uci -q get zirgozar.config.enabled 2>/dev/null || true)" = 1 ]; then
        /etc/init.d/zirgozar restart || fail 'Could not restart Zirgozar with its private Xray'
    fi
    printf 'Offline installation completed: %s\n' "$version"
fi
