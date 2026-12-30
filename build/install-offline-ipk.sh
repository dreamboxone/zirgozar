#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Verify native signed indexes and install only authenticated local packages.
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
for tool in opkg usign sha256sum gzip awk; do
    command -v "$tool" >/dev/null || fail "Required command missing: $tool"
done
[ -r /etc/openwrt_release ] || fail 'OpenWrt is required'
field() { sed -n "s/^$1='\([^']*\)'$/\1/p" /etc/openwrt_release; }
release=$(field DISTRIB_RELEASE)
target=$(field DISTRIB_TARGET)
arch=$(field DISTRIB_ARCH)
valid "$release" '^[0-9]+\.[0-9]+\.[0-9]+$' || fail 'Unsupported firmware'
valid "$target" '^[A-Za-z0-9_-]+/[A-Za-z0-9_-]+$' || fail 'Invalid target'
valid "$arch" '^[A-Za-z0-9_-]+$' || fail 'Invalid architecture'
installed_version() {
    status=$(opkg status "$1") || { [ -z "$status" ] || return 1; }
    printf '%s\n' "$status" | awk '/^Version: / { v=$2 } /^Status: .* installed$/ { print v; v="" }'
}
kernel=$(installed_version kernel)
valid "$kernel" '^[0-9]+\.[0-9]+\.[0-9]+~[0-9a-f]{32,64}-r[0-9]+$' || fail 'Cannot identify exact kernel ABI'
[ "$(uname -r)" = "${kernel%%~*}" ] || fail 'Running kernel differs from installed kernel'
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
        case "$rel" in project/*.ipk|openwrt/*.ipk) ;; *) fail 'Unexpected shared package path' ;; esac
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
set -- "$base"/luci-app-zirgozar-*.ipk
[ "$#" = 1 ] && [ -f "$1" ] && [ ! -L "$1" ] || fail 'Expected exactly one application IPK'
main=$1
version=${main##*/}; version=${version#luci-app-zirgozar-}; version=${version%.ipk}
valid "$version" '^[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+$' || fail 'Invalid application version'
project="$variant/project"
native="$project/zirgozar-native_${version}_${arch}.ipk"
sstp="$project/sstp-client_1.0.22-r3_${arch}.ipk"
[ -e "$sstp" ] || [ -L "$sstp" ] || sstp=''
set -- "$project"/xray-core_*.ipk
[ "$#" = 1 ] && [ -f "$1" ] && [ ! -L "$1" ] || fail 'Expected exactly one Xray IPK'
xray=$1
work=$(mktemp -d /tmp/zgz-offline-ipk.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/empty" "$work/lists"
# OPKG authenticates repository indexes, not standalone IPK containers.
# Verify the original signed indexes and each local archive before passing
# any explicit filename to OPKG. Do not mix project and official trust.
key="$base/zirgozar-usign.pub"
[ -f "$key" ] && [ ! -L "$key" ] || fail 'Missing project key'
printf '%s  %s\n' 3fe78a04cab32718175e46488c3386151483a1256b48ed9a3c93b7a3d4df3bc0 "$key" | sha256sum -c - >/dev/null || fail 'Project public key rejected'
[ "$(usign -F -p "$key")" = 993e47c0a35d38ee ] || fail 'Project key fingerprint rejected'
# The immutable firmware keyring defines which OpenWrt feeds are trusted.
# Do not substitute project or third-party keys for official keys.
official=/rom/etc/opkg/keys
[ -d "$official" ] || fail 'Firmware signing keyring unavailable'
: > "$work/packages"
index_number=0
verify_index() {
    feed=$1; scope=$2
    for file in "$feed/Packages.gz" "$feed/Packages.sig"; do
        [ -s "$file" ] && [ ! -L "$file" ] || fail "Missing repository index: $feed"
    done
    index_number=$((index_number + 1))
    index="$work/index-$index_number"
    gzip -dc "$feed/Packages.gz" > "$index" || fail 'Cannot decompress repository index'
    if [ "$scope" = project ]; then
        usign -V -p "$key" -m "$index" -x "$feed/Packages.sig" || fail 'Project repository signature rejected'
    else
        usign -V -P "$official" -m "$index" -x "$feed/Packages.sig" || fail 'Official repository signature rejected'
    fi
}
# Parse each authenticated index once, retaining only the archives in this
# bundle. Repeatedly scanning the full official index in BusyBox awk is
# particularly expensive on small routers. The original signed index and
# per-archive SHA256 verification are unchanged.
prepare_records() {
    : > "$work/wanted"
    for input_archive do
        [ -s "$input_archive" ] && [ ! -L "$input_archive" ] || fail "Missing package: $input_archive"
        input_name=${input_archive##*/}
        valid "$input_name" '^[A-Za-z0-9][A-Za-z0-9_.+~-]*\.ipk$' || fail 'Invalid package filename'
        printf '%s\n' "$input_name" >> "$work/wanted"
    done
    awk -v list="$work/wanted" '
        BEGIN {
            while ((result = (getline file < list)) > 0) {
                if (file in wanted) exit 1
                wanted[file]=1
            }
            if (result < 0) exit 1
            close(list)
            RS=""; FS="\n"
        }
        {
            f=p=v=a=h=""
            for (i=1;i<=NF;i++) {
                if ($i ~ /^Filename: /) f=substr($i,11)
                if ($i ~ /^Package: /) p=substr($i,10)
                if ($i ~ /^Version: /) v=substr($i,10)
                if ($i ~ /^Architecture: /) a=substr($i,15)
                if ($i ~ /^SHA256sum: /) h=substr($i,12)
            }
            sub(/^\.\//,"",f)
            if (f in wanted) { print f "|" p "|" v "|" a "|" h; count[f]++ }
        }
        END {
            for (file in wanted)
                if (count[file]!=1) {
                    print "Missing or ambiguous signed Filename: " file > "/dev/stderr"
                    exit 1
                }
        }
    ' "$index" > "$work/records" || fail 'Package missing or ambiguous in authenticated index'
}
verify_package() {
    archive=$1; scope=$2
    [ -s "$archive" ] && [ ! -L "$archive" ] || fail "Missing package: $archive"
    filename=${archive##*/}
    valid "$filename" '^[A-Za-z0-9][A-Za-z0-9_.+~-]*\.ipk$' || fail 'Invalid package filename'
    record=$(awk -F '|' -v file="$filename" '
        $1==file { print substr($0,length(file)+2); count++ }
        END { if (count!=1) exit 1 }
    ' "$work/records") || fail "Package missing from authenticated index: $filename"
    name=${record%%|*}; rest=${record#*|}; ver=${rest%%|*}; rest=${rest#*|}; package_arch=${rest%%|*}; hash=${rest#*|}
    valid "$name" '^[A-Za-z0-9][A-Za-z0-9_.+~-]*$' && valid "$ver" '^[A-Za-z0-9][A-Za-z0-9.:+~_-]*$' && valid "$hash" '^[0-9a-f]{64}$' || fail 'Invalid signed package metadata'
    case "$package_arch" in "$arch"|all|noarch) : ;; *) fail "Incompatible package architecture: $filename" ;; esac
    printf '%s  %s\n' "$hash" "$archive" | sha256sum -c - >/dev/null || fail "Package checksum mismatch: $filename"
    case "$scope:$name" in
        project:zirgozar) [ "$archive" = "$main" ] && [ "$ver" = "$version" ] && [ "$package_arch" = all ] || fail 'Application metadata mismatch' ;;
        project:zirgozar-native) [ "$archive" = "$native" ] && [ "$ver" = "$version" ] && [ "$package_arch" = "$arch" ] || fail 'Native helper metadata mismatch' ;;
        project:sstp-client) [ "$archive" = "$sstp" ] && [ "$ver" = 1.0.22-r3 ] && [ "$package_arch" = "$arch" ] || fail 'SSTP metadata mismatch' ;;
        project:xray-core) [ "$archive" = "$xray" ] && [ "$package_arch" = "$arch" ] || fail 'Xray metadata mismatch' ;;
        project:*) fail "Unexpected project package: $name" ;;
        official:kernel|official:zirgozar|official:zirgozar-native|official:sstp-client|official:xray-core|official:sing-box|official:openvpn-*) fail "Unexpected official package: $name" ;;
    esac
    printf '%s|%s|%s\n' "$name" "$ver" "$archive" >> "$work/packages"
}
printf '%s\n' 'Verifying signed project and official package indexes...'
verify_index "$project" project
prepare_records "$main" "$native" ${sstp:+"$sstp"} "$xray"
for archive in "$main" "$native" ${sstp:+"$sstp"} "$xray"; do verify_package "$archive" project; done
# Every IPK must match its own official feed, not an arbitrary index from
# another firmware. Reject symlinks and select only this firmware variant.
[ -d "$variant/openwrt" ] || fail 'Missing official repositories'
[ -z "$(find "$variant/openwrt" -type l -print)" ] || fail 'Symbolic link in repository'
find "$variant/openwrt" -type f -name Packages.gz > "$work/feeds"
[ -s "$work/feeds" ] || fail 'Missing official repositories'
while IFS= read -r compressed; do
    feed=${compressed%/*}
    case "$feed" in *[!A-Za-z0-9_./+~-]*) fail 'Invalid repository path' ;; esac
    printf 'Verifying official feed: %s\n' "${feed##*/}"
    verify_index "$feed" official
    set -- "$feed"/*.ipk
    if [ -e "$1" ]; then
        prepare_records "$@"
        for archive do verify_package "$archive" official; done
    fi
done < "$work/feeds"
# Ensure there is only one candidate per package. A rollback DNS archive
# may coexist with dnsmasq-full, but is not part of the install transaction.
awk -F '|' 'seen[$1]++ { exit 1 }' "$work/packages" || fail 'Duplicate package candidates'
# Isolated config: no remote feeds, no force flags, no global upgrade.
{ printf '%s\n' 'dest root /' 'arch all 1' 'arch noarch 1' "arch $arch 10" 'option check_signature'; printf 'lists_dir ext %s\n' "$work/lists"; } > "$work/opkg.conf"
local_opkg() { (unset OFFLINE_ROOT; OPKG_CONF_DIR="$work/empty" opkg -f "$work/opkg.conf" "$@"); }
not_downgrade() {
    current=$(installed_version "$1")
    [ -z "$current" ] || opkg compare-versions "$current" "<=" "$2" || fail "Refusing to downgrade $1"
}
not_downgrade zirgozar "$version"
not_downgrade zirgozar-native "$version"
if [ -n "$sstp" ]; then
    not_downgrade sstp-client 1.0.22-r3
    if [ "$(installed_version sstp-client)" = 1.0.22-r3 ]; then
        sstpc --version 2>/dev/null | grep -Fxq 'Zirgozar TLS policy: 1' || fail 'Installed SSTP policy differs'
    fi
fi
stock=$(installed_version dnsmasq)
full=$(installed_version dnsmasq-full)
rollback=''
if [ -n "$stock" ] && [ -z "$full" ]; then
    rollback=$(awk -F '|' '$1=="dnsmasq" { print $3 }' "$work/packages")
    rollback_version=$(awk -F '|' '$1=="dnsmasq" { print $2 }' "$work/packages")
    full_version=$(awk -F '|' '$1=="dnsmasq-full" { print $2 }' "$work/packages")
    [ -f "$rollback" ] && [ -n "$full_version" ] || fail 'Authenticated DNS replacement or recovery package is missing'
    if [ "$rollback_version" != "$stock" ]; then
        [ "$rollback_version" = "$full_version" ] && opkg compare-versions "$stock" "<=" "$rollback_version" || fail 'No compatible DNS recovery package (would downgrade or mismatch replacement)'
        printf 'DNS recovery will use authenticated stock dnsmasq %s instead of %s if needed.\n' "$rollback_version" "$stock"
    fi
fi
configured=$(uci -q get zirgozar.config.core_xray 2>/dev/null || true)
case "$configured" in */xray-patterniha|xray-patterniha) configured='' ;; esac
core_dir=$(uci -q get zirgozar.config.core_dir 2>/dev/null || true)
keep_xray=0
for path in "$configured" "${core_dir:-/usr/libexec/zirgozar}/xray" /usr/libexec/zirgozar/xray /usr/bin/xray /usr/local/bin/xray; do
    if [ -f "$path" ] && [ -x "$path" ]; then keep_xray=1; fi
