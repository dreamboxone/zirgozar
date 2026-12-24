#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Install the latest Zirgozar release on OpenWrt (BusyBox ash or Bash).
set -eu

pkg_exec() { "$@"; }
# Keep this function identical in install.sh and zgz-common.sh.
pkg_network() {
	(
	umask 077
	dir="$(mktemp -d /tmp/zgz-feed.XXXXXX)" || exit 1
	trap 'rm -f "$dir/log" "$dir/feeds"; rmdir "$dir"' EXIT
	rc=0
	if [ -n "${ZGZ_FEED_STATE:-}" ] && [ -f "$ZGZ_FEED_STATE" ]; then
		echo 'Previous connection failed' >"$dir/log"
		rc=1
	else
		pkg_exec "$@" >"$dir/log" 2>&1 || rc=$?
	fi
	cat "$dir/log"
	if grep -qiE 'signature (check )?failed|untrusted signature|certificate verification failed|checksum mismatch|hash mismatch' "$dir/log"; then exit 1; fi
	[ "$rc" != 0 ] || exit 0
	# Never retry an authenticity failure or replay a partially applied transaction.
	grep -qiE 'signature|certificate|untrusted|checksum|hash mismatch|BAD archive|BAD data|SSL|TLS|conflict|no space|incompatible|^Configuring |^\( *[0-9]+/[0-9]+\) (Installing|Upgrading|Removing)' "$dir/log" && exit "$rc"
	grep -qiE 'timed? out|timeout|connection (failed|refused|reset)|temporary error|name resolution|resolve|network unreachable|network is unreachable|HTTP[^0-9]*(404|5[0-9][0-9])|failed to download' "$dir/log" || exit "$rc"
	pm=$1
	shift
	case "$pm" in
		apk)
			for list in /etc/apk/repositories.d/distfeeds.list /etc/apk/repositories.d/zirgozar-kmods.list; do
				[ -r "$list" ] || continue
				sed -nE 's#^https?://downloads\.openwrt\.org/((releases/|snapshots/)[A-Za-z0-9_./+~-]+)$#https://mirror-03.infra.openwrt.org/\1#p' "$list"
			done >"$dir/feeds"
			set -- --repositories-file "$dir/feeds" "$@"
			;;
		opkg)
			grep -Eq '^option[[:space:]]+check_signature([[:space:]]+1)?[[:space:]]*$' /etc/opkg.conf || exit "$rc"
			if grep -Eq '^option[[:space:]]+(check_signature[[:space:]]+0|no_check_certificate|force_signature)' /etc/opkg.conf; then exit "$rc"; fi
			export OPKG_CONF_DIR="$dir"
			grep -E '^(dest|lists_dir|arch|option)[[:space:]]' /etc/opkg.conf >"$dir/feeds" || exit "$rc"
			sed -nE 's#^(src/gz[[:space:]]+[^[:space:]]+[[:space:]]+)https?://downloads\.openwrt\.org/((releases/|snapshots/)[A-Za-z0-9_./+~-]+)$#\1https://mirror-03.infra.openwrt.org/\2#p' /etc/opkg/distfeeds.conf >>"$dir/feeds" || exit "$rc"
			set -- -f "$dir/feeds" "$@"
			;;
		*) exit "$rc" ;;
	esac
	grep -q 'https://mirror-03.infra.openwrt.org/' "$dir/feeds" || exit "$rc"
	echo "Retrying with the OpenWrt infrastructure mirror" >&2
	if [ "$3" != update ] && [ ! -f "${ZGZ_FEED_STATE:-}" ]; then
		pkg_exec "$pm" "$1" "$2" update || exit 1
	fi
	pkg_exec "$pm" "$@" || exit $?
	if [ -n "${ZGZ_FEED_STATE:-}" ]; then : > "$ZGZ_FEED_STATE"; fi
	)
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
fetch() { wget -4 -T 90 -O "$1" "$2"; }
fetch_asset() {
    asset_name=$2
    asset_url=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$asset_name\"].url")
    [ -n "$asset_url" ] || die "Asset $asset_name was not found in release $tag."
    case "$asset_url" in https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/[0-9]*) ;; *) die 'Invalid asset URL.' ;; esac
    wget -4 -T 90 --header='Accept: application/octet-stream' -O "$1" "$asset_url"
}

