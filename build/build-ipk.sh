#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# build-ipk.sh - build .ipk packages for OpenWrt 24.10 and 23.05.
#
#   ./build/build-ipk.sh [openwrt-arch]
#
# An .ipk is a gzipped tar holding three members: debian-binary, data.tar.gz
# and control.tar.gz. Nothing here needs an SDK - tar and gzip are the whole
# toolchain - which is what makes shipping both formats from one build cheap.

set -e

if [ "$(id -u)" != "0" ] && [ -z "$FAKEROOTKEY" ]; then
	FAKEROOT="$(command -v fakeroot || true)"
	if [ -n "$FAKEROOT" ]; then
		exec "$FAKEROOT" -- "$0" "$@"
	fi
	echo "warning: fakeroot not found - file ownership may be wrong" >&2
fi

ARCH="${1:-arm_cortex-a7_neon-vfpv4}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/packages.inc.sh"

WORK="${ZGZ_WORK:-${TMPDIR:-/tmp}/zirgozar-ipk-build}"
DIST="$ROOT/dist"

SPLIT_PART="${ZGZ_SPLIT_PART:-both}"
case "${ZGZ_SPLIT_PACKAGES:-0}:$SPLIT_PART" in
    0:both|1:both|1:main|1:native) ;;
    *) echo "Invalid split package selection: $SPLIT_PART" >&2; exit 1 ;;
esac
if [ "$SPLIT_PART" != main ]; then
	sh "$ROOT/build/build-amnezia.sh" "$ARCH"
	sh "$ROOT/build/fetch-hev.sh" "$ARCH" "$ROOT/prebuilt/$ARCH/hev-socks5-tproxy"
	for helper in zgz-amnezia hev-socks5-tproxy; do
		[ -s "$ROOT/prebuilt/$ARCH/$helper" ] && [ -x "$ROOT/prebuilt/$ARCH/$helper" ] || exit 1
	done
fi

echo ">>> arch    : $ARCH"
echo ">>> version : $PKGVER"

rm -rf "$WORK"
mkdir -p "$WORK" "$DIST"

# Stable archive metadata with GNU tar and gzip. A caller may supply the
# source revision timestamp; zero is the stable default for exported sources.
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}"
case "$SOURCE_DATE_EPOCH" in ''|*[!0-9]*) echo "Invalid SOURCE_DATE_EPOCH" >&2; exit 1 ;; esac
export LC_ALL=C
archive() {
	tar --sort=name --format=gnu --mtime="@$SOURCE_DATE_EPOCH" \
		--numeric-owner --owner=0 --group=0 -I 'gzip -n' "$@"
}

