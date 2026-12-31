#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Shared helpers. Sourced, not executed.
#
# Everything in here is written to be safe to source from a script running
# under `set -e`: nothing at source time may return non-zero.

# The roots. Overridable purely so that this can be run somewhere that is not
# a router: the test suite and the build both exercise the real scripts against
# a throwaway tree, and code that is only ever run in anger is code nobody has
# ever seen work.
ZGZ_ETC="${ZGZ_ETC:-/etc/zirgozar}"
ZGZ_RUN="${ZGZ_RUN:-/var/run/zirgozar}"
ZGZ_OWN_DIR="${ZGZ_OWN_DIR:-/usr/libexec/zirgozar}"
ZGZ_LIB="${ZGZ_LIB:-/usr/libexec}"

# Where the pieces live. Kept in one place so that no two scripts can
# disagree about a path - which is how a lock came to be taken in one
# directory and looked for in another.
ZGZ_CANDIDATES="$ZGZ_RUN/candidates.tsv"
ZGZ_RANKED="$ZGZ_RUN/ranked.tsv"
ZGZ_STATUS="$ZGZ_RUN/status"
ZGZ_MESSAGE="$ZGZ_RUN/message"
ZGZ_PROGRESS="$ZGZ_RUN/progress"
ZGZ_BEST="${ZGZ_RENDER_BEST:-$ZGZ_ETC/best.json}"
ZGZ_BEST_META="${ZGZ_RENDER_META:-$ZGZ_ETC/best.meta}"
ZGZ_LOCAL_WG_MARK="$ZGZ_ETC/best.local-wireguard"
ZGZ_NODE_CACHE="$ZGZ_ETC/nodes.cache"
ZGZ_CONFIG_JSON="${ZGZ_CONFIG_JSON:-/var/etc/zirgozar.json}"
ZGZ_BRIDGE_JSON="${ZGZ_BRIDGE_JSON:-/var/etc/zirgozar-bridge.json}"
ZGZ_VERSION_FILE="$ZGZ_ETC/version"

# Read approvals from earlier releases, including in isolated workers.
ZGZ_LEGACY_ETC="${ZGZ_LEGACY_ETC:-$ZGZ_ETC/legacy-consent}"
ZGZ_LEGACY_RUN="${ZGZ_LEGACY_RUN:-$ZGZ_RUN/legacy-consent}"
export ZGZ_LEGACY_ETC ZGZ_LEGACY_RUN

legacy_reason() (
	reason="$(printf '%s\n' "$1" | LC_ALL=C awk -v LEGACY_CHECK=1 -f "$ZGZ_LIB/zgz-parse")" || return 1
	if [ -n "$reason" ]; then printf '%s\n' "$reason"; return 0; fi
	printf '%s\n' "$1" | ucode "$ZGZ_LIB/zgz-crypto-policy"
)
crypto_policy() (
	policy="$(cfg crypto_policy review)"
	case "$policy" in review|strict|compatibility) printf '%s\n' "$policy" ;; *) echo strict ;; esac
)
legacy_digest() {
	printf 'zirgozar-legacy-v1\n%s\n%s\n' "$1" "$2" | sha256sum | cut -d ' ' -f1
}
legacy_allowed() (
	policy="$(crypto_policy)"
	[ "$policy" != compatibility ] || return 0
	reason="$(legacy_reason "$1")" || return 1
	[ -n "$reason" ] || return 0
	[ "$policy" != strict ] || return 1
	digest="$(legacy_digest "$reason" "$1")" || return 1
	if [ -n "$digest" ] && { [ -f "$ZGZ_LEGACY_ETC/$digest" ] || [ -f "$ZGZ_LEGACY_RUN/$digest" ]; }; then
		return 0
	fi
	return 1
)
legacy_require() {
	legacy_allowed "$1" && return 0
	say_message 'The router rejected this configuration under its cryptography settings.'
	return 2
}
legacy_row_allowed() {
	legacy_allowed "$(printf '%s' "$1" | cut -f6-)"
}

# Only generated routing adapters may skip the outbound policy. Never use
# this function for imported nodes, ACL members, chains or shunt targets.
wireguard_local_cached() {
	[ -e "$ZGZ_LOCAL_WG_MARK" ] || [ -L "$ZGZ_LOCAL_WG_MARK" ]
}

wireguard_local_selected_valid() (
	[ ! -L "$ZGZ_LOCAL_WG_MARK" ] && [ -f "$ZGZ_LOCAL_WG_MARK" ] || exit 1
	owner="$(id -u)" || exit 1
	[ "$(stat -c '%u:%a:%h' "$ZGZ_LOCAL_WG_MARK")" = "$owner:600:1" ] || exit 1
	[ "$(wc -c < "$ZGZ_LOCAL_WG_MARK")" -le 128 ] || exit 1
	section="$(cat "$ZGZ_LOCAL_WG_MARK")" || exit 1
	case "$section" in ''|*[!A-Za-z0-9_]*) exit 1 ;; esac
	[ "$(cfg node '')" = "$section" ] || exit 1
	case "$(uci -q get "zirgozar.$section.link" 2>/dev/null)" in wireguard+file://*) ;; *) exit 1 ;; esac
	row="$(node_records "$section" 1 0 1 2>/dev/null | head -1)"
	[ "$(printf '%s\n' "$row" | cut -f3)" = wireguard ] || exit 1
	[ ! -s "$ZGZ_ETC/bridge.json" ] || exit 1
	[ ! -L "$ZGZ_BEST" ] && [ -f "$ZGZ_BEST" ] || exit 1
	[ "$(stat -c '%u:%a:%h' "$ZGZ_BEST")" = "$owner:600:1" ] || exit 1
	printf '%s\n' "$row" | cut -f6- | cmp -s - "$ZGZ_BEST"
)

crypto_selected_allowed() {
	# A persistent selection can contain a resolved key from an earlier boot.
	# Never authorize that cache after a local credential is changed or lost.
	if wireguard_local_cached || {
		case "$(uci -q get "zirgozar.$(cfg node '').link" 2>/dev/null)" in
			wireguard+file://*) true ;; *) false ;;
		esac
	}; then
		wireguard_local_selected_valid || {
			say_message 'The node chosen in Basic Settings cannot be read. Choose another there, or set it back to Auto.'
			return 1
		}
	fi
	if [ -s "$ZGZ_ETC/bridge.json" ]; then
		legacy_require "$(cat "$ZGZ_ETC/bridge.json")" || return 1
		legacy_allowed "$(cat "$ZGZ_BEST")" && return 0
		ucode "$ZGZ_LIB/zgz-crypto-policy" adapter "$(cfg bridge_port 10808)" < "$ZGZ_BEST"
	else
		legacy_require "$(cat "$ZGZ_BEST")"
	fi
}


mkdir -p "$ZGZ_RUN" "$ZGZ_ETC" 2>/dev/null || true

# The addresses Iran's resolvers hand out for a blocked name instead of its
# real one. A phone or a laptop that looked a name up while the tunnel was off
# keeps that answer for a while after it is switched on, and the address sits
# inside 10.0.0.0/8, which the firewall treats as this network and leaves
# alone - so the site stays dead until the device forgets it. Connections to
# these go to an inbound of their own. If the core recovers a name, it can
# replace the address and route normally. Otherwise the connection is blocked.
ZGZ_POISON_V4="10.10.34.0/24"
poison_port() {
	echo $(( $(cfg tproxy_port 1082) + 2 ))
	return 0
}

# Under TCP Proxy Way REDIRECT, TCP has a port of its own beside every TPROXY
# port: the filtering addresses' beside poison_port,
# and an Access Control rule's beside the port of its node.
tcp_redirect() {
	[ "$(cfg tcp_proxy_way redirect)" = "redirect" ]
}

poison_redir_port() {
	echo $(( $(cfg redir_port 1085) + 1 ))
	return 0
}

acl_redir_port() {
	echo $(( $1 + 100 ))
	return 0
}

# The runtime log the Log page shows: a file in
# RAM, a date on every line, and a button that empties it. Everything also
# goes to syslog as before - the file is what the page reads, the system log
# is what survives the page being cleared.
ZGZ_LOG="${ZGZ_LOG:-/tmp/log/zirgozar.log}"

log_line() {
	mkdir -p "$(dirname "$ZGZ_LOG")" 2>/dev/null || true
	echo "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null): $*" >> "$ZGZ_LOG" 2>/dev/null || true
	return 0
}

# A step inside a longer run, indented under the line that started it - the
# shape the log has, so the two read the same way.
log_step() {
	log_line "  - $*"
	logger -t zirgozar -p daemon.info "$*" 2>/dev/null || true
	[ -t 2 ] && echo "$*" >&2
	return 0
}

log() {
	log_line "$*"
	logger -t zirgozar -p daemon.info "$*" 2>/dev/null || true
	[ -t 2 ] && echo "$*" >&2
	return 0
}

warn() {
	log_line "$*"
	logger -t zirgozar -p daemon.warn "$*" 2>/dev/null || true
	[ -t 2 ] && echo "$*" >&2
	return 0
}

# Kept to the last few hundred lines. It lives in RAM, and a router that has
# been up for a month would otherwise be carrying a month of it.
log_trim() {
	[ -f "$ZGZ_LOG" ] || return 0
	_lt_n="$(wc -l < "$ZGZ_LOG" 2>/dev/null || echo 0)"
	if [ "${_lt_n:-0}" -gt 1000 ] 2>/dev/null; then
		tail -n 500 "$ZGZ_LOG" > "$ZGZ_LOG.trim" 2>/dev/null &&
			mv -f "$ZGZ_LOG.trim" "$ZGZ_LOG" 2>/dev/null || true
	fi
	return 0
}

# One line the web interface shows verbatim when something needs explaining.
# Anything a user has to act on - no room on the router, a missing kernel
# module, a geo file that was asked for and is not there - belongs here and
# not only in the system log, where nobody will go looking for it.
say_message() {
	echo "$*" > "$ZGZ_MESSAGE" 2>/dev/null || true
	return 0
}

clear_message() {
	rm -f "$ZGZ_MESSAGE" 2>/dev/null || true
	return 0
}

say_status() {
	if [ "$1" = ready ]; then
		cp -f "$ZGZ_BEST_META" "$ZGZ_RUN/active.meta" 2>/dev/null || true
		printf '%s-%s\n' "$$" "$(date +%s)" > "$ZGZ_RUN/active.token.tmp"
		mv -f "$ZGZ_RUN/active.token.tmp" "$ZGZ_RUN/active.token"
	else
		rm -f "$ZGZ_RUN/active.token" "$ZGZ_RUN/exit" "$ZGZ_RUN/connectivity"
	fi
	echo "$1" > "$ZGZ_STATUS" 2>/dev/null || true
	return 0
}

exit_identity() {
	[ "$(cat "$ZGZ_STATUS" 2>/dev/null)" = ready ] || return 1
	cmp -s "$ZGZ_BEST_META" "$ZGZ_RUN/active.meta" || return 1
	[ -s "$ZGZ_RUN/active.token" ] || return 1
	cat "$ZGZ_RUN/active.token"
}

connectivity_identity() {
	local token processes
	token="$(exit_identity)" || return 1
	processes="$(tunnel_pids | tr '\n' ',')"
	[ -n "$processes" ] || return 1
	printf '%s:%s\n' "$token" "$processes"
}

# ------------------------------------------------------------------ timing

# Run a command with a ceiling on how long it may take.
#
# Not `timeout`, because `timeout` is not on every router. It is a busybox
# applet and a stock OpenWrt 25.12 image does not build it in: `timeout 5 true`
# there exits 127, "not found". Every call in this program was written
# `timeout N cmd || true` or tested with `if timeout N cmd`, so on such a
# router not one of them ran and not one of them said so.
#
# What that cost was the entire program. rpcd was never told the web interface
# existed, so every button on every page did nothing at all. The crontab was
# never reloaded. Pressing Connect ran a restart that never happened and was
# then reported as a failed start. dnsmasq was never restarted, so name
# lookups never moved into the tunnel. Installing the missing dependencies
# never installed anything. All of it silent, on a freshly flashed router,
# with every script behind it working perfectly by hand.
#
# So: use it where it works, and do the same job with a background watchdog
# where it does not.
#
# Where it works - not where it exists. A router can have /usr/bin/timeout as
# a link to a busybox built without the applet: the link is there, `command -v`
# finds it, and every call through it answers "applet not found" with 127.
# That was the same silent failure all over again on a freshly flashed 25.12
# router: the tunnel was never started, never enabled at boot, and dnsmasq
# was never restarted. So it is asked to run something first - once per
# process, the first time a ceiling is needed.
ZGZ_HAVE_TIMEOUT=""

bounded() {
	_bd_secs="$1"
	shift
	if [ -z "$ZGZ_HAVE_TIMEOUT" ]; then
		ZGZ_HAVE_TIMEOUT=0
		if command -v timeout >/dev/null 2>&1 && timeout 5 true >/dev/null 2>&1; then
			ZGZ_HAVE_TIMEOUT=1
		fi
	fi
	if [ "$ZGZ_HAVE_TIMEOUT" = "1" ]; then
		timeout "$_bd_secs" "$@"
		return $?
	fi

	"$@" &
	_bd_pid=$!
	(
		_bd_n=0
		while [ "$_bd_n" -lt "$_bd_secs" ]; do
			kill -0 "$_bd_pid" 2>/dev/null || exit 0
			sleep 1
			_bd_n=$((_bd_n + 1))
		done
		kill -TERM "$_bd_pid" 2>/dev/null || true
	) &
	_bd_watch=$!

	_bd_rc=0
	wait "$_bd_pid" || _bd_rc=$?
	kill "$_bd_watch" 2>/dev/null || true
	wait "$_bd_watch" 2>/dev/null || true
	return "$_bd_rc"
}

# ---------------------------------------------------------------- settings

# Read one option out of /etc/config/zirgozar with a default. uci is on every
# OpenWrt; off a router - the build validating its own output - there is
# none, so fall back to the default rather than failing.
cfg() {
	_v=""
	if command -v uci >/dev/null 2>&1; then
		_v="$(uci -q get "zirgozar.config.$1" 2>/dev/null)" || _v=""
	fi
	[ -n "$_v" ] || _v="$2"
	echo "$_v"
	return 0
}

# Keep one setting and a digest of the rest of the UCI package.
selection_snapshot() (
	field="${1:-node}"
	case "$field" in
		node) fallback='' ;;
		core_engine) fallback=xray ;;
		*) return 1 ;;
	esac
	settings="$(uci -q show zirgozar)" || return 1
	[ -n "$settings" ] || return 1
	value="$(cfg "$field" "$fallback")"
	case "$value" in *[!A-Za-z0-9_-]*) return 1 ;; esac
	other="$(printf '%s\n' "$settings" | awk -v value="$value" -v fallback="$fallback" \
		-v prefix="zirgozar.config.$field=" -v quote="'" '
		# Ambiguous output may be a multiline value resembling this option.
		index($0, prefix) == 1 {
			if (++seen > 1 || ($0 != prefix quote value quote &&
			    !(value == fallback && $0 == prefix quote quote)))
				invalid = 1
			next
		}
		{ print }
		END { if (invalid || (value != fallback && seen != 1)) exit 1 }
	')" || return 1
	digest="$(printf '%s\n' "$other" | sha256sum)" || return 1
	printf '%s:%s\n' "$value" "${digest%% *}"
)

prepare_xray_outbound() (
	config="$1"
	digest="$(sha256sum "$config")" || return 1
	private_generate "$config" ucode "$ZGZ_LIB/zgz-xray-outbound" prepare "$config" "${digest%% *}"
)

# Share the same memory ceiling between probes and the configuration form.
probe_parallel_limit() {
	local limit
	limit="$(awk '
		$1 == "MemTotal:" { kib = $2; exit }
		END {
			if (kib <= 32768) print 3
			else if (kib <= 65536) print 5
			else if (kib <= 131072) print 10
			else if (kib <= 262144) print 20
			else if (kib <= 524288) print 50
			else print 100
		}
	' "${1:-/proc/meminfo}" 2>/dev/null)" || limit=3
	printf '%s\n' "$limit"
}

# Give the routing core and WireGuard server separate soft Go runtime budgets
# on small routers. MemTotal keeps the targets stable across restarts.
core_memory_limit() {
	# BusyBox ash supports local variables.
	# shellcheck disable=SC3043
	local divisor minimum maximum
	case "$1" in
		routing) divisor=6; minimum=32; maximum=64 ;;
		server) divisor=8; minimum=24; maximum=48 ;;
		*) return 1 ;;
	esac
	awk -v divisor="$divisor" -v minimum="$minimum" -v maximum="$maximum" '
		$1 == "MemTotal:" && $2 ~ /^[0-9]+$/ && $2 > 0 && $2 <= 524288 {
			mib = int($2 / 1024 / divisor)
			if (mib < minimum) mib = minimum
			if (mib > maximum) mib = maximum
			printf "%dMiB\n", mib
			exit
		}
	' "${2:-/proc/meminfo}" 2>/dev/null
}

cfg_bool() {
	case "$(cfg "$1" "$2")" in
		1|on|true|yes|enabled) echo 1 ;;
		*) echo 0 ;;
	esac
	return 0
}

# Independent switches preserve existing Iran-only installations.
direct_countries() {
	local country
	for country in ir ru cn; do
		[ "$(cfg_bool "route_$country" 0)" != 1 ] || printf '%s\n' "$country"
	done
	return 0
}

# Russia is named category-ru in the default domain database.
direct_country_geosite() {
	case "$1" in
		ru) printf 'category-ru\n' ;;
		ir|cn) printf '%s\n' "$1" ;;
		*) return 1 ;;
	esac
}

# Strict DNS ports are handled before geographical and per-device routing.
# HTTPS is deliberately excluded: the Iran split still controls ordinary sites.
strict_dns_ports() {
	local ports p
	ports="853 5353 $(cfg dns_guard_ports '')"
	for p in $ports; do
		case "$p" in ''|*[!0-9]*) return 1 ;; esac
		[ "$p" -ge 1 ] && [ "$p" -le 65535 ] && [ "$p" -ne 443 ] || return 1
	done
	printf '%s\n' $ports | awk '{ print $0 + 0 }' | sort -un | tr '\n' ' '
}

zgz_version() {
	cat "$ZGZ_VERSION_FILE" 2>/dev/null || echo unknown
	return 0
}

# ---------------------------------------------------------------- the core

# Which engine to run.
#
# Try Zirgozar's managed Xray paths first. The system Xray paths are fallback
# candidates on installations without Zirgozar's dedicated offline package.
#
# The choice is made by asking, not by comparing version numbers: with a
# configuration to hand, each candidate is offered it and the first that
# accepts wins. An older core that cannot read a modern REALITY or xhttp
# stanza is exactly what a version check would wave through, and it would
# then fail at the only moment that matters.
# The ordinary pool contains only the official Xray binaries.
xray_paths() {
	# BusyBox ash supports local variables.
	# shellcheck disable=SC3043
	local dir offline
	dir="$(core_dir)"
	offline="$(offline_xray_path)"
	[ "$dir" = "$ZGZ_OWN_DIR" ] || printf '%s\n' "$dir/xray"
	printf '%s\n' "$ZGZ_OWN_DIR/xray"
	if [ -x "$offline" ]; then
		printf '%s\n' "$offline"
	else
		printf '%s\n' /usr/bin/xray /usr/local/bin/xray
	fi
	return 0
}

offline_xray_path() {
	printf '%s/offline-xray/xray\n' "$ZGZ_OWN_DIR"
}

# Check availability without launching a core.
xray_executable() {
	local configured path
	configured="$(xray_preferred "${1:-}")"
	if [ -f "$configured" ] && [ -x "$configured" ]; then
		printf '%s\n' "$configured"
		return 0
	fi
	for path in $(xray_paths); do
		[ -f "$path" ] && [ -x "$path" ] || continue
		printf '%s\n' "$path"
		return 0
	done
	return 1
}

require_client_xray() {
	{ xray_executable >/dev/null || patterniha_installed; } && return 0
	say_status failed
	log "Xray is required to start the tunnel. Install it on the App Update page."
	return 1
}

legacy_patterniha_path() {
	[ "$1" = xray ] || return 1
	[ "$2" = "${3%/}/xray-patterniha" ]
}

patterniha_path() {
	printf '%s/xray-patterniha\n' "$(core_dir)"
}

patterniha_installed() {
	local path
	path="$(patterniha_path)"
	if [ -f "$path" ] && [ -x "$path" ]; then
		return 0
	fi
	return 1
}

patterniha_selected() {
	[ "$(cfg core_engine xray)" = xray-patterniha ] || return 1
	patterniha_installed
}

# Keep custom official paths and honor the explicit fork selection.
xray_preferred() {
	local path
	if [ "${1:-}" != official ] && patterniha_selected; then
		patterniha_path
		return
	fi
	path="$(cfg core_xray '')"
	case "$path" in
		*/xray-patterniha|xray-patterniha) path='' ;;
		/usr/bin/xray|/usr/local/bin/xray)
			if [ -x "$(offline_xray_path)" ]; then path=''; fi ;;
	esac
	printf '%s\n' "$path"
}

xray_family_program() (
	case "$1" in
		xray-patterniha) path="$(patterniha_path)" ;;
		xray)
			path="$(xray_preferred official)"
			[ -x "$path" ] || path="$(xray_by_version | head -1)"
			;;
		*) return 1 ;;
	esac
	[ -f "$path" ] && [ -x "$path" ] || return 1
	printf '%s\n' "$path"
)

# The preflight applies to this exact JSON, executable and routing data.
xray_preflight_key() (
	config="$1" program="$2"
	digest="$(sha256sum "$config")" || return 1
	assets="$(geo_dir)" || assets=''
	identity="$(stat -L -c '%n:%d:%i:%s:%Y:%Z' "$program")" || return 1
	if [ -n "$assets" ]; then
		routing="$(stat -L -c '%n:%d:%i:%s:%Y:%Z' "$assets/geoip.dat" "$assets/geosite.dat")" || return 1
	fi
	printf '%s\n' "${digest%% *}" "$identity" "${routing:-}" | sha256sum
)

# If official Xray rejects one of these outbounds, the fork can provide
# compatibility for its transport. Ordinary routing does not use this fallback.
patterniha_compatible_outbound() {
	ucode -e '
		import { readfile } from "fs";
		let cfg = json(readfile(ARGV[0]));
		for (let o in cfg.outbounds ?? []) {
			let security = o.streamSettings?.security ?? "none";
			if (o.protocol == "masque" || o.protocol == "hysteria" ||
			    ((o.protocol == "vless" || o.protocol == "trojan") && (security == "none" || security == "")))
				exit(0);
		}
		exit(1);
	' "$1" 2>/dev/null
}

valid_dial_mode() {
	[ -n "$1" ] || return 0
	CHECK_DIAL_MODE="$1" awk -v CHECK_DIAL_MODE="$1" -f "$ZGZ_LIB/zgz-parse" </dev/null
}

finalmask_pattern_min() {
	grep -qE '"(paddings|yggdrasil|alphabet|dataChannel|paddingChannel|protocolVersion)"[[:space:]]*:' "$1" || return 0
	ucode -e '
		import { readfile } from "fs";
		let cfg = json(readfile(ARGV[0])), padding = false, newer = false;
		for (let direction in ["inbounds", "outbounds"])
			for (let endpoint in cfg[direction] ?? []) {
				let mask = endpoint.streamSettings?.finalmask;
				for (let family in ["tcp", "tcp4", "tcp6", "udp", "udp4", "udp6"])
					for (let item in mask?.[family] ?? []) {
						if (item.type == "xmc") {
								if (item.settings?.dataChannel != null || item.settings?.paddingChannel != null ||
								    item.settings?.protocolVersion != null) { print("26.11.30"); exit(0); }
								if (item.settings?.yggdrasil != null) newer = true;
							if (item.settings?.paddings != null) padding = true;
						}
						if (item.type == "xdns")
							for (let domain in item.settings?.domains ?? [])
									if (domain.alphabet != null) newer = true;
					}
			}
		if (newer) print("26.11.23");
		else if (padding) print("26.11.22");
	' "$1"
}