done
printf '%s\n' 'Checking installed package versions...'
set --
while IFS='|' read -r name ver archive; do
    case "$name" in
        dnsmasq) continue ;;
        zirgozar) [ "$mode" != deps ] || continue ;;
        xray-core) [ "$mode" != deps ] && [ "$keep_xray" = 0 ] || continue; not_downgrade "$name" "$ver" ;;
    esac
    current=$(installed_version "$name")
    if [ -n "$current" ] && opkg compare-versions "$current" ">=" "$ver"; then
        continue
    fi
    set -- "$@" "$archive"
done < "$work/packages"
# Check the full candidate transaction before changing DNS or installing a key.
# OPKG is not transactional: a failed native plan is a hard stop, not a
# reason to use force-depends or modify the live package database.
plan_opkg() {
    if [ -n "$rollback" ]; then
        local_opkg --offline-root "$work/plan-root" --noaction install "$@"
    else
        local_opkg --noaction install "$@"
    fi
}
printf '%s\n' 'Checking native OPKG transaction before changing any settings...'
if [ -n "$rollback" ]; then
    local_opkg --noaction remove dnsmasq || fail 'Stock DNS cannot be safely removed'
    # Model the removal in a private status database. Never edit the router's
    # actual package database to make a plan succeed.
    # OPKG prefixes its lock path with --offline-root as well as status.
    mkdir -p "$work/plan-root/usr/lib/opkg" "$work/plan-root/var/lock"
    awk 'BEGIN { RS=""; ORS="\n\n" } $0 !~ /(^|\n)Package: dnsmasq(\n|$)/ { print }' \
        /usr/lib/opkg/status > "$work/plan-root/usr/lib/opkg/status"
    check=$(local_opkg --offline-root "$work/plan-root" status kernel) || fail 'Cannot read isolated package database'
    printf '%s\n' "$check" | grep -Fxq "Version: $kernel" || fail 'Isolated kernel metadata mismatch'
    check=$(local_opkg --offline-root "$work/plan-root" status dnsmasq) || [ -z "$check" ] || fail 'Cannot inspect isolated DNS state'
    [ -z "$check" ] || fail 'Isolated DNS state mismatch'
    # Independently check the recovery archive before removing live DNS.
    plan_opkg "$rollback" || fail 'Offline DNS recovery cannot be resolved'