# finalize <name> <arch> <depends> <description>
finalize() {
	name="$1"; arch="$2"; deps="$3"; desc="$4"
	idir="$WORK/$name"
	cdir="$WORK/control-$name"
	mkdir -p "$cdir"

	find "$idir" -type d -exec chmod 0755 {} +
	find "$idir" -type f -exec chmod 0644 {} +
	# Keep credential-bearing configuration files private after mode normalization.
	if [ "$name" = zirgozar ]; then
		chmod 0600 "$idir/etc/config/zirgozar" "$idir/etc/config/zirgozar_server" "$idir/etc/config/zirgozar_clients"
	fi
	for d in usr/bin usr/sbin etc/init.d etc/hotplug.d/firewall usr/libexec usr/libexec/rpcd usr/libexec/zirgozar usr/libexec/zirgozar/native; do
		if [ -d "$idir/$d" ]; then
			find "$idir/$d" -maxdepth 1 -type f -exec chmod 0755 {} +
		fi
	done
	chown -R 0:0 "$idir"

	# Logical file size is stable across filesystems; directory allocation
	# sizes reported by du vary with filesystem and staging order.
	size=$(find "$idir" \( -type f -o -type l \) -printf '%s\n' | awk '{n+=$1} END {printf "%.0f\n", n}')

	{
		echo "Package: $name"
		[ "$name" != zirgozar ] || echo 'Replaces: luci-app-zirgozar'
		echo "Version: $PKGVER"
		[ -z "$deps" ] || printf 'Depends: %s\n' "$(zgz_ipk_deps "$deps")"
		echo "Source: $URL"
		echo "SourceName: $name"
		echo "License: $LICENSE"
		echo "Section: net"
		echo "URL: $URL"
		echo "Maintainer: $MAINTAINER"
		echo "Architecture: $arch"
		echo "Installed-Size: $size"
		echo "Description: $desc"
	} > "$cdir/control"

	{
		echo "#!/bin/sh"
		echo "[ \"\${IPKG_NO_SCRIPT}\" = \"1\" ] && exit 0"
		echo "[ -s \"\${IPKG_INSTROOT}/lib/functions.sh\" ] || exit 0"
		echo ". \${IPKG_INSTROOT}/lib/functions.sh"
		echo 'export root="${IPKG_INSTROOT}"'
		echo "export pkgname=\"$name\""
		[ -f "$WORK/$name.postinst" ] && sed '/^[[:space:]]*#!/d' "$WORK/$name.postinst"
	} > "$cdir/postinst"

	{
		echo "#!/bin/sh"
		echo "[ -s \"\${IPKG_INSTROOT}/lib/functions.sh\" ] || exit 0"
		echo ". \${IPKG_INSTROOT}/lib/functions.sh"
		echo 'export root="${IPKG_INSTROOT}"'
		echo "export pkgname=\"$name\""
		[ -f "$WORK/$name.prerm" ] && sed '/^[[:space:]]*#!/d' "$WORK/$name.prerm"
	} > "$cdir/prerm"

	{
		echo "#!/bin/sh"
		echo "[ -n \"\${IPKG_INSTROOT}\" ] && exit 0"
		[ -f "$WORK/$name.preinst" ] && sed '/^[[:space:]]*#!/d' "$WORK/$name.preinst"
		[ -f "$WORK/$name.preinst" ] || echo "exit 0"
	} > "$cdir/preinst"

	[ -f "$WORK/$name.conffiles" ] && cp "$WORK/$name.conffiles" "$cdir/conffiles"

	chmod 0755 "$cdir/postinst" "$cdir/prerm" "$cdir/preinst"
	chown -R 0:0 "$cdir"

	asm="$WORK/asm-$name"
	rm -rf "$asm"; mkdir -p "$asm"
	echo "2.0" > "$asm/debian-binary"
	archive -C "$idir" -cf "$asm/data.tar.gz" .
	archive -C "$cdir" -cf "$asm/control.tar.gz" .

	out="$DIST/${name}_${PKGVER}_${arch}.ipk"
	if [ "${ZGZ_SPLIT_PACKAGES:-0}" = 1 ]; then
		case "$name" in
			zirgozar) out="$DIST/luci-app-zirgozar-$PKGVER.ipk" ;;
			zirgozar-native) out="$DIST/dependencies/$arch/${name}_${PKGVER}_${arch}.ipk" ;;
		esac
		mkdir -p "$(dirname "$out")"
	fi
	rm -f "$out"
	archive -C "$asm" -cf "$out" \
		./debian-binary ./data.tar.gz ./control.tar.gz

	echo ">>> built $(basename "$out") ($(du -h "$out" | cut -f1))"
}

if [ "$SPLIT_PART" != native ]; then
	stage_zgz "$WORK" "$ROOT" "$ROOT/prebuilt/$ARCH/zgz-amnezia" "$ROOT/prebuilt/$ARCH/hev-socks5-tproxy"
	stage_luci_assets "$WORK" "$ROOT"
fi
if [ "${ZGZ_SPLIT_PACKAGES:-0}" = 1 ]; then
    if [ "$SPLIT_PART" != main ]; then
        stage_native_helpers "$WORK" "$ROOT/prebuilt/$ARCH/zgz-amnezia" "$ROOT/prebuilt/$ARCH/hev-socks5-tproxy"
        finalize zirgozar-native "$ARCH" "" "Native helpers for Zirgozar"
    fi
    if [ "$SPLIT_PART" != native ]; then
        finalize zirgozar all "$ZGZ_SPLIT_DEPS" "$ZGZ_DESC"
    fi
else
    finalize zirgozar "$ARCH" "$ZGZ_DEPS" "$ZGZ_DESC"
fi

echo ">>> packages in $DIST"
if [ "$SPLIT_PART" != native ]; then
	ls -l "$DIST"/*.ipk
fi