xray_flatten_config() {
	local config="$1" mode="${2:-}" flat rc=0
	sb_tls_pin_required "$config" && return 1
	grep -qE '"(vnext|servers|mux|multiplex|echOutbound)"[[:space:]]*:' "$config" || return 0
	flat="$(mktemp "$config.flat.XXXXXX")" || return 1
	ZGZ_ECH_MARK="${ZGZ_OUT_MARK:-255}" LC_ALL=C awk -v XCONFIG="${mode:-compat}" -f "$ZGZ_LIB/zgz-parse" "$config" > "$flat" || rc=$?
	if [ "$rc" = 0 ]; then
		mv -f "$flat" "$config" && return 0
		rc=1
	fi
	rm -f "$flat"
	[ "$rc" = 3 ]
}


xray_xdrive_for() (
	config="$1"
	program="$2"
	[ -s "$config" ] || return 0
	grep -qE '"network"[[:space:]]*:[[:space:]]*"xdrive"' "$config" || return 0
	xray_pattern_version_ok "$program" 26.12.31 || return 0
	temp="$(mktemp "$config.xdrive.XXXXXX")" || return 1
	trap 'rm -f "$temp"' EXIT
	LC_ALL=C awk -v XDRIVE_SCHEMA=1 -f "$ZGZ_LIB/zgz-parse" "$config" > "$temp" || return 1
	[ -s "$temp" ] || return 1
	mv -f "$temp" "$config"
)

xray_config_for() {
	local config="$1" program="$2" mode=""
	if [ -n "$program" ] && grep -qE '"mux"[[:space:]]*:' "$config" &&
		core_version_cached "$program" | awk -F. 'NR == 1 { ok = $1 > 26 || ($1 == 26 && ($2 > 11 || ($2 == 11 && $3+0 >= 30))) } END { exit !ok }'; then
		mode=modern
	fi
	xray_flatten_config "$config" "$mode" || return 1
	xray_xdrive_for "$config" "$program"
}

xray_pattern_minimum() (
	_cfg="$1"
	_pattern_min=''
	if [ -s "$_cfg" ]; then
		if grep -q '"skipHostsWhenFakeEnable"[[:space:]]*:[[:space:]]*true' "$_cfg"; then _pattern_min=26.11.9; fi
		if grep -q '"close"[[:space:]]*:[[:space:]]*{' "$_cfg"; then _pattern_min=26.11.12; fi
		if grep -qE '"(tcpHandshakeTimeout|tlsHandshakeTimeout|tcpKeepAliveCount|successDefinition|tcp4|tcp6|udp4|udp6|removeHeaderSpace)"|"(failedDialFallbackDialerProxy|noResponseFallbackDialerProxy|noIPFallbackDialerProxy)"|"dialMode"[[:space:]]*:[[:space:]]*"[^"]*oob[46]\.' "$_cfg"; then _pattern_min=26.11.20; fi
		if grep -qE '"passPrimaryConnAddress"[[:space:]]*:[[:space:]]*true|"type"[[:space:]]*:[[:space:]]*"borrow"' "$_cfg"; then _pattern_min=26.11.21; fi
		if grep -qE '"assuranceFirstInterleave"[[:space:]]*:[[:space:]]*true|"type"[[:space:]]*:[[:space:]]*"proxy-protocol"|"firewall"[[:space:]]*:[[:space:]]*\[|"address"[[:space:]]*:[[:space:]]*"udp\+local://' "$_cfg"; then _pattern_min=26.11.22; fi
		local _mask_min
		_mask_min="$(finalmask_pattern_min "$_cfg")" || return 1
		_pattern_min="${_mask_min:-$_pattern_min}"
		if grep -qE '"dialMode"[[:space:]]*:[[:space:]]*"([^"]*;)?ttl[46]?\.' "$_cfg"; then _pattern_min=26.11.30; fi
	fi
	printf '%s' "$_pattern_min"
)

xray_pattern_version_ok() {
	[ -x "$1" ] && core_version_cached "$1" | awk -F. -v want="$2" '
		BEGIN { split(want, v, ".") }
		{ for (i = 1; i <= 3; i++) { if ($i + 0 > v[i]) exit 0; if ($i + 0 < v[i]) exit 1 }; exit 0 }
		END { if (NR == 0) exit 1 }
	'
}

xray_hysteria2_available() (
	for program in $(xray_preferred) $(xray_by_version) "$(patterniha_path)"; do
		xray_pattern_version_ok "$program" 26.12.22 && return 0
	done
	return 1
)

xray_hysteria2_outbound() {
	ucode "$ZGZ_LIB/zgz-xray-hysteria2" "$(cfg hysteria_hop_interval '')"
}

selected_xray_hysteria2() {
	[ "$(bridge_type)" = hysteria2 ] && xray_hysteria2_available &&
		xray_hysteria2_outbound < "$ZGZ_ETC/bridge.json"
}

find_xray() {
	_x_hysteria=0
	_cfg="$1"
	[ -z "$_cfg" ] || xray_flatten_config "$_cfg" || return 1
	if [ -s "$_cfg" ] && grep -qE '"protocol"[[:space:]]*:[[:space:]]*"hysteria"' "$_cfg"; then _x_hysteria=1; fi
	_pref="$(xray_preferred)"
	_xpool="$_pref $(xray_by_version)"
	_pattern_min="$(xray_pattern_minimum "$_cfg")" || return 1
	if [ -n "$_pattern_min" ]; then
		_xpool="$(patterniha_path)"
		if ! xray_pattern_version_ok "$_xpool" "$_pattern_min"; then
			warn "These settings require Xray-patterniha $_pattern_min or newer. Update it on the App Update page."
			return 1
		fi
	fi
	if [ -s "$_cfg" ] && grep -q '"tag"[[:space:]]*:[[:space:]]*"aether-entry"' "$_cfg"; then
		_xpool="$(patterniha_path)"
		if [ ! -x "$_xpool" ]; then
			say_message 'Aether entry settings require Xray-patterniha. Install it on the App Update page.'
			warn 'Aether entry settings require Xray-patterniha. Install it on the App Update page.'
			return 1
		fi
	elif [ -s "$_cfg" ] && [ -z "$_pattern_min" ] &&
	   ! patterniha_selected && patterniha_installed &&
	   patterniha_compatible_outbound "$_cfg"; then
		_xpool="$_xpool $(patterniha_path)"
	fi
	# The configuration is offered to the core exactly as the service will run
	# it, and that includes telling it where geoip.dat and geosite.dat are.
	#
	# Without this the test is not the same question as the run. A core reads
	# geo files from its own asset directory - /usr/share/xray, or wherever it
	# was built to look - and ours are in /etc/zirgozar/geo, so a configuration
	# naming geosite:ir was handed to a core that then looked somewhere else,
	# found either nothing or a different project's file with no ir category
	# in it, and refused the lot. Every core refused it for the same reason,
	# find_xray ran out of candidates, and the service gave up with "no xray on
	# this router can run the generated configuration" - on a router where the
	# files were present, correct, and thirty megabytes of them.
	#
	# It only bit with the Iran split switched on, because that is the only
	# thing that puts a geo category in the configuration. With it off the
	# same router connected perfectly, which is what made it look like a
	# problem with the split rather than with where the core was told to look.
	_geo="$(geo_dir)" || _geo=""
	_xlog="${ZGZ_XRAY_CHECK_LOG:-/dev/null}"
	_xerr="$_xlog"
	if [ "$_xlog" != /dev/null ]; then
		: > "$_xlog"
		_xerr="$_xlog.$$.new"
		: > "$_xerr"
		chmod 600 "$_xlog" "$_xerr"
	fi
	for _x in $_xpool; do
		[ -n "$_x" ] || continue
		[ -x "$_x" ] || continue
		[ "$_x_hysteria" = 0 ] || xray_pattern_version_ok "$_x" 26.12.22 || continue
		if [ -n "$_cfg" ]; then
			_xtest="$_cfg"
			if grep -qE '"network"[[:space:]]*:[[:space:]]*"xdrive"' "$_cfg"; then
				_xtest="$(mktemp "$_cfg.candidate.XXXXXX")" || return 1
				if ! cp "$_cfg" "$_xtest" || ! xray_xdrive_for "$_xtest" "$_x"; then
					rm -f "$_xtest"
					continue
				fi
			fi
			if [ -n "$_geo" ]; then
				_xok=0; XRAY_LOCATION_ASSET="$_geo" "$_x" run -test -config "$_xtest" >"$_xerr" 2>&1 || _xok=$?
			else
				_xok=0; "$_x" run -test -config "$_xtest" >"$_xerr" 2>&1 || _xok=$?
			fi
			if [ "$_xok" != 0 ]; then
				[ "$_xtest" = "$_cfg" ] || rm -f "$_xtest"
				if [ "$_xlog" != /dev/null ]; then
					printf '%s:\n' "$_x" >> "$_xlog"
					cat "$_xerr" >> "$_xlog"
				fi
				continue
			fi
			if [ "$_xtest" != "$_cfg" ]; then
				mv -f "$_xtest" "$_cfg" || return 1
			fi
			xray_config_for "$_cfg" "$_x" || return 1
		else
			"$_x" version >/dev/null 2>&1 || continue
		fi
		[ "$_xlog" = /dev/null ] || rm -f "$_xlog" "$_xerr"
		echo "$_x"
		return 0
	done
	[ "$_xlog" = /dev/null ] || rm -f "$_xerr"
	return 1
}

# ------------------------------------------------------ the engine choice
#
# Xray is the engine unless the settings say sing-box. zgz-mkconfig is the one
# place that decides what the tunnel does and it speaks Xray; for sing-box the
# same configuration is run through zgz-sbconfig, which says it again in
# sing-box's words - the same inbounds, outbounds, rules and DNS, not a second
# set of decisions to keep in step with the first.
#
# What is configured is not always what is running: a router with no sing-box
# on it, or a node sing-box cannot speak, falls back to Xray rather than to no
# tunnel at all. What is running is what the service wrote down when it
# started, so everything that talks to the core asks that.
core_engine() {
	case "$(cfg core_engine xray)" in
		singbox|sing-box|singbox-lx) echo singbox ;;
		*) echo xray ;;
	esac
	return 0
}

# The engine that is to carry the tunnel: the one in the settings - except
# that a node Xray cannot speak (such as AmneziaWG or TUIC)
# is carried by sing-box from end to end, when there is a sing-box that can.
# Xray stands aside rather than sending everything through sing-box as a
# SOCKS port beside it: one core, doing the whole job, as with
# a node whose type is sing-box. Only when there is no such sing-box does the
# old arrangement - Xray, with sing-box as a helper - remain.
#
# WARP is the exception: what warp-plus does - finding an address, a second
# WARP behind the first, Psiphon - no sing-box can be told to do, so it stays
# a program of its own beside whichever engine the settings name. OpenVPN is
# the other: the official client carries it, beside either engine, so that
# every directive of a profile works - see ovpn_conf in zgz-parse.
wanted_engine() {
	if [ "$(bridge_type)" = xray-profile ]; then echo xray; return 0; fi
	if sb15_required "$ZGZ_BEST"; then echo singbox; return 0; fi
	if sb_lx_masque_required "$ZGZ_BEST"; then echo singbox; return 0; fi
	if sb_tls_pin_required "$ZGZ_BEST"; then echo singbox; return 0; fi
	_we="$(core_engine)"
	if bridge_is_aether && [ -z "$(aether_via)" ] &&
	   { [ -n "$(aether_entry_setting fm)" ] || [ -n "$(aether_entry_setting dialMode)" ] || [ -n "$(aether_entry_timeout)" ]; }; then
		echo xray; return 0
	fi
	if [ "$_we" = "xray" ] && [ -s "$ZGZ_ETC/bridge.json" ] && ! bridge_is_warp && ! bridge_is_ovpn && ! bridge_is_aether && ! bridge_is_l2tp && ! bridge_is_ppp && ! bridge_is_ikev2 && ! bridge_is_own &&
	   [ -x "$(engine_singbox_path)" ] && ! selected_xray_hysteria2 >/dev/null; then
		_we=singbox
	fi
	# A subscription can name the core for its nodes by protocol.
	_ws="$(sed -n 's/^sub=//p' "$ZGZ_BEST_META" 2>/dev/null | tail -1)"
	case "$_ws" in *[!A-Za-z0-9_]*) _ws="" ;; esac
	if [ -n "$_ws" ]; then
		_wp="$(sed -n 's/^protocol=//p' "$ZGZ_BEST_META" 2>/dev/null | tail -1)"
		_wk="$_wp"
		[ "$_wp" = "shadowsocks" ] && _wk=ss
		case "$(uci -q get "zirgozar.$_ws.${_wk}_type" 2>/dev/null)" in
			singbox) [ -x "$(engine_singbox_path)" ] && _we=singbox ;;
			xray) case "$_wp" in vless|vmess|trojan|shadowsocks|socks|http) _we=xray ;; esac ;;
		esac
	fi
	# A native MASQUE import keeps its own schema for the selected sing-box.
	# WARP registrations generated for Xray still need Xray's transport.
	if [ "$_we" = "singbox" ] && grep -q '"protocol":"masque"' "$ZGZ_BEST" 2>/dev/null &&
	   ! grep -q '"sbNative"[[:space:]]*:' "$ZGZ_BEST" 2>/dev/null; then
		_we=xray
	fi
	# A SOCKS node set to carry UDP over TCP: Xray would connect it, and send
	# its UDP the ordinary way the server was set up not to take. Over plain
	# TCP only - sing-box's socks has no other transport.
	if [ "$_we" = "xray" ] && grep -q '"protocol":"socks".*"udpOverTcp":true' "$ZGZ_BEST" 2>/dev/null &&
	   grep -q '"network":"tcp"' "$ZGZ_BEST" 2>/dev/null && ! grep -q '"tcpSettings"' "$ZGZ_BEST" 2>/dev/null &&
	   [ -x "$(engine_singbox_path)" ]; then
		_we=singbox
	fi
	echo "$_we"
	return 0
}

# What the chosen node is, when it is one a helper program carries.
bridge_type() {
	sed -n 's/^{"type":"\([^"]*\)".*/\1/p' "$ZGZ_ETC/bridge.json" 2>/dev/null | head -1
	return 0
}

bridge_is_warp() {
	[ "$(bridge_type)" = "warp" ] && return 0
	return 1
}

# OpenVPN is OpenVPN's own, under either engine: no core carries it.
bridge_is_ovpn() {
	[ "$(bridge_type)" = "openvpn" ] && return 0
	return 1
}

# A node only a program of its own carries, under either engine: SSR
# (Mihomo) and Shadowsocks through shadowsocks-rust.
bridge_is_own() {
	case "$(bridge_type)" in
		ssr|ssrust|mieru|shadowquic|trusttunnel|xray-profile) return 0 ;;
	esac
	return 1
}

bridge_is_aether() {
	[ "$(bridge_type)" = "aether" ]
}

bridge_is_l2tp() {
	[ "$(bridge_type)" = "l2tp" ]
}

# PPTP and SSTP: a PPP link of their own, made by zgz-pppvpn.
bridge_is_ppp() {
	case "$(bridge_type)" in pptp|sstp) return 0 ;; esac
	return 1
}

# IKEv2: an XFRM device of its own, made by zgz-ikev2.
bridge_is_ikev2() {
	[ "$(bridge_type)" = "ikev2" ]
}

# The device a PPP or IKEv2 account is carried on, by its protocol.
ppp_dev() {
	case "$1" in l2tp|pptp|sstp|ikev2)
		[ -z "${ZGZ_TUNNEL_DEV:-}" ] || { echo "$ZGZ_TUNNEL_DEV"; return 0; } ;;
	esac
	case "$1" in
		l2tp) echo zgzl2tp ;;
		pptp) echo zgzpptp ;;
		sstp) echo zgzsstp ;;
		ikev2) echo zgzikev2 ;;
		*) return 1 ;;
	esac
}

# The program that connects and measures such an account.
tunnel_helper() {
	case "$1" in
		l2tp) echo zgz-l2tp ;;
		pptp|sstp) echo zgz-pppvpn ;;
		ikev2) echo zgz-ikev2 ;;
		*) return 1 ;;
	esac
}

aether_path() {
	echo "$(cfg core_aether "$(core_dir)/aether/aether")"
}

aether_via() {
	bridge_is_aether || return 1
	_av_id="$(sed -n 's/.*"id":"\([A-Za-z0-9_]*\)".*/\1/p' "$ZGZ_ETC/bridge.json" | head -1)"
	_av_via="$(uci -q get "zirgozar.$_av_id.aether_exit_node" 2>/dev/null)" || _av_via=""
	[ -n "$_av_via" ] && [ "$_av_via" != "_direct" ] || return 1
	case "$_av_via" in *[!A-Za-z0-9_]*) return 1 ;; esac
	echo "$_av_via"
}

# Link settings and the older per-node options describe the same entry hop.
aether_entry_setting() {
	case "$1" in fm) _aes_option=aether_exit_finalmask ;; dialMode) _aes_option=aether_exit_dial_mode ;; *) return 1 ;; esac
	_aes_id="$(sed -n 's/.*"id":"\([A-Za-z0-9_]*\)".*/\1/p' "$ZGZ_ETC/bridge.json" | head -1)"
	case "$_aes_id" in ''|*[!A-Za-z0-9_]*) return 1 ;; esac
	uci -q get "zirgozar.$_aes_id.$_aes_option" 2>/dev/null && return 0
	ucode -e 'import { readfile } from "fs"; let x=json(readfile(ARGV[0])); let v=x[ARGV[1]]; if (type(v)=="string") printf("%s",v);' "$ZGZ_ETC/bridge.json" "$1" 2>/dev/null
}

aether_entry_timeout() {
	ucode -e 'import { readfile } from "fs";
		let a = json(readfile(ARGV[0]));
		let t = a.tut ?? "";
		if (!match(t, /^[0-9]+$/) || int(t) <= 0 || int(t) > 2147483647) exit(0);
		let masque = a.protocol in ["masque", "mim", "wg-over-masque"];
		if (a.tor == "only" || a.psiphon == "only" ||
		    (masque && (a.transport == "h2" || a.tor == "reverse" || a.psiphon == "reverse")))
			print(int(t));
	' "$ZGZ_ETC/bridge.json" 2>/dev/null
}

# The node an OpenVPN node is reached through, if any: its own pre-proxy,
# written into the record by node_records, or else the one every node dials
# through. zgz-mkconfig offers OpenVPN a SOCKS port that leaves by it, and
# zgz-bridge points OpenVPN at that port.
ovpn_via() {
	bridge_is_ovpn || return 1
	_ov_v="$(sed -n 's/^{"type":"openvpn","via":"\([A-Za-z0-9_]*\)".*/\1/p' "$ZGZ_ETC/bridge.json" 2>/dev/null | head -1)"
	[ -n "$_ov_v" ] || _ov_v="$(global_preproxy)" || _ov_v=""
	[ -n "$_ov_v" ] || return 1
	echo "$_ov_v"
	return 0
}

# Does the tunnel need its helper program running? sing-box handles its own
# protocols directly. Xray also handles compatible Hysteria2 profiles itself.
bridge_wanted() {
	[ -s "$ZGZ_ETC/bridge.json" ] || return 1
	bridge_is_warp && return 0
	bridge_is_ovpn && return 0
	bridge_is_aether && return 0
	bridge_is_l2tp && return 0
	bridge_is_ppp && return 0
	bridge_is_ikev2 && return 0
	if [ "$(bridge_type)" = trusttunnel ] && [ "${1:-$(active_engine)}" = singbox ] &&
	   sb_is_lx "$(engine_singbox_path)"; then return 1; fi
	bridge_is_own && return 0
	[ "${1:-$(active_engine)}" = "xray" ] || return 1
	! selected_xray_hysteria2 >/dev/null
}

active_engine() {
	case "$(sed -n 's/^name=//p' "$ZGZ_RUN/core.info" 2>/dev/null | tail -1)" in
		sing-box|sing-box-lx) echo singbox ;;
		xray) echo xray ;;
		*) wanted_engine ;;
	esac
	return 0
}

# The engine's name as written down for the status page, and as it reads in
# the log.
core_label() {
	if [ "$1" = "singbox" ]; then
		case "${2:-$(engine_singbox_path)}" in *-lx) echo sing-box-lx ;; *) echo sing-box ;; esac
	else
		echo xray
	fi
	return 0
}

core_title() {
	if [ "$1" = "singbox" ]; then core_label singbox; else echo Xray; fi
	return 0
}

# Xray's configuration on stdin, sing-box's on stdout. What could not be
# carried over is said on stderr, one line each, and ends up in the log.
sb_lx_config() {
	ucode -e '
		let raw=ARGV[0], lx=raw ? json(raw) : {};
		if (type(lx)!="object") die("sing-box-lx options must be a JSON object\n");
		let list=(v)=>filter(split(v,/[, \t\r\n]+/), s=>length(s)>0);
		if (ARGV[1] || ARGV[2] || ARGV[3] || ARGV[4]) {
			let old=lx.quic_sniff_decoy;
			lx.quic_sniff_decoy=type(old)=="object" ? old : {mode:type(old)=="string" ? old : (old ? "all" : "off")};
			if (ARGV[1]) lx.quic_sniff_decoy.mode=ARGV[1];
			if (ARGV[4]) lx.quic_sniff_decoy.send=ARGV[4];
			if (ARGV[2]) lx.quic_sniff_decoy.outbound_type=list(ARGV[2]);
			if (ARGV[3]) lx.quic_sniff_decoy.detour_type=list(ARGV[3]);
		}
		if (ARGV[5] || ARGV[6]) {
			if (type(lx.detour) == "object") {
				if (ARGV[5]) lx.detour.mtu_align=ARGV[5];
				if (ARGV[6]) lx.detour.except_outbounds=list(ARGV[6]);
			} else {
				let old=lx.mtu_align;
				lx.mtu_align=type(old)=="object" ? old : {mode:old || "clamp"};
				if (ARGV[5]) lx.mtu_align.mode=ARGV[5];
				if (ARGV[6]) lx.mtu_align.except=list(ARGV[6]);
			}
		}
		if (ARGV[7]) lx.masque={...(lx.masque ?? {}),idle_timeout:ARGV[7]};
		if (ARGV[8]) lx.trusttunnel={...(lx.trusttunnel ?? {}),idle_timeout:ARGV[8]};
		if (ARGV[9] == "off") lx.detour=false;
		else if (ARGV[9] == "on" || ARGV[10]) {
			if (type(lx.detour) != "object") lx.detour={};
			if (ARGV[10]) lx.detour.strip=ARGV[10] == "on";
		}
		printf("%J",lx);
	' "$(cfg singbox_lx_options '')" "$(cfg lx_decoy_mode '')" \
		"$(cfg lx_decoy_outbound '')" "$(cfg lx_decoy_detour '')" "$(cfg lx_decoy_send '')" \
		"$(cfg lx_mtu_mode '')" "$(cfg lx_mtu_except '')" \
		"$(cfg lx_masque_idle '')" "$(cfg lx_trusttunnel_idle '')" \
		"$(cfg lx_detour_mode '')" "$(cfg lx_detour_strip '')"
}

sb_is_lx() {
	core_version_cached "$1" | grep -q -- '-lx\.'
}

