#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# build-apk.sh - build .apk packages for OpenWrt 25.12 and later.
#
#   ./build/build-apk.sh [openwrt-arch] [path-to-apk-binary]
#
# Set ZGZ_APK_SIGN_KEY to the path of a private PEM key to sign the APKs.
#
# The cores are prebuilt and the Amnezia importer is cross-compiled with Go;
# the OpenWrt SDK supplies `apk mkpkg`. This performs the same steps
# include/package-pack.mk performs - file list, conffiles and checksums,
# install and removal scripts - and then calls it.

set -e

# Package files must end up root:root with sane modes, and a build tree on a
# filesystem that cannot represent that (a mounted Windows folder, say) would
# quietly produce a broken package. fakeroot virtualises both.
if [ "$(id -u)" != "0" ] && [ -z "$FAKEROOTKEY" ]; then
	FAKEROOT="$(command -v fakeroot || true)"
	if [ -n "$FAKEROOT" ]; then
		exec "$FAKEROOT" -- "$0" "$@"
	fi
	echo "warning: fakeroot not found - file ownership may be wrong" >&2
fi

ARCH="${1:-arm_cortex-a7_neon-vfpv4}"
APK="${2:-$APK_BIN}"
SIGN_KEY="${ZGZ_APK_SIGN_KEY:-}"
if [ -n "$SIGN_KEY" ] && [ ! -r "$SIGN_KEY" ]; then
	echo "Cannot read the APK signing key." >&2
	exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/packages.inc.sh"

WORK="${ZGZ_WORK:-${TMPDIR:-/tmp}/zirgozar-apk-build}"
DIST="$ROOT/dist"

if [ -z "$APK" ]; then
	APK="$(find "$HOME" -maxdepth 5 -path '*/staging_dir/host/bin/apk' -type f 2>/dev/null | head -1)"
fi
[ -n "$APK" ] && [ -x "$APK" ] || {
	echo "apk tool not found."
	echo "pass it explicitly:  $0 $ARCH /path/to/openwrt-sdk/staging_dir/host/bin/apk"
	exit 1
}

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

echo ">>> apk tool : $APK"
echo ">>> arch     : $ARCH"
echo ">>> version  : $PKGVER"

rm -rf "$WORK"
mkdir -p "$WORK" "$DIST"

# Stable package metadata, using the same epoch convention as the IPK builder.
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}"
case "$SOURCE_DATE_EPOCH" in ''|*[!0-9]*) echo "Invalid SOURCE_DATE_EPOCH" >&2; exit 1 ;; esac
export SOURCE_DATE_EPOCH LC_ALL=C

sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	else
		openssl dgst -sha256 -r "$1" | cut -d' ' -f1
	fi
}

