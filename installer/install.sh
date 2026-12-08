#!/bin/sh
# Zirgozar adaptive engine — idempotent, offline-capable installer.
#
# Design constraints honoured here:
#   * Normal installation must NOT depend on apk/opkg repositories, because
#     those repositories may themselves be filtered. This script installs a
#     prebuilt static binary from a local file or a verified URL.
#   * It is idempotent: running it twice changes nothing the second time.
#   * It is interruptible: a marker records the phase, and re-running resumes
#     or rolls back rather than leaving a half-installed engine.
#   * It never writes to the bootloader, SPI NOR partitions or firmware. Only
#     the writable overlay is touched, and only after free space is checked.
#   * It preserves existing configuration: /etc/config/zirgozar_adaptive is
#     never overwritten once it exists.
#   * It verifies checksum and signature before installing anything.
#
# Usage:
#   sh install.sh --artifact ./zirgozar-adaptive-0.2.0.tar.zst [--yes]
#   sh install.sh --uninstall
#   sh install.sh --verify
#
# Exit codes: 0 ok, 1 usage/environment error, 2 verification failed,
#             3 insufficient resources, 4 interrupted installation recovered.

set -u

ZGZ_ADAPTIVE_VERSION="${ZGZ_ADAPTIVE_VERSION:-0.2.0}"
BIN_DIR=/usr/bin
STATE_DIR=/usr/lib/zirgozar/adaptive
RUN_DIR=/var/run/zirgozar
INIT_DIR=/etc/init.d
CONF_DIR=/etc/config
PHASE_FILE="$RUN_DIR/install.phase"
BACKUP_DIR="$STATE_DIR/uninstall-backup"
KEY_DIR="${ZGZ_ADAPTIVE_KEY_DIR:-/etc/opkg/keys}"

# Minimum free space on the writable overlay, in KiB. The engine binary is
# <= 3 MB; we require 2x that plus headroom so an interrupted install cannot
# fill the overlay and take the router down with it.
MIN_FREE_KB=8192
MIN_MEM_KB=65536

log()  { printf '%s\n' "zgz-adaptive-install: $*"; }
die()  { printf '%s\n' "zgz-adaptive-install: ERROR: $*" >&2; exit "${2:-1}"; }
phase() { mkdir -p "$RUN_DIR" 2>/dev/null; printf '%s\n' "$1" > "$PHASE_FILE" 2>/dev/null || true; }

# ---------------------------------------------------------------- environment

detect_os() {
	if [ -r /etc/openwrt_release ]; then
		. /etc/openwrt_release
		OS_NAME="${DISTRIB_ID:-OpenWrt}"
		OS_RELEASE="${DISTRIB_RELEASE:-unknown}"
		OS_TARGET="${DISTRIB_TARGET:-unknown}"
	else
		OS_NAME="unknown"; OS_RELEASE="unknown"; OS_TARGET="unknown"
	fi
	log "os: $OS_NAME $OS_RELEASE, target $OS_TARGET"
	case "$OS_RELEASE" in
		25.*|24.*|23.*) : ;;
		*) log "warning: this installer was written for OpenWrt 23.x-25.x; continuing" ;;
	esac
}

detect_arch() {
	ARCH="$(uname -m 2>/dev/null || echo unknown)"
	case "$ARCH" in
		armv7*|armv7l)  TRIPLE=armv7-unknown-linux-musleabi ;;
		aarch64|arm64)  TRIPLE=aarch64-unknown-linux-musl ;;
		mips)           TRIPLE=mips-unknown-linux-musl ;;
		mipsel)         TRIPLE=mipsel-unknown-linux-musl ;;
		x86_64|amd64)   TRIPLE=x86_64-unknown-linux-musl ;;
		*) die "unsupported architecture: $ARCH (do not guess a target triple)" 1 ;;
	esac
	log "arch: $ARCH -> $TRIPLE"

	PKG_MGR=""
	command -v apk  >/dev/null 2>&1 && PKG_MGR=apk
	command -v opkg >/dev/null 2>&1 && PKG_MGR="${PKG_MGR:-opkg}"
	log "package manager: ${PKG_MGR:-none (offline installation only)}"
}

# Refuse to run on a device where the writable overlay is the 8 MB SPI NOR.
# Writing a 3 MB binary there would leave no room for anything else and is a
# realistic way to brick a router's configuration.
check_storage() {
	FREE_KB="$(df -Pk /overlay 2>/dev/null | awk 'NR==2 {print $4}')"
	case "$FREE_KB" in ''|*[!0-9]*) FREE_KB="$(df -Pk / 2>/dev/null | awk 'NR==2 {print $4}')" ;; esac
	case "$FREE_KB" in ''|*[!0-9]*) die "could not determine free storage" 3 ;; esac
	log "writable storage free: ${FREE_KB} KiB"
	[ "$FREE_KB" -ge "$MIN_FREE_KB" ] ||
		die "only ${FREE_KB} KiB free; at least ${MIN_FREE_KB} KiB is required" 3

	TOTAL_KB="$(df -Pk /overlay 2>/dev/null | awk 'NR==2 {print $2}')"
	case "$TOTAL_KB" in ''|*[!0-9]*) TOTAL_KB=0 ;; esac
	if [ "$TOTAL_KB" -gt 0 ] && [ "$TOTAL_KB" -lt 8192 ]; then
		die "the writable overlay is only ${TOTAL_KB} KiB; this looks like SPI NOR. Refusing to install." 3
	fi
}