fi
if [ "$mode" = deps ]; then
    plan_opkg "$@" "$main" || fail 'Offline dependency resolution failed'
elif [ "$#" -gt 0 ]; then
    plan_opkg "$@" || fail 'Offline dependency resolution failed'
fi
printf '%s\n' 'Native OPKG preflight passed.'
[ "$mode" != plan ] || exit 0
sh "$base/install-key.sh" --file "$key" || fail 'Cannot register project key'
backup=''
if [ -n "$rollback" ]; then
    backup=$(mktemp -d /tmp/zgz-dnsmasq-rollback.XXXXXX)
    cp -p /etc/config/dhcp /etc/dnsmasq.conf "$rollback" "$backup/"
    local_opkg remove dnsmasq || fail "Cannot remove stock DNS; backup: $backup"
    cp -p "$backup/dhcp" /etc/config/dhcp
    cp -p "$backup/dnsmasq.conf" /etc/dnsmasq.conf
fi
restore_dns() {
    [ -n "$backup" ] || return 0
    if [ -n "$(installed_version dnsmasq-full)" ]; then
        local_opkg remove dnsmasq-full || fail "DNS rollback requires manual repair: $backup"
    fi
    local_opkg install "$backup/${rollback##*/}" || fail "DNS rollback failed: $backup"
    cp -p "$backup/dhcp" /etc/config/dhcp
    cp -p "$backup/dnsmasq.conf" /etc/dnsmasq.conf
    /etc/init.d/dnsmasq restart || fail "DNS restart failed: $backup"
}
printf 'Installing %s selected local packages...\n' "$#"
if [ "$#" -gt 0 ] && ! local_opkg install "$@"; then
    restore_dns
    fail 'Native offline installation failed; inspect OPKG output'