sb15_required() {
	grep -Eq '"protocol"[[:space:]]*:[[:space:]]*"tailcat"|"sbHTTPAdvanced"[[:space:]]*:[[:space:]]*true' "$1" 2>/dev/null
}

sb_tls_pin_required() {
	[ -r "$1" ] && tr -d '\r\n' < "$1" |
		grep -Eq '"certificate_(public_key_)?sha256"[[:space:]]*:[[:space:]]*(\[[[:space:]]*)?"[^"]'
}

sb_lx_masque_required() {
	grep -Eq '"type"[[:space:]]*:[[:space:]]*"masque-client"' "$1" 2>/dev/null
}

sb15_available() {
	[ -x "$1" ] || return 1
	core_version_cached "$1" | awk -F'[.-]' '
		/-lx\./ { exit 1 }
		{ ok = ($1 + 0 > 1 || ($1 + 0 == 1 && $2 + 0 >= 15))
		  if ($1 == 1 && $2 == 15 && $3 == 0 && $4 == "alpha" && $5 + 0 < 8) ok = 0 }
		END { exit !ok }'
}

sbconfig() {
	# BusyBox ash supports local variables.
	# shellcheck disable=SC3043
	local _sb_path="${ZGZ_SINGBOX_PROGRAM:-$(engine_singbox_path)}"
	_sb_level="$(cfg loglevel warning)"
	_sb_pin=""
	sb_certpin "$_sb_path" && _sb_pin=1
	_sb_masque=""
	sb_new_masque "$_sb_path" && _sb_masque=1
	_sb_lx=""
	sb_is_lx "$_sb_path" && _sb_lx=1
	_sb_lxlegacy=""
	case "$(core_version_cached "$_sb_path")" in 1.15.0-lx.1-rc.1) _sb_lxlegacy=1 ;; esac
	# Keep saved LX preferences, but never pass them to an official sing-box.
	# A protocol that requires LX is still checked by the engine selection
	# and configuration validation paths.
	_sb_options='{}'
	if [ "$_sb_lx" = "1" ]; then
		_sb_options="$(sb_lx_config)" || return 1
	fi
	_sb_official15=""
	sb15_available "$_sb_path" && _sb_official15=1
	[ "$(cfg_bool log_node 1)" = "1" ] || _sb_level=none
	ucode "$ZGZ_LIB/zgz-sbconfig" \
		geoview="$(geoview_path)" geodir="$(geo_dir 2>/dev/null)" \
		rsdir="$ZGZ_RUN/rs" irrsdir="$ZGZ_ETC/iran-rules" api="$(cfg api_port 10853)" \
		bridge="$ZGZ_ETC/bridge.json" bridgeport="$(cfg bridge_port 10808)" etc="$ZGZ_ETC" hopping="$(cfg hysteria_hop_interval '')" \
		optimisticdns="$(cfg_bool sb_optimistic_dns 0)" \
		mark="$ZGZ_OUT_MARK" level="$_sb_level" certpin="$_sb_pin" newmasque="$_sb_masque" sbofficial="$_sb_official15" lxcore="$_sb_lx" lxlegacy="$_sb_lxlegacy" lxversion="$(core_version_cached "$_sb_path")" lx="$_sb_options" "$@"
}

warm_iran_rules() {
	[ "$(cfg_bool route_ir 0)" = 1 ] || return 0
	[ -x "$(geoview_path)" ] || return 0
	"$ZGZ_LIB/zgz-geo" warm-iran </dev/null >/dev/null 2>&1 &
	return 0
}

# LX backported certificate pinning to its 1.14 line in lx.65.
sb_certpin() {
	[ -n "$1" ] && [ -x "$1" ] || return 1
	core_version_cached "$1" | awk -F. '
		{ sub(/^v/, "", $1)
		  supported = ($1 + 0 > 1 || ($1 == 1 && $2 + 0 >= 15) ||
		                ($1 == 1 && $2 == 14 && $3 ~ /^[0-9]+-lx$/ && $3 + 0 >= 12 && $4 + 0 >= 65)) }
		END { exit !supported }'
}

# The MASQUE endpoint schema changed on LX 1.15 independently of TLS pinning.
sb_new_masque() {
	sb_is_lx "$1" || return 1
	core_version_cached "$1" | awk -F. '
		{ sub(/^v/, "", $1); supported = ($1 + 0 > 1 || ($1 == 1 && $2 + 0 >= 15)) }
		END { exit !supported }'
}

# The core a measurement is taken with: the one the settings run the tunnel
# on. A node measured through Xray and then carried by sing-box is a
# measurement of something else - each has its own REALITY, its own xhttp,
# its own idea of a fingerprint - and a node that works under sing-box-lx
# could read as dead, or the other way round. So with sing-box chosen the
# measuring configuration is translated, as the tunnel's is, and run by that
# sing-box; Xray measures it only where the service would fall back to Xray
# too: no sing-box, or a node sing-box cannot speak.
#
#   test_core CFG   prints "<engine> <program>"; for sing-box, CFG has been
#                   rewritten in sing-box's words
test_core() {
	_tc_cfg="$1"
	_tc_sb="$(engine_singbox_path "$_tc_cfg")"
	if { [ "${TEST_ENGINE:-$(core_engine)}" = "singbox" ] || sb15_required "$_tc_cfg" || sb_tls_pin_required "$_tc_cfg" || sb_lx_masque_required "$_tc_cfg"; } && [ -x "$_tc_sb" ]; then
		if ZGZ_SINGBOX_PROGRAM="$_tc_sb" sbconfig mode=test level=none < "$_tc_cfg" > "$_tc_cfg.sb" 2>/dev/null &&
		   "$_tc_sb" check -c "$_tc_cfg.sb" >/dev/null 2>&1; then
			mv -f "$_tc_cfg.sb" "$_tc_cfg"
			echo "singbox $_tc_sb"
			return 0
		fi
		rm -f "$_tc_cfg.sb"
	fi
	sb15_required "$_tc_cfg" && return 1
	sb_lx_masque_required "$_tc_cfg" && return 1
	_tc_x="$(find_xray "$_tc_cfg")" || return 1
	echo "xray $_tc_x"
	return 0
}

# The configuration for the engine asked for, on stdout.
#
#   core_config [xray|singbox] [nogeo]
core_config() {
	_cc_engine="$1"; shift
	if [ "$_cc_engine" = "singbox" ]; then
		# What only sing-box can do - an inverted shunt rule, a rule-set -
		# is written only into a configuration that is going to be its.
		ZGZ_FOR_SINGBOX=1 "$ZGZ_LIB/zgz-mkconfig" "$@" | sbconfig
	else
		if sb15_required "$ZGZ_BEST"; then
			echo "This outbound requires official sing-box 1.15 or newer" >&2
			return 1
		fi
		if sb_tls_pin_required "$ZGZ_BEST"; then
			echo "The configured certificate pin requires sing-box" >&2
			return 1
		fi
		if sb_lx_masque_required "$ZGZ_BEST"; then
			echo 'This MASQUE endpoint requires sing-box-lx 1.15 or newer' >&2
			return 1
		fi
		"$ZGZ_LIB/zgz-mkconfig" "$@"
	fi
}

# The command line that runs a configuration, and the one that only checks it.
# Return a single option, not a string of arguments. Callers must pass
# the configuration path as a separate quoted argument.
core_config_flag() {
	if [ "$1" = "singbox" ]; then printf '%s\n' '-c'; else printf '%s\n' '-config'; fi
}

# Does this core accept this configuration? The question every candidate is
# asked, exactly as the service would run it.
core_accepts() {
	_ca_prog="$1"; _ca_cfg="$2"; _ca_engine="$3"
	if [ "$_ca_engine" = "singbox" ]; then
		"$_ca_prog" check -c "$_ca_cfg" >"$ZGZ_RUN/core-check.err" 2>&1
		return $?
	fi
	_ca_geo="$(geo_dir)" || _ca_geo=""
	if [ -n "$_ca_geo" ]; then
		XRAY_LOCATION_ASSET="$_ca_geo" "$_ca_prog" run -test -config "$_ca_cfg" >/dev/null 2>&1
	else
		"$_ca_prog" run -test -config "$_ca_cfg" >/dev/null 2>&1
	fi
}

# The sing-box to run: the file the settings name, or this program's own copy.
# Never another package's - see core_dir below. Which of the two sing-box
# files it is depends on the setting: the official one, or sing-box-lx.
#
# With Xray in the settings, it is the sing-box for a node Xray cannot speak:
# sing-box-lx for AmneziaWG and naive, which only it has, and otherwise the
# official one, or sing-box-lx when that is the only one there is.
engine_singbox_path() {
	if sb_lx_masque_required "${1:-$ZGZ_BEST}"; then singbox_lx_path; return 0; fi
	case "$(cfg core_engine xray)" in
		singbox-lx) singbox_lx_path ;;
		singbox|sing-box) singbox_path ;;
		*)
			if grep -qE '"type"[ 	]*:[ 	]*"(amneziawg|naive)"' "$ZGZ_ETC/bridge.json" 2>/dev/null; then
				singbox_lx_path
			elif ! sb_certpin "$(singbox_path)" && sb_certpin "$(singbox_lx_path)" &&
			     { sb_tls_pin_required "${1:-$ZGZ_BEST}" ||
			       { [ "$(bridge_type)" = hysteria2 ] && grep -q '"pin"[[:space:]]*:' "$ZGZ_ETC/bridge.json"; }; }; then
				singbox_lx_path
			elif [ -x "$(singbox_path)" ] || [ ! -x "$(singbox_lx_path)" ]; then
				singbox_path
			else
				singbox_lx_path
			fi
			;;
	esac
	return 0
}

find_engine_singbox() {
	_fs_sb="$(engine_singbox_path)"
	[ -x "$_fs_sb" ] || return 1
	if [ -n "$1" ]; then
		core_accepts "$_fs_sb" "$1" singbox || return 1
	else
		"$_fs_sb" version >/dev/null 2>&1 || return 1
	fi
	echo "$_fs_sb"
	return 0
}

# The helper cores are this program's own, kept in its own folder, and never
# another package's. A sing-box another program installed is that program's: it is
# upgraded, downgraded or removed on that program's schedule, and a bridge built
# on it would change underneath this one without anything here knowing. So
# only the copy in core_dir is used - installed from the App Update page -
# and a router that has another program's copy simply shows this one as not
# installed yet.
core_dir() {
	cfg core_dir "$ZGZ_OWN_DIR"
	return 0
}

# The App Path for sing-box: the file itself when one is
# set - to run from memory, a path under /tmp - and otherwise this program's
# own copy in the cores folder. Either way it is the one file this program
# installs, updates and uses, and nobody else's.
singbox_path() {
	_sp="$(cfg core_singbox '')"
	echo "${_sp:-$(core_dir)/sing-box}"
	return 0
}

# The sing-box build that speaks xhttp - sing-box-lx - installed from App
# Update into a file of its own. It is what carries the tunnel when the
# engine is set to it; the helper above stays the official one.
singbox_lx_path() {
	_lp="$(cfg core_singbox_lx '')"
	echo "${_lp:-$(core_dir)/sing-box-lx}"
	return 0
}

# warp-plus, which carries a WARP node: Cloudflare's WARP, with an address
# found by scanning, WARP behind WARP, or Psiphon behind WARP.
warpplus_path() {
	_wp="$(cfg core_warpplus '')"
	echo "${_wp:-$(core_dir)/warp-plus}"
	return 0
}

find_warpplus() {
	_fw="$(warpplus_path)"
	[ -x "$_fw" ] && { echo "$_fw"; return 0; }
	return 1
}

# Vwarp: warp-plus with more in it - WARP over MASQUE, and noize, a disguise
# for the first packets of WireGuard or MASQUE. Its options are warp-plus's,
# so it can carry any WARP node; it is what carries one that asks for either.
vwarp_path() {
	_vp="$(cfg core_vwarp '')"
	echo "${_vp:-$(core_dir)/vwarp}"
	return 0
}

find_vwarp() {
	_fv="$(vwarp_path)"
	[ -x "$_fv" ] && { echo "$_fv"; return 0; }
	return 1
}

# Does this WARP node - its description, on stdin or as $1 - need Vwarp?
# MASQUE and noize are Vwarp's. Anything else runs on warp-plus, or on Vwarp
# when warp-plus is not there.
warp_needs_vwarp() {
	case "$1" in
		*'"mode":"masque"'*) return 0 ;;
		*'"noize":"'[a-z]*) return 0 ;;
	esac
	return 1
}

# The program that carries a WARP node, by its description: printed with
# "vwarp" or "warp-plus" in front so the caller knows which language to speak.
warp_program() {
	if warp_needs_vwarp "$1"; then
		_wpg="$(find_vwarp)" || return 1
		echo "vwarp $_wpg"
		return 0
	fi
	if _wpg="$(find_warpplus)"; then
		echo "warp-plus $_wpg"
		return 0
	fi
	# wgconf is warp-plus's own; Vwarp reads the same file.
	_wpg="$(find_vwarp)" || return 1
	echo "vwarp $_wpg"
	return 0
}

# Where a WARP node keeps its account: one folder per node added by hand, so
# that each has its own, and a licence on one is not applied to another.
warp_dir() {
	case "$1" in
		''|*[!A-Za-z0-9_]*) echo "$ZGZ_ETC/warp/default" ;;
		*) echo "$ZGZ_ETC/warp/$1" ;;
	esac
	return 0
}

# The addresses WARP is reached at - the ones warp-plus chooses among and
# scans. The router reaches them directly even with Localhost Proxy on: a
# scan sent into the tunnel would measure the tunnel, and while warp-plus is
# starting again there is no tunnel to measure.
ZGZ_WARP_V4="162.159.192.0/24 162.159.195.0/24 188.114.96.0/22 162.159.198.0/24"

# Geoview, for the Geo View page - the tool for reading the routing
# data: which lists hold a name or an address, and what one list holds.
geoview_path() {
	_gp="$(cfg core_geoview '')"
	echo "${_gp:-$(core_dir)/geoview}"
	return 0
}

# Mihomo, for the SSR nodes nothing else here speaks.
mihomo_path() {
	_mp="$(cfg core_mihomo '')"
	echo "${_mp:-$(core_dir)/mihomo}"
	return 0
}

# shadowsocks-rust's client, for the Shadowsocks nodes set to use it.
sslocal_path() {
	_sp="$(cfg core_sslocal '')"
	echo "${_sp:-$(core_dir)/sslocal}"
	return 0
}

# And its server, installed beside it, for the Server-Side page.
ssserver_path() {
	echo "$(dirname "$(sslocal_path)")/ssserver"
	return 0
}

find_geoview() {
	_fg="$(geoview_path)"
	[ -x "$_fg" ] && { echo "$_fg"; return 0; }
	return 1
}

# The programs, among those App Update installs, that the links on stdin need
# and this router does not have - one name a line, each once. What is in no
# list here needs nothing beyond the engine.
missing_cores() {
	while IFS= read -r _mc_line || [ -n "$_mc_line" ]; do
		case "$_mc_line" in
			vpn://*|amnezia://*) printf '%s\n' "$_mc_line" | amnezia_resolve -offline 2>/dev/null || true ;;
			*) printf '%s\n' "$_mc_line" ;;
		esac
	done | LC_ALL=C awk -v LIMIT=1000 -f "$ZGZ_LIB/zgz-parse" 2>/dev/null | cut -f3,6 | missing_record_cores
}

missing_record_cores() {
	while IFS="$(printf '\t')" read -r _mc_p _mc_j; do
		case "$_mc_p" in
			hysteria2)
				if [ "$(core_engine)" = xray ] && xray_hysteria2_available &&
				   printf '%s\n' "$_mc_j" | xray_hysteria2_outbound >/dev/null; then continue; fi
				[ -x "$(singbox_path)" ] || [ -x "$(singbox_lx_path)" ] || echo sing-box ;;
			hysteria|tuic|anytls|snell|ssh|ssplugin|openconnect|tailscale)
				[ -x "$(singbox_path)" ] || [ -x "$(singbox_lx_path)" ] || find_singbox >/dev/null 2>&1 || echo sing-box ;;
			naive|amneziawg)
				[ -x "$(singbox_lx_path)" ] || echo sing-box-lx ;;
			ssr|mieru|shadowquic|trusttunnel)
				[ -x "$(mihomo_path)" ] || echo Mihomo ;;
			ssrust)
				[ -x "$(sslocal_path)" ] || echo shadowsocks-rust ;;
			warp)
				case "$_mc_j" in
					*'"mode":"masque"'*|*'"noize":"'[!o]*) [ -x "$(vwarp_path)" ] || echo Vwarp ;;
					*) [ -x "$(warpplus_path)" ] || [ -x "$(vwarp_path)" ] || echo warp-plus ;;
				esac ;;
			aether)
				[ -x "$(aether_path)" ] || echo Aether
				if printf '%s' "$_mc_j" | grep -qE '"(fm|dialMode|tut)":"[^" ]'; then
					[ -x "$(core_dir)/xray-patterniha" ] || echo xray-patterniha
				fi ;;
			openvpn)
				command -v openvpn >/dev/null 2>&1 || [ -x /usr/sbin/openvpn ] || echo OpenVPN ;;
		esac
	done | awk '!seen[$0]++'
	return 0
}

# Only the selected transport may request an extra executable. Never pass
# an arbitrary name from a subscription to the installer.
prepare_cores() (
	{
		case "$(cfg core_engine xray)" in
			singbox-lx) [ -x "$(singbox_lx_path)" ] || echo sing-box-lx ;;
			singbox|sing-box) [ -x "$(singbox_path)" ] || echo sing-box ;;
			*) xray_executable >/dev/null || patterniha_installed || echo xray ;;
		esac
		if [ -n "${1:-}" ] && [ -s "$ZGZ_ETC/bridge.json" ]; then
			printf '%s\t%s\n' "$1" "$(cat "$ZGZ_ETC/bridge.json")" | missing_record_cores
		fi
	} | awk '!seen[$0]++' | while read -r name; do
		case "$name" in
			Mihomo) name=mihomo ;;
			shadowsocks-rust) name=sslocal ;;
			Vwarp) name=vwarp ;;
			Aether) name=aether ;;
			xray|sing-box|sing-box-lx|warp-plus|xray-patterniha) ;;
			*) continue ;;
		esac
		ZGZ_AUTO_CORE=1 ZGZ_CORE_TRIES=1 "$ZGZ_LIB/zgz-cores" install "$name" ||
			warn "Automatic installation of $name failed. See the core installation log."
	done
)

find_singbox() {
	_fs="$(singbox_path)"
	[ -x "$_fs" ] && "$_fs" version >/dev/null 2>&1 && { echo "$_fs"; return 0; }
	return 1
}

# A file's size in bytes, read from its directory entry rather than by reading
# the file.
file_size() {
	ls -ln "$1" 2>/dev/null | awk '{ print $5 + 0; exit }'
	return 0
}

# The version of a core, asked of the binary once and then remembered for as
# long as the binary is the same file - same size, same time. Asking means
# starting the core, which on a small router is most of a second each time,
# and the App Update page asks every few seconds.
core_version_cached() {
	[ -x "$1" ] || { echo ""; return 1; }
	# Size and time from the directory entry. Not `stat -c`, which busybox is
	# often built without, and never `wc -c`, which reads all thirty-odd
	# megabytes of the core to count them.
	_cvk="$1 $(file_size "$1") $(date -r "$1" +%s 2>/dev/null)"
	_cvf="$ZGZ_RUN/core.versions"
	_cvv="$(awk -v k="$_cvk" 'index($0, k "\t") == 1 { print substr($0, length(k) + 2); exit }' "$_cvf" 2>/dev/null)"
	if [ -z "$_cvv" ]; then
		_cvv="$(core_version "$1")"
		{
			grep -v "^$1 " "$_cvf" 2>/dev/null || true
			printf '%s\t%s\n' "$_cvk" "$_cvv"
		} > "$_cvf.new" 2>/dev/null && mv -f "$_cvf.new" "$_cvf" 2>/dev/null
	fi
	echo "$_cvv"
	return 0
}

# The cores on this router, newest first. Our own copy used to be tried
# first whatever its age, and a router that had a newer one from another
# package went on using ours - which is how large uploads over xhttp, fixed
# in Xray months earlier, kept failing here while the same server worked
# from a laptop and from another program on the very same router. Versions are
# compared as numbers, part by part; one that will not say comes last.
#
# The fork is selected separately by the config or by the user.
xray_by_version() {
	for _xv in $(xray_paths); do
		[ -x "$_xv" ] || continue
		# The path first: a version that will not say is an empty field, and
		# an empty field first shifts every other one along - which made the
		# path come out empty, and no core at all be found.
		printf '%s %s\n' "$_xv" "$(core_version_cached "$_xv" | sed 's/^v//')"
	done | awk '{
		n = split($2, p, ".")
		k = ""
		for (i = 1; i <= 4; i++) k = k sprintf("%06d", (i <= n && p[i] ~ /^[0-9]+$/) ? p[i] : 0)
		print k, $1
	}' | sort -r | awk '{ print $2 }'
	return 0
}

# The newest official Xray, for the Xray row of the Update page: patterniha's
# has a row of its own.
xray_official() {
	local path
	path="$(xray_by_version | head -1)"
	[ -n "$path" ] || return 1
	printf '%s\n' "$path"
}

# Which Xray a page should talk about, without starting any of them to find
# out: the one the settings insist on, or the newest there is.
xray_installed() {
	for _xi in $(xray_preferred) $(xray_by_version); do
		[ -x "$_xi" ] && { echo "$_xi"; return 0; }
	done
	return 1
}

core_version() {
	[ -x "$1" ] || { echo ""; return 1; }
	case "$1" in
		*/aether) bounded 15 "$1" --version 2>/dev/null | awk 'NR == 1 { print $2 }' ;;
		# "OpenVPN 2.7.7 arm-openwrt-linux-gnu [SSL (OpenSSL)] ..."
		*openvpn*)  bounded 15 "$1" --version 2>/dev/null | awk 'NR == 1 && $1 == "OpenVPN" { print $2 }' ;;
		*sing-box*) bounded 15 "$1" version 2>/dev/null | sed -n 's/^sing-box version //p' | head -1 ;;
		*geoview*)  bounded 15 "$1" -version 2>/dev/null | awk 'NR == 1 && $1 == "Geoview" { print $2 }' ;;
		# "Mihomo Meta v1.19.32 linux arm ..."
		*mihomo*)   bounded 15 "$1" -v 2>/dev/null | awk 'NR == 1 { print $3 }' ;;
		# "HAProxy version 3.2.21-..."
		*haproxy*) bounded 15 "$1" -v 2>/dev/null | awk 'NR == 1 { sub(/-.*/, "", $3); print $3 }' ;;
		# "shadowsocks 1.25.0"
		*sslocal*)  bounded 15 "$1" --version 2>/dev/null | awk 'NR == 1 { print $2 }' ;;
		# warp-plus says it on stderr, as the tag it was built from:
		# "refs/tags/v1.2.6".
		*warp-plus*|*vwarp*) bounded 15 "$1" version 2>&1 | head -1 | sed 's|^refs/tags/||' ;;
		# Xray prints "Xray 26.9.9 (...)", a sing-box under any file name prints
		# "sing-box version 1.14.2".
		*)          bounded 15 "$1" version 2>/dev/null | head -1 | awk '$1 == "sing-box" { print $3; next } { print $2 }' ;;
	esac
	return 0
}

# ---------------------------------------------------------------- the arch

# What to download for this router. DISTRIB_ARCH is the exact OpenWrt
# architecture and is what we prefer; uname is the fallback for a system
# whose /etc/openwrt_release is missing or has been rewritten.
openwrt_arch() {
	sed -n "s/^DISTRIB_ARCH='\\([^']*\\)'.*/\\1/p" /etc/openwrt_release 2>/dev/null | head -1
	return 0
}