# The architecture-only package is a signed bootstrap for fresh installs and
# routers whose installed updater predates complete carriers. Extract it, but
# never install it before the complete offline transaction has been planned.
install_complete_apk() {
    fetch_asset "$work/COMPLETE_LAYOUT" COMPLETE_LAYOUT || die 'Complete release layout missing.'
    [ "$(cat "$work/COMPLETE_LAYOUT")" = complete-apk-v1 ] || die 'Invalid complete release layout.'
    mkdir -p "$work/keys" "$work/bootstrap"
    cp /etc/apk/keys/zirgozar.pem "$work/keys/zirgozar.pem"
    apk --keys-dir "$work/keys" verify "$work/$package" || die 'Bootstrap package signature rejected.'
    apk --keys-dir "$work/keys" extract --destination "$work/bootstrap" --no-chown "$work/$package" || die 'Bootstrap extraction failed.'
    helper="$work/bootstrap/usr/libexec/zgz-complete-install"
    [ -f "$helper" ] && [ -x "$helper" ] || die 'Signed bootstrap has no complete installer.'
    identity=$(sh "$helper" identity) || die 'Cannot determine complete package identity.'
    case "$identity" in ''|*[!a-zA-Z0-9_.-]*) die 'Invalid complete package identity.' ;; esac
    carrier="zirgozar-complete-$version.$identity.apk"
    fetch_asset "$work/$carrier" "$carrier" || die 'Complete package unavailable for this firmware.'
    apk --keys-dir "$work/keys" verify "$work/$carrier" || die 'Complete package signature rejected.'
    sh "$helper" plan "$work/$carrier" "$version" || die 'Offline dependency check failed.'
    sh "$helper" install "$work/$carrier" "$version" || die 'Complete offline installation failed.'
}

install_complete_ipk() {
    kernel=6.6.127~50daf8372d971124fb3519e8d87e02ae-r1
    [ "$(uname -r)" = 6.6.127 ] &&
        opkg status kernel | grep -Fxq "Version: $kernel" || die 'Unsupported kernel ABI.'
    carrier="zirgozar-complete-$version-openwrt-24.10.6-x86_64.tar.gz"
    fetch_asset "$work/$carrier" "$carrier" || die 'Complete IPK unavailable.'
    digest=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$carrier\"].digest")
    actual=$(sha256sum "$work/$carrier" | awk '{print $1}')
    [ "${#actual}" = 64 ] && [ "$digest" = "sha256:$actual" ] || die 'Complete IPK checksum mismatch.'

    mkdir "$work/offline" "$work/opkg-empty"
    printf '%s\n' 'dest root /' 'arch all 1' 'arch noarch 1' 'arch x86_64 10' \
        'option check_signature' > "$work/opkg.conf"
    offline_opkg() {
        (unset OFFLINE_ROOT; OPKG_CONF_DIR="$work/opkg-empty" opkg -f "$work/opkg.conf" "$@")
    }
    tar -xzf "$work/$carrier" -C "$work/offline" || die 'Complete IPK extraction failed.'
    (cd "$work/offline" && sha256sum -c SHA256SUMS) || die 'Complete IPK contents failed verification.'

    main="$work/offline/packages/$package"
    cmp -s "$work/$package" "$main" || die 'Bundled IPK differs from release IPK.'
    full="$work/offline/packages/dnsmasq-full_2.93-r1_x86_64.ipk"
    rollback="$work/offline/rollback/dnsmasq_2.93-r1_x86_64.ipk"
    [ -s "$full" ] && [ -s "$rollback" ] || die 'Incomplete DNS packages.'
    if offline_opkg status dnsmasq | grep -q '^Status: .* installed$'; then
        backup=$(mktemp -d /tmp/zgz-dnsmasq-rollback.XXXXXX)
        cp -p /etc/config/dhcp /etc/dnsmasq.conf "$rollback" "$backup/"
        offline_opkg remove dnsmasq || die "Could not remove stock dnsmasq; backup: $backup"
        cp -p "$backup/dhcp" /etc/config/dhcp
        cp -p "$backup/dnsmasq.conf" /etc/dnsmasq.conf
        set --
        for dependency in "$work/offline/packages/"*.ipk; do
            [ "$dependency" = "$main" ] || set -- "$@" "$dependency"
        done
        if ! offline_opkg install "$@" || ! /etc/init.d/dnsmasq restart; then
            offline_opkg remove dnsmasq-full || true
            offline_opkg install "$backup/$(basename "$rollback")" ||
                die "DNS rollback failed; backup: $backup"
            cp -p "$backup/dhcp" /etc/config/dhcp
            cp -p "$backup/dnsmasq.conf" /etc/dnsmasq.conf
            /etc/init.d/dnsmasq restart || die "DNS restart failed; backup: $backup"
            die "dnsmasq-full installation failed; DNS restored from $backup"
        fi
    fi
    offline_opkg install "$work/offline/packages/"*.ipk || die 'Complete offline IPK installation failed.'
}

[ "$(id -u)" -eq 0 ] || die 'Run this script as root on the router.'
[ -r /etc/openwrt_release ] || die 'Only OpenWrt firmware is supported.'
. /etc/openwrt_release
[ -n "${DISTRIB_RELEASE:-}" ] || die 'Cannot determine the OpenWrt version.'
[ -n "${DISTRIB_ARCH:-}" ] || die 'Cannot determine the package architecture.'
case "$DISTRIB_ARCH" in *[!a-zA-Z0-9_-]*) die 'Invalid package architecture.' ;; esac
for tool in wget jsonfilter sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || die "Required command not found: $tool"
done