fi
if [ -n "$backup" ]; then
    cp -p "$backup/dhcp" /etc/config/dhcp
    cp -p "$backup/dnsmasq.conf" /etc/dnsmasq.conf
    # Restoring the original DHCP file also removes rebind exceptions added
    # by the application postinst. Reapply only Zirgozar's normal policy;
    # dependency-only mode must not touch application settings.
    if [ "$mode" = install ]; then
        /usr/libexec/zgz-router rebind || fail "Cannot reapply DNS rebind policy; backup: $backup"
    fi
    if ! /etc/init.d/dnsmasq restart; then restore_dns; fail 'DNS replacement failed'; fi
fi
[ "$(installed_version zirgozar-native)" = "$version" ] || fail 'Native helper version mismatch'
if [ -n "$sstp" ]; then
    [ "$(installed_version sstp-client)" = 1.0.22-r3 ] || fail 'SSTP version mismatch'
    sstpc --version 2>/dev/null | grep -Fxq 'Zirgozar TLS policy: 1' || fail 'SSTP policy verification failed'
fi
if [ "$mode" = deps ]; then
    printf 'Dependencies installed. Upload %s in LuCI.\n' "${main##*/}"
else
    [ "$(installed_version zirgozar)" = "$version" ] && [ "$(cat /etc/zirgozar/version)" = "$version" ] || fail 'Installed application version mismatch'
    [ -x /usr/libexec/zirgozar/hev-socks5-tproxy ] && [ -x /usr/libexec/zirgozar/zgz-amnezia ] || fail 'Missing executable helper'
    [ "$keep_xray" = 1 ] || [ -x /usr/bin/xray ] || [ -x /usr/libexec/zirgozar/xray ] || fail 'Xray executable missing'
    printf 'Offline installation completed: %s\n' "$version"
fi
