#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Offline, idempotent installer for the zgz-adaptive engine on OpenWrt.
# Needs no package repository: everything comes from a local bundle.
#
#   install.sh install [--dir BUNDLE] [--enable]
#   install.sh rollback | uninstall [--purge] | status
#
# BUNDLE contains SHA256SUMS, SHA256SUMS.sig (usign, OpenWrt's native signer)
# and <openwrt-arch>/zgz-adaptive, zirgozar-adaptive.init,
# zirgozar-adaptive.rpcd, zirgozar_adaptive.config. The pinned release public
# key is /etc/zirgozar/adaptive-release.pub (place it out-of-band; this script
# never fetches a key). A bad signature or checksum installs nothing.
#
# It never touches the bootloader, SPI NOR, firmware partitions, firewall,
# routes, kill switch or any existing config; an existing
# /etc/config/zirgozar_adaptive is preserved. The service ships disabled.

set -u
ROOT="${ZGZ_ADAPTIVE_ROOT:-}"
BIN="$ROOT/usr/libexec/zgz-adaptive"
INIT="$ROOT/etc/init.d/zirgozar-adaptive"
RPCD="$ROOT/usr/libexec/rpcd/zirgozar-adaptive"
CONF="$ROOT/etc/config/zirgozar_adaptive"
STATE="$ROOT/etc/zirgozar/adaptive.install"
PUB="${ZGZ_ADAPTIVE_PUBKEY:-$ROOT/etc/zirgozar/adaptive-release.pub}"
RELEASE="${ZGZ_OPENWRT_RELEASE:-$ROOT/etc/openwrt_release}"
MEMINFO="${ZGZ_MEMINFO:-/proc/meminfo}"
MIN_AVAIL_KB=65536

die() { echo "install: $*" >&2; exit 1; }
note() { echo "install: $*"; }

sha_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

detect_arch() {
	_a="${ZGZ_OPENWRT_ARCH:-}"
	if [ -z "$_a" ] && [ -r "$RELEASE" ]; then
		_a="$(sed -n "s/^DISTRIB_ARCH=['\"]\{0,1\}\([^'\"]*\)['\"]\{0,1\}$/\1/p" "$RELEASE" | head -n 1)"
	fi
	[ -n "$_a" ] || die "cannot determine the OpenWrt package architecture (is this OpenWrt?)"
	case "$_a" in *[!A-Za-z0-9_.-]*) die "unsafe architecture string" ;; esac
	echo "$_a"
}

free_kb() {
	if [ -n "${ZGZ_DF_KB:-}" ]; then echo "$ZGZ_DF_KB"; return; fi
	_d="$(dirname "$BIN")"
	[ -d "$_d" ] || _d="$ROOT/"
	df -Pk "$_d" 2>/dev/null | awk 'NR==2 {print $4}'
}

verify_file() {
	# verify_file <bundle> <relative path>: listed in the signed SUMS and equal.
	_exp="$(awk -v f="$2" '{p=$2; sub(/^\.\//,"",p); if (p==f) {print $1; exit}}' "$1/SHA256SUMS")"
	[ -n "$_exp" ] || die "$2 is not listed in the signed SHA256SUMS"
	[ -f "$1/$2" ] && [ ! -L "$1/$2" ] || die "$2 is missing or a symlink"
	[ "$(sha_of "$1/$2")" = "$_exp" ] || die "checksum mismatch for $2"
}