# Prints three fields: the asset suffix for xray, for sing-box, and for
# hysteria. A dash means that core publishes no build for this machine, and
# the core manager refuses rather than downloading something that cannot run.
arch_assets() {
	_a="$(openwrt_arch)"
	[ -n "$_a" ] || _a="$(uname -m 2>/dev/null)"
	case "$_a" in
		aarch64*|arm64)                      echo "arm64-v8a arm64 arm64" ;;
		arm_cortex-a7*|arm_cortex-a8*|arm_cortex-a9*|arm_cortex-a15*|arm_cortex-a17*|armv7*)
		                                     echo "arm32-v7a armv7 arm" ;;
		arm_cortex-a5*|arm_arm1176*|arm_mpcore*|armv6*)
		                                     echo "arm32-v6 armv6 armv5" ;;
		arm_arm926*|arm_xscale*|armv5*)      echo "arm32-v5 armv5 armv5" ;;
		mipsel*|mipsle)                      echo "mips32le mipsle mipsle" ;;
		mips64el*)                           echo "mips64le mips64le -" ;;
		mips64*)                             echo "mips64 mips64 -" ;;
		mips*)                               echo "mips32 mips -" ;;
		x86_64|amd64)                        echo "64 amd64 amd64" ;;
		i386*|i486*|i686|x86)                echo "32 386 386" ;;
		riscv64*)                            echo "riscv64 riscv64 riscv64" ;;
		*)                                   echo "- - -" ;;
	esac
	return 0
}

# ----------------------------------------------------------------- storage

# Free bytes on the filesystem holding a path. `df -k` is in every busybox;
# `df -B1` and `df --output` are not, so do the arithmetic here.
free_bytes() {
	_p="$1"
	while [ -n "$_p" ] && [ ! -e "$_p" ]; do
		_q="$(dirname "$_p")"
		[ "$_q" = "$_p" ] && break
		_p="$_q"
	done
	[ -n "$_p" ] || _p=/
	df -k "$_p" 2>/dev/null | awk 'NR > 1 && $4 ~ /^[0-9]+$/ { print $4 * 1024; f = 1; exit } END { if (!f) print 0 }'
	return 0
}

# What the server says a download will weigh, without downloading it.
# Redirects are followed: both GitHub raw and the release URLs use them, and
# a HEAD that stops at the redirect reports nothing.
remote_size() {
	_rs_fetch=curl
	[ "${2:-}" != core-release ] || _rs_fetch=public_release_curl
	case "$1" in
		https://*) set -- --proto "=https" --proto-redir "=https" --tlsv1.2 "$1" ;;
	esac
	"$_rs_fetch" -q -fsSLI --connect-timeout 10 --max-time 30 "$@" 2>/dev/null |
		tr -d '\r' |
		awk 'tolower($1) == "content-length:" { n = $2 } END { print n + 0 }'
	return 0
}

human_size() {
	awk -v b="${1:-0}" 'BEGIN {
		if (b >= 1073741824) printf "%.1f GB", b / 1073741824
		else if (b >= 1048576) printf "%.1f MB", b / 1048576
		else if (b >= 1024) printf "%.0f KB", b / 1024
		else printf "%d B", b
	}'
	return 0
}

# Where else the same file lives, when the address it was asked for cannot be
# reached.
#
# Everything this program fetches by default - the server list, the routing
# data - is published on raw.githubusercontent.com, and that host is among the
# first things to disappear on the connection this exists to repair. The
# chicken and egg is real: the list cannot be read until the tunnel is up, and
# the tunnel cannot come up without the list. So a fetch that fails outright is
# tried again through two public mirrors of the same GitHub path before it is
# called a failure. They serve the identical file out of the identical public
# repository, and nothing this program fetches is private.
#
# Only raw.githubusercontent.com addresses have mirrors. A subscription hosted
# anywhere else is fetched exactly as it was written and nowhere else.
mirrors_for() {
	case "$1" in
		https://raw.githubusercontent.com/*)
			_rest="${1#https://raw.githubusercontent.com/}"
			_u="${_rest%%/*}"; _rest="${_rest#*/}"
			_r="${_rest%%/*}"; _rest="${_rest#*/}"
			_b="${_rest%%/*}"; _p="${_rest#*/}"
			# fewer than four parts: there is no file path to rewrite
			[ -n "$_u" ] && [ -n "$_r" ] && [ -n "$_b" ] || return 0
			[ -n "$_p" ] && [ "$_p" != "$_b" ] || return 0
			echo "https://cdn.jsdelivr.net/gh/$_u/$_r@$_b/$_p"
			echo "https://ghproxy.net/https://raw.githubusercontent.com/$_u/$_r/$_b/$_p"
			;;
	esac
	return 0
}

# Refuse a download that will not fit, before a byte of it is written.
#
# A router that fills its overlay does not merely fail to save the file: it
# remounts read-only, and from then on nothing works and nothing explains
# why. So the margin is deliberately generous and the answer is a refusal
# with a number in it rather than a truncated file.
ZGZ_SPACE_MARGIN=2097152

space_for() {
	_need="$1"
	_dir="$2"
	_free="$(free_bytes "$_dir")"
	[ "$_need" -gt 0 ] 2>/dev/null || _need=0
	if [ "$_free" -lt $((_need + ZGZ_SPACE_MARGIN)) ]; then
		# What was needed and what there was, in bytes, for the page to say
		# beside the button that asked - see zgz-cores install.
		printf '%s %s\n' "$((_need + ZGZ_SPACE_MARGIN))" "$_free" > "$ZGZ_RUN/no-room" 2>/dev/null || true
		# An install says it under its own row on the update page instead,
		# not in the status box on the home page.
		[ -n "${ZGZ_ROOM_QUIET:-}" ] ||
			say_message "Not enough room in $_dir: needs $(human_size $((_need + ZGZ_SPACE_MARGIN))), $(human_size "$_free") free"
		warn "refusing download: needs $(human_size $((_need + ZGZ_SPACE_MARGIN))) in $_dir, $(human_size "$_free") free"
		return 1
	fi
	return 0
}

# download_checked <url> <destination> [expected-bytes] [release-mirror]
#
# Downloads beside the destination so that the temporary file and the final
# one share a filesystem - a download into /tmp that is then moved to /etc
# would have checked the space on the wrong disk and filled flash anyway -
# and only replaces the destination once the whole thing has arrived.
download_checked() {
	_dl_fetch=curl
	[ "${5:-}" != core-release ] || _dl_fetch=public_release_curl
	_dl_mirror="${4:-}"
	_url="$1"
	_dest="$2"
	_size="${3:-}"
	_dir="$(dirname "$_dest")"
	mkdir -p "$_dir" || return 1

	[ -n "$_size" ] || _size="$(remote_size "$_url" "${5:-}")"
	# A source that will not say how big it is still has to fit something,
	# so assume a generous figure rather than skipping the check.
	[ "$_size" -gt 0 ] 2>/dev/null || _size=$((20 * 1024 * 1024))

	space_for "$_size" "$_dir" || return 1

	# _dl_part and not _tmp. There is no `local` in this shell, so every name
	# a helper assigns is a name it takes away from whoever called it - and
	# this one was called by a function that kept the file it wanted in _tmp.
	# The download then landed correctly, the caller's path was quietly
	# rewritten to the temporary name underneath it, and the file it went on
	# to install was the one that had just been moved away. What that looked
	# like from the outside was a core that downloaded fine and then "would
	# not run on this router - probably built for a different processor",
	# which sent the reader hunting for a build that was already correct.
	_dl_part="$_dest.part"
	rm -f "$_dl_part"
	_dl_ok=0
	# How far it has got, for the App Update page: the size expected and the
	# file growing towards it.
	printf '%s %s\n' "$_size" "$_dl_part" > "$ZGZ_RUN/download" 2>/dev/null || true
	set --
	[ -z "${ZGZ_CORE_SPEED_LIMIT:-}" ] || set -- --speed-limit "$ZGZ_CORE_SPEED_LIMIT" --speed-time 30
	case "$_url" in
		https://*) set -- "$@" --proto "=https" --proto-redir "=https" --tlsv1.2 ;;
	esac
	for _dl_try in "$_url" $(mirrors_for "$_url") ${_dl_mirror:+"$_dl_mirror"}; do
		_dl_rc=0
		if "$_dl_fetch" -q -fsSL --connect-timeout 15 --max-time "${ZGZ_CORE_DOWNLOAD_TIMEOUT:-900}" \
			--retry "${ZGZ_CORE_DOWNLOAD_RETRIES:-2}" "$@" -o "$_dl_part" "$_dl_try"; then
			_dl_ok=1
			[ "$_dl_try" = "$_url" ] || log "$_url was unreachable - took it from $_dl_try instead"
			break
		else
			_dl_rc=$?
		fi
		rm -f "$_dl_part"
		# An explicit release mirror is only a transport fallback. Do not
		# switch after TLS, certificate, write, or other non-network errors.
		if [ -n "$_dl_mirror" ]; then
			case "$_dl_rc" in 5|6|7|18|22|28|52|55|56) ;; *) break ;; esac
		fi
	done
	rm -f "$ZGZ_RUN/download"
	# Said in a sentence of its own, without the address, so that it can be
	# said in the reader's language; the address is in the log.
	if [ "$_dl_ok" != "1" ]; then
		rm -f "$_dl_part"
		say_message "The download failed: the server did not answer, or the connection broke half way."
		warn "download failed: $_url"
		return 1
	fi
	# Half a file is worse than none: it looks installed and fails later.
	_dl_got="$(wc -c < "$_dl_part" 2>/dev/null || echo 0)"
	if [ "$_dl_got" -lt 1024 ]; then
		rm -f "$_dl_part"
		say_message "The download came back cut short."
		warn "download truncated: $_url"
		return 1
	fi
	mv -f "$_dl_part" "$_dest" || { rm -f "$_dl_part"; return 1; }
	return 0
}

# ------------------------------------------------------------------- geo

# Where geoip.dat and geosite.dat actually are, or nothing.
#
# Both files or neither: Xray does not degrade when one is missing, it refuses
# to start, so a half-finished download must read as "no geo data" and not as
# "geo data". A router that already has them from another front-end is worth
# using rather than downloading twenty-five megabytes a second time.
# Where else a router may already have these files, because another front-end
# put them there. Overridable for the same reason the roots at the top of this
# file are: a test that means to say "this router has no routing data" has to
# be able to mean it, even when the machine it runs on has somebody else's
# copy. `${VAR-default}` rather than `${VAR:-default}`, so that an empty value
# is honoured as an answer instead of read as no answer.
ZGZ_GEO_SEARCH="${ZGZ_GEO_SEARCH-/usr/share/zirgozar/xray /usr/share/xray /usr/local/share/xray /usr/share/v2ray /usr/share/zirgozar/offline-xray}"

geo_dir() {
	_d="$(cfg geo_dir "$ZGZ_ETC/geo")"
	for _c in "$_d" $ZGZ_GEO_SEARCH; do
		[ -n "$_c" ] || continue
		if [ -s "$_c/geoip.dat" ] && [ -s "$_c/geosite.dat" ]; then
			echo "$_c"
			return 0
		fi
	done
	echo ""
	return 1
}

# --------------------------------------------------------------- flash wear

# Replace a file only when its contents actually changed. Returns 0 when it
# wrote, 1 when there was nothing to write.
#
# The server list is refreshed every quarter of an hour. Writing it to the
# overlay every time is thirty-five thousand writes a year of a file that is
# usually identical to the one already there, onto flash rated for far fewer.
# This one function is the difference between a router that lasts and one
# that does not.
write_if_changed() {
	_src="$1"
	_dst="$2"
	if [ -f "$_dst" ] && cmp -s "$_src" "$_dst" 2>/dev/null; then
		return 1
	fi
	mkdir -p "$(dirname "$_dst")" 2>/dev/null || true
	cp -f "$_src" "$_dst" || return 1
	return 0
}

# Write credential-bearing content with restrictive permissions from its
# first byte, and only replace the destination after the producer succeeds.
# Callers supply fixed, administrator-controlled destination directories.
# The temporary inode is private even if an old destination was readable.
private_generate() (
	umask 077
	dst="$1"
	shift
	[ ! -d "$dst" ] || exit 1
	tmp="$(mktemp "$dst.private.XXXXXX")" || exit 1
	trap 'rm -f "$tmp"' EXIT
	trap 'exit 1' HUP INT TERM
	"$@" > "$tmp" && chmod 0600 "$tmp" && mv -fT "$tmp" "$dst"
)

# -------------------------------------------------------------- the firewall

# Which firewall this router speaks.
#
# OpenWrt has used nftables since 22.03, so nearly every 23.05, 24.10 and
# 25.12 router is nftables, and the change in 25.12 is the package manager,
# not the firewall. But plenty of routers in the field run an older release
# or a vendor build that still carries firewall3, and on one of those an
# nft-only client installs cleanly, starts cleanly, and silently carries no
# traffic at all. So both are implemented and the choice is made here.
firewall_backend() {
	case "$(cfg firewall_backend auto)" in
		nftables|nft) echo nft; return 0 ;;
		iptables|ipt) echo ipt; return 0 ;;
	esac
	# `nft list tables` and not `nft list ruleset`: the status page asks this
	# every few seconds, and rendering the router's entire firewall to answer
	# a yes-or-no question is work nobody needs done.
	if command -v nft >/dev/null 2>&1 && nft list tables >/dev/null 2>&1; then
		echo nft
		return 0
	fi
	if command -v iptables >/dev/null 2>&1; then
		echo ipt
		return 0
	fi
	echo none
	return 0
}

# The Kill switch in Basic Settings: a rule of its own, apart from the tunnel's,
# that keeps LAN devices from leaving by the uplink untunnelled whatever the
# tunnel is doing - stopped, failed to start, restarting, or not yet started
# after a boot. See `zgz-rules ks`. Off unless asked for.
ks_on() {
	[ "$(cfg_bool kill_switch 0)" = "1" ]
}

# Can this kernel actually do what the ruleset is about to ask of it?
#
# nft parses a ruleset happily and then fails at commit time when a module is
# missing, and `nft -c` does not catch that either: it checks syntax, not the
# kernel. The only honest test is to load a throwaway table and look. Done
# once per boot after success. A failure is retried rather than cached.
nft_probe() {
	(
	_what="$1"
	_cache="$ZGZ_RUN/caps.$_what"
	[ "$(cat "$_cache" 2>/dev/null)" != "1" ] || return 0

	case "$_what" in
		tproxy) _rule='meta l4proto tcp tproxy ip to 127.0.0.1:65500 accept' ;;
		socket) _rule='meta l4proto tcp socket transparent 1 accept' ;;
		*) return 1 ;;
	esac

	_probe_table="zgz_probe_$$"
	if printf 'table inet %s {\n chain c {\n  type filter hook prerouting priority mangle; policy accept;\n  %s\n }\n}\n' "$_probe_table" "$_rule" | nft -f - >/dev/null 2>"$ZGZ_RUN/nft-probe.$_what.log"; then
		nft delete table inet "$_probe_table" >/dev/null 2>&1 || true
		echo 1 > "$_cache" 2>/dev/null || true
		return 0
	fi
	nft delete table inet "$_probe_table" >/dev/null 2>&1 || true
	rm -f "$_cache"
	return 1
	)
}

ipt_probe() {
	_cache="$ZGZ_RUN/caps.ipt_tproxy"
	if [ -f "$_cache" ]; then
		[ "$(cat "$_cache" 2>/dev/null)" = "1" ] && return 0
		return 1
	fi
	if iptables -t mangle -N zgz_probe >/dev/null 2>&1; then
		if iptables -t mangle -A zgz_probe -p tcp -j TPROXY \
		     --on-ip 127.0.0.1 --on-port 65500 --tproxy-mark 0x1 >/dev/null 2>&1; then
			iptables -t mangle -F zgz_probe >/dev/null 2>&1 || true
			iptables -t mangle -X zgz_probe >/dev/null 2>&1 || true
			echo 1 > "$_cache" 2>/dev/null || true
			return 0
		fi
		iptables -t mangle -F zgz_probe >/dev/null 2>&1 || true
		iptables -t mangle -X zgz_probe >/dev/null 2>&1 || true
	fi
	echo 0 > "$_cache" 2>/dev/null || true
	return 1
}

forget_caps() {
	rm -f "$ZGZ_RUN"/caps.* 2>/dev/null || true
	return 0
}

# Every device that carries a LAN, as the router itself sees it.
lan_devices_base() {
	_zone="$(cfg lan_zone '')"
	if [ -n "$_zone" ]; then
		echo "$_zone"
		return 0
	fi
	_devs=""
	if [ -r /lib/functions/network.sh ]; then
		. /lib/functions/network.sh
		for _iface in $(ubus list 'network.interface.*' 2>/dev/null | sed 's/network\.interface\.//'); do
			case "$_iface" in
				wan|wan6|wwan|wan_*|loopback) continue ;;
			esac
			_dev=""
			network_get_device _dev "$_iface" 2>/dev/null || _dev=""
			# not `[ ... ] && devs=...`: that is the last command of the loop
			# body, so an interface with no device would end the loop non-zero
			# and `set -e` would take the function with it, leaving no LAN
			if [ -n "$_dev" ]; then
				case " $_devs " in
					*" $_dev "*) : ;;
					*) _devs="$_devs $_dev" ;;
				esac
			fi
		done
	fi
	[ -n "$_devs" ] || _devs="br-lan"
	echo "$_devs"
	return 0
}

# The interfaces the firewall takes traffic from: the LAN ones - or the one
# named in Other Settings - and every interface an Access Control rule is
# about. A rule for tailscale0 that sends its traffic straight out is no use
# if tailscale0 is not among the interfaces the firewall looks at: it would
# never match, and the rule would sit on the page doing nothing.
lan_devices() {
	_ld="$(lan_devices_base)"
	if [ "$(cfg_bool acl_enable 0)" = "1" ]; then
		for _ai in $(uci -q show zirgozar 2>/dev/null | awk -F"[.=]" -v q="'" '
				$3 == "acl_rule" && NF == 3 { sec[$2] = 1; next }
				$3 == "interface" && ($2 in sec) { v = $0; sub(/^[^=]*=/, "", v); gsub(q, "", v); if (v != "") print v }'); do
			case " $_ld " in
				*" $_ai "*) : ;;
				*) _ld="$_ld $_ai" ;;
			esac
		done
	fi
	echo "$_ld"
	return 0
}

# ----------------------------------------------------------------- locking

# mkdir is atomic, so two callers cannot both believe they hold this.
zgz_lock() {
	_lock="$ZGZ_RUN/lock"
	if mkdir "$_lock" 2>/dev/null; then
		echo $$ > "$_lock/pid" 2>/dev/null || true
		return 0
	fi
	# A directory left behind by something that died would wedge this for
	# good, so only respect a lock something is actually holding. One with no
	# owner written in it yet may be one just taken, between the mkdir and
	# the echo: given a moment for its owner to appear before it is called
	# abandoned, or two would hold it at once.
	_lw=0
	_pid="$(cat "$_lock/pid" 2>/dev/null)" || _pid=""
	while [ -z "$_pid" ] && [ -d "$_lock" ] && [ "$_lw" -lt 3 ]; do
		sleep 1
		_lw=$((_lw + 1))
		_pid="$(cat "$_lock/pid" 2>/dev/null)" || _pid=""
	done
	if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null; then
		return 1
	fi
	rm -rf "$_lock" 2>/dev/null || true
	if mkdir "$_lock" 2>/dev/null; then
		echo $$ > "$_lock/pid" 2>/dev/null || true
		return 0
	fi
	return 1
}

# Only the lock this process holds: one that was taken over as abandoned
# belongs to someone else now.
zgz_unlock() {
	[ "$(cat "$ZGZ_RUN/lock/pid" 2>/dev/null)" = "$$" ] || return 0
	rm -rf "$ZGZ_RUN/lock" 2>/dev/null || true
	return 0
}

# What the tunnel is running now, as one fingerprint: the outbound and, for an
# account carried by a helper - L2TP, PPTP, SSTP, IKEv2, OpenVPN, WARP - the
# account itself, which two such nodes can differ in alone.
route_key() {
	[ -s "$ZGZ_BEST" ] || return 0
	cat "$ZGZ_BEST" "$ZGZ_ETC/bridge.json" 2>/dev/null | sha256sum | cut -d' ' -f1
	return 0
}

# -------------------------------------------------------------------- misc

# Only TCP through the tunnel with the isolated resolver is eligible.
simple_dns_target() (
	[ "$(cfg dns_mode dnsmasq)" = dnsmasq ] || return 1
	[ "$(cfg remote_dns_protocol tcp)" = tcp ] || return 1
	[ "$(cfg remote_dns_detour remote)" = remote ] || return 1
	[ "$(cfg remote_dns_query_strategy UseIPv4)" = UseIPv4 ] || return 1
	[ -z "$(cfg remote_dns_client_ip '')$(cfg dns_hosts '')$(cfg node_dns '')" ] || return 1
	"$ZGZ_OWN_DIR/zgz-amnezia" dns-forward check </dev/null >/dev/null 2>&1 || return 1
	target="$(cfg remote_dns 1.1.1.1)"
	case "$target" in *[!0-9.#:]*) return 1 ;; esac
	printf '%s\n' "$target" | awk '
		{ sub(/#/,":"); if (!index($0,":")) $0=$0 ":53" }
		!/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+$/ { exit 1 }
		{ split($0,v,/[.:]/); for (i=1;i<=5;i++) if (v[i] ~ /^0[0-9]/ || v[i]+0 > (i==5?65535:255)) exit 1 }
		v[5] == 0 || v[1] == 0 || v[1] == 127 || v[1] >= 224 { exit 1 }
		{ print }'
)

simple_forwarding() {
	[ -f "$ZGZ_RUN/hev.yml" ] || [ -f "$ZGZ_RUN/ssnative.json" ]
}

forwarding_device() {
	if [ -f "$ZGZ_RUN/native-wg" ]; then
		echo zgzwg
	elif bridge_is_ovpn; then
		ovpn_via >/dev/null && return 1
		echo "$ZGZ_OVPN_DEV"
	else
		ppp_dev "$(bridge_type)"
	fi
}

prepare_forwarder() (
	[ "$1" = xray ] || return 1
	[ "$(cfg ipv6 off)" != proxy ] || return 1
	device="$(forwarding_device)" || device=""
	[ "$#" -lt 3 ] || device="$3"
	if [ -n "$device" ]; then
		[ "$(cfg dns_mode dnsmasq)" = dnsmasq ] || return 1
		[ "$(cfg_bool dns_hijack 1)" = 1 ] || return 1
		[ "$(cfg_bool localhost_proxy 1)" = 1 ] || return 1
		ucode -e '
			import { readfile } from "fs";
			let cfg = json(readfile(ARGV[0]));
			let main = filter(cfg.outbounds, (o) => o.tag == "proxy");
			if (length(main) != 1 || main[0].protocol != "freedom" ||
			    main[0].streamSettings?.sockopt?.interface != ARGV[1] ||
			    main[0].streamSettings?.sockopt?.dialerProxy || main[0].proxySettings) exit(1);
		' "$ZGZ_CONFIG_JSON" "$device" || return 1
	else
		device=""
		case "$(bridge_type)" in
			ssrust|ssr|mieru|shadowquic|trusttunnel|warp|xray-profile) ;;
			*) return 1 ;;
		esac
	fi
	if [ "$(cfg dns_mode dnsmasq)" = off ]; then
		[ "$(cfg_bool dns_hijack 1)" = 0 ] || return 1
	else
		simple_dns_target >/dev/null || return 1
		for listener in "$(cfg dns_port 1053)" "$(cfg dnsmasq_port 1054)"; do
			[ "$listener" != "$(cfg node_socks_port 1070)" ] || return 1
			[ "$listener" != "$(cfg bridge_port 10808)" ] || return 1
			[ "$listener" != "$(cfg tproxy_port 1082)" ] || return 1
		done
	fi
	[ "$(cfg tcp_proxy_way redirect)" = tproxy ] || return 1
	node="$(cfg node_socks_port 1070)"
	if [ "$node" != 0 ]; then
		[ "$(cfg_bool node_socks_bind_local 1)" = 1 ] || return 1
	fi
	if [ "$(cfg_bool stats_enabled 1)" = 1 ]; then
		[ "$(firewall_backend)" = nft ] && nft_probe socket || return 1
	fi
	[ "$(cfg encrypted_dns_policy rules)" = proxy ] || return 1
	for flag in route_ir route_cn route_ru route_games acl_enable socks_enabled block_ads block_porn block_torrent preproxy_enabled fragment noise mux sniffing_override_dest shunt_fakedns remote_fakedns; do
		[ "$(cfg_bool "$flag" 0)" = 0 ] || return 1
	done
	for key in node_http_port direct_ip direct_domain shunt_group; do
		[ -z "$(cfg "$key" '')" ] || return 1
	done
	if uci -q show zirgozar | grep -q '=shunt_rules$'; then return 1; fi
	port="$(cfg tproxy_port 1082)"
	server="$(cfg bridge_port 10808)"
	for number in "$port" "$server" "$node"; do
		[ "$number" != 0 ] || continue
		case "$number" in ''|*[!0-9]*|0*) return 1 ;; esac
		[ "$number" -ge 1024 ] && [ "$number" -le 65535 ] || return 1
	done
	[ "$port" != 0 ] && [ "$server" != 0 ] && [ "$port" != "$server" ] || return 1
	[ "$node" != "$port" ] && [ "$node" != "$server" ] || return 1
	if [ -z "$device" ]; then
		grep -Fq "\"protocol\":\"socks\",\"settings\":{\"address\":\"127.0.0.1\",\"port\":$server}" "$ZGZ_BEST" || return 1
		if [ "$(bridge_type)" = ssrust ] && "$2" --help 2>&1 | grep -q -- '--tcp-redir'; then
			echo sslocal
			return 0
		fi
	fi
	[ -x "$ZGZ_OWN_DIR/hev-socks5-tproxy" ] || return 1
	bounded 3 "$ZGZ_OWN_DIR/hev-socks5-tproxy" </dev/null 2>&1 | grep -q 'Version: 2\.15\.0' || return 1
	if [ "$node" != 0 ]; then
		[ "$(bridge_type)" != warp ] || return 1
		server="$node"
	fi
	umask 077
	cat > "$ZGZ_RUN/hev.yml.new" <<EOF || return 1
socks5:
  address: 127.0.0.1
  port: $server
  udp: udp
  mark: $ZGZ_OUT_MARK
tcp:
  address: 127.0.0.1
  port: $port
udp:
  address: 127.0.0.1
  port: $port
EOF
	mv -f "$ZGZ_RUN/hev.yml.new" "$ZGZ_RUN/hev.yml" || return 1
	echo hev-socks5-tproxy
)