check_memory() {
	AVAIL_KB="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null)"
	case "$AVAIL_KB" in ''|*[!0-9]*) AVAIL_KB=0 ;; esac
	log "memory available: ${AVAIL_KB} KiB"
	if [ "$AVAIL_KB" -gt 0 ] && [ "$AVAIL_KB" -lt "$MIN_MEM_KB" ]; then
		die "only ${AVAIL_KB} KiB of memory is available; refusing to install under pressure" 3
	fi
}

# ---------------------------------------------------------------- verification

verify_artifact() {
	_artifact="$1"
	[ -f "$_artifact" ] || die "artifact not found: $_artifact" 2

	# Checksum. SHA-256 is present in BusyBox on every supported release.
	if [ -f "$_artifact.sha256" ]; then
		_expected="$(awk '{print $1}' "$_artifact.sha256" 2>/dev/null)"
		_actual="$(sha256sum "$_artifact" 2>/dev/null | awk '{print $1}')"
		[ -n "$_expected" ] && [ -n "$_actual" ] || die "could not compute a checksum" 2
		[ "$_expected" = "$_actual" ] || die "checksum mismatch — refusing to install" 2
		log "checksum verified"
	else
		die "no .sha256 file next to the artifact — refusing to install unverified bytes" 2
	fi

	# Signature, using the platform's own verifier. Fail closed when it is
	# absent: installing unsigned bytes as root on a router is not acceptable.
	if command -v usign >/dev/null 2>&1 && [ -f "$_artifact.sig" ]; then
		if usign -V -q -m "$_artifact" -x "$_artifact.sig" -P "$KEY_DIR" >/dev/null 2>&1; then
			log "signature verified against $KEY_DIR"
		else
			die "signature verification failed — refusing to install" 2
		fi
	else
		die "usign or the detached signature is missing — refusing to install unverified bytes" 2
	fi
}

# Verify the binary is genuinely static for the target. A binary that needs a
# libc the router does not have fails at exec time, long after the installer
# reported success.
verify_linkage() {
	_bin="$1"
	[ -f "$_bin" ] || die "extracted binary is missing" 2
	if command -v file >/dev/null 2>&1; then
		_desc="$(file -b "$_bin" 2>/dev/null)"
		log "binary: $_desc"
		case "$_desc" in
			*ELF*) : ;;
			*) die "the artifact is not an ELF binary" 2 ;;
		esac
		case "$_desc" in
			*statically\ linked*|*static-pie*) log "linkage: static (good)" ;;
			*dynamically\ linked*)
				die "the binary is dynamically linked and would need a libc this router may not have" 2 ;;
		esac
	else
		log "warning: file(1) is unavailable; skipping the linkage check"
	fi
}

# ---------------------------------------------------------------- installation

preserve_config() {
	if [ -f "$CONF_DIR/zirgozar_adaptive" ]; then
		log "preserving the existing /etc/config/zirgozar_adaptive"
		return 0
	fi
	mkdir -p "$CONF_DIR" 2>/dev/null
	cat > "$CONF_DIR/zirgozar_adaptive" <<'UCI'
config adaptive 'config'
	option enabled '0'
	option interval '60'
	option min_dwell_seconds '20'
	option cooldown_seconds '45'
	option switch_margin_milli '75'
	option degrade_after_fails '2'
	option failover_after_fails '3'
	option recover_after_successes '3'
	option max_episode_switches '3'
	option on_uncertainty 'preserve'
	option target_idle_rss_kb '15360'
	option target_peak_rss_kb '32768'
	option preserve_mem_kb '131072'
	option log_level 'info'
	option log_rate_per_minute '12'
	option log_ring_lines '200'
	option update_verify '1'
	option update_allow_rollback '0'
	option canary_enabled '1'
UCI
	chmod 644 "$CONF_DIR/zirgozar_adaptive" 2>/dev/null
	log "wrote a default configuration (engine disabled until you enable it)"
}

install_files() {
	_src="$1"
	phase "installing"
	mkdir -p "$STATE_DIR" "$RUN_DIR" 2>/dev/null
	chmod 700 "$STATE_DIR" 2>/dev/null

	install -m 755 "$_src/zgz-adaptive" "$BIN_DIR/zgz-adaptive" ||
		die "could not install the binary" 1
	install -m 755 "$_src/zirgozar-adaptive.init" "$INIT_DIR/zirgozar-adaptive" ||
		die "could not install the init script" 1
	install -m 644 "$_src/library.profiles" "$STATE_DIR/library.profiles" 2>/dev/null ||
		log "warning: no profile library shipped; the engine will hold the last known good"

	preserve_config

	verify_linkage "$BIN_DIR/zgz-adaptive"

	# Register with procd but do NOT start. Autonomous changes to a router the
	# operator has not reviewed yet would be a surprise, not a feature.
	"$INIT_DIR/zirgozar-adaptive" enable 2>/dev/null || true
	phase "installed"
	log "installed. Enable it with: uci set zirgozar_adaptive.config.enabled=1 && uci commit && /etc/init.d/zirgozar-adaptive start"
}