# Use the firmware's package manager, including vendor builds and snapshots.
if command -v opkg >/dev/null 2>&1; then
    manager=opkg
elif command -v apk >/dev/null 2>&1; then
    manager=apk
else
    die 'Neither opkg nor apk was found.'
fi
printf 'OpenWrt %s, architecture %s, package manager %s\n' "$DISTRIB_RELEASE" "$DISTRIB_ARCH" "$manager"

work=$(mktemp -d /tmp/zirgozar-install.XXXXXX)
ZGZ_FEED_STATE="$work/mirror"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
fetch "$work/release.json" https://api.github.com/repos/dreamboxone/zirgozar/releases/latest
tag=$(jsonfilter -i "$work/release.json" -e '@.tag_name')
case "$tag" in v[0-9]*) ;; *) die 'Cannot determine the latest release.' ;; esac
version=${tag#v}
case "$version" in *[!a-zA-Z0-9.+_-]*) die 'Invalid release version.' ;; esac
if [ "$manager" = apk ]; then
    package="zirgozar-$version.$DISTRIB_ARCH.apk"
else
    package="zirgozar_${version}_${DISTRIB_ARCH}.ipk"
fi
fetch_asset "$work/$package" "$package"

if [ "$manager" = opkg ]; then
    digest=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$package\"].digest")
    actual=$(sha256sum "$work/$package" | awk '{print $1}')
    [ "${#actual}" = 64 ] && [ "$digest" = "sha256:$actual" ] || die 'IPK release checksum mismatch.'
fi

if [ "$manager" = apk ]; then
    key_hash=5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5 # gitleaks:allow -- SHA-256 of the public APK signing key
    if ! printf '%s  %s\n' "$key_hash" /etc/apk/keys/zirgozar.pem | sha256sum -c - >/dev/null 2>&1; then
        fetch_asset "$work/zirgozar.pem" zirgozar.pem
        printf '%s  %s\n' "$key_hash" "$work/zirgozar.pem" | sha256sum -c - || die 'APK signing key checksum mismatch.'
        chmod 0644 "$work/zirgozar.pem"
        mkdir -p /etc/apk/keys
        mv "$work/zirgozar.pem" /etc/apk/keys/zirgozar.pem
    fi
    complete_url=$(jsonfilter -i "$work/release.json" -e '@.assets[@.name="COMPLETE_LAYOUT"].url' || true)
    if [ -n "$complete_url" ]; then
        install_complete_apk
    else
        # Historical releases remain installable during the transition only.
        # Never silently fall back to online dependencies for a new release.
        case "$(apk version -t "$version" 5.10.2-r4)" in
            '<'|'=') ;;
            *) die 'The latest release lacks a complete package layout.' ;;
        esac
        pkg_network apk update
        pkg_network apk add --upgrade "$work/$package"
    fi
elif [ "$DISTRIB_RELEASE" = 24.10.6 ] && [ "${DISTRIB_TARGET:-}" = x86/64 ] &&
    [ "$DISTRIB_ARCH" = x86_64 ] && opkg compare-versions "$version" ge 5.10.3-r1; then
    install_complete_ipk
else
    pkg_network opkg update
    # Download the replacement and rollback packages before touching DNS.
    if opkg status dnsmasq | grep -q '^Status: .* installed$' &&
        ! opkg status dnsmasq-full | grep -q '^Status: .* installed$'; then
        backup=/tmp/zirgozar-dnsmasq-backup
        [ ! -e "$backup" ] || die "Backup already exists: $backup; check it before retrying."
        mkdir "$backup"
        cp -p /etc/config/dhcp "$backup/dhcp.keep"
        pkg_network opkg --cache "$backup" install --download-only dnsmasq-full
        (cd "$backup" && pkg_network opkg download dnsmasq)
        set -- "$backup"/dnsmasq_*.ipk
        [ "$#" -eq 1 ] && [ -s "$1" ] || die "DNS rollback package missing; backup: $backup"
        opkg --force-depends remove dnsmasq
        if ! pkg_network opkg --cache "$backup" install dnsmasq-full; then
            opkg install "$1" || die "DNS rollback failed; restore packages and dhcp.keep from $backup"
            cp -p "$backup/dhcp.keep" /etc/config/dhcp
            /etc/init.d/dnsmasq restart
            die "dnsmasq-full installation failed; dnsmasq restored. Backup: $backup"
        fi
        cp -p "$backup/dhcp.keep" /etc/config/dhcp
        /etc/init.d/dnsmasq restart
        printf 'DNS/DHCP backup saved in %s\n' "$backup"
    fi
    pkg_network opkg install "$work/$package"
fi
printf 'Zirgozar %s installed. Open Services > Zirgozar in LuCI and refresh with Ctrl+F5.\n' "$version"