# Reuse the loopback SOCKS endpoint for probes and the transparent adapter.
forwarding_socks_port() (
	port="$(cfg node_socks_port 1070)"
	if [ "$port" = 0 ] && { [ -f "$ZGZ_RUN/hev.yml" ] || [ -f "$ZGZ_RUN/ssnative.json" ]; }; then
		port="$(cfg bridge_port 10808)"
	fi
	echo "$port"
)

# Is this tunnel's own core running? Matched on the configuration path, so it
# holds for whichever core was chosen and cannot be confused with someone
# else's.
tunnel_pids() {
	if [ -f "$ZGZ_RUN/ssnative.json" ]; then
		pgrep -f " -c $ZGZ_RUN/ssnative.json$" 2>/dev/null
		return $?
	fi
	if [ -f "$ZGZ_RUN/hev.yml" ]; then
		pgrep -f "^$ZGZ_OWN_DIR/hev-socks5-tproxy $ZGZ_RUN/hev.yml$" 2>/dev/null
		return $?
	fi
	pgrep -f "run -c(onfig)? $ZGZ_CONFIG_JSON" 2>/dev/null
}

tunnel_running() {
	tunnel_pids >/dev/null
}

# Another transparent proxy on the same router will fight this one for the
# same packets, and the loser is the user's connection.
passwall_running() {
	# Not "is the table there": stopping PassWall2 leaves an empty `inet
	# passwall2` behind, and asking that question put "PassWall is also
	# redirecting traffic on this router" on the front page of a router where
	# it had been switched off - which is a warning about the one thing the
	# reader has already done. Ask whether anything in it is still taking
	# traffic instead.
	# The tables there are, asked once; only those are looked inside.
	_pr_tabs="$(nft list tables 2>/dev/null)"
	for _t in "inet passwall2" "inet passwall" "inet passwall-plus"; do
		case "$_pr_tabs" in *"table $_t"*) : ;; *) continue ;; esac
		# shellcheck disable=SC2086
		nft list table $_t 2>/dev/null |
			grep -q -e tproxy -e 'redirect to' -e ' dnat ' && return 0
	done
	# Only worth asking iptables on a router that is actually using it.
	# On an nftables router this is iptables-nft, which is a process spawn and
	# a translation layer to answer a question whose answer is always no.
	if [ "$(firewall_backend)" = "ipt" ]; then
		iptables -t mangle -S PSW2_MANGLE >/dev/null 2>&1 && return 0
	fi
	return 1
}

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/ /g'
	return 0
}

# -------------------------------------------------------------- direct DNS

# The resolver that answers for everything that goes straight out, as
# "proto address port". The rule, and its option names:
# direct_dns_protocol empty is Auto - the upstream dnsmasq was configured
# with, and failing that whatever the ISP handed out - and udp or tcp is the
# one in direct_dns.
#
# It matters here, because here dnsmasq's upstream is
# the tunnel itself. A node whose address is a name, resolved the ordinary
# way, asks dnsmasq, which asks the tunnel, which needs that very node to
# answer - and a dead tunnel cannot answer at all, so the moment a node dies
# every node with a name in its address looks dead too. So node names are
# always resolved through this, and this never through the tunnel.
ir_dns_uid() {
	awk -F: '$1 == "zirgozar-dns" && $3 ~ /^[0-9]+$/ && $3 != 0 { print $3; exit }' "${ZGZ_PASSWD:-/etc/passwd}"
}

# Only the isolated resolver may use this direct upstream, and only its
# explicitly selected Iranian zones use it. There is no foreign fallback.
ir_dns_target() {
	[ "$(cfg_bool route_ir 0)" = 1 ] && [ "$(cfg_bool route_ir_pre 1)" = 1 ] || return 1
	[ "$(cfg dns_mode dnsmasq)" = dnsmasq ] && [ "$(firewall_backend)" = nft ] || return 1
	[ -s "$ZGZ_ETC/ir-domains.list" ] || return 1
	_idt_ir="$(cfg ir_dns '')"
	if [ -n "$_idt_ir" ]; then
		_idt_result="$(direct_dns_record "udp $_idt_ir 53")" || return 1
	else
		_idt_result="$(direct_dns)" || return 1
	fi
	case "$_idt_result" in *'
'*) return 1 ;; esac
	IFS=' ' read -r _idt_proto _idt_addr _idt_port _idt_extra <<EOF
$_idt_result
EOF
	[ -z "$_idt_extra" ] || return 1
	# dnsmasq's ordinary upstream transport is UDP. An explicitly TCP-only
	# direct resolver stays in the core instead of silently changing transport.
	[ "$_idt_proto" = udp ] || return 1
	printf '%s\n' "$_idt_addr" | awk -F. 'NF != 4 { exit 1 } { for(i=1;i<=4;i++) if($i !~ /^[0-9]+$/ || $i>255) exit 1 }' || return 1
	case "$_idt_port" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_idt_port" -gt 0 ] && [ "$_idt_port" -le 65535 ] || return 1
	printf '%s %s %s\n' "$_idt_proto" "$_idt_addr" "$_idt_port"
}

# Public DoH endpoints with fixed bootstrap addresses.
# Certificate verification uses the corresponding provider hostname.
direct_doh_providers() {
	cat <<'EOF'
1.1.1.1 cloudflare-dns.com /dns-query
1.0.0.1 cloudflare-dns.com /dns-query
8.8.8.8 dns.google /dns-query
8.8.4.4 dns.google /dns-query
9.9.9.10 dns10.quad9.net /dns-query
149.112.112.10 dns10.quad9.net /dns-query
94.140.14.140 unfiltered.adguard-dns.com /dns-query
94.140.14.141 unfiltered.adguard-dns.com /dns-query
2606:4700:4700::1111 cloudflare-dns.com /dns-query
2606:4700:4700::1001 cloudflare-dns.com /dns-query
EOF
}

direct_doh_provider() {
	case "$1" in
		2606:4700:4700::1111|2606:4700:4700::1001)
			printf '%s cloudflare-dns.com /dns-query\n' "$1"; return 0 ;;
	esac
	direct_doh_providers | awk -v ip="$1" '
		$1 == ip { print; found=1 }
		END { exit !found }
	'
}