cmd_install() {
	_bundle="."; _enable=0
	while [ $# -gt 0 ]; do
		case "$1" in
			--dir) [ $# -ge 2 ] || die "--dir needs a value"; _bundle="$2"; shift ;;
			--enable) _enable=1 ;;
			*) die "unknown option $1" ;;
		esac
		shift
	done
	[ -n "$ROOT" ] || [ "$(id -u)" = 0 ] || die "must run as root"
	[ -n "$ROOT" ] || [ -r "$RELEASE" ] || die "not an OpenWrt system ($RELEASE missing)"

	# Interrupted install: the half-copied file is never trusted; start over.
	if [ -f "$STATE" ] && grep -q '^installing' "$STATE" 2>/dev/null; then
		note "recovering from an interrupted install"
		rm -f "$BIN.new" "$INIT.new" "$RPCD.new"
	fi

	_arch="$(detect_arch)"
	_art="$_arch/zgz-adaptive"
	[ -f "$_bundle/SHA256SUMS" ] && [ -f "$_bundle/SHA256SUMS.sig" ] || die "bundle lacks SHA256SUMS(.sig)"
	[ -f "$PUB" ] || die "pinned public key $PUB is missing"
	command -v usign >/dev/null 2>&1 || die "usign is required to verify the bundle"
	usign -V -m "$_bundle/SHA256SUMS" -p "$PUB" -x "$_bundle/SHA256SUMS.sig" >/dev/null 2>&1 \
		|| die "bundle signature is INVALID; nothing was installed"
	for _f in "$_art" zirgozar-adaptive.init zirgozar-adaptive.rpcd zirgozar_adaptive.config; do
		verify_file "$_bundle" "$_f"
	done

	_avail="$(sed -n 's/^MemAvailable:[[:space:]]*\([0-9][0-9]*\) kB.*/\1/p' "$MEMINFO" | head -n 1)"
	[ -n "$_avail" ] || die "cannot read available memory"
	[ "$_avail" -ge "$MIN_AVAIL_KB" ] || die "only ${_avail} kB RAM available (need $MIN_AVAIL_KB kB)"
	_size_kb=$(( ($(wc -c < "$_bundle/$_art") + 1023) / 1024 ))
	_free="$(free_kb)"
	case "$_free" in ''|*[!0-9]*) die "cannot determine free storage" ;; esac
	[ "$_free" -ge $(( _size_kb * 3 + 512 )) ] || die "only ${_free} kB free storage (need $(( _size_kb * 3 + 512 )) kB)"

	mkdir -p "$(dirname "$BIN")" "$(dirname "$INIT")" "$(dirname "$RPCD")" "$(dirname "$CONF")" "$(dirname "$STATE")" || die "cannot create directories"
	printf 'installing\n' > "$STATE" || die "cannot write install state"

	_new_sha="$(sha_of "$_bundle/$_art")"
	if [ -x "$BIN" ] && [ "$(sha_of "$BIN")" = "$_new_sha" ]; then
		note "zgz-adaptive $_new_sha is already installed"
	else
		cp "$_bundle/$_art" "$BIN.new" && chmod 0755 "$BIN.new" || { rm -f "$BIN.new"; die "copy failed"; }
		[ "$(sha_of "$BIN.new")" = "$_new_sha" ] || { rm -f "$BIN.new"; die "copied file does not match its checksum"; }
		# The new binary must run on this device before it replaces anything.
		"$BIN.new" version 2>/dev/null | grep -q '^zgz-adaptive ' || { rm -f "$BIN.new"; die "the binary does not run on this device (wrong ABI?); nothing replaced"; }
		[ ! -f "$BIN" ] || cp -p "$BIN" "$BIN.prev" || { rm -f "$BIN.new"; die "cannot keep a rollback copy"; }
		mv -f "$BIN.new" "$BIN" || { rm -f "$BIN.new"; die "atomic replace failed"; }
	fi
	for _pair in "zirgozar-adaptive.init:$INIT:0755" "zirgozar-adaptive.rpcd:$RPCD:0755"; do
		_src="${_pair%%:*}"; _rest="${_pair#*:}"; _dst="${_rest%:*}"; _mode="${_rest##*:}"
		cp "$_bundle/$_src" "$_dst.new" && chmod "$_mode" "$_dst.new" && mv -f "$_dst.new" "$_dst" || die "cannot install $_dst"
	done
	if [ -e "$CONF" ]; then
		note "existing $CONF preserved"
	else
		cp "$_bundle/zirgozar_adaptive.config" "$CONF" || die "cannot install default config"
	fi
	mkdir -p "$ROOT/etc/zirgozar/profiles"
	printf 'installed %s\n' "$_new_sha" > "$STATE"
	if [ -z "$ROOT" ]; then
		"$INIT" enable >/dev/null 2>&1
		/etc/init.d/rpcd reload >/dev/null 2>&1
		if [ "$_enable" = 1 ]; then
			uci set zirgozar_adaptive.main.enabled=1 && uci commit zirgozar_adaptive && "$INIT" restart >/dev/null 2>&1
		fi
	fi
	note "installed zgz-adaptive $_new_sha ($_arch); the service is $([ "$_enable" = 1 ] && echo enabled || echo disabled until you set enabled=1 and list profiles)"
}

cmd_rollback() {
	[ -f "$BIN.prev" ] || die "no previous version to roll back to"
	cp -p "$BIN.prev" "$BIN.new" && "$BIN.new" version 2>/dev/null | grep -q '^zgz-adaptive ' || { rm -f "$BIN.new"; die "previous binary does not run; keeping the current one"; }
	mv -f "$BIN.new" "$BIN" || die "atomic replace failed"
	printf 'installed %s\n' "$(sha_of "$BIN")" > "$STATE"
	[ -n "$ROOT" ] || "$INIT" restart >/dev/null 2>&1
	note "rolled back to the previous version"
}

cmd_uninstall() {
	[ -z "$ROOT" ] && [ -x "$INIT" ] && { "$INIT" stop >/dev/null 2>&1; "$INIT" disable >/dev/null 2>&1; }
	rm -f "$BIN" "$BIN.prev" "$BIN.new" "$INIT" "$RPCD" "$STATE"
	if [ "${1:-}" = "--purge" ]; then rm -f "$CONF" "$ROOT/etc/zirgozar/adaptive.state"; fi
	note "uninstalled; $([ "${1:-}" = "--purge" ] && echo 'settings and learned state removed' || echo 'settings and learned state kept')"
}

cmd_status() {
	if [ -f "$STATE" ]; then cat "$STATE"; else echo "not installed"; fi
	[ ! -x "$BIN" ] || "$BIN" version
}

case "${1:-}" in
	install) shift; cmd_install "$@" ;;
	rollback) cmd_rollback ;;
	uninstall) shift; cmd_uninstall "$@" ;;
	status) cmd_status ;;
	*) echo "usage: $0 install [--dir BUNDLE] [--enable] | rollback | uninstall [--purge] | status" >&2; exit 1 ;;
esac
