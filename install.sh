#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later

set -eu

manager="${1:-}"
mode="${2:-latest}"
case "$manager:$mode" in
	apk:latest|apk:--from-tmp|apk:--key-only|opkg:latest|opkg:--from-tmp) ;;
	*) echo "Usage: $0 apk|opkg [--from-tmp|--key-only (apk only)]" >&2; exit 1 ;;
esac
command -v "$manager" >/dev/null 2>&1 || {
	echo "This OpenWrt installation does not have $manager." >&2
	exit 1
}

repo='https://github.com/dreamboxone/zirgozar'
work="$(mktemp -d /tmp/zirgozar-install.XXXXXX)"
trap 'rm -f "$work"/*; rmdir "$work"' EXIT

trust_key() {
	key_name=zirgozar.pem
	key_dir=/etc/apk/keys
	key_hash=5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5
	if [ -f "$key_dir/$key_name" ] &&
	   printf '%s  %s\n' "$key_hash" "$key_dir/$key_name" | sha256sum -c - >/dev/null 2>&1; then
		return 0
	fi
	wget -4 -O "$work/$key_name" "$repo/releases/latest/download/$key_name"
	printf '%s  %s\n' "$key_hash" "$work/$key_name" | sha256sum -c -
	chmod 0644 "$work/$key_name"
	mkdir -p "$key_dir"
	mv -f "$work/$key_name" "$key_dir/$key_name"
}

if [ "$mode" = --key-only ]; then
	trust_key
	exit 0
fi

. /etc/openwrt_release
case "${DISTRIB_ARCH:-}" in
	''|*[!a-zA-Z0-9_-]*) echo 'Could not determine the OpenWrt package architecture.' >&2; exit 1 ;;
esac

if [ "$mode" = --from-tmp ]; then
	case "$manager" in
		apk)  set -- /tmp/zirgozar-*."$DISTRIB_ARCH".apk ;;
		opkg) set -- /tmp/zirgozar_*_"$DISTRIB_ARCH".ipk ;;
	esac
	[ "$#" -eq 1 ] && [ -f "$1" ] || {
		echo "Keep exactly one Zirgozar $manager package for $DISTRIB_ARCH in /tmp." >&2
		exit 1
	}
	package="$1"
else
	wget -4 -O "$work/release.json" 'https://api.github.com/repos/dreamboxone/zirgozar/releases/latest'
	tag="$(jsonfilter -i "$work/release.json" -e '@.tag_name')"
	case "$tag" in
		*[!a-zA-Z0-9.-]*) echo 'Invalid release tag.' >&2; exit 1 ;;
		v[0-9]*) ;;
		*) echo 'Could not determine the latest release.' >&2; exit 1 ;;
	esac
	version="${tag#v}"
	case "$manager" in
		apk)  name="zirgozar-$version.$DISTRIB_ARCH.apk" ;;
		opkg) name="zirgozar_${version}_$DISTRIB_ARCH.ipk" ;;
	esac
	if ! url="$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$name\"].url")" || [ -z "$url" ]; then
		echo "Package $name was not found in release $tag." >&2
		exit 1
	fi
	package="$work/$name"
	wget -4 -T 90 --header='Accept: application/octet-stream' -O "$package" "$url"
fi

[ "$manager" != apk ] || trust_key
"$manager" update || echo "Warning: Could not refresh all package feeds." >&2
case "$manager" in
	apk)  apk add --upgrade "$package" ;;
	opkg) opkg install "$package" ;;
esac