direct_dns() {
	_dd_p="$(cfg direct_dns_protocol '')"
	_dd_v="$(cfg direct_dns '')"
	# Written by versions that had only an Iranian resolver for the split.
	if [ -z "$_dd_p" ] && [ -z "$_dd_v" ]; then
		_dd_v="$(cfg ir_dns '')"
		[ -n "$_dd_v" ] && _dd_p=udp
	fi
	case "$_dd_p" in
		auto_secure)
			_dd_a="$(direct_doh_choose)" || return 1
			printf 'doh %s 443\n' "$_dd_a"
			return 0
			;;
		doh)
			printf 'doh %s 443\n' "${_dd_v:-1.1.1.1}"
			return 0
			;;
		tls)
			printf 'tls %s %s\n' "${_dd_v:-1.1.1.1}" "$(cfg direct_dns_tls_port 853)"
			return 0
			;;
		udp|tcp)
			if [ -n "$_dd_v" ]; then
				_dd_a="${_dd_v%%#*}"; _dd_port="53"
				case "$_dd_v" in
					*#*) _dd_port="${_dd_v#*#}" ;;
					\[*\]:*) _dd_a="${_dd_v%%]*}"; _dd_a="${_dd_a#\[}"; _dd_port="${_dd_v##*:}" ;;
					*.*.*.*:*) _dd_a="${_dd_v%:*}"; _dd_port="${_dd_v##*:}" ;;
				esac
				case "$_dd_port" in ''|*[!0-9]*) _dd_port=53 ;; esac
				echo "$_dd_p $_dd_a $_dd_port"
				return 0
			fi
			return 1
			;;
		'') : ;;
		*) return 1 ;;
	esac
	# Auto. dnsmasq's own upstream first - but only the
	# plain ones: an entry with a slash in it answers for one domain only.
	for _dd_s in $(uci -q get 'dhcp.@dnsmasq[0].server' 2>/dev/null); do
		case "$_dd_s" in */*|'') continue ;; esac
		_dd_a="${_dd_s%%#*}"; _dd_port="${_dd_s#*#}"
		[ "$_dd_port" = "$_dd_s" ] && _dd_port=53
		case "$_dd_a" in *.*.*.*) : ;; *) continue ;; esac
		case "$_dd_port" in ''|*[!0-9]*) _dd_port=53 ;; esac
		# One of our own listeners is not a way out of the tunnel.
		[ "$_dd_a" = "127.0.0.1" ] && [ "$_dd_port" = "$(cfg dns_port 1053)" ] && continue
		echo "udp $_dd_a $_dd_port"
		return 0
	done
	for _dd_f in /tmp/resolv.conf.d/resolv.conf.auto /tmp/resolv.conf.auto; do
		[ -s "$_dd_f" ] || continue
		_dd_a="$(awk '$1 == "nameserver" && $2 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ &&
		              $2 != "127.0.0.1" && $2 != "0.0.0.0" { print $2; exit }' "$_dd_f" 2>/dev/null)"
		if [ -n "$_dd_a" ]; then
			echo "udp $_dd_a 53"
			return 0
		fi
	done
	# Nothing handed out at all - a static WAN with no resolver. Something has
	# to answer for the node names, or a node with a name cannot be reached.
	echo "udp 1.1.1.1 53"
	return 0
}

# Read the selected DNS tuple as literal data for JSON-producing callers.
# Reject malformed records instead of expanding glob characters as filenames
# or interpolating untrusted delimiters into JSON. Keep hostname compatibility.
dns_ip_literal() {
 LC_ALL=C awk -v ip="$1" 'BEGIN {
  if (ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {
   n=split(ip,a,"."); for(i=1;i<=n;i++) if(length(a[i])>3 || a[i]+0>255) exit 1; exit 0
  }
  if (ip !~ /:/ || ip ~ /[^0-9a-fA-F:]/ || ip ~ /:::/) exit 1
  s=ip; compressed=gsub(/::/,"X",s); if(compressed>1) exit 1
  if (!compressed && (ip ~ /^:/ || ip ~ /:$/)) exit 1
  n=split(ip,a,":"); count=0
  for(i=1;i<=n;i++) if(a[i]!="") { if(length(a[i])>4) exit 1; count++ }
  if(compressed) exit !(count<8); exit !(count==8)
 }'
}

direct_dns_record() (
	if [ "$#" -gt 0 ]; then
		_record="$1"
	else
		_record="$(direct_dns)" || return 1
	fi
	case "$_record" in *'
'*) return 1 ;; esac
	IFS=' ' read -r _proto _addr _port _extra <<EOF
$_record
EOF
	[ -z "$_extra" ] || return 1
	case "$_proto" in tcp|udp|doh|tls) ;; *) return 1 ;; esac
	case "$_addr" in \[*\]) _addr="${_addr#\[}"; _addr="${_addr%\]}" ;; esac
	case "$_addr" in ''|*[!A-Za-z0-9._:%-]*) return 1 ;; esac
	case "$_port" in ''|*[!0-9]*) return 1 ;; esac
	# Normalize leading zeroes for JSON numbers and bound the arithmetic.
	while [ "${_port#0}" != "$_port" ]; do _port="${_port#0}"; done
	[ -n "$_port" ] && [ "${#_port}" -le 5 ] || return 1
	[ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || return 1
	if [ "$_proto" = doh ]; then
		[ "$_port" = 443 ] || return 1
		direct_doh_provider "$_addr" >/dev/null || return 1
	fi
	if [ "$_proto" = tls ]; then
		# A literal bootstrap prevents recursive lookup of the TLS endpoint.
		dns_ip_literal "$_addr" || return 1
		_name="$(cfg direct_dns_tls_server_name cloudflare-dns.com)"
		case "$_name" in ''|*[!A-Za-z0-9.:-]*) return 1 ;; esac
	fi
	printf '%s %s %s\n' "$_proto" "$_addr" "$_port"
)

# Shared DNS transport fields for tunnel and measurement configurations.
direct_dns_xray_fields() (
	_record="$(direct_dns_record "$1")" || return 1
	IFS=' ' read -r _proto _addr _port <<EOF
$_record
EOF
	case "$_proto" in
		doh)
			_provider="$(direct_doh_provider "$_addr")" || return 1
			_name="$(printf '%s\n' "$_provider" | awk '{print $2}')"
			printf '"address":"https://%s/dns-query"' "$_name"
			;;
		tcp|tls)
			case "$_addr" in *:*) _addr="[$_addr]" ;; esac
			printf '"address":"tcp://%s:%s"' "$_addr" "$_port"
			;;
		udp)
			if [ "${2:-0}" = 1 ]; then
				[ "$_port" = 53 ] || return 1
				case "$_addr" in *:*) _addr="[$_addr]" ;; esac
				printf '"address":"udp+local://%s:53"' "$_addr"
			else
				printf '"address":"%s","port":%s' "$_addr" "$_port"
			fi
			;;
		*) return 1 ;;
	esac
)

# Pin the DoH dial address while retaining the provider certificate name.
direct_dns_doh_hosts() (
	_record="$(direct_dns_record "$1")" || return 1
	case "$_record" in doh\ *) ;; *) return 0 ;; esac
	IFS=' ' read -r _proto _ip _port <<EOF
$_record
EOF
	_provider="$(direct_doh_provider "$_ip")" || return 1
	_name="$(printf '%s\n' "$_provider" | awk '{print $2}')"
	printf '"%s":"%s"' "$_name" "$_ip"
)

# Dedicated domestic DNS is a final, domain-scoped administrator choice.
direct_name_is_ir() (
	[ "$(cfg_bool route_ir 0)" = 1 ] && [ -n "$(cfg ir_dns '')" ] || return 1
	_name="$(printf '%s' "${1%.}" | tr '[:upper:]' '[:lower:]')"
	case "$_name" in ir|*.ir) return 0 ;; esac
	[ -s "$ZGZ_ETC/ir-domains.list" ] || return 1
	awk -v host="$_name" '
	 /^[A-Za-z0-9.-]+$/ { if(host==$0 || (length(host)>length($0) && substr(host,length(host)-length($0))=="." $0)) found=1 }
	 END {exit !found}' "$ZGZ_ETC/ir-domains.list"
)

direct_dns_ir_server() (
	[ "$(cfg_bool route_ir 0)" = 1 ] || return 0
	_ip="$(cfg ir_dns '')"; [ -n "$_ip" ] || return 0
	dns_ip_literal "$_ip" || return 1
	printf '{"tag":"dns-iran","address":"%s","port":53,"domains":["domain:ir"' "$_ip"
	if [ -f "$ZGZ_ETC/ir-domains.list" ]; then
		awk '/^[A-Za-z0-9.-]+$/ { printf ",\"domain:%s\"",$0 }' "$ZGZ_ETC/ir-domains.list"
	fi
	printf '],"skipFallback":true,"finalQuery":true},'
)

# TLS wrapping is shared by the service and its isolated measuring cores.
# The DNS tag selects this outbound; its socket leaves directly with the
# existing bypass mark. Neither the tunnel nor system DNS is involved.
direct_dns_tls_outbound() (
	_record="$(direct_dns_record "${1:-$(direct_dns)}")" || return 1
	case "$_record" in tls\ *) ;; *) return 0 ;; esac
	_name="$(cfg direct_dns_tls_server_name cloudflare-dns.com)"
	printf '{"tag":"dns-tls-direct","protocol":"freedom","settings":{},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"%s","allowInsecure":false,"minVersion":"1.2","alpn":["dot"]},"sockopt":{"mark":%s,"dialerProxy":"direct"}}}' "$_name" "$ZGZ_OUT_MARK"
)

direct_dns_route() {
	case "${1:-}" in tls\ *) echo dns-tls-direct ;; *) echo direct ;; esac
}

# Plain resolver fallback is restricted to validated legacy transports.
direct_dns_plain_allowed() (
	[ "$(cfg direct_dns_protocol '')" != auto_secure ] ||
		return 1
	_record="$(direct_dns_record "${ZGZ_DDNS:-$(direct_dns)}")" ||
		return 1
	case "$_record" in
		udp\ *) return 0 ;;
		*) return 1 ;;
	esac
)

# RFC 8484 exchange using an authenticated, fixed bootstrap address.
direct_doh_query() (
	_ip="$1"; _host="$2"; _family="$3"
	_timing="${4:-}"

	_provider="$(direct_doh_provider "$_ip")" || return 1

	IFS=' ' read -r _ip _name _path <<EOF
$_provider
EOF

	umask 077
	_work="$(mktemp -d "$ZGZ_RUN/direct-doh.XXXXXX")" ||
		return 1

	trap 'rm -rf "$_work"' EXIT
	trap 'exit 1' HUP INT TERM

	ucode "$ZGZ_LIB/zgz-doh-wire" query \
		"$_host" "$_family" > "$_work/query" ||
		return 1

	# The packaged helper marks its socket before connect. Do not rely on
	# the current firewall generation or the availability of a proxy core.
	# TLS authentication and the DNS wire parser remain mandatory.
	[ "$_path" = /dns-query ] || return 1
	"$ZGZ_OWN_DIR/zgz-amnezia" doh-query "$_ip" "$_name" \
		< "$_work/query" > "$_work/answer" 2> "$_work/time" ||
		return 1

	_meta="$(cat "$_work/time")" || return 1
	printf '%s\n' "$_meta" | awk '
		NR == 1 { timing = ($0 ~ /^[0-9]+[.][0-9]+$/) }
		END { exit !(NR == 1 && timing) }
	' || return 1

	_answer="$(ucode "$ZGZ_LIB/zgz-doh-wire" parse \
		"$_host" "$_family" "$_work/answer" \
		2>/dev/null)" || return 1

	if [ -n "$_timing" ]; then
		printf '%s\n' "$_meta" > "$_timing" ||
			return 1
	fi

	[ -z "$_answer" ] || printf '%s\n' "$_answer"
	return 0
)

# Resolve both address families without a plaintext fallback.
direct_dns_doh_all() (
	_host="$1"; _ip="${2:-1.1.1.1}"
	_ok=0

	for _family in A AAAA; do
		if _answer="$(direct_doh_query \
			"$_ip" "$_host" "$_family")"; then
			_ok=1
			[ -z "$_answer" ] ||
				printf '%s\n' "$_answer"
		fi
	done

	[ "$_ok" = 1 ]
)

# Measure only authenticated resolvers that return a usable DNS answer.
# Limit parallel exchanges to four to protect small routers.
direct_doh_select() (
	_excluded="${1:-}"
	_pids=''; _count=0

	umask 077

	_work="$(mktemp -d "$ZGZ_RUN/doh-select.XXXXXX")" ||
		return 1

	trap 'rm -rf "$_work"' EXIT
	trap 'exit 1' HUP INT TERM

	while IFS=' ' read -r _ip _name _path; do
		[ -n "$_ip" ] || continue
		[ "$_ip" != "$_excluded" ] || continue

		(
			_answer="$(direct_doh_query \
				"$_ip" example.com A \
				"$_work/$_ip.time")" || exit 1

			[ -n "$_answer" ] || exit 1

			printf '%s %s\n' \
				"$(cat "$_work/$_ip.time")" \
				"$_ip" > "$_work/$_ip.ok"
		) &

		_pids="$_pids $!"
		_count=$((_count + 1))

		if [ "$_count" -ge 4 ]; then
			for _pid in $_pids; do
				wait "$_pid" || true
			done
			_pids=''
			_count=0
		fi
	done <<EOF
$(direct_doh_providers)
EOF

	for _pid in $_pids; do
		wait "$_pid" || true
	done

	_selected="$(
		for _result in "$_work"/*.ok; do
			[ -f "$_result" ] || continue
			cat "$_result"
		done | sort -n | awk 'NR == 1 { print $2 }'
	)"

	[ -n "$_selected" ] || return 1

	direct_doh_provider "$_selected" >/dev/null ||
		return 1

	printf '%s\n' "$_selected"
)

# The selected public resolver is retained only in volatile storage.
direct_doh_cached() (

	[ -s "$ZGZ_RUN/direct-doh.selected" ] || return 1

	_ip="$(cat "$ZGZ_RUN/direct-doh.selected")" ||
		return 1

	dns_ip_literal "$_ip" || return 1

	direct_doh_provider "$_ip" >/dev/null ||
		return 1

	printf '%s\n' "$_ip"
)

# Publish a validated selection atomically. Never reuse a failed endpoint
# during the same recovery attempt.
# Serialize provider selection across parallel bootstrap callers.
# The shell retains the locked file descriptor until this operation ends.
direct_doh_lock_fd() {
	ucode -e '
		import { fdopen } from "fs";
		let f = fdopen(9, "a");
		exit(f && f.lock("xn") ? 0 : 1);
	' 2>/dev/null
}

# Monotonic time is independent of the router's wall clock and NTP.
direct_doh_uptime() {
	awk 'NR == 1 { print int($1) }' /proc/uptime
}

direct_doh_choose() (
	_excluded="${1:-}"
	_attempt=0

	umask 077

	exec 9>>"$ZGZ_RUN/direct-doh.lock" || return 1

	while ! direct_doh_lock_fd; do
		_attempt=$((_attempt + 1))
		[ "$_attempt" -lt 25 ] || return 1
		sleep 1
	done

	# Recheck after acquiring the lock: another caller may already
	# have completed the selection or replaced the failed resolver.
	_ip="$(direct_doh_cached)" || _ip=""

	if [ -n "$_ip" ] && [ "$_ip" != "$_excluded" ]; then
		printf '%s\n' "$_ip"
		return 0
	fi

	_now="$(direct_doh_uptime)" || return 1
	case "$_now" in ''|*[!0-9]*) return 1 ;; esac

	_failed="$(cat "$ZGZ_RUN/direct-doh.failed" 2>/dev/null)" ||
		_failed=""

	case "$_failed" in
		''|*[!0-9]*) : ;;
		*)
			if [ "${#_failed}" -le 12 ] &&
			   [ "$_now" -ge "$_failed" ] &&
			   [ "$((_now - _failed))" -lt 10 ]; then
				return 1
			fi
			;;
	esac

	if ! _ip="$(direct_doh_select "$_excluded")"; then
		rm -f "$ZGZ_RUN/direct-doh.selected"

		_now="$(direct_doh_uptime)" || return 1

		printf '%s\n' "$_now" \
			> "$ZGZ_RUN/direct-doh.failed"

		return 1
	fi

	direct_doh_provider "$_ip" >/dev/null ||
		return 1

	[ "$_ip" != "$_excluded" ] || return 1

	_tmp="$(mktemp "$ZGZ_RUN/direct-doh.selected.XXXXXX")" ||
		return 1

	trap 'rm -f "$_tmp"' EXIT
	trap 'exit 1' HUP INT TERM

	printf '%s\n' "$_ip" > "$_tmp" || return 1

	mv -f "$_tmp" "$ZGZ_RUN/direct-doh.selected" ||
		return 1

	rm -f "$ZGZ_RUN/direct-doh.failed"

	printf '%s\n' "$_ip"
)

# The inbound server shares the global DNS policy without importing a
# system resolver into a secure configuration. Keep legacy saved choices.
server_dns_config() (
	case "$(cfg direct_dns_protocol '')" in
		'') printf '%s\n' '{"servers":[{"type":"local","tag":"local"}]}'; return 0 ;;
		auto_secure|doh|tls|tcp|udp) ;;
		*) return 1 ;;
	esac
	_record="$(direct_dns_record)" || return 1
	_fields="$(direct_dns_xray_fields "$_record")" || return 1
	_hosts="$(direct_dns_doh_hosts "$_record")" || return 1
	_iran="$(direct_dns_ir_server)" || return 1
	_tls="$(direct_dns_tls_outbound "$_record")" || return 1
	_route="$(direct_dns_route "$_record")"
	_inbound=''
	[ -z "$_iran" ] || _inbound='{"tag":"dns-in","listen":"127.0.0.1","port":25354,"protocol":"dokodemo-door","settings":{"address":"1.1.1.1","port":53,"network":"tcp,udp"}}'
	printf '{"log":{"loglevel":"none"},"inbounds":[%s],"outbounds":[%s{"tag":"direct","protocol":"freedom"}],"dns":{"hosts":{%s},"servers":[%s{"tag":"dns-direct",%s}]},"routing":{"rules":[{"type":"field","inboundTag":["dns-iran"],"outboundTag":"direct"},{"type":"field","inboundTag":["dns-direct"],"outboundTag":"%s"}]}}' \
		"$_inbound" "${_tls:+$_tls,}" "$_hosts" "$_iran" "$_fields" "$_route" |
		ucode "$ZGZ_LIB/zgz-sbconfig" mode=test level=none |
		ucode -e '
			import {readfile} from "fs";
			let c=json(readfile("/dev/stdin"));
			if(type(c.dns?.servers)!="array" || !length(c.dns.servers)) exit(1);
			for(let server in c.dns.servers) if(server.type!="hosts") server.routing_mark=255;
			printf("%J\n",c.dns);
		'
)

# All shell-owned direct transfers honor the selected encrypted resolver,
# including dependency/core downloads before the tunnel exists. Explicit
# proxies and already pinned DoH calls keep their own DNS ownership.
# Public software releases contain no subscription or node credentials.
# Only Auto Secure may use system DNS when no authenticated resolver
# is available. Keep HTTPS authentication and explicit DNS choices.
public_release_curl() (
	[ "${1:-}" != -q ] || shift
	_count=0
	for _arg do
		case "$_arg" in
			https://raw.githubusercontent.com/FDeghy/Iran-v2ray-rules/release/geoip-lite.dat)
				_count=$((_count + 1))
				continue ;;
			https://github.com/*)
				_release_path="${_arg#https://github.com/}" ;;
			https://api.github.com/repos/*)
				_release_path="${_arg#https://api.github.com/repos/}" ;;
			http://*|https://*|ftp://*)
				curl -q "$@"
				return $? ;;
			*) continue ;;
		esac

		_release_repo="${_release_path%%/releases*}"
		case "$_release_repo" in
			XTLS/Xray-core|patterniha/Xray-core|SagerNet/sing-box|\
			Leadaxe/sing-box-lx|snowie2000/geoview|bepass-org/warp-plus|\
			voidr3aper-anon/Vwarp|CluvexStudio/Aether|patterniha/Aether|MetaCubeX/mihomo|\
			shadowsocks/shadowsocks-rust|dreamboxone/zirgozar) ;;
			*)
				curl -q "$@"
				return $? ;;
		esac

		case "$_release_path" in
			"$_release_repo"/releases/latest|\
			"$_release_repo"/releases/latest/download/*|\
			"$_release_repo"/releases/download/*|\
			"$_release_repo"/releases/tags/*|\
			"$_release_repo"/releases\?per_page=10)
				_count=$((_count + 1)) ;;
			*)
				curl -q "$@"
				return $? ;;
		esac
	done

	if [ "$_count" != 1 ] ||
	   [ "$(cfg direct_dns_protocol '')" != auto_secure ]; then
		curl -q "$@"
		return $?
	fi

	if direct_dns_record >/dev/null; then
		curl -q "$@"
		return $?
	fi

	warn "Auto Secure DNS unavailable; using system DNS for public software release transfer."

	command curl -q "$@" \
		--proto '=https' \
		--proto-redir '=https' \
		--tlsv1.2 \
		--no-insecure \
		--no-proxy-insecure
)

curl() (
	[ "${1:-}" != -q ] || shift
	_external=0; _owned=0; _doh_owned=0; _needs_dns=0; _location=0
	for _arg do
		case "$_arg" in
			--location|--location-trusted|-*L*) _location=1 ;;
			--doh-url|--doh-url=*) _doh_owned=1 ;;
			--socks5-hostname|--proxy|-x|--proxy=*) _owned=1 ;;
			http://127.0.0.1/*|http://127.0.0.1:*|https://127.0.0.1/*|https://127.0.0.1:*|http://\[::1\]*|https://\[::1\]*) ;;
			http://*|https://*|ftp://*)
				_external=1
				_authority="${_arg#*://}"; _authority="${_authority%%/*}"; _authority="${_authority##*@}"
				case "$_authority" in
					\[*\]*) _host="${_authority#\[}"; _host="${_host%%\]*}" ;;
					*) _host="${_authority%%:*}" ;;
				esac
				dns_ip_literal "$_host" || _needs_dns=1 ;;

		esac
	done
	if [ "$_external" = 0 ] || [ "$_owned" = 1 ] ||
	   { [ "$_needs_dns" = 0 ] && [ "$_location" = 0 ]; }; then
		command curl -q "$@"; return $?
	fi
	_dns_mode="$(cfg direct_dns_protocol '')"
	if [ "$(cfg_bool route_ir 0)" = 1 ] && [ -n "$(cfg ir_dns '')" ]; then
		case "$_dns_mode" in auto_secure|doh) _dns_mode=scoped ;; esac
	fi
	if [ "$_doh_owned" = 1 ] && [ "$_dns_mode" != scoped ]; then command curl -q "$@"; return $?; fi
	case "$_dns_mode" in
		auto_secure|doh)
			_record="$(direct_dns_record)" || return 1
			IFS=' ' read -r _proto _ip _port <<EOF
$_record
EOF
			_provider="$(direct_doh_provider "$_ip")" || return 1
			IFS=' ' read -r _ip _name _path <<EOF
$_provider
EOF
			_dial="$_ip"; case "$_dial" in *:*) _dial="[$_dial]" ;; esac
			command curl -q --doh-url "https://$_name$_path" --resolve "$_name:443:$_dial" --no-doh-insecure "$@"
			;;
		tcp|tls|scoped)
			_record="$(direct_dns_record)" || return 1
			# Bind the engine's external socket, rather than curl's loopback
			# SOCKS connection, when a WAN/native helper selected a device.
			_interface=''; _family=UseIP; _count=$#; _index=0
			while [ "$_index" -lt "$_count" ]; do
				_arg="$1"; shift; _index=$((_index + 1))
				case "$_arg" in
					-A|-H|-D|-o|-w|-T|-d|-u|--user-agent|--header|--dump-header|--output|--write-out|--upload-file|--data|--data-binary|--data-urlencode|--user|--resolve|--connect-to|--doh-url|--proto|--proto-redir|--connect-timeout|--max-time|--max-filesize|--retry|--speed-limit|--speed-time|--url)
						[ "$#" -gt 0 ] || return 1
						_value="$1"; shift; _index=$((_index + 1))
						set -- "$@" "$_arg" "$_value" ;;
					-4|--ipv4) _family=UseIPv4 ;;
					-6|--ipv6) _family=UseIPv6 ;;
					--interface)
						[ "$#" -gt 0 ] || return 1
						_interface="$1"; shift; _index=$((_index + 1)) ;;
					--noproxy)
						[ "$#" -gt 0 ] || return 1
						shift; _index=$((_index + 1)) ;;
					--interface=*) _interface="${_arg#--interface=}" ;;
					--noproxy=*) ;;
					*) set -- "$@" "$_arg" ;;
				esac
			done
			ZGZ_DNS_STREAM_INTERFACE="${_interface#if!}" ZGZ_DNS_STREAM_FAMILY="$_family" "$ZGZ_LIB/zgz-dns-stream" --fetch "$_record" "$@"
			;;
		''|udp) command curl -q "$@" ;;
		*) return 1 ;;
	esac
)

# A valid negative DNS response must not trigger provider switching.
# Retry only when the authenticated DNS exchange itself fails.
direct_doh_auto_all() (
	_host="$1"

	_ip="$(direct_doh_choose)" || return 1

	if _answer="$(direct_dns_doh_all "$_host" "$_ip")"; then
		[ -z "$_answer" ] || printf '%s\n' "$_answer"
		return 0
	fi

	_ip="$(direct_doh_choose "$_ip")" || return 1

	_answer="$(direct_dns_doh_all "$_host" "$_ip")" ||
		return 1

	[ -z "$_answer" ] || printf '%s\n' "$_answer"
	return 0
)

# Resolve a name through the configured direct resolver. Bootstrap lookups
# also use a marked socket for UDP, before the tunnel DNS is available.
resolve_direct_all() (
	case "$1" in
		''|-*) return 1 ;;
		*:*)
			dns_ip_literal "$1" || return 1
			printf '%s\n' "$1"; return 0 ;;
		*[!0-9.]*) : ;;
		*) dns_ip_literal "$1" || return 1; echo "$1"; return 0 ;;
	esac
	if direct_name_is_ir "$1"; then
		_rd_record="$(direct_dns_record "udp $(cfg ir_dns '') 53")" || return 1
	elif [ "$(cfg direct_dns_protocol '')" = auto_secure ]; then
		direct_doh_auto_all "$1"
		return $?
	else
		_rd_record="$(direct_dns_record "${ZGZ_DDNS:-$(direct_dns)}")" || return 1
	fi

	_rd_record="$(direct_dns_record "$_rd_record")" || return 1

	case "$_rd_record" in
		doh|doh\ *)
			direct_dns_record "$_rd_record" >/dev/null ||
				return 1
			_rd_ip="$(printf '%s\n' "$_rd_record" | awk '{print $2}')"
			direct_dns_doh_all "$1" "$_rd_ip"
			return $?
			;;
	esac

	case "$_rd_record" in
		tcp\ *|tls\ *)
			"$ZGZ_LIB/zgz-dns-stream" "$1" "$_rd_record"
			return $?
			;;
		udp\ *)
			if [ "${2:-}" = bootstrap ]; then
				"$ZGZ_LIB/zgz-dns-stream" "$1" "$_rd_record"
				return $?
			fi
			;;
	esac
	set -- "$1" $_rd_record
	[ -n "${3:-}" ] || return 1
	# busybox nslookup takes the server as its second argument, with its port
	# after a colon; the answer section is everything after the server's own
	# "Address" line. Only explicitly selected UDP reaches this path.
	# TCP and TLS use the isolated core transport above.
	_rd_s="$3"
	case "$_rd_s" in *:*) _rd_s="[$_rd_s]" ;; esac
	case "${4:-53}" in 53|'') : ;; *[!0-9]*) : ;; *) _rd_s="$_rd_s:$4" ;; esac
	_rd_answer="$(bounded 4 nslookup "$1" "$_rd_s" 2>/dev/null | awk '
		/^Name:/ { named = 1; next }
		named && /^Address/ {
			for (i = 2; i <= NF; i++)
				if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ ||
				    ($i ~ /:/ && $i ~ /^[0-9A-Fa-f:.]+$/)) print $i
		}')"
	if [ -n "$_rd_answer" ]; then printf '%s\n' "$_rd_answer"; return 0; fi
	return 1
)

resolve_direct() {
	resolve_direct_all "$@" | awk '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && !found { print; found=1 }'
}

# IPv4-only tunnel clients can carry their unchanged TCP/UDP exchange over
# an IPv6 transport. The relay is loopback-only and bypasses interception.
tunnel_relay_start() {
	local dir="$1" network="$2" address="$3" port="$4" listen="$5" source="$6" core
	case "$network" in tcp|udp) : ;; *) return 1 ;; esac
	case "$address:$source" in *[!0-9A-Fa-f:.]*) return 1 ;; esac
	case "$port:$listen" in *[!0-9:]*|:*|*:) return 1 ;; esac
	[ "$port" -ge 1 ] && [ "$port" -le 65535 ] && [ "$listen" -ge 1024 ] && [ "$listen" -le 65535 ] || return 1
	printf '{"log":{"loglevel":"warning"},"inbounds":[{"listen":"127.0.0.1","port":%s,"protocol":"dokodemo-door","settings":{"address":"%s","port":%s,"network":"%s"}}],"outbounds":[{"protocol":"freedom","sendThrough":"%s","streamSettings":{"sockopt":{"mark":255}}}]}' \
		"$listen" "$address" "$port" "$network" "$source" > "$dir/transport.json"
	core="$(find_xray "$dir/transport.json")" || return 1
	"$core" run -c "$dir/transport.json" > "$dir/transport.log" 2>&1 &
	RELAY_PID=$!
	sleep 1
	kill -0 "$RELAY_PID" 2>/dev/null
}

tunnel_relay_stop() {
	[ -z "${RELAY_PID:-}" ] || { kill "$RELAY_PID" 2>/dev/null || true; wait "$RELAY_PID" 2>/dev/null || true; }
	RELAY_PID=''
	return 0
}

# --------------------------------------------------------- the Xray tab

# What every proxied outbound is given from the Xray settings: fragment and
# noise, which Xray 26 carries as finalmask on the outbound's own stream, and
# mux. Each prints the JSON for its piece, or nothing when it is off.
#
# Fragment is written twice over, length and lengths, delay and delays. The
# core this package carries reads the first pair and ignores the second;
# Xray 26.9 reads the second and falls back to the first. Written both ways,
# it means the same thing to either core rather than being refused by one.
fragment_json() {
	[ "$(cfg_bool fragment 0)" = "1" ] || return 0
	_fr_p="$(cfg fragment_packets tlshello)"
	_fr_l="$(cfg fragment_lengths '3-5,6-8,10-20' | tr -d ' ')"
	_fr_d="$(cfg fragment_delays '10-20' | tr -d ' ')"
	_fr_m="$(cfg fragment_maxSplit '3-6' | tr -d ' ')"
	printf '{"type":"fragment","settings":{"packets":"%s","length":"%s","lengths":[%s],"delay":"%s","delays":[%s]%s}}' \
		"$(json_escape "$_fr_p")" \
		"$(json_escape "${_fr_l%%,*}")" \
		"$(printf '%s' "$_fr_l" | awk -F, '{ for (i = 1; i <= NF; i++) if ($i != "") printf "%s\"%s\"", (n++ ? "," : ""), $i }')" \
		"$(json_escape "${_fr_d%%,*}")" \
		"$(printf '%s' "$_fr_d" | awk -F, '{ for (i = 1; i <= NF; i++) if ($i != "") printf "%s\"%s\"", (n++ ? "," : ""), $i }')" \
		"$([ -n "$_fr_m" ] && printf ',"maxSplit":"%s"' "$(json_escape "$_fr_m")")"
	return 0
}

# The noise table: `config xray_noise_packets` sections, each with a
# type, a packet (or, for rand, a length) and a delay.
noise_json() {
	[ "$(cfg_bool noise 0)" = "1" ] || return 0
	command -v uci >/dev/null 2>&1 || return 0
	_nz="$(uci -q show zirgozar 2>/dev/null | awk -F'[.=]' '
		NF == 3 && $3 == "xray_noise_packets" { order[++n] = $2; next }
		NF >= 4 {
			v = $0; sub(/^[^=]*=/, "", v); gsub(/^'\''|'\''$/, "", v)
			val[$2 "." $3] = v
		}
		END {
			for (i = 1; i <= n; i++) {
				s = order[i]
				if ((s ".enabled") in val && val[s ".enabled"] != "1") continue
				t = val[s ".type"]; p = val[s ".packet"]; d = val[s ".delay"]
				if (p == "") continue
				gsub(/\\/, "\\\\", p); gsub(/"/, "\\\"", p)
				item = (t == "rand" || t == "") ? "\"rand\":\"" p "\"" \
				     : (t == "array" && p ~ /^\[.*\]$/) ? "\"type\":\"array\",\"packet\":" p \
				     : "\"type\":\"" t "\",\"packet\":\"" p "\""
				if (d != "") item = item ",\"delay\":\"" d "\""
				out = out (out != "" ? "," : "") "{" item "}"
			}
			if (out != "") printf "%s", out
		}')"
	[ -n "$_nz" ] || return 0
	printf '{"type":"noise","settings":{"reset":0,"noise":[%s]}}' "$_nz"
	return 0
}

mux_json() {
	[ "$(cfg_bool mux 0)" = "1" ] || return 0
	_mx_c="$(cfg mux_concurrency 8)"; _mx_x="$(cfg xudp_concurrency 16)"
	case "$_mx_c" in ''|*[!0-9-]*) _mx_c=8 ;; esac
	case "$_mx_x" in ''|*[!0-9-]*) _mx_x=16 ;; esac
	printf '{"enabled":true,"concurrency":%s,"xudpConcurrency":%s,"xudpProxyUDP443":"%s"}' \
		"$_mx_c" "$_mx_x" "$(cfg xudp_proxy_udp443 reject)"
	return 0
}

# Use the bypass mark so an old tunnel policy cannot masquerade as an uplink.
# A route without a source address is not ready to establish connections.
wait_uplink() {
	local remaining="${1:-60}" route
	while :; do
		for route in "$(ip -4 route get 1.1.1.1 mark 255 2>/dev/null)" \
			"$(ip -6 route get 2606:4700:4700::1111 mark 255 2>/dev/null)"; do
			case "$route" in ''|*unreachable*|*blackhole*|*prohibit*|*' dev lo '*) continue ;; esac
			case "$route" in *' dev '*' src '*) return 0 ;; esac
		done
		[ "$remaining" -gt 0 ] || return 1
		sleep 1
		remaining=$((remaining - 1))
	done
}

wan_isp_identity() {
	local family identity target=1.1.1.1
	for family in -4 -6; do
		[ "$family" = -4 ] || target=2606:4700:4700::1111
		identity="$(ip "$family" route get "$target" mark 255 2>/dev/null |
			awk -v family="$family" 'NR == 1 {
				for (i = 1; i < NF; i++) {
					if ($i == "dev") dev = $(i+1)
					if ($i == "src") src = $(i+1)
					if ($i == "via") gateway = $(i+1)
				}
				if (dev != "" && dev != "lo" && src != "") print family, dev, src, gateway
			}')"
		[ -n "$identity" ] || continue
		printf '%s\n' "$identity"
		return 0
	done
	return 1
}

# The section named as the pre-proxy for every node, when it is switched on.
# The pre-proxy of a shunt node, elsewhere; here the tunnel is that
# shunt - Iran one way, everything else the other - so it is set once, here,
# and every node the tunnel may choose dials out through it.
global_preproxy() {
	[ "$(cfg_bool preproxy_enabled 0)" = "1" ] || return 1
	_gp="$(cfg preproxy_node '')"
	[ -n "$_gp" ] || return 1
	uci -q get "zirgozar.$_gp.link" >/dev/null 2>&1 || return 1
	echo "$_gp"
	return 0
}

# decorate [dialer-tag] [skip-host|port]
#
# Reads records - or bare outbounds - on stdin and writes them back with the
# Xray tab applied, and with the outbound dialling through the dialer tag
# when one is given and it has none of its own. A record whose own host and
# port are skip-host|port is left without the dialer: a node is not its own
# pre-proxy.
decorate() {
	FRAG="$(fragment_json)" NOISE="$(noise_json)" MUX="$(mux_json)" \
	DIALER="${1:-}" SKIPHP="${2:-}" DOMSTRAT="${DOMSTRAT:-}" SOMARK="$ZGZ_OUT_MARK" \
		LC_ALL=C awk -v DECORATE=1 -f "$ZGZ_LIB/zgz-parse"
}

# The mark every connection the core itself opens carries. The firewall lets
# anything with it straight past, which is what stops the router's own
# traffic, once Localhost Proxy sends it into the tunnel, from sending the
# tunnel's own connections into the tunnel as well. 255 is the value the
# rules already honour as "leave this alone".
ZGZ_OUT_MARK=255

# The tunnel device OpenVPN is given for an OpenVPN node; the way out of the
# core for that node is bound to it.
ZGZ_OVPN_DEV="${ZGZ_OVPN_DEV:-zgzovpn}"

# Records on stdin, written back with every WARP node that can be one as the
# WireGuard outbound Xray carries itself, and every one that cannot left out.
#
# warp-plus is a program of its own with a socket of its own, so it can be the
# tunnel's node and nothing more: not a pre-proxy, not a link in a landing
# chain, not a shunt rule's or a SOCKS port's way out - each of those is an
# outbound Xray has to hold. Plain WARP can be one: the account warp-plus
# registered is a WireGuard peer like any other. WARP in WARP and Psiphon are
# things only warp-plus does, and a WireGuard node carried by warp-plus is, for
# Xray, the WireGuard node it always was.
warp_natives() {
	while IFS= read -r _wn; do
		[ -n "$_wn" ] || continue
		case "$(printf '%s' "$_wn" | cut -f3)" in
			warp) : ;;
			*) printf '%s\n' "$_wn"; continue ;;
		esac
		_wn_p="$(printf '%s' "$_wn" | cut -f6-)"
		_wn_id="$(printf '%s' "$_wn_p" | sed -n 's/.*"id":"\([A-Za-z0-9_]*\)".*/\1/p')"
		_wn_f="$(warp_dir "$_wn_id")/primary/wgcf-identity.json"
		case "$_wn_p" in
			*'"mode":"wgconf"'*) _wn_f=/dev/null ;;
			*'"mode":"masque"'*)
				_wn_f="$(warp_dir "$_wn_id")/masque_config.json"
				if [ ! -s "$_wn_f" ]; then
					warn "WARP node '$(printf '%s' "$_wn" | cut -f2)' has no MASQUE account yet - press Register on its page"
					continue
				fi
				if ! xray_has_masque; then
					warn "WARP node '$(printf '%s' "$_wn" | cut -f2)': no Xray on this router speaks MASQUE - patterniha's 26.10.8 or later does"
					continue
				fi
				;;
			*'"mode":"warp"'*)
				if [ ! -s "$_wn_f" ]; then
					warn "WARP node '$(printf '%s' "$_wn" | cut -f2)' has no account yet - press Register on its page, or connect through it once"
					continue
				fi
				;;
			*)
				warn "WARP node '$(printf '%s' "$_wn" | cut -f2)': WARP in WARP and Psiphon run only as the tunnel's own node"
				continue
				;;
		esac
		PAYLOAD="$_wn_p" TAG="$(printf '%s' "$_wn" | cut -f1)" LABEL="$(printf '%s' "$_wn" | cut -f2)" \
			LC_ALL=C awk -v WARPWG=1 -f "$ZGZ_LIB/zgz-parse" < "$_wn_f" 2>/dev/null || true
	done
	return 0
}