resume_or_rollback() {
	[ -f "$PHASE_FILE" ] || return 0
	_phase="$(cat "$PHASE_FILE" 2>/dev/null)"
	case "$_phase" in
		installing)
			log "an interrupted installation was detected; rolling it back"
			uninstall_quiet
			rm -f "$PHASE_FILE" 2>/dev/null
			exit 4 ;;
		installed)
			log "a previous installation completed; this run will be idempotent" ;;
		uninstalling)
			log "an interrupted uninstall was detected; completing it"
			uninstall_quiet
			rm -f "$PHASE_FILE" 2>/dev/null
			exit 0 ;;
	esac
}

uninstall_quiet() {
	# Stop and disable first, so nothing is running while files disappear.
	[ -x "$INIT_DIR/zirgozar-adaptive" ] && {
		"$INIT_DIR/zirgozar-adaptive" stop >/dev/null 2>&1
		"$INIT_DIR/zirgozar-adaptive" disable >/dev/null 2>&1
	}
	rm -f "$BIN_DIR/zgz-adaptive" 2>/dev/null
	rm -f "$INIT_DIR/zirgozar-adaptive" 2>/dev/null
	# Deliberately preserved: learned state, the profile library and the UCI
	# configuration. Removing the engine must not remove the operator's
	# settings or the connectivity it was maintaining.
	log "binary and init script removed; configuration and learned state preserved"
}

cmd_uninstall() {
	phase "uninstalling"
	uninstall_quiet
	rm -f "$PHASE_FILE" 2>/dev/null
	log "uninstall complete"
	exit 0
}

cmd_verify() {
	[ -x "$BIN_DIR/zgz-adaptive" ] || die "zgz-adaptive is not installed" 1
	verify_linkage "$BIN_DIR/zgz-adaptive"
	"$BIN_DIR/zgz-adaptive" version || die "the binary did not run" 1
	"$BIN_DIR/zgz-adaptive" validate --library "$STATE_DIR/library.profiles" ||
		die "the profile library failed validation" 1
	log "installation verified"
	exit 0
}

# ------------------------------------------------------------------------ main

main() {
	_artifact=""
	_command="install"
	_yes=0
	while [ $# -gt 0 ]; do
		case "$1" in
			--artifact) _artifact="${2:-}"; shift 2 ;;
			--uninstall) _command="uninstall"; shift ;;
			--verify)    _command="verify"; shift ;;
			--yes|-y)    _yes=1; shift ;;
			--help|-h)
				sed -n '2,40p' "$0"
				exit 0 ;;
			*) die "unknown argument: $1" 1 ;;
		esac
	done

	[ "$(id -u 2>/dev/null || echo 1)" = 0 ] || die "this installer must run as root" 1

	detect_os
	detect_arch
	check_storage
	check_memory
	resume_or_rollback

	case "$_command" in
		uninstall) cmd_uninstall ;;
		verify)    cmd_verify ;;
	esac

	[ -n "$_artifact" ] || die "--artifact is required (offline installation is the supported path)" 1
	verify_artifact "$_artifact"

	_tmp="$(mktemp -d "${RUN_DIR:-/tmp}/zgz-adaptive-install.XXXXXX" 2>/dev/null)" ||
		die "could not create a temporary directory" 1
	# shellcheck disable=SC2064
	trap "rm -rf '$_tmp' 2>/dev/null" EXIT

	if command -v zstd >/dev/null 2>&1; then
		zstd -dc "$_artifact" 2>/dev/null | tar -xf - -C "$_tmp" || die "could not extract the artifact" 1
	elif command -v unzstd >/dev/null 2>&1; then
		unzstd -c "$_artifact" 2>/dev/null | tar -xf - -C "$_tmp" || die "could not extract the artifact" 1
	else
		tar -xf "$_artifact" -C "$_tmp" 2>/dev/null || die "could not extract the artifact (zstd unavailable?)" 1
	fi

	_root="$_tmp"
	[ -f "$_root/zgz-adaptive" ] || _root="$(find "$_tmp" -maxdepth 2 -name zgz-adaptive -printf '%h\n' 2>/dev/null | head -n1)"
	[ -n "$_root" ] && [ -f "$_root/zgz-adaptive" ] || die "the artifact does not contain zgz-adaptive" 1

	if [ "$_yes" != 1 ]; then
		printf 'Install the adaptive engine from %s? [y/N] ' "$_artifact"
		read -r _answer || _answer=""
		case "$_answer" in y|Y|yes|YES) : ;; *) die "cancelled by the operator" 1 ;; esac
	fi

	install_files "$_root"
	log "done"
	exit 0
}

main "$@"