# finalize <name> <arch> <depends> <description>
finalize() {
	name="$1"; arch="$2"; deps="$3"; desc="$4"
	idir="$WORK/$name"
	adir="$WORK/admin-$name"
	mkdir -p "$idir/lib/apk/packages" "$adir"

	find "$idir" -type d -exec chmod 0755 {} +
	find "$idir" -type f -exec chmod 0644 {} +
	# Keep credential-bearing configuration files private after mode normalization.
	if [ "$name" = zirgozar ]; then
		chmod 0600 "$idir/etc/config/zirgozar" "$idir/etc/config/zirgozar_server" "$idir/etc/config/zirgozar_clients"
	fi
	# derive what must be executable from where it lives, so a helper added
	# later cannot be shipped non-executable by accident
	for d in usr/bin usr/sbin etc/init.d etc/hotplug.d/firewall usr/libexec usr/libexec/rpcd usr/libexec/zirgozar usr/libexec/zirgozar/native; do
		if [ -d "$idir/$d" ]; then
			find "$idir/$d" -maxdepth 1 -type f -exec chmod 0755 {} +
		fi
	done
	chown -R 0:0 "$idir"

	( cd "$idir" && find . -type f -o -type l ) | sed 's|^\.||' | sort > "$WORK/$name.list"
	mv "$WORK/$name.list" "$idir/lib/apk/packages/$name.list"

	if [ -f "$WORK/$name.conffiles" ]; then
		cp "$WORK/$name.conffiles" "$idir/lib/apk/packages/$name.conffiles"
		: > "$idir/lib/apk/packages/$name.conffiles_static"
		while read -r file; do
			[ -n "$file" ] || continue
			[ -f "$idir$file" ] || continue
			echo "$file $(sha256 "$idir$file")" \
				>> "$idir/lib/apk/packages/$name.conffiles_static"
		done < "$WORK/$name.conffiles"
	fi

	{
		echo "#!/bin/sh"
		echo "[ \"\${IPKG_NO_SCRIPT}\" = \"1\" ] && exit 0"
		echo "[ -s \"\${IPKG_INSTROOT}/lib/functions.sh\" ] || exit 0"
		echo ". \${IPKG_INSTROOT}/lib/functions.sh"
		echo 'export root="${IPKG_INSTROOT}"'
		echo "export pkgname=\"$name\""
		[ -f "$WORK/$name.postinst" ] && sed '/^[[:space:]]*#!/d' "$WORK/$name.postinst"
	} > "$adir/post-install"

	{
		echo "#!/bin/sh"
		echo 'export PKG_UPGRADE=1'
		sed '/^[[:space:]]*#!/d' "$adir/post-install"
	} > "$adir/post-upgrade"

	{
		echo "#!/bin/sh"
		echo "[ -s \"\${IPKG_INSTROOT}/lib/functions.sh\" ] || exit 0"
		echo ". \${IPKG_INSTROOT}/lib/functions.sh"
		echo 'export root="${IPKG_INSTROOT}"'
		echo "export pkgname=\"$name\""
		[ -f "$WORK/$name.prerm" ] && sed '/^[[:space:]]*#!/d' "$WORK/$name.prerm"
	} > "$adir/pre-deinstall"

	{
		echo "#!/bin/sh"
		[ -f "$WORK/$name.preinst" ] && sed '/^[[:space:]]*#!/d' "$WORK/$name.preinst"
		[ -f "$WORK/$name.preinst" ] || echo "exit 0"
	} > "$adir/pre-upgrade"

	chmod 755 "$adir"/post-install "$adir"/post-upgrade "$adir"/pre-deinstall "$adir"/pre-upgrade

	# apk records payload mtimes. Normalize only the staged copies, never the
	# working tree or installed router files. Keep modes and ownership intact.
	find "$idir" "$adir" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

	out="$DIST/$name-$PKGVER.apk"
	if [ "${ZGZ_SPLIT_PACKAGES:-0}" = 1 ]; then
		case "$name" in
			zirgozar) out="$DIST/luci-app-zirgozar-$PKGVER.apk" ;;
			zirgozar-native) out="$DIST/dependencies/$arch/$name-$PKGVER.apk" ;;
		esac
		mkdir -p "$(dirname "$out")"
	fi
	rm -f "$out"
	set --
	[ "$name" != zirgozar ] || set -- --info "replaces:luci-app-zirgozar"
	[ -z "$SIGN_KEY" ] || set -- "$@" --sign-key "$SIGN_KEY"
	[ -z "$deps" ] || set -- "$@" --info "depends:$deps"

	"$APK" mkpkg \
		--info "name:$name" \
		--info "version:$PKGVER" \
		--info "description:$desc" \
		--info "arch:$arch" \
		--info "license:$LICENSE" \
		--info "origin:$name" \
		--info "url:$URL" \
		--info "maintainer:$MAINTAINER" \
		"$@" \
		--script "pre-install:$adir/pre-upgrade" \
		--script "post-install:$adir/post-install" \
		--script "pre-upgrade:$adir/pre-upgrade" \
		--script "post-upgrade:$adir/post-upgrade" \
		--script "pre-deinstall:$adir/pre-deinstall" \
		--files "$idir" \
		--output "$out"

	echo ">>> built $(basename "$out") ($(du -h "$out" | cut -f1))"
}

if [ "$SPLIT_PART" != native ]; then
	stage_zgz "$WORK" "$ROOT" "$ROOT/prebuilt/$ARCH/zgz-amnezia" "$ROOT/prebuilt/$ARCH/hev-socks5-tproxy"
	stage_luci_assets "$WORK" "$ROOT"
	install -D -m 0644 "$ROOT/build/keys/zirgozar.pem" "$WORK/zirgozar/etc/apk/keys/zirgozar.pem"
fi
if [ "${ZGZ_SPLIT_PACKAGES:-0}" = 1 ]; then
    if [ "$SPLIT_PART" != main ]; then
        stage_native_helpers "$WORK" "$ROOT/prebuilt/$ARCH/zgz-amnezia" "$ROOT/prebuilt/$ARCH/hev-socks5-tproxy"
        finalize zirgozar-native "$ARCH" "" "Native helpers for Zirgozar"
    fi
    if [ "$SPLIT_PART" != native ]; then
        finalize zirgozar noarch "$ZGZ_SPLIT_DEPS" "$ZGZ_DESC"
    fi
else
    finalize zirgozar "$ARCH" "$ZGZ_DEPS" "$ZGZ_DESC"
fi

echo ">>> packages in $DIST"
if [ "$SPLIT_PART" != native ]; then
	ls -l "$DIST"/*.apk
fi