# Can an Xray on this router carry WARP over MASQUE itself? Since 26.10 one
# can - patterniha's build first. Asked of each Xray there is with a config
# that needs nothing but the outbound, and the answer kept until the set of
# Xray files changes.
xray_has_masque() {
	_xm_pool="$(xray_preferred) $(xray_by_version) $(patterniha_path)"
	_xm_set="$(for _x in $_xm_pool; do
		[ -x "$_x" ] && printf '%s %s %s;' "$_x" "$(file_size "$_x")" "$(date -r "$_x" +%s 2>/dev/null)"
	done)"
	_xm_c="$ZGZ_RUN/masque.ok"
	if [ -s "$_xm_c" ] && [ "$(sed -n 1p "$_xm_c")" = "$_xm_set" ]; then
		[ "$(sed -n 2p "$_xm_c")" = "yes" ]
		return $?
	fi
	_xm_cfg="$ZGZ_RUN/masque-check.json"
	printf '%s
' '{"log":{"loglevel":"none"},"outbounds":[{"protocol":"masque","settings":{"address":"162.159.198.1","port":443},"streamSettings":{"network":"masque","security":"tls"}}]}' > "$_xm_cfg"
	_xm_ok=no
	for _x in $_xm_pool; do
		[ -x "$_x" ] || continue
		"$_x" run -test -config "$_xm_cfg" >/dev/null 2>&1 && { _xm_ok=yes; break; }
	done
	rm -f "$_xm_cfg"
	printf '%s
%s
' "$_xm_set" "$_xm_ok" > "$_xm_c" 2>/dev/null || true
	[ "$_xm_ok" = "yes" ]
	return $?
}

# A WARP node over MASQUE that the core can carry itself: its account is
# there, it asks for none of Vwarp's noize, and an Xray here speaks MASQUE.
# Then it is an outbound like any other, and Vwarp is not run at all.
masque_native() {
	case "$1" in
		*'"mode":"masque"'*) : ;;
		*) return 1 ;;
	esac
	case "$1" in
		*'"noize":""'*) : ;;
		*) return 1 ;;
	esac
	_mn_id="$(printf '%s' "$1" | sed -n 's/.*"id":"\([A-Za-z0-9_]*\)".*/\1/p')"
	[ -s "$(warp_dir "$_mn_id")/masque_config.json" ] || return 1
	xray_has_masque
}

# The outbound of one hand-added node, tagged chain-<section>, for the
# outbounds that name it as their dialer. Only the first link of the section
# is used. A landing node references this section's first hop, so don't
# expand the landing again while resolving that dependency.
chain_outbound() {
	_co_link="$(uci -q get "zirgozar.$1.link" 2>/dev/null)" || _co_link=""
	_co_record="$(uci -q get "zirgozar.$1.record" 2>/dev/null)" || _co_record=""
	if [ -n "$_co_link$_co_record" ]; then
		# A WARP node is read with its section, which names its account.
		_co="$(node_records "$1" 1 0 0 first-hop 2>/dev/null | head -1)"
	else
		# Not a hand-added node: a subscription's own node that its landing
		# chain goes through, kept beside the list by zgz-nodes under the
		# name the landing node dials.
		_co="$(LC_ALL=C awk -F'\t' -v id="$1" '
			$1 == id { sub(/^[^\t]*\t/, ""); printf "x\tx\tx\tx\t0\t%s\n", $0; exit }' \
			"$ZGZ_RUN/chains.tsv" 2>/dev/null)"
	fi
	[ -n "$_co" ] || return 1
	_co="$(printf '%s\n' "$_co" | warp_natives)"
	[ -n "$_co" ] || return 1
	legacy_row_allowed "$_co" || return 1
	case "$(printf '%s' "$_co" | cut -f3)" in
		# A pre-proxy Xray cannot speak cannot be dialled through by Xray.
		hysteria2|hysteria|tuic|anytls|snell|naive|openconnect|tailscale|ssh|ssplugin|ssr|ssrust|mieru|shadowquic|trusttunnel|openvpn|amneziawg|l2tp|pptp|sstp|ikev2|aether|balancing|shunt|xray-profile) return 1 ;;
	esac
	printf '%s\n' "$_co" | cut -f6- | DOMSTRAT="${DOMSTRAT:-}" decorate |
		sed -e "s/^{/{\"tag\":\"chain-$1\",/"
	return 0
}

# Every chain-<section> the given outbounds dial through, as outbounds of
# their own, one per line, each once.
outbound_references() {
	printf '%s\n' "$1" | grep -oE '"(dialerProxy|failedDialFallbackDialerProxy|noResponseFallbackDialerProxy|noIPFallbackDialerProxy)"[[:space:]]*:[[:space:]]*"chain-[A-Za-z0-9_]+"' |
		sed 's/.*"chain-\([A-Za-z0-9_]*\)"/\1/' | sort -u
}

chain_dependency() {
	local id="$1" path="$2" depth="$3" outbound refs ref
	case " $path " in *" $id "*) printf "Outbound dependency cycle: %s %s\n" "$path" "$id" >&2; return 1 ;; esac
	case " $CHAIN_SEEN " in *" $id "*) return 0 ;; esac
	[ "$depth" -lt 32 ] || { echo 'Outbound dependency chain is too deep' >&2; return 1; }
	outbound="$(chain_outbound "$id")" || { printf "Invalid pre-proxy or fallback '%s': missing node, unreadable link or unsupported protocol\n" "$id" >&2; return 1; }
	refs="$(outbound_references "$outbound")"
	for ref in $refs; do chain_dependency "$ref" "$path $id" "$((depth+1))" || return 1; done
	CHAIN_SEEN="$CHAIN_SEEN $id"
	printf '%s\n' "$outbound"
}

chain_outbounds() {
	local dependencies references ref
	references="$(outbound_references "$1")"
	dependencies="$(CHAIN_SEEN=''; for ref in $references; do chain_dependency "$ref" '' 0 || exit 1; done)" || return 1
	dependencies="$(printf '%s\n' "$dependencies" | awk '!seen[$0]++')"
	[ -z "$dependencies" ] || printf '%s\n' "$dependencies"
	# ECH bootstrap must leave directly, before the tunnel exists. Both the
	# tunnel and measuring/exported configurations collect dependencies here.
	if printf '%s\n%s\n' "$1" "$dependencies" | grep -q '"dialerProxy":"tls-repack-dns"'; then
		printf '%s\n' '{"tag":"tls-repack-dns","protocol":"direct","settings":{"redirect":"1.1.1.1:443"},"streamSettings":{"security":"tls","tlsSettings":{"serverName":"www.microsoft.com","verifyPeerCertByName":"fromMitM,www.microsoft.com","alpn":["fromMitM"],"fingerprint":"chrome"},"sockopt":{"mark":255}}}'
	fi
	return 0
}

# Only the dialer, none of the Xray tab: for building a record, which is
# decorated in full later, where it is used.
set_dialer() {
	FRAG="" NOISE="" MUX="" DIALER="$1" SKIPHP="" DOMSTRAT="" \
		LC_ALL=C awk -v DECORATE=1 -f "$ZGZ_LIB/zgz-parse"
}

# A record that reaches the network through another node. The router can
# only knock on the first hop, and a handshake to a server it never talks to
# directly measures nothing.
first_hop_is_chained() {
	case "$1" in
		*'"dialerProxy":"chain-'*) return 0 ;;
	esac
	return 1
}

# How a node's own server name is resolved: through the core's DNS - which
# sends it to the direct resolver - rather than through the router's.
node_domain_strategy() {
	if [ "$(cfg ipv6 off)" = "block" ]; then echo UseIPv4; else echo UseIP; fi
	return 0
}

# The settings a node added by hand has beyond its link, set on its edit page,
# as the lines zgz-parse reads them from: "#!zgz-x.<key>=<value>". A
# certificate keeps its lines with a bar between them, a JSON object loses its
# line breaks. Nothing at all for a node that has none.
NODE_EXTRA_KEYS="ech ech_repack tls_pin cert_name tls_pem cipher_suites tls_session_resumption tls_handshake_timeout tcp_handshake_timeout tcp_keepalive_count happy_eyeballs_success happy_eyeballs_interleave happy_eyeballs_assure fallback_failed fallback_no_response fallback_pass_address fallback_no_ip fallback_wait_ms fallback_buffer_size user_agent finalmask dial_mode tcp_fast_open tcp_mptcp domain_strategy target_strategy happy_eyeballs warpplus ws_heartbeat grpc_idle grpc_health grpc_window grpc_permit kcp_mtu kcp_tti kcp_uplink kcp_downlink kcp_read kcp_write kcp_congestion sb_mux sb_mux_streams sb_mux_padding sb_brutal_up sb_brutal_down wg_system ssrust hy_portmap"

node_extras() {
	for _nk in $NODE_EXTRA_KEYS; do
		_nv="$(uci -q get "zirgozar.$1.$_nk" 2>/dev/null)" || _nv=""
		[ -n "$_nv" ] || continue
		case "$_nk" in
			tcp_fast_open|tcp_mptcp|happy_eyeballs|warpplus|grpc_permit|kcp_congestion|sb_mux_padding|wg_system|ssrust|hy_portmap) [ "$_nv" = "1" ] || continue ;;
		esac
		_nv="$(printf '%s' "$_nv" | tr '\r' '\n' | awk -v k="$_nk" '
			NF { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); out = out (n++ ? (k == "tls_pem" ? "|" : " ") : "") $0 }
			END { print out }')"
		printf '#!zgz-x.%s=%s\n' "$_nk" "$_nv"
	done
	return 0
}

# The links one hand-added section holds, one per line. A section may hold
# several pasted at once; it is split only where a new link begins, because
# names have spaces in them. A name typed on the page goes after the # of a
# link that has none of its own.
amnezia_resolve() (
	binary="${ZGZ_AMNEZIA_BIN:-$ZGZ_OWN_DIR/zgz-amnezia}"
	if [ ! -x "$binary" ] && [ -z "${ZGZ_AMNEZIA_BIN:-}" ]; then
		binary="$(core_dir)/zgz-amnezia"
	fi
	[ -x "$binary" ] || { echo 'The Amnezia importer is not installed.' >&2; return 1; }
	proxy="$(cfg amnezia_proxy '')"
	system_dns=0
	case "$(cfg direct_dns_protocol '')" in ''|udp) system_dns=1 ;; esac
	if [ "$(crypto_policy)" = compatibility ]; then
		set -- -allow-provider-envelope "$@"
	fi
	case " $* " in *' -offline '*) ZGZ_AMNEZIA_SYSTEM_DNS="$system_dns" ZGZ_AMNEZIA_PROXY="$proxy" "$binary" -cache "$ZGZ_ETC/amnezia" "$@"; return $? ;; esac
	case "$(cfg direct_dns_protocol '')" in
		auto_secure|doh|tls|tcp)
			if [ -z "$proxy" ]; then
				umask 077
				work="$(mktemp -d "$ZGZ_RUN/amnezia-dns.XXXXXX")" || return 1
				trap 'rm -f "$work/input" "$work/offline" "$work/error"; rmdir "$work" 2>/dev/null || true' EXIT
				trap 'exit 1' HUP INT TERM
				cat > "$work/input" || return 1
				if "$binary" -offline -cache "$ZGZ_ETC/amnezia" "$@" < "$work/input" > "$work/offline" 2> "$work/error"; then
					cat "$work/offline"; return 0
				fi
				record="$(direct_dns_record)" || return 1
				ZGZ_AMNEZIA_SYSTEM_DNS=0 ZGZ_AMNEZIA_PROXY=socks5h://127.0.0.1:24953 "$ZGZ_LIB/zgz-dns-stream" --exec "$record" \
					"$binary" -cache "$ZGZ_ETC/amnezia" "$@" < "$work/input"
				return $?
			fi ;;
	esac
	ZGZ_AMNEZIA_SYSTEM_DNS="$system_dns" ZGZ_AMNEZIA_PROXY="$proxy" "$binary" -cache "$ZGZ_ETC/amnezia" "$@"
)

# Local-only WireGuard credentials. The public link binds the key to one
# administrator-approved peer and configuration; subscriptions never invoke
# this resolver. The containing directories are controlled by the local root.
wireguard_local_key() (
	file="$1"
	owner="$(id -u)" || exit 1
	[ ! -L "$file" ] && [ -f "$file" ] || exit 1
	[ "$(stat -c '%u:%a:%h' "$file")" = "$owner:600:1" ] || exit 1
	size="$(wc -c < "$file")" || exit 1
	case "$size" in 44|45) ;; *) exit 1 ;; esac
	value="$(cat "$file")" || exit 1
	[ "${#value}" = 44 ] || exit 1
	# Match the original bytes as well: command substitution can discard
	# trailing newlines or NULs, neither of which may hide other contents.
	case "$size" in
		44) printf '%s' "$value" | cmp -s - "$file" || exit 1 ;;
		45) printf '%s\n' "$value" | cmp -s - "$file" || exit 1 ;;
	esac
	printf '%s\n' "$value" | LC_ALL=C grep -Eq '^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$' || exit 1
	[ "$value" != AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= ] || exit 1
	# No key bytes in an external process argument.
	printf '%s' "$value" | sed -e 's/+/%2B/g' -e 's|/|%2F|g' -e 's/=/%3D/g'
)

wireguard_local_link() (
	umask 077
	link="$1"
	case "$link" in *'
'*) exit 1 ;; esac
	profile="${link%%#*}"
	[ "${#profile}" -le 4096 ] || exit 1
	printf '%s\n' "$profile" | LC_ALL=C grep -Eq '^wireguard[+]file://[A-Za-z0-9_-]{1,64}@(\[[0-9A-Fa-f:]+\]|[A-Za-z0-9.-]+):[0-9]{1,5}\?[A-Za-z0-9_%,.:=+&/-]+$' || exit 1
	ref="${profile#wireguard+file://}"
	ref="${ref%%@*}"
	target="${profile#*@}"
	endpoint="${target%%\?*}"
	port="${endpoint##*:}"
	[ "$port" -ge 1 ] && [ "$port" -le 65535 ] || exit 1
	query="${target#*\?}"
	# Reject duplicate fields, inline PSKs and ambiguous aliases before
	# opening any credential file.
	pub="$(printf '%s\n' "$query" | LC_ALL=C awk -F '&' '
		{
			for (i=1; i<=NF; i++) {
				p=index($i,"="); if (p<2) exit 1
				k=substr($i,1,p-1); v=substr($i,p+1)
				if (k !~ /^(address|publickey|public-key|mtu|reserved|keepalive|psk_file)$/ || v=="" || seen[k]++) exit 1
				if (k=="psk_file" && v!="1") exit 1
				if (k=="publickey" || k=="public-key") pub=v
			}
			if (!seen["address"] || seen["publickey"]+seen["public-key"]!=1) exit 1
			print pub
		}')" || exit 1
	pub="$(printf '%s' "$pub" | sed -e 's/%2[Bb]/+/g' -e 's|%2[Ff]|/|g' -e 's/%3[Dd]/=/g')"
	printf '%s\n' "$pub" | LC_ALL=C grep -Eq '^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$' || exit 1
	[ "$pub" != AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= ] || exit 1
	root="$ZGZ_ETC/secrets"
	dir="$root/wireguard-$ref"
	owner="$(id -u)" || exit 1
	for item in "$root" "$dir"; do
		[ ! -L "$item" ] && [ -d "$item" ] || exit 1
		[ "$(stat -c '%u:%a' "$item")" = "$owner:700" ] || exit 1
	done
	binding="$dir/identity"
	[ ! -L "$binding" ] && [ -f "$binding" ] || exit 1
	[ "$(stat -c '%u:%a:%h' "$binding")" = "$owner:600:1" ] || exit 1
	size="$(wc -c < "$binding")" || exit 1
	[ "$size" -le 4097 ] || exit 1
	[ "$(cat "$binding")" = "$profile" ] || exit 1
	private="$(wireguard_local_key "$dir/private.key")" || exit 1
	case "&$query&" in
		*'&psk_file=1&'*)
			psk="$(wireguard_local_key "$dir/preshared.key")" || exit 1
			target="$target&presharedkey=$psk"
			;;
	esac
	case "$link" in
		*'#'*) printf 'wireguard://%s@%s#%s\n' "$private" "$target" "${link#*#}" ;;
		*) printf 'wireguard://%s@%s\n' "$private" "$target" ;;
	esac
)

section_links() {
	_sl_link="$(uci -q get "zirgozar.$1.link" 2>/dev/null)" || return 1
	[ -n "$_sl_link" ] || return 1
	_sl_name="$(uci -q get "zirgozar.$1.name" 2>/dev/null)" || _sl_name=""
	case "$_sl_link" in
		wireguard+file://*)
			# This mode is deliberately limited to an explicitly selected,
			# standalone peer. It must not be cached in automatic probes.
			[ "${2:-0}" = 1 ] || return 1
			[ "$(cfg node '')" = "$1" ] || return 1
			case "$(uci -q get "zirgozar.$1.chain_proxy" 2>/dev/null)" in ''|0) ;; *) return 1 ;; esac
			[ "$(uci -q get "zirgozar.$1.warpplus" 2>/dev/null)" != 1 ] || return 1
			_sl_link="$(wireguard_local_link "$_sl_link")" || return 1
			node_extras "$1"
			case "$_sl_link" in
				*'#'*) printf '%s\n' "$_sl_link" ;;
				*) printf '%s#%s\n' "$_sl_link" "$(printf '%s' "$_sl_name" | tr '\r\n\t' '   ')" ;;
			esac
			return 0
			;;
	esac
	case "$_sl_link" in
		vpn://*|amnezia://*)
			_sl_link="$(printf '%s\n' "$_sl_link" | amnezia_resolve)" || return 1
			;;
	esac
	# The node's own settings first; they hold for everything that follows.
	node_extras "$1"
	# Preserve JSON documents verbatim, including embedded Aether commands.
	if printf '%s\n' "$_sl_link" | grep -qE '^[[:space:]]*\{'; then
		if printf '%s\n' "$_sl_link" | grep -q '"aetherCommand"[[:space:]]*:'; then
			printf '#!zgz-x.aether_id=%s\n' "$1"
		fi
		printf '%s\n' "$_sl_link"
		return 0
	fi
	# A whole WireGuard .conf is one document, not a list of links: cutting it
	# into lines and hanging the name on each of them would turn every key in
	# it into something else. The name goes in as the comment the parser
	# reads a name from.
	if printf '%s\n' "$_sl_link" | grep -qi '^[[:space:]]*\[\(interface\|peer\)\]'; then
		[ -z "$_sl_name" ] || printf '# %s\n' "$_sl_name"
		printf '%s\n' "$_sl_link"
		return 0
	fi
	# An OpenVPN profile is a document too. The user name, the password and the
	# pass phrase of its key are settings of the node and not part of the file,
	# so they are put in front of it as comments the parser reads.
	if printf '%s\n' "$_sl_link" | grep -qiE '^[[:space:]]*(client[[:space:]]*$|remote[[:space:]]+[^[:space:]]+|<ca>)'; then
		for _k in user pass keypass; do
			_v="$(uci -q get "zirgozar.$1.ovpn_$_k" 2>/dev/null)" || _v=""
			[ -z "$_v" ] || printf '#!zgz-%s=%s\n' "$_k" "$_v"
		done
		[ -z "$_sl_name" ] || printf '# %s\n' "$_sl_name"
		printf '%s\n' "$_sl_link"
		return 0
	fi
	# A WARP node's account is its own, kept under its section's name.
	case "$_sl_link" in
		warp://*) printf '#!zgz-x.warp_id=%s\n' "$1" ;;
		aether://*) printf '#!zgz-x.aether_id=%s\n' "$1" ;;
	esac
	printf '%s\n' "$_sl_link" | NAME="$_sl_name" LC_ALL=C awk '
		{
			gsub(/[ \t]+[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "\n&")
			n = split($0, lines, "\n")
			for (i = 1; i <= n; i++) {
				l = lines[i]
				gsub(/^[ \t]+|[ \t]+$/, "", l)
				if (l == "") continue
				if (ENVIRON["NAME"] != "" && index(l, "#") == 0)
					l = l "#" ENVIRON["NAME"]
				print l
			}
		}'
	return 0
}

# The records a hand-added node puts into the running, with its own chain
# applied - the chain_proxy, option for option:
#
#   chain_proxy 1, preproxy_node P   this node, dialling out through P
#   chain_proxy 2, to_node L         the landing node: traffic goes through
#                                    this node first and on to L, which is
#                                    where it finally leaves from
#
# Either way the record keeps this node's own address, because that is the
# hop the router actually reaches. A chain naming the node itself, a node
# that is gone, or one Xray cannot speak is ignored rather than guessed at.
balancing_members() {
	# UCI's default separator loses spaces inside subscription references.
	uci -q -d '
' get "zirgozar.$1.balancing_node" 2>/dev/null | sed "s/^'//;s/'$//"
}

node_records() {
	local stored_record
	stored_record="$(uci -q get "zirgozar.$1.record" 2>/dev/null)" || stored_record=''
	_nd_link="$(uci -q get "zirgozar.$1.link" 2>/dev/null)" || _nd_link=""
	case "$_nd_link" in
		wireguard+file://*)
			[ "${3:-0}" != 1 ] && [ "${4:-0}" = 1 ] || return 1
			[ -z "$stored_record" ] || return 1
			[ "$(uci -q get "zirgozar.$1.xray_full_profile" 2>/dev/null)" != 1 ] || return 1
			;;
	esac
	if [ -n "$stored_record" ]; then
		printf '%s\n' "$stored_record" | awk -F'\t' -v label="$(uci -q get "zirgozar.$1.name")" 'BEGIN {OFS="\t"} {if (label!="") $2=label; print}'
		return 0
	fi
	_nd_label="$(uci -q get "zirgozar.$1.name" 2>/dev/null)" || _nd_label="$1"
	if [ "$(uci -q get "zirgozar.$1.xray_full_profile" 2>/dev/null)" = 1 ]; then
		[ "${3:-0}" != 1 ] || return 1
		printf '%s\n' "$_nd_link" | PROFILE_ID="$1" PROFILE_NAME="$_nd_label" \
			PROFILE_INBOUND="$(uci -q get "zirgozar.$1.xray_profile_entry" 2>/dev/null)" ucode "$ZGZ_LIB/zgz-xray-profile" record
		return $?
	fi
	# Composite members must be real outbound nodes. Reject another virtual
	# node before resolving it, including references back to this node.
	case "$_nd_link" in
		balancing://*|shunt://*)
			[ "${3:-0}" = "1" ] && return 1
			;;
	esac
	case "$_nd_link" in
		balancing://*)
			_nd_members="$(balancing_members "$1")" || _nd_members=""
			_nd_first=""
			while IFS= read -r _nd_member; do
				[ -n "$_nd_member" ] || continue
				case "$_nd_member" in
					sub:*) _nd_r="$("$ZGZ_LIB/zgz-nodes" resolve "$_nd_member" 2>/dev/null | head -1)" ;;
					*) _nd_r="$(node_records "$_nd_member" 1 1 2>/dev/null | head -1)" ;;
				esac
				[ -n "$_nd_r" ] || continue
				case "$(printf '%s' "$_nd_r" | cut -f3)" in
					balancing|shunt) continue ;;
				esac
				_nd_first="$_nd_r"
				break
			done <<EOF
$_nd_members
EOF
			[ -n "$_nd_first" ] || return 1
			_nd_host="$(printf '%s' "$_nd_first" | cut -f4)"
			_nd_port="$(printf '%s' "$_nd_first" | cut -f5)"
			printf '%s\t%s\tbalancing\t%s\t%s\t%s\n' \
				"$1" "$_nd_label" "$_nd_host" "$_nd_port" \
				"{\"protocol\":\"loopback\",\"settings\":{\"inboundTag\":\"balance-$1\"}}"
			return 0
			;;
		interface://*)
			_nd_dev="$(uci -q get "zirgozar.$1.iface" 2>/dev/null)" || _nd_dev=""
			case "$_nd_dev" in ''|*[!A-Za-z0-9_.:-]*) return 1 ;; esac
			printf '%s\t%s\tinterface\t\t0\t%s\n' "$1" "$_nd_label" \
				"{\"protocol\":\"freedom\",\"settings\":{},\"streamSettings\":{\"sockopt\":{\"interface\":\"$(json_escape "$_nd_dev")\",\"mark\":${ZGZ_OUT_MARK:-255}}}}"
			return 0
			;;
		shunt://*)
			_nd_r=""
			_nd_default="$(uci -q get "zirgozar.$1.shunt_default" 2>/dev/null)" || _nd_default="_direct"
			case "$_nd_default" in
				_direct) _nd_payload='{"protocol":"freedom","settings":{},"streamSettings":{"sockopt":{"mark":255}}}'; _nd_host=""; _nd_port=0 ;;
				_blackhole) _nd_payload='{"protocol":"blackhole","settings":{}}'; _nd_host=""; _nd_port=0 ;;
				_proxy|_default|'')
					_nd_selected="$(cfg node '')"
					case "$_nd_selected" in ''|"$1") return 1 ;; esac
					case "$_nd_selected" in sub:*) _nd_r="$("$ZGZ_LIB/zgz-nodes" resolve "$_nd_selected" 2>/dev/null | head -1)" ;; *) _nd_r="$(node_records "$_nd_selected" 1 1 2>/dev/null | head -1)" ;; esac
					[ -n "$_nd_r" ] || return 1
					_nd_host="$(printf '%s' "$_nd_r" | cut -f4)"; _nd_port="$(printf '%s' "$_nd_r" | cut -f5)"; _nd_payload="$(printf '%s' "$_nd_r" | cut -f6-)"
					;;
				*)
					case "$_nd_default" in sub:*) _nd_r="$("$ZGZ_LIB/zgz-nodes" resolve "$_nd_default" 2>/dev/null | head -1)" ;; *) _nd_r="$(node_records "$_nd_default" 1 1 2>/dev/null | head -1)" ;; esac
					[ -n "$_nd_r" ] || return 1
					_nd_host="$(printf '%s' "$_nd_r" | cut -f4)"; _nd_port="$(printf '%s' "$_nd_r" | cut -f5)"; _nd_payload="$(printf '%s' "$_nd_r" | cut -f6-)"
					;;
			esac
			if [ -n "$_nd_r" ]; then
				_nd_r="$(printf '%s\n' "$_nd_r" | warp_natives | head -1)"
				[ -n "$_nd_r" ] || return 1
				case "$(printf '%s' "$_nd_r" | cut -f3)" in
					hysteria2|hysteria|tuic|anytls|snell|naive|openconnect|tailscale|ssh|ssplugin|ssr|ssrust|mieru|shadowquic|trusttunnel|openvpn|amneziawg|l2tp|pptp|sstp|ikev2|aether|balancing|shunt|interface) return 1 ;;
				esac
				_nd_host="$(printf '%s' "$_nd_r" | cut -f4)"
				_nd_port="$(printf '%s' "$_nd_r" | cut -f5)"
				_nd_payload="$(printf '%s' "$_nd_r" | cut -f6-)"
			fi
			printf '%s\t%s\tshunt\t%s\t%s\t%s\n' "$1" "$_nd_label" "$_nd_host" "$_nd_port" "$_nd_payload"
			return 0
			;;
	esac
	_nd_recs="$(section_links "$1" "${4:-0}" | LC_ALL=C awk -v LIMIT="${2:-300}" -f "$ZGZ_LIB/zgz-parse" 2>/dev/null)"
	[ -n "$_nd_recs" ] || return 1
	_nd_mode="$(uci -q get "zirgozar.$1.chain_proxy" 2>/dev/null)" || _nd_mode=""
	case "$_nd_mode" in
		1)
			_nd_pre="$(uci -q get "zirgozar.$1.preproxy_node" 2>/dev/null)" || _nd_pre=""
			if [ -n "$_nd_pre" ] && [ "$_nd_pre" != "$1" ] &&
			   uci -q get "zirgozar.$_nd_pre.link" >/dev/null 2>&1; then
				# An OpenVPN node reached through another: OpenVPN is pointed
				# at a SOCKS port of the core's that leaves by that node, so a
				# filter sees only the other node - see zgz-bridge.
				case "$(printf '%s\n' "$_nd_recs" | head -1 | cut -f3)" in
					openvpn)
						printf '%s\n' "$_nd_recs" | sed "s/	{\"type\":\"openvpn\",/	{\"type\":\"openvpn\",\"via\":\"$_nd_pre\",/"
						return 0
						;;
				esac
				# A WARP node reached through another is Xray's own WireGuard
				# outbound: warp-plus cannot be told to dial through anything.
				_nd_nat="$(printf '%s\n' "$_nd_recs" | warp_natives)"
				if [ -n "$_nd_nat" ]; then
					printf '%s\n' "$_nd_nat" | set_dialer "chain-$_nd_pre"
					return 0
				fi
			fi
			;;
		2)
			if [ "${5:-}" = first-hop ]; then
				printf '%s\n' "$_nd_recs"
				return 0
			fi
			_nd_to="$(uci -q get "zirgozar.$1.to_node" 2>/dev/null)" || _nd_to=""
			if [ -n "$_nd_to" ] && [ "$_nd_to" != "$1" ]; then
				_nd_land="$(section_links "$_nd_to" | LC_ALL=C awk -v LIMIT=1 -f "$ZGZ_LIB/zgz-parse" 2>/dev/null | head -1 | warp_natives)"
				_nd_first="$(printf '%s\n' "$_nd_recs" | head -1)"
				case "$(printf '%s' "$_nd_first" | cut -f3)" in
					hysteria2|hysteria|tuic|anytls|snell|naive|openconnect|tailscale|ssh|ssplugin|ssr|ssrust|mieru|shadowquic|trusttunnel|openvpn|amneziawg|l2tp|pptp|sstp|ikev2|aether) _nd_land="" ;;
					# The first hop is reached as chain-<this node>, which for
					# WARP is its WireGuard outbound - when it has one.
					warp) [ -n "$(printf '%s\n' "$_nd_first" | warp_natives)" ] || _nd_land="" ;;
				esac
				case "$(printf '%s' "$_nd_land" | cut -f3)" in
					hysteria2|hysteria|tuic|anytls|snell|naive|openconnect|tailscale|ssh|ssplugin|ssr|ssrust|mieru|shadowquic|trusttunnel|openvpn|amneziawg|l2tp|pptp|sstp|ikev2|aether|'') _nd_land="" ;;
				esac
				if [ -n "$_nd_land" ]; then
					printf '%s\t%s → %s\t%s\t%s\t%s\t%s\n' \
						"$(printf '%s' "$_nd_first" | cut -f1)" \
						"$(printf '%s' "$_nd_first" | cut -f2)" \
						"$(printf '%s' "$_nd_land" | cut -f2)" \
						"$(printf '%s' "$_nd_land" | cut -f3)" \
						"$(printf '%s' "$_nd_first" | cut -f4)" \
						"$(printf '%s' "$_nd_first" | cut -f5)" \
						"$(printf '%s' "$_nd_land" | cut -f6- | set_dialer "chain-$1")"
					return 0
				fi
			fi
			;;
	esac
	printf '%s\n' "$_nd_recs"
	return 0
}

# ------------------------------------------------------------ kernel modules
#
# Kernel modules come from one package source of their own, kmods, made for
# this router's kernel only. Some third-party install scripts rewrite the
# package list without it, and from then on no kernel module installs at all:
# not OpenVPN's, not PPTP's MPPE, not L2TP's - only "required by: …[kmod-…]"
# from the package manager, which tells nobody what is wrong.

# Active APK repositories only: comments and disabled lines are not feeds.
apk_repositories() {
	local root="${ZGZ_APK_ROOT:-/etc/apk}" file
	for file in "$root/repositories" "$root"/repositories.d/*.list; do
		[ ! -r "$file" ] || cat "$file"
	done | awk '!/^[[:space:]]*#/ { for (i=1; i<=NF; i++) { if ($i ~ /^#/) break; if ($i ~ /^https?:\/\//) print $i } }'
	return 0
}

kernel_feed_dir() {
	local version rest
	version="$(apk list -I kernel 2>/dev/null | sed -n 's/^kernel-\([^ ]*\) .*/\1/p' | head -1)"
	case "$version" in *~*-r*) : ;; *) return 1 ;; esac
	rest="${version#*~}"
	printf '%s-%s-%s\n' "${version%%~*}" "${rest##*-r}" "${rest%-r*}"
}

kmods_feed() {
	local dir release target path base
	dir="$(kernel_feed_dir)" || return 1
	release="$(sed -n "s/^DISTRIB_RELEASE='\(.*\)'/\1/p" "${ZGZ_RELEASE_FILE:-/etc/openwrt_release}")"
	target="$(sed -n "s/^DISTRIB_TARGET='\(.*\)'/\1/p" "${ZGZ_RELEASE_FILE:-/etc/openwrt_release}")"
	case "$release/$target/$dir" in *[!A-Za-z0-9._~/-]*) return 1 ;; esac
	[ -n "$release" ] && [ -n "$target" ] && [ -n "$dir" ] || return 1
	case "$release" in SNAPSHOT) path="/snapshots/targets/$target" ;; *) path="/releases/$release/targets/$target" ;; esac
	base="$(apk_repositories | awk -v end="$path/packages/packages.adb" 'length($0)>=length(end) && substr($0,length($0)-length(end)+1)==end { print substr($0,1,length($0)-length(end)); exit }')"
	printf '%s%s/kmods/%s/packages.adb\n' "${base:-https://downloads.openwrt.org}" "$path" "$dir"
}

ensure_kmods_feed() {
	local dir target candidate index root http code=0
	command -v apk >/dev/null 2>&1 || return 0
	dir="$(kernel_feed_dir)" || { say_message "The installed kernel identity could not be read. Package sources were left unchanged."; return 1; }
	target="$(sed -n "s/^DISTRIB_TARGET='\(.*\)'/\1/p" "${ZGZ_RELEASE_FILE:-/etc/openwrt_release}")"
	if apk_repositories | awk -v suffix="/targets/$target/kmods/$dir/packages.adb" 'length($0)>=length(suffix) && substr($0,length($0)-length(suffix)+1)==suffix { found=1 } END { exit !found }'; then
		return 0
	fi
	candidate="$(kmods_feed)" || { say_message "The matching kernel repository could not be determined. Package sources were left unchanged."; return 1; }
	index="$ZGZ_RUN/kmods-index.$$"
	# GET follows redirects and verifies an actual signed index, not just HEAD.
	# Preserve an explicitly configured HTTP mirror, but never downgrade HTTPS.
	case "$candidate" in
		https://*) set -- --proto '=https' --proto-redir '=https' --tlsv1.2 ;;
		http://*) set -- --proto '=http,https' --proto-redir '=http,https' --tlsv1.2 ;;
		*) return 1 ;;
	esac
	http="$(curl -q -fsSL "$@" --connect-timeout 8 --max-time 30 --retry 1 -w '%{http_code}' -o "$index" "$candidate" 2>"$ZGZ_RUN/kmods-fetch.log")" || code=$?
	case "$candidate:$code:$http" in
		https://downloads.openwrt.org/*:6:*|https://downloads.openwrt.org/*:7:*|https://downloads.openwrt.org/*:28:*|https://downloads.openwrt.org/*:22:5??|https://downloads.openwrt.org/*:22:404)
			code=0
			http="$(curl -q --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --connect-timeout 8 --max-time 30 --retry 1 -w '%{http_code}' -o "$index" "https://mirror-03.infra.openwrt.org/${candidate#https://downloads.openwrt.org/}" 2>>"$ZGZ_RUN/kmods-fetch.log")" || code=$?
			;;
	esac
	if [ "$code" != 0 ]; then
		rm -f "$index"
		warn "kernel repository fetch failed (curl $code, HTTP $http): $candidate"
		case "$code" in
			6) say_message "The kernel repository hostname could not be resolved. Check router DNS." ;;
			60|77) say_message "The kernel repository certificate could not be verified. Check CA certificates and the router clock." ;;
			22) say_message "The matching kernel repository returned an HTTP error. Firmware incompatibility has not been established. See Runtime Logs." ;;
			*) say_message "The matching kernel repository could not be downloaded. Check connectivity and Runtime Logs." ;;
		esac
		return 1
	fi
	if ! bounded 30 apk verify "$index" >>"$ZGZ_RUN/kmods-fetch.log" 2>&1; then
		rm -f "$index"
		say_message "The kernel repository signature could not be verified. Package sources were left unchanged."
		return 1
	fi
	rm -f "$index"
	root="${ZGZ_APK_ROOT:-/etc/apk}"
	mkdir -p "$root/repositories.d" || return 1
	printf '%s\n' "$candidate" > "$root/repositories.d/zirgozar-kmods.list.new" && \
		mv -f "$root/repositories.d/zirgozar-kmods.list.new" "$root/repositories.d/zirgozar-kmods.list" || return 1
	log "added verified matching kernel repository: $candidate"
	return 0
}

# Called with the package lock held and fresh indexes. apk replaces the
# provider in one transaction; opkg needs all downloads before the old DNS
# service is removed. Keep an offline rollback package and the user's config.
install_dnsmasq_full() (
	manager="$1"
	keep="$(mktemp -d "$ZGZ_RUN/dnsmasq-replace.XXXXXX")" || exit 1
	config_root="${ZGZ_DNSMASQ_CONFIG_ROOT:-/etc}"
	for file in config/dhcp dnsmasq.conf ethers; do
		[ ! -f "$config_root/$file" ] || { mkdir -p "$keep/config/$(dirname "$file")"; cp -p "$config_root/$file" "$keep/config/$file"; }
	done
	rc=0
	case "$manager" in
		apk) pkg_network apk add dnsmasq-full || rc=$? ;;
		opkg)
			mkdir -p "$keep/cache"
			pkg_network opkg --cache "$keep/cache" install --download-only dnsmasq-full || exit 1
			if opkg list-installed dnsmasq 2>/dev/null | grep -q '^dnsmasq '; then
				(cd "$keep/cache" && pkg_network opkg download dnsmasq) || exit 1
				old=""
				for package in "$keep/cache"/dnsmasq_*.ipk; do [ ! -s "$package" ] || old="$package"; done
				[ -n "$old" ] || exit 1
				# Existing Zirgozar versions depend on the virtual dnsmasq
				# provider. Keep them installed during this offline replacement.
				bounded 60 opkg --force-depends remove dnsmasq || exit 1
			fi
			pkg_network opkg --cache "$keep/cache" install dnsmasq-full || rc=$?
			if [ "$rc" != 0 ] && [ -n "${old:-}" ]; then
				bounded 60 opkg install "$old" || warn "Could not restore dnsmasq; rollback package is in $keep/cache"
			fi
			;;
		*) exit 1 ;;
	esac
	for file in config/dhcp dnsmasq.conf ethers; do
		[ ! -f "$keep/config/$file" ] || cp -p "$keep/config/$file" "$config_root/$file"
	done
	# Package scripts may restart the main resolver with their defaults.
	bounded 30 /etc/init.d/dnsmasq restart >/dev/null 2>&1 || rc=1
	if [ "$(cfg_bool enabled 0)" = 1 ] && [ -x "$ZGZ_LIB/zgz-dns" ]; then
		"$ZGZ_LIB/zgz-dns" up >/dev/null 2>&1 || rc=1
	fi
	[ "$rc" = 0 ]
)

# One package transaction across all entry points, including direct CLI calls.
pkg_lock() {
	local lock="$ZGZ_RUN/package.lock" pid
	if ! mkdir "$lock" 2>/dev/null; then
		if mkdir "$lock.reap" 2>/dev/null; then
			pid="$(cat "$lock/pid" 2>/dev/null)" || pid=
			case "$pid" in '')
				if [ -n "$(find "$lock" -maxdepth 0 -mmin +2 2>/dev/null)" ]; then rmdir "$lock" 2>/dev/null || true; fi ;;
				*[!0-9]*) : ;; *)
				if ! kill -0 "$pid" 2>/dev/null; then rm -f "$lock/pid" "$lock/mirror"; rmdir "$lock" 2>/dev/null || true; fi ;;
			esac
			rmdir "$lock.reap" 2>/dev/null || true
		fi
		mkdir "$lock" 2>/dev/null || { echo "Another package operation is still running." >&2; return 1; }
	fi
	printf '%s\n' "$$" > "$lock/pid"
	ZGZ_PACKAGE_LOCKED=1
	ZGZ_FEED_STATE="$lock/mirror"
	return 0
}

pkg_unlock() {
	if [ "${ZGZ_PACKAGE_LOCKED:-0}" = 1 ] && [ "$(cat "$ZGZ_RUN/package.lock/pid" 2>/dev/null)" = "$$" ]; then
		rm -f "$ZGZ_RUN/package.lock/pid" "$ZGZ_RUN/package.lock/mirror"
		rmdir "$ZGZ_RUN/package.lock" 2>/dev/null || true
	fi
	return 0
}

pkg_failure() {
	local file="$1" operation="${2:-}" status="${3:-}" message details
	if grep -qiE 'no space left|not enough space|insufficient space' "$file"; then
		message='Package installation ran out of storage. Free space and try again.'
	elif grep -qiE 'read.only file system' "$file"; then
		message='Router storage is read-only. Package installation cannot continue.'
	elif grep -qiE 'certificate|SSL.*error|TLS.*error' "$file"; then
		message='Package HTTPS verification failed. Check CA certificates and the router clock.'
	elif grep -qiE 'resolve|DNS|name resolution' "$file"; then
		message='Package repository DNS lookup failed. Check router DNS.'
	elif grep -qiE 'signature|untrusted|BAD signature' "$file"; then
		message='Package signature verification failed. Check the repository and its trusted signing keys.'
	elif grep -qi 'kmod' "$file" && grep -qiE '404|not found|no such package|cannot satisfy' "$file"; then
		message='Required kernel modules are unavailable. Use the repository matching this firmware and its exact kernel ABI, or a matching firmware image with these modules included. See Runtime Logs.'
	elif grep -qiE '(send request|connect|wget|fetch).*(operation not permitted|permission denied)' "$file"; then
		message='Package repository access was blocked. Check router routing and firewall settings.'
	elif grep -qiE 'timed? out|timeout|connection|network unreachable|temporary error' "$file"; then
		message='Package repositories could not be reached. Check connectivity and try again.'
	elif grep -qiE '404|not found|no such package|cannot satisfy|incompatible|conflict|breaks:' "$file"; then
		message='Required packages are unavailable or incompatible in the current repositories. See the installation log; a firmware change may not be necessary.'
	else
		message='The package operation failed. See the installation log for the original error.'
	fi
	if [ -n "${ZGZ_PACKAGE_ERROR_FILE:-}" ]; then
		(umask 077; printf '%s\n' "$message" > "$ZGZ_PACKAGE_ERROR_FILE")
	else
		say_message "$message"
	fi
	warn "$message Log: $file"
	[ -z "$operation" ] || warn "packages: $operation failed (exit $status)"
	# The package manager may list healthy feeds after the failing request.
	details="$(grep -iE 'error|warning|failed|denied|not permitted|not found|cannot|unable|signature|untrusted|read.only|no space|timed? out|timeout|404' "$file" 2>/dev/null | tail -n 30)"
	[ -n "$details" ] || details="$(tail -n 8 "$file" 2>/dev/null || true)"
	printf '%s\n' "$details" | while IFS= read -r detail; do
		[ -z "$detail" ] || warn "packages: $detail"
	done
	return 0
}

pkg_exec() {
	bounded "${ZGZ_PACKAGE_REFRESH_TIMEOUT:-180}" "$@"
}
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

pkg_refresh() {
	local manager="$1" file="$2" attempt status partial="${3:-}"
	for attempt in 1 2; do
		if pkg_network "$manager" update >>"$file" 2>&1; then return 0; else status=$?; fi
		# A missing optional feed must not block signed packages from healthy
		# feeds. Only the dependency installer opts in; core updates stay strict.
		if [ "$manager" = apk ] && [ "$partial" = partial ] &&
		   grep -qE '[1-9][0-9]* unavailable, 0 stale;' "$file" &&
		   grep -qE '[1-9][0-9]* distinct packages available' "$file" &&
		   ! grep -qiE 'signature|untrusted|certificate|checksum|hash mismatch|BAD archive|BAD data|SSL.*error|TLS.*error' "$file"; then
			warn "Some package indexes are unavailable; trying required packages from the available signed indexes."
			return 0
		fi
		if grep -qiE 'signature|untrusted|certificate|checksum|hash mismatch|BAD archive|BAD data|SSL.*error|TLS.*error' "$file"; then break; fi
		[ "$attempt" = 1 ] && grep -qiE 'timed? out|timeout|connection|temporary error|name resolution|DNS|resolve' "$file" || break
		sleep 1
	done
	pkg_failure "$file" "$manager update" "$status"
	return 1
}

# Require the reviewed SSTP TLS implementation.
sstp_secure_version() {
	# BusyBox ash supports local variables.
	# shellcheck disable=SC3043
	local _version
	_version="$(sstpc --version 2>/dev/null)" || return 1
	printf '%s\n' "$_version" | awk '
		$1 == "sstp-client" && $2 == "version" &&
		NF == 3 && $3 ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ {
			split($3, v, ".")
			if (v[1]+0 > 1 ||
			    (v[1]+0 == 1 && (v[2]+0 > 0 ||
			     (v[2]+0 == 0 && v[3]+0 >= 22))))
				ok = 1
		}
		$0 == "Zirgozar TLS policy: 1" { policy = 1 }
		END { exit !(ok && policy) }
	'
}
