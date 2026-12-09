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
ZGZ_BEST="$ZGZ_ETC/best.json"
ZGZ_BEST_META="$ZGZ_ETC/best.meta"
ZGZ_NODE_CACHE="$ZGZ_ETC/nodes.cache"
ZGZ_CONFIG_JSON="${ZGZ_CONFIG_JSON:-/var/etc/zirgozar.json}"
ZGZ_BRIDGE_JSON="${ZGZ_BRIDGE_JSON:-/var/etc/zirgozar-bridge.json}"
ZGZ_VERSION_FILE="$ZGZ_ETC/version"

mkdir -p "$ZGZ_RUN" "$ZGZ_ETC" 2>/dev/null || true

# The addresses Iran's resolvers hand out for a blocked name instead of its
# real one. A phone or a laptop that looked a name up while the tunnel was off
# keeps that answer for a while after it is switched on, and the address sits
# inside 10.0.0.0/8, which the firewall treats as this network and leaves
# alone - so the site stays dead until the device forgets it. Connections to
# these go to an inbound of their own instead, which replaces the address with
# the name found in the connection and sends it on like anything else.
ZGZ_POISON_V4="10.10.34.0/24"
poison_port() {
	echo $(( $(cfg_port tproxy_port 1082) + 2 ))
	return 0
}

# Under TCP Proxy Way REDIRECT, TCP has a port of its own beside every TPROXY
# port: the filtering addresses' beside poison_port,
# and an Access Control rule's beside the port of its node.
tcp_redirect() {
	[ "$(cfg tcp_proxy_way redirect)" = "redirect" ]
}

poison_redir_port() {
	echo $(( $(cfg_port redir_port 1085) + 1 ))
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
	processes="$(pgrep -f "run -c(onfig)? $ZGZ_CONFIG_JSON" | tr '\n' ',')"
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

# A portable age test for cache files. BusyBox find commonly lacks -mmin;
# stat -c %Y and date +%s are available on supported OpenWrt images. Invalid
# timestamps, unreadable files and backwards clock changes fail as "not old".
file_age_gte() {
	local _fa_path="$1" _fa_limit="$2" _fa_now _fa_mtime
	case "$_fa_limit" in ''|*[!0-9]*) return 1 ;; esac
	_fa_now="$(date +%s 2>/dev/null)" || return 1
	_fa_mtime="$(stat -c %Y "$_fa_path" 2>/dev/null)" || return 1
	case "$_fa_now:$_fa_mtime" in *[!0-9:]*) return 1 ;; esac
	awk -v now="$_fa_now" -v then="$_fa_mtime" -v age="$_fa_limit" \
		'BEGIN { exit !(now >= then && now - then >= age) }'
}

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
	# A port is one number however it was typed: 010810 is 10810. The shell's
	# arithmetic would read the leading zero as octal and JSON does not allow
	# one at all, so every reader of a listener port gets the canonical form
	# from here. A value that is not all digits is passed on unchanged (the
	# caller's valid_port refuses it).
	case "$1" in
		tproxy_port|redir_port|dns_port|dnsmasq_port|api_port|node_socks_port|node_http_port|bridge_port|aether_upstream_port|aether_aux_port|aether_tor_port|aether_psiphon_port|remote_dns_tls_port)
			case "$_v" in
				0?*) case "$_v" in *[!0-9]*) : ;; *) _v="$(port_num "$_v")" ;; esac ;;
			esac ;;
	esac
	echo "$_v"
	return 0
}

cfg_bool() {
	case "$(cfg "$1" "$2")" in
		1|on|true|yes|enabled) echo 1 ;;
		*) echo 0 ;;
	esac
	return 0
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
# A router that already has a core - the xray-core package, which another program
# and other front-ends pull in - should use it rather than a second copy of
# the same thing sitting in flash. So try what is installed first and fall
# back to the copy this package carries.
#
# The choice is made by asking, not by comparing version numbers: with a
# configuration to hand, each candidate is offered it and the first that
# accepts wins. An older core that cannot read a modern REALITY or xhttp
# stanza is exactly what a version check would wave through, and it would
# then fail at the only moment that matters.
# patterniha's build - see zgz-cores - is one more Xray among them, offered
# every configuration like the others.
xray_paths() {
	echo "$ZGZ_OWN_DIR/xray /usr/bin/xray /usr/local/bin/xray $(core_dir)/xray-patterniha"
	return 0
}

# The Xray the settings insist on: the path on the Update page, or
# patterniha's build when the Active core names it - and then whichever is
# newest only if it is not there.
xray_preferred() {
	_xp="$(cfg core_xray '')"
	if [ -z "$_xp" ] && [ "$(cfg core_engine xray)" = "xray-patterniha" ]; then
		_xp="$(core_dir)/xray-patterniha"
	fi
	echo "$_xp"
	return 0
}

find_xray() {
	_cfg="$1"
	_pref="$(xray_preferred)"
	_xpool="$_pref $(xray_by_version)"
	if [ -s "$_cfg" ] && grep -q '"tag"[[:space:]]*:[[:space:]]*"aether-entry"' "$_cfg"; then
		_xpool="$(core_dir)/xray-patterniha"
		if [ ! -x "$_xpool" ]; then
			say_message 'Aether entry settings require Xray-patterniha. Install it on the App Update page.'
			warn 'Aether entry settings require Xray-patterniha. Install it on the App Update page.'
			return 1
		fi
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
		if [ -n "$_cfg" ]; then
			if [ -n "$_geo" ]; then
				_xok=0; XRAY_LOCATION_ASSET="$_geo" "$_x" run -test -config "$_cfg" >"$_xerr" 2>&1 || _xok=$?
			else
				_xok=0; "$_x" run -test -config "$_cfg" >"$_xerr" 2>&1 || _xok=$?
			fi
			if [ "$_xok" != 0 ]; then
				if [ "$_xlog" != /dev/null ]; then
					printf '%s:\n' "$_x" >> "$_xlog"
					cat "$_xerr" >> "$_xlog"
				fi
				continue
			fi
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
# that a node Xray cannot speak at all (AmneziaWG, hysteria2, tuic)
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
	_we="$(core_engine)"
	if bridge_is_aether && [ -z "$(aether_via)" ] &&
	   { [ -n "$(aether_entry_setting fm)" ] || [ -n "$(aether_entry_setting dialMode)" ]; }; then
		echo xray; return 0
	fi
	if [ "$_we" = "xray" ] && [ -s "$ZGZ_ETC/bridge.json" ] && ! bridge_is_warp && ! bridge_is_ovpn && ! bridge_is_aether && ! bridge_is_l2tp && ! bridge_is_ppp && ! bridge_is_ikev2 && ! bridge_is_own &&
	   [ -x "$(engine_singbox_path)" ]; then
		_we=singbox
	fi
	# A subscription can name the core for its nodes, by protocol: Xray only
	# for what Xray speaks, sing-box when there is one, the official
	# hysteria client for its hysteria2 nodes beside Xray.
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
	# WARP over MASQUE is Xray's alone: sing-box has no such outbound.
	if [ "$_we" = "singbox" ] && grep -q '"protocol":"masque"' "$ZGZ_BEST" 2>/dev/null; then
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
		ssr|ssrust|mieru|shadowquic|trusttunnel) return 0 ;;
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
	_av_id="$(bridge_id)" || return 1
	_av_via="$(uci -q get "zirgozar.$_av_id.aether_exit_node" 2>/dev/null)" || _av_via=""
	[ -n "$_av_via" ] && [ "$_av_via" != "_direct" ] || return 1
	case "$_av_via" in *[!A-Za-z0-9_]*) return 1 ;; esac
	echo "$_av_via"
}

# One top-level member of a JSON object file, read by an actual scanner and not
# by a pattern. The old one-line sed took the last "key":"..." that appeared
# anywhere on the line, so a repeated key, a nested object, a different spacing
# or a value holding a quote could all change the answer. This one walks the
# object: only a member of the outermost object counts, a key must match whole,
# the last repeat wins (as in every JSON parser), and a document that does not
# parse as an object gives nothing at all. A nested value is walked too (its
# brackets must match, its commas and colons must be where JSON puts them and
# its depth is bounded) but is reported only as <nested>. A string is printed
# as plain text that is safe for a shell `case`: it never holds a raw control
# byte, and it never holds text that looks like an escape unless it IS one that
# was kept - a backslash that came from "\\" is written as \u005c when what
# follows would otherwise read as an escape (\n, \u0061 ...), so two different
# values can never print the same. Any other value is printed as its bare text -
# true, 7 - so that it can never be mistaken for a valid word; null and a
# missing key give nothing.
# Limits, for a router with little memory: a file over 256 KiB is not read, and
# nesting deeper than 64 is refused. LC_ALL=C makes gawk, mawk and BusyBox awk
# all count bytes, never multi-byte characters.
json_top_value() {
	local _jt_size _jt_dec=0
	[ -r "$1" ] || return 0
	case "$2" in ''|*[!A-Za-z0-9_]*) return 0 ;; esac
	# Third argument: "text" asks for the value as RFC 8259 defines it (see
	# json_top_text below). Anything else keeps the shell-safe form.
	case "${3:-}" in '') : ;; text) _jt_dec=1 ;; *) return 0 ;; esac
	_jt_size="$(wc -c < "$1" 2>/dev/null | tr -d ' \t')"
	case "$_jt_size" in ''|*[!0-9]*) return 0 ;; esac
	[ "$_jt_size" -le 262144 ] || return 0
	LC_ALL=C awk -v key="$2" -v dec="$_jt_dec" '
	function skipws() { while (i <= n && substr(buf, i, 1) ~ /[ \t\r\n]/) i++ }
	# A string, with JSON escapes checked. \u is decoded only where it cannot
	# become a control byte, so a mode can never be smuggled in as \u0000.
	# Raw control characters are not allowed inside a JSON string, and neither
	# is an escape JSON does not define: either one makes the document invalid.
	function readstr(   s, c, e, h, j, v, d, nx) {
		s = ""; i++
		while (i <= n) {
			c = substr(buf, i, 1)
			if (c == "\\") {
				e = substr(buf, i + 1, 1)
				if (e == "\\") {
					# A real backslash. If the text after it would read as an
					# escape, it is written as its own escape so that the
					# result cannot be confused with one.
					nx = substr(buf, i + 2, 5)
					if (nx ~ /^u[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/ || substr(nx, 1, 1) ~ /^[nrtbf]$/) s = s "\\u005c"
					else s = s "\\"
					i += 2; continue
				}
				if (e == "\"" || e == "/") { s = s e; i += 2; continue }
				if (e == "n" || e == "r" || e == "t" || e == "b" || e == "f") { s = s c e; i += 2; continue }
				if (e == "u") {
					h = substr(buf, i + 2, 4)
					if (length(h) != 4 || h !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) { bad = 1; return s }
					v = 0
					for (j = 1; j <= 4; j++) {
						d = tolower(substr(h, j, 1))
						v = v * 16 + (d ~ /^[0-9]$/ ? d + 0 : index("abcdef", d) + 9)
					}
					# Decode a printable ASCII rune, except the two that are JSON
					# syntax: \u0022 and \u005c stay as their escape text, so a
					# value can never grow an unescaped quote or backslash. Control
					# runes, DEL, high bytes and lone surrogates stay literal too:
					# they are valid JSON but not a mode, and must not become raw
					# bytes that a later reader could interpret differently.
					if (v >= 32 && v < 127 && v != 34 && v != 92) s = s sprintf("%c", v)
					else s = s c e h
					i += 6
					continue
				}
				bad = 1; return s
			}
			if (c == "\"") { i++; return s }
			# A JSON string may not hold a raw control character. A line feed
			# was the one that could hide a mode; every control rune is refused
			# here, so the answer cannot depend on which of them came first.
			if (index(CTRL, c)) { bad = 1; return s }
			# DEL is legal JSON but is a control byte all the same: it is
			# written as the escape it stands for, never passed on raw.
			if (c == DEL) { s = s "\\u007f"; i++; continue }
			s = s c; i++
		}
		bad = 1
		return s
	}
	# ---- decoded text (json_top_text) -------------------------------------
	# One pass, one decision per escape, so text that merely looks like an
	# escape (a backslash that was written \\\\, followed by u0041) is never decoded
	# twice. \uXXXX becomes UTF-8 bytes, a valid surrogate pair becomes one
	# 4-byte character, and a lone surrogate becomes U+FFFD (RFC 8259 allows
	# the syntax; no text can be built from half a pair). \u0000 is refused: a
	# shell variable cannot hold a NUL byte, and a value that silently ended
	# at it would be a different value. Raw bytes of the input are passed
	# through unchanged; the document is not checked to be valid UTF-8.
	function hex4(h,   j, v, d) {
		if (length(h) != 4 || h !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) return -1
		v = 0
		for (j = 1; j <= 4; j++) {
			d = tolower(substr(h, j, 1))
			v = v * 16 + (d ~ /^[0-9]$/ ? d + 0 : index("abcdef", d) + 9)
		}
		return v
	}
	function utf8(v) {
		if (v < 128) return sprintf("%c", v)
		if (v < 2048) return sprintf("%c%c", 192 + int(v / 64), 128 + v % 64)
		if (v < 65536) return sprintf("%c%c%c", 224 + int(v / 4096), 128 + int(v / 64) % 64, 128 + v % 64)
		return sprintf("%c%c%c%c", 240 + int(v / 262144), 128 + int(v / 4096) % 64, 128 + int(v / 64) % 64, 128 + v % 64)
	}
	function readstr_dec(   s, c, e, v, lo) {
		s = ""; i++
		while (i <= n) {
			c = substr(buf, i, 1)
			if (c == "\\") {
				e = substr(buf, i + 1, 1)
				if (e == "\\" || e == "\"" || e == "/") { s = s e; i += 2; continue }
				if (e == "b") { s = s sprintf("%c", 8); i += 2; continue }
				if (e == "f") { s = s sprintf("%c", 12); i += 2; continue }
				if (e == "n") { s = s sprintf("%c", 10); i += 2; continue }
				if (e == "r") { s = s sprintf("%c", 13); i += 2; continue }
				if (e == "t") { s = s sprintf("%c", 9); i += 2; continue }
				if (e == "u") {
					v = hex4(substr(buf, i + 2, 4))
					if (v < 0) { bad = 1; return s }
					i += 6
					if (v >= 55296 && v <= 56319) {
						lo = -1
						if (substr(buf, i, 2) == "\\u") lo = hex4(substr(buf, i + 2, 4))
						if (lo >= 56320 && lo <= 57343) { v = 65536 + (v - 55296) * 1024 + (lo - 56320); i += 6 }
						else v = 65533
					} else if (v >= 56320 && v <= 57343) v = 65533
					if (v == 0) { bad = 1; return s }
					s = s utf8(v)
					continue
				}
				bad = 1; return s
			}
			if (c == "\"") { i++; return s }
			if (index(CTRL, c)) { bad = 1; return s }
			s = s c; i++
		}
		bad = 1
		return s
	}
	# A bare JSON value. Anything else - an unquoted word, a broken number -
	# is not JSON, and the whole document is refused below.
	function literalok(s) {
		return s ~ /^(true|false|null|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?)$/
	}
	function readbare(   s) {
		s = ""
		while (i <= n && substr(buf, i, 1) !~ /[],} \t\r\n]/) { s = s substr(buf, i, 1); i++ }
		if (s == "" || !literalok(s)) bad = 1
		return s
	}
	# An object or an array, walked to its end. st is what the next token must
	# be: V a value, O a value or the close of an array, E a key or the close of
	# an object, K a key, C a colon, A a comma or the close that matches the
	# innermost open bracket (kept in stk, one letter per level).
	function readnested(   c, d, stk, st, t) {
		d = 0; stk = ""; st = "V"
		while (1) {
			skipws()
			if (i > n) { bad = 1; return "" }
			c = substr(buf, i, 1)
			if (st == "V" || st == "O") {
				if (st == "O" && c == "]") { i++; d--; stk = substr(stk, 1, d); if (d == 0) return "<nested>"; st = "A"; continue }
				if (c == "{" || c == "[") {
					if (d >= 64) { bad = 1; return "" }
					# BusyBox awk 1.30 parses `variable (` as a function call,
					# even with whitespace. Keep concatenations unambiguous.
					if (c == "{") stk = stk "o"; else stk = stk "a"
					d++; i++
					st = (c == "{") ? "E" : "O"
					continue
				}
				if (c == "\"") { readstr(); if (bad) return ""; st = "A"; continue }
				readbare(); if (bad) return ""
				st = "A"
			} else if (st == "E" || st == "K") {
				if (st == "E" && c == "}") { i++; d--; stk = substr(stk, 1, d); if (d == 0) return "<nested>"; st = "A"; continue }
				if (c != "\"") { bad = 1; return "" }
				readstr(); if (bad) return ""
				st = "C"
			} else if (st == "C") {
				if (c != ":") { bad = 1; return "" }
				i++; st = "V"
			} else {
				t = substr(stk, d, 1)
				if (c == ",") { i++; st = (t == "o") ? "K" : "V"; continue }
				if ((c == "}" && t == "o") || (c == "]" && t == "a")) { i++; d--; stk = substr(stk, 1, d); if (d == 0) return "<nested>"; continue }
				bad = 1; return ""
			}
		}
	}
	function readvalue(   c) {
		skipws(); c = substr(buf, i, 1)
		if (c == "\"") { kind = "s"; return (dec == 1) ? readstr_dec() : readstr() }
		if (c == "{" || c == "[") { kind = "n"; return readnested() }
		kind = "x"
		return readbare()
	}
	# Lines are joined with the newline that separated them: dropping it hid a
	# raw newline inside a string, which is not JSON.
	{
		# Do not concatenate a variable directly with a parenthesized
		# expression: old BusyBox awk misreads that as a function call.
		if (NR > 1) buf = buf "\n"
		buf = buf $0
	}
	END {
		CTRL = ""
		for (j = 1; j < 32; j++) CTRL = CTRL sprintf("%c", j)
		DEL = sprintf("%c", 127)
		n = length(buf); i = 1; bad = 0; closed = 0
		skipws()
		if (substr(buf, i, 1) != "{") exit
		i++
		skipws()
		if (substr(buf, i, 1) == "}") { i++; closed = 1 }
		while (i <= n && !bad && !closed) {
			if (substr(buf, i, 1) != "\"") { bad = 1; break }
			k = readstr(); skipws()
			if (bad || substr(buf, i, 1) != ":") { bad = 1; break }
			i++; v = readvalue()
			if (bad) break
			if (k == key) { val = v; vk = kind; hit = 1 }
			skipws()
			c = substr(buf, i, 1)
			# A member is followed by exactly one comma and another member,
			# or by the closing brace. A missing comma, a trailing comma and
			# any other text all make the whole document unusable.
			if (c == ",") {
				i++; skipws()
				if (substr(buf, i, 1) == "}" || i > n) { bad = 1; break }
				continue
			}
			if (c == "}") { i++; closed = 1; break }
			bad = 1
		}
		# Nothing may follow the object: a second document, a comment, or
		# anything else means this was not one JSON object.
		skipws()
		if (i <= n) bad = 1
		if (bad || !closed || !hit || (vk == "x" && val == "null")) exit
		print val
	}' "$1" 2>/dev/null
	return 0
}
# The value of a top-level string member as the text JSON says it is: every
# escape RFC 8259 defines is decoded in a single pass (\" \\ \/ \b \f \n \r \t
# and \uXXXX, with surrogate pairs joined into one UTF-8 character), so
# "\u0627\u0644" prints the two Persian letters and "\\u0041" prints the six
# characters \u0041. json_top_value stays the reader for anything a shell
# `case` will look at, because it never turns an escape into a quote, a
# backslash or a control byte. Scope, stated plainly: this is a reader for
# one member of a document that this project writes or reads settings from,
# not a general JSON library - member names are limited to letters, digits
# and _ (a different name is refused, not misread), the document must be one
# object of at most 256 KiB, and a value holding \u0000 gives nothing.
json_top_text() {
	json_top_value "$1" "$2" text
}
# The same strict reading for a document that is held in a variable and not in
# a file (a node record's payload): json_text_value TEXT KEY. The text is
# written to a private temporary file and read by json_top_value, so a
# record is never read by a pattern of its own.
json_text_value() {
	local _jx_f _jx_v
	case "$2" in ''|*[!A-Za-z0-9_]*) return 0 ;; esac
	_jx_f="${ZGZ_RUN:-/tmp}/jtext.$$.$(date +%s 2>/dev/null || echo 0)"
	( umask 077; set -C; printf '%s\n' "$1" > "$_jx_f" ) 2>/dev/null || { rm -f "$_jx_f"; return 0; }
	_jx_v="$(json_top_value "$_jx_f" "$2")"
	rm -f "$_jx_f"
	[ -z "$_jx_v" ] || printf '%s\n' "$_jx_v"
	return 0
}

# One field of the selected Aether config, straight from bridge.json. Only a
# plain field name is taken, so a name can never turn into a pattern.
aether_field() {
	local _af_name="$1"
	case "$_af_name" in ''|*[!A-Za-z0-9_]*) return 0 ;; esac
	json_top_value "$ZGZ_ETC/bridge.json" "$_af_name"
	return 0
}

# The account identifier of the selected config, read by the same strict
# scanner as every other field. It used to be taken by a one-line sed that kept
# the last "id":"..." anywhere on the line - a nested object holding an "id" of
# its own could win - so the helper, the core and the scan could name different
# accounts. A value that is not a plain identifier is refused (status 1).
bridge_id() {
	local _bi_id
	_bi_id="$(json_top_value "$ZGZ_ETC/bridge.json" id)"
	case "$_bi_id" in ''|*[!A-Za-z0-9_]*) return 1 ;; esac
	printf '%s\n' "$_bi_id"
	return 0
}

# The port and http_port of every `config socks` section, one number per line.
# `uci show` writes a section as zirgozar.<name>=socks (a named one) or
# zirgozar.@socks[N]=socks (an anonymous one) and its options as
# zirgozar.<name>.port='1080'; the type is read from the section line, so any
# name works. The sed this replaces expected the name to start with "socks"
# after one stray character, which no real `uci show` ever printed, so the
# SOCKS ports were never in any clash check.
router_socks_ports() {
	uci -q show zirgozar 2>/dev/null | LC_ALL=C awk '
		BEGIN { q = sprintf("%c", 39) }
		{
			eq = index($0, "=")
			if (!eq) next
			key = substr($0, 1, eq - 1); val = substr($0, eq + 1)
			if (substr(val, 1, 1) == q) val = substr(val, 2)
			if (substr(val, length(val), 1) == q) val = substr(val, 1, length(val) - 1)
			n = split(key, a, ".")
			if (a[1] != "zirgozar") next
			if (n == 2) { if (val == "socks") sec[a[2]] = 1; next }
			if (n == 3 && (a[3] == "port" || a[3] == "http_port") && (a[2] in sec) && val ~ /^[0-9]+$/) print val
		}'
	return 0
}

# Every port the router itself is set to listen on, one "<name> <port>" per
# line, ports as plain decimal numbers. Aether's listeners, the scan, the URL
# test and the balancing slots all have to stay clear of these; they used to
# each carry their own copy of this list, and the balancing slots had none.
router_listener_ports() {
	local _rl_opt _rl_v _rl_line
	for _rl_opt in tproxy_port redir_port dns_port dnsmasq_port api_port node_socks_port node_http_port; do
		_rl_v="$(cfg "$_rl_opt" '')"
		valid_port "$_rl_v" || continue
		printf '%s %s\n' "$_rl_opt" "$(port_num "$_rl_v")"
	done
	router_socks_ports | while IFS= read -r _rl_line; do
		valid_port "$_rl_line" || continue
		printf 'socks %s\n' "$(port_num "$_rl_line")"
	done
	return 0
}

# Which of the given ports is also a port of the router's own? Prints each clash
# as "<name>=<port>" (space separated, nothing when there is none). The ports
# given must already be valid.
router_port_clashes() {
	local _rc_name _rc_port _rc_mine _rc_out=''
	[ "$#" -gt 0 ] || return 0
	router_listener_ports > "${ZGZ_RUN:-/tmp}/router-ports.$$" 2>/dev/null || { rm -f "${ZGZ_RUN:-/tmp}/router-ports.$$"; return 0; }
	while read -r _rc_name _rc_port; do
		valid_port "$_rc_port" || continue
		for _rc_mine in "$@"; do
			[ "$_rc_mine" -ne "$_rc_port" ] 2>/dev/null || { _rc_out="${_rc_out:+$_rc_out }$_rc_name=$_rc_port"; break; }
		done
	done < "${ZGZ_RUN:-/tmp}/router-ports.$$"
	rm -f "${ZGZ_RUN:-/tmp}/router-ports.$$"
	[ -z "$_rc_out" ] || printf '%s\n' "$_rc_out"
	return 0
}

# Tor and Psiphon are each one of: off (or not set), chain, reverse, only.
# Anything else - another word, another case, a number, an object - is invalid
# and is never taken for one of them.
aether_mode_of() {
	case "$1" in
		''|off) echo off ;;
		chain|reverse|only) echo "$1" ;;
		*) echo invalid ;;
	esac
	return 0
}

# What a pair of modes is, as one word:
#   none              neither is on
#   single            exactly one is on (any of chain, reverse, only)
#   combo             both are on, as chain+chain, reverse+chain or chain+reverse
#   only-conflict     both are on and one is "only", which runs without a tunnel
#   reverse-conflict  both are on and both want to carry the tunnel
#   invalid-tor, invalid-psiphon   a mode that is not one of the four
# The router's core, the bridge and the checks all ask this one question, so
# that they cannot disagree about what is a combination.
aether_combo_kind() {
	local _ck_t _ck_p
	_ck_t="$(aether_mode_of "$1")"; _ck_p="$(aether_mode_of "$2")"
	if [ "$_ck_t" = invalid ]; then echo invalid-tor; return 0; fi
	if [ "$_ck_p" = invalid ]; then echo invalid-psiphon; return 0; fi
	if [ "$_ck_t" = off ] && [ "$_ck_p" = off ]; then echo none; return 0; fi
	if [ "$_ck_t" = off ] || [ "$_ck_p" = off ]; then echo single; return 0; fi
	if [ "$_ck_t" = only ] || [ "$_ck_p" = only ]; then echo only-conflict; return 0; fi
	if [ "$_ck_t" = reverse ] && [ "$_ck_p" = reverse ]; then echo reverse-conflict; return 0; fi
	echo combo
	return 0
}

# Tor and Psiphon switched on together in one Aether config - the combined
# tunnel. Aether runs both beside each other on separate local SOCKS ports
# (one of them may carry the tunnel itself, in reverse mode), and the core
# of this router balances the exits between them. True only for a combination
# Aether accepts: both on, as chain or reverse, and not both reverse. Off, only,
# empty, invalid, and the two combinations Aether refuses are all false; zgz-aether
# reports the refused ones by name.
aether_combo() {
	bridge_is_aether || return 1
	[ "$(aether_combo_kind "$(aether_field tor)" "$(aether_field psiphon)")" = combo ]
}

# A port as the plain decimal number it is: 010810 is 10810. printf and the
# shell's arithmetic would read the leading zero as octal.
port_num() {
	local _pn="$1"
	while :; do
		case "$_pn" in 0?*) _pn="${_pn#0}" ;; *) break ;; esac
	done
	printf '%s\n' "$_pn"
}

# A TCP port number: digits only, 1 to 65535. Leading zeros are allowed (they
# are decimal here) but the text may not be absurdly long.
valid_port() {
	case "$1" in ''|*[!0-9]*) return 1 ;; esac
	[ "${#1}" -le 8 ] || return 1
	[ "$1" -ge 1 ] || return 1
	[ "$1" -le 65535 ] || return 1
	return 0
}

# The one canonical-port helper. Prints the port as a plain decimal number
# (no leading zero, 1-65535) and succeeds, or prints nothing and fails for
# anything else: empty, signed, non-numeric, longer than 8 characters, 0 or
# above 65535. Every value that is about to be written into JSON, compared as a
# number or used in arithmetic goes through this (or through cfg, which does the
# same for the router's own port options).
canon_port() {
	valid_port "$1" || return 1
	port_num "$1"
	return 0
}

# A configured listener port: the canonical form of the option, or the default
# when the option is unset or not a port. cfg_port NAME DEFAULT
cfg_port() {
	local _cpo
	_cpo="$(cfg "$1" "$2")"
	canon_port "$_cpo" || canon_port "$2" || printf '%s\n' "$2"
	return 0
}

# Are all the given ports different? Compared as numbers, so 10810 and 010810 are
# the same port. Everything given must already be a valid port.
ports_distinct() {
	local _pd_a _pd_b
	while [ "$#" -gt 1 ]; do
		_pd_a="$(port_num "$1")"; shift
		for _pd_b in "$@"; do
			[ "$_pd_a" -ne "$(port_num "$_pd_b")" ] || return 1
		done
	done
	return 0
}

# Is something already listening on this TCP port where Aether would bind - on
# the loopback address or on every address, IPv4 or IPv6? A listener that is
# bound to another address only (a management address, say) is not in the way,
# and is not reported: that would refuse a start that could have worked.
tcp_port_in_use() {
	local _pu_hex _pu_f
	valid_port "$1" || return 1
	_pu_hex="$(printf '%04X' "$(port_num "$1")")"
	for _pu_f in /proc/net/tcp /proc/net/tcp6; do
		[ -r "$_pu_f" ] || continue
		awk -v p="$_pu_hex" '
			$4 == "0A" {
				n = split($2, a, ":")
				if (a[n] != p) next
				h = a[1]
				if (h == "00000000" || h == "0100007F" ||
				    h == "00000000000000000000000000000000" || h == "00000000000000000000000001000000" ||
				    h == "0000000000000000FFFF00000100007F" || h == "0000000000000000FFFF000000000000") f = 1
			}
			END { exit !f }' "$_pu_f" && return 0
	done
	return 1
}

# The same question for UDP. Aether's listeners are TCP (SOCKS), so a UDP
# socket on one of its ports is not a conflict - but it is worth seeing in
# `diag`, and any future UDP inbound must not be reported as free just because
# the TCP table is empty. Only wildcard and loopback binds count, as above.
udp_port_in_use() {
	local _uu_hex _uu_f
	valid_port "$1" || return 1
	_uu_hex="$(printf '%04X' "$(port_num "$1")")"
	for _uu_f in /proc/net/udp /proc/net/udp6; do
		[ -r "$_uu_f" ] || continue
		awk -v p="$_uu_hex" '
			$4 == "07" {
				n = split($2, a, ":")
				if (a[n] != p) next
				h = a[1]
				if (h == "00000000" || h == "0100007F" ||
				    h == "00000000000000000000000000000000" || h == "00000000000000000000000001000000" ||
				    h == "0000000000000000FFFF00000100007F" || h == "0000000000000000FFFF000000000000") f = 1
			}
			END { exit !f }' "$_uu_f" && return 0
	done
	return 1
}

# The run-state files of the Aether tunnel live in /var/run and can be cut off
# by a power loss, truncated by a full tmpfs, or edited by hand. Nothing reads
# them without asking these two functions first, and a file they refuse is
# never trusted, never half-used, and (see aether_state_sanitize) removed.
#
# aether-probe.state is written by zgz-mkconfig as lines of key=value that start
# with version=1 and end with end=1; the closing line is how a write that was
# cut short is told from a whole one. Valid means: a regular file (never a
# link) of at most 4 KiB, at most 40 lines of at most 512 bytes, no control
# byte, keys of [a-z_.] used once each, a known owner and kind, combo 0 or 1.
aether_probe_state_valid() {
	local _ps_f="$1" _ps_sz
	[ -f "$_ps_f" ] && [ ! -L "$_ps_f" ] && [ -r "$_ps_f" ] || return 1
	_ps_sz="$(wc -c < "$_ps_f" 2>/dev/null | tr -d ' \t')"
	case "$_ps_sz" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_ps_sz" -le 4096 ] || return 1
	if LC_ALL=C grep -q '[[:cntrl:]]' "$_ps_f" 2>/dev/null; then return 1; fi
	LC_ALL=C awk '
	{
		nl++
		if (nl > 40 || length($0) > 512) ok = 1
		p = index($0, "=")
		if (p < 2) { ok = 1; next }
		k = substr($0, 1, p - 1); v = substr($0, p + 1)
		if (k !~ /^[a-z_.]+$/) ok = 1
		if (k in seen) ok = 1
		seen[k] = 1
		if (nl == 1 && $0 != "version=1") ok = 1
		if (k == "owner" && v !~ /^(balancing|auto|combo|none)$/) ok = 1
		if (k == "kind" && v !~ /^(observatory|burst|none)$/) ok = 1
		if (k == "combo" && v !~ /^[01]$/) ok = 1
		last = $0
	}
	END { if (nl < 4 || last != "end=1" || !("owner" in seen) || !("combo" in seen)) ok = 1; exit ok }' "$_ps_f" 2>/dev/null
}

# aether-restart.state is one line: "<epoch of the last start> <count>". Prints
# those two numbers. Status 0 when the file is whole, 2 when there is none (or
# it is empty), 1 when there is something and it is not exactly that - then
# "0 0" is printed, so the caller starts a fresh count instead of computing
# with garbage. Numbers are capped at 10 and 6 digits so no arithmetic can
# overflow, and a link is never followed.
aether_restart_state_read() {
	local _rs_f="$1" _rs_a='' _rs_b='' _rs_x='' _rs_sz
	if [ ! -e "$_rs_f" ] && [ ! -L "$_rs_f" ]; then echo '0 0'; return 2; fi
	if [ ! -f "$_rs_f" ] || [ -L "$_rs_f" ] || [ ! -r "$_rs_f" ]; then echo '0 0'; return 1; fi
	_rs_sz="$(wc -c < "$_rs_f" 2>/dev/null | tr -d ' \t')"
	case "$_rs_sz" in ''|*[!0-9]*) echo '0 0'; return 1 ;; esac
	if [ "$_rs_sz" -eq 0 ]; then echo '0 0'; return 2; fi
	if [ "$_rs_sz" -gt 40 ]; then echo '0 0'; return 1; fi
	if [ "$(wc -l < "$_rs_f" 2>/dev/null | tr -d ' \t')" -gt 1 ] 2>/dev/null; then echo '0 0'; return 1; fi
	read -r _rs_a _rs_b _rs_x < "$_rs_f" 2>/dev/null || :
	case "$_rs_a" in ''|*[!0-9]*) echo '0 0'; return 1 ;; esac
	case "$_rs_b" in ''|*[!0-9]*) echo '0 0'; return 1 ;; esac
	[ -z "$_rs_x" ] || { echo '0 0'; return 1; }
	if [ "${#_rs_a}" -gt 10 ] || [ "${#_rs_b}" -gt 6 ]; then echo '0 0'; return 1; fi
	printf '%s %s\n' "$_rs_a" "$_rs_b"
	return 0
}

# The port the router waits on before it trusts the bridge. Normally that is
# the bridge port itself; in the combined tunnel the bridge port belongs to
# the balancer in the core, so what must answer first is Aether's own proxy.
bridge_ready_port() {
	local _brp
	if aether_combo; then cfg aether_aux_port 10810; else cfg bridge_port 10808; fi
}

# ---------------------------------------------------------------------------
# The carrier supervisor.
#
# A reverse carrier - Tor or Psiphon carrying the tunnel - is the one setting
# whose failure takes the whole tunnel down with it: everything the tunnel has
# rides on the carrier, so a carrier that never comes up leaves a router whose
# process listens and carries nothing. Aether gives Psiphon 180 seconds and
# then exits ("psiphon did not come up in time"); procd starts it again five
# seconds later with the same settings, and so on. On the router this was
# written for that came round every 191 seconds, for as long as nobody
# touched it, and the restart guard could not see it: its window is a minute.
#
# So each start of Aether looks at what the previous run managed, and starts
# something different when the previous run carried nothing. The evidence is
# a request that got through - never a listener, a process or a log line:
#
#   $ZGZ_RUN/tunnel.carried     rewritten whenever a request gets through the
#                               tunnel: through the router's core (zgz-test
#                               live) or through Aether's own proxy (the
#                               watcher beside Aether, zgz-tunnel watch)
#   $ZGZ_RUN/tunnel.uncarried   rewritten whenever the watcher's request,
#                               made through Aether's own proxy, did not get
#                               through. Only the watcher writes this one: a
#                               request through the router's core that fails
#                               while Aether's own proxy answers says nothing
#                               about the carrier.
#
# Three profiles, in the order they are tried:
#   pref   the modes as configured
#   alt    only when Psiphon is the carrier: the other connection mode
#          (cdn and auto), which reaches Psiphon by another set of transports
#   norev  the reverse carrier switched off. The tunnel goes out to WARP on
#          its own, and the other transport, if one is on as a chain, stays
#          on as an exit. Nothing else changes: the router's core keeps its
#          listeners and its balancer exactly as they were.
#
# A run counts against its profile only when it stayed up for at least
# MIN_RUN seconds, and its last measured request - made through Aether's own
# proxy, not later than FRESH seconds before the run ended - did not get
# through. A run that was never measured says nothing, and a run that was
# killed quickly is the restart guard's business, not this one's.
#
# A profile that carried is remembered (good). While a profile other than the
# preferred one is carrying, the preferred one is tried again - TRIALS times
# at most, the first after BASE seconds and each later one twice as long -
# and a trial that fails goes straight back to the one that works. When even
# the last profile carries nothing, nothing works on this network as it is,
# and the order starts again from the first.
# ---------------------------------------------------------------------------

# One of the supervisor's numbers as configured, within the range it is read
# for. NAME is the environment variable, DEFAULT what it is when unset, MIN
# and MAX the closed range; anything else is the default.
aether_carrier_setting() {
	local _cs_v
	# ${!NAME} would be shorter, but dash has no such expansion and the tests
	# run under dash. NAME is one of the names written below, never user input.
	eval "_cs_v=\"\${$1:-}\""
	case "$_cs_v" in
		'') echo "$2" ;;
		*[!0-9]*|0*[1-9]*) echo "$2" ;;
		*) if [ "${#_cs_v}" -le 7 ] && [ "$_cs_v" -ge "$3" ] && [ "$_cs_v" -le "$4" ]; then echo "$_cs_v"; else echo "$2"; fi ;;
	esac
	return 0
}

# VALUE is a whole number, at most eleven digits, and not above MAX.
aether_carrier_num() {
	case "$1" in ''|*[!0-9]*) return 1 ;; esac
	[ "${#1}" -le 11 ] || return 1
	[ "$1" -le "$2" ] || return 1
	return 0
}

# aether_carrier_state_read FILE   prints "KEY STEP GOOD TRIALS RETRY_AT PREV PM"
#   0 the file is whole, 2 there is none, 1 there is one that cannot be used:
#   cut short, another schema, not a plain readable file. Nothing is guessed
#   from a file that fails: the caller starts a fresh count.
aether_carrier_state_read() {
	local _cr_f="$1" _cr_v _cr_key _cr_step _cr_good _cr_trials _cr_retry _cr_prev _cr_pm _cr_x _cr_sz
	if [ ! -e "$_cr_f" ] && [ ! -L "$_cr_f" ]; then return 2; fi
	[ -f "$_cr_f" ] && [ ! -L "$_cr_f" ] && [ -r "$_cr_f" ] || return 1
	_cr_sz="$(wc -c < "$_cr_f" 2>/dev/null | tr -d ' \t')"
	case "$_cr_sz" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_cr_sz" -ge 1 ] && [ "$_cr_sz" -le 400 ] || return 1
	[ "$(wc -l < "$_cr_f" 2>/dev/null | tr -d ' \t')" -le 1 ] 2>/dev/null || return 1
	read -r _cr_v _cr_key _cr_step _cr_good _cr_trials _cr_retry _cr_prev _cr_pm _cr_x < "$_cr_f" 2>/dev/null || :
	[ "$_cr_v" = v1 ] && [ -z "$_cr_x" ] || return 1
	case "$_cr_key" in ''|*[!A-Za-z0-9:_-]*) return 1 ;; esac
	[ "${#_cr_key}" -le 80 ] || return 1
	aether_carrier_num "$_cr_step" 2 || return 1
	aether_carrier_num "$_cr_trials" 1000000 || return 1
	aether_carrier_num "$_cr_retry" 99999999999 || return 1
	aether_carrier_num "$_cr_prev" 99999999999 || return 1
	case "$_cr_good" in -|pref|alt|norev) : ;; *) return 1 ;; esac
	case "$_cr_pm" in -|auto|cdn|direct) : ;; *) return 1 ;; esac
	printf '%s %s %s %s %s %s %s\n' "$_cr_key" "$_cr_step" "$_cr_good" "$_cr_trials" "$_cr_retry" "$_cr_prev" "$_cr_pm"
	return 0
}

# aether_carrier_state_write FILE KEY STEP GOOD TRIALS RETRY_AT PREV PM
# Written beside the file and renamed over it, so a reader never sees half.
aether_carrier_state_write() {
	local _cw_f="$1" _cw_t
	shift
	_cw_t="$_cw_f.$$"
	if printf 'v1 %s %s %s %s %s %s %s\n' "$@" > "$_cw_t" 2>/dev/null && mv -f "$_cw_t" "$_cw_f" 2>/dev/null; then return 0; fi
	rm -f "$_cw_t" 2>/dev/null
	return 1
}

# The time a file was last written, in seconds since the epoch; 0 when there
# is no such file or it is not a plain file.
aether_file_time() {
	local _ft_v
	[ -e "$1" ] && [ ! -L "$1" ] || { echo 0; return 0; }
	_ft_v="$(date -r "$1" +%s 2>/dev/null)" || _ft_v=0
	case "$_ft_v" in ''|*[!0-9]*) _ft_v=0 ;; esac
	echo "$_ft_v"
	return 0
}

# A request got through the tunnel. PORT says through which listener, for the
# log; it is not read back by anything.
tunnel_carried_mark() {
	local _tc_t="$ZGZ_RUN/tunnel.carried.$$"
	if printf '%s %s\n' "$(date +%s 2>/dev/null || echo 0)" "${1:-}" > "$_tc_t" 2>/dev/null && mv -f "$_tc_t" "$ZGZ_RUN/tunnel.carried" 2>/dev/null; then return 0; fi
	rm -f "$_tc_t" 2>/dev/null
	return 0
}

tunnel_uncarried_mark() {
	local _tu_t="$ZGZ_RUN/tunnel.uncarried.$$"
	if printf '%s\n' "$(date +%s 2>/dev/null || echo 0)" > "$_tu_t" 2>/dev/null && mv -f "$_tu_t" "$ZGZ_RUN/tunnel.uncarried" 2>/dev/null; then return 0; fi
	rm -f "$_tu_t" 2>/dev/null
	return 0
}

# The profile at STEP. With no alternate (ALT is not 1) there are two steps,
# and the second is already the one without the carrier.
aether_carrier_step_profile() {
	case "$1" in
		0) echo pref ;;
		1) if [ "$2" = 1 ]; then echo alt; else echo norev; fi ;;
		*) echo norev ;;
	esac
	return 0
}

aether_carrier_profile_step() {
	case "$1" in
		pref) echo 0 ;;
		alt) if [ "$2" = 1 ]; then echo 1; else echo 0; fi ;;
		*) if [ "$2" = 1 ]; then echo 2; else echo 1; fi ;;
	esac
	return 0
}

# aether_carrier_decide STATE NOW KEY ALT PM CARRIED_AT UNCARRIED_AT
#
# Looks at the run before this one and says which profile this one is. The
# answer is left in variables, because the caller runs under `set -e` and
# reads several of them at once:
#   CARRIER_STEP      0 pref, 1 alt (or norev when there is no alt), 2 norev
#   CARRIER_GOOD      the profile that last carried: pref, alt, norev or -
#   CARRIER_TRIALS    how many times the preferred profile has been tried again
#   CARRIER_RETRY_AT  when it may be tried again (seconds since the epoch)
#   CARRIER_RESULT    fresh     nothing was recorded for this configuration
#                     carried   the last run carried a request
#                     not-carried  it ran, was measured near its end, and
#                                  carried nothing
#                     unknown   it ended too soon to say, or was not measured
#   CARRIER_MOVE      start, reset, stay, next, again, retry or back
# ALT is 1 when the alternate connection mode exists for this configuration,
# PM the connection mode it was recorded with, CARRIED_AT and UNCARRIED_AT
# the times of the two evidence files.
aether_carrier_decide() {
	local _cd_state="$1" _cd_now="$2" _cd_key="$3" _cd_alt="$4" _cd_pm="$5" _cd_carried="$6" _cd_uncarried="$7"
	local _cd_rc=0 _cd_line _cd_skey _cd_sstep _cd_sgood _cd_strials _cd_sretry _cd_sprev _cd_spm _cd_max
	local _cd_min _cd_fresh _cd_base _cd_cap _cd_trials _cd_i _cd_d
	CARRIER_STEP=0; CARRIER_GOOD=-; CARRIER_TRIALS=0; CARRIER_RETRY_AT=0
	CARRIER_RESULT=fresh; CARRIER_MOVE=start
	_cd_min="$(aether_carrier_setting ZGZ_AETHER_CARRIER_MIN_RUN 30 5 3600)"
	_cd_fresh="$(aether_carrier_setting ZGZ_AETHER_CARRIER_FRESH 180 30 3600)"
	_cd_base="$(aether_carrier_setting ZGZ_AETHER_CARRIER_RETRY_BASE 1800 60 86400)"
	_cd_cap="$(aether_carrier_setting ZGZ_AETHER_CARRIER_RETRY_CAP 28800 300 604800)"
	_cd_trials="$(aether_carrier_setting ZGZ_AETHER_CARRIER_TRIALS 3 0 20)"
	_cd_max=1; [ "$_cd_alt" != 1 ] || _cd_max=2
	[ -n "$_cd_state" ] || return 0
	_cd_line="$(aether_carrier_state_read "$_cd_state")" || _cd_rc=$?
	if [ "$_cd_rc" != 0 ]; then
		[ "$_cd_rc" = 2 ] || CARRIER_MOVE=reset
		return 0
	fi
	set -- $_cd_line
	_cd_skey="$1"; _cd_sstep="$2"; _cd_sgood="$3"; _cd_strials="$4"; _cd_sretry="$5"; _cd_sprev="$6"; _cd_spm="$7"
	# Recorded for another configuration, another connection mode, or a
	# profile this configuration does not have: it describes another tunnel.
	if [ "$_cd_skey" != "$_cd_key" ] || [ "$_cd_spm" != "$_cd_pm" ] || [ "$_cd_sstep" -gt "$_cd_max" ] || { [ "$_cd_sgood" = alt ] && [ "$_cd_alt" != 1 ]; }; then
		CARRIER_MOVE=reset
		return 0
	fi
	CARRIER_STEP="$_cd_sstep"; CARRIER_GOOD="$_cd_sgood"; CARRIER_TRIALS="$_cd_strials"; CARRIER_RETRY_AT="$_cd_sretry"
	# The start before this one never got as far as Aether (a setting was
	# refused on the way): there is no run to judge.
	[ "$_cd_sprev" -gt 0 ] || return 0
	CARRIER_RESULT=unknown; CARRIER_MOVE=stay
	if [ "$_cd_carried" -ge "$_cd_sprev" ] && [ "$_cd_carried" -ge "$_cd_uncarried" ]; then
		CARRIER_RESULT=carried
		CARRIER_GOOD="$(aether_carrier_step_profile "$CARRIER_STEP" "$_cd_alt")"
		if [ "$CARRIER_STEP" -eq 0 ]; then
			# The preferred profile itself carried: any earlier failures are
			# forgotten, and the trials start counting from nothing again.
			CARRIER_TRIALS=0; CARRIER_RETRY_AT=0
		elif [ "$CARRIER_TRIALS" -lt "$_cd_trials" ] && [ "$_cd_now" -ge "$CARRIER_RETRY_AT" ]; then
			CARRIER_TRIALS=$((_cd_strials + 1)); CARRIER_STEP=0; CARRIER_MOVE=retry
		fi
		return 0
	fi
	[ "$_cd_uncarried" -ge "$_cd_sprev" ] || return 0
	[ "$_cd_uncarried" -gt "$_cd_carried" ] || return 0
	[ $((_cd_now - _cd_uncarried)) -le "$_cd_fresh" ] || return 0
	[ $((_cd_now - _cd_sprev)) -ge "$_cd_min" ] || return 0
	CARRIER_RESULT=not-carried
	if [ "$CARRIER_STEP" -eq 0 ]; then
		if [ "$CARRIER_TRIALS" -gt 0 ] && [ "$CARRIER_GOOD" != - ] && [ "$CARRIER_GOOD" != pref ]; then
			# A trial of the preferred profile failed: straight back to the
			# one that works, and the next trial waits twice as long.
			CARRIER_STEP="$(aether_carrier_profile_step "$CARRIER_GOOD" "$_cd_alt")"
			CARRIER_MOVE=back
			_cd_d="$_cd_base"; _cd_i=1
			while [ "$_cd_i" -lt "$CARRIER_TRIALS" ] && [ "$_cd_d" -lt "$_cd_cap" ]; do _cd_d=$((_cd_d * 2)); _cd_i=$((_cd_i + 1)); done
			[ "$_cd_d" -le "$_cd_cap" ] || _cd_d="$_cd_cap"
			CARRIER_RETRY_AT=$((_cd_now + _cd_d))
		else
			CARRIER_STEP=1; CARRIER_GOOD=-; CARRIER_MOVE=next
		fi
	elif [ "$CARRIER_STEP" -lt "$_cd_max" ]; then
		CARRIER_STEP=$((CARRIER_STEP + 1)); CARRIER_MOVE=next
	else
		CARRIER_STEP=0; CARRIER_GOOD=-; CARRIER_TRIALS=0; CARRIER_RETRY_AT=0; CARRIER_MOVE=again
	fi
	return 0
}

# aether_carrier_prepare KEY ALT PM
# For the start of Aether: judges the run before this one and leaves in
# TOR and PSIPHON the modes this run is to use. Also sets CARRIER_PROFILE
# (pref, alt or norev), CARRIER_PSIPHON_MODE (the connection mode this run
# asks for, when it is not the configured one) and everything
# aether_carrier_decide leaves behind. The caller has already made sure that
# one of TOR, PSIPHON is reverse.
aether_carrier_prepare() {
	local _cp_f="$ZGZ_RUN/aether-carrier.state" _cp_now
	_cp_now="$(date +%s 2>/dev/null)" || _cp_now=0
	case "$_cp_now" in ''|*[!0-9]*) _cp_now=0 ;; esac
	CARRIER_HAS_ALT="$2"
	aether_carrier_decide "$_cp_f" "$_cp_now" "$1" "$2" "$3" \
		"$(aether_file_time "$ZGZ_RUN/tunnel.carried")" "$(aether_file_time "$ZGZ_RUN/tunnel.uncarried")"
	aether_carrier_apply
	return 0
}

# The modes of the profile in CARRIER_STEP, in TOR and PSIPHON. The reverse
# carrier is switched off for norev and nothing else is touched: a chain
# stays a chain, and an exit stays an exit.
aether_carrier_apply() {
	CARRIER_PROFILE=pref; CARRIER_PSIPHON_MODE=''
	case "$CARRIER_STEP" in
		1) if [ "$CARRIER_HAS_ALT" = 1 ]; then CARRIER_PROFILE=alt; else CARRIER_PROFILE=norev; fi ;;
		2) CARRIER_PROFILE=norev ;;
	esac
	case "$CARRIER_PROFILE" in
		alt) if [ "$CARRIER_PM" = cdn ]; then CARRIER_PSIPHON_MODE=auto; else CARRIER_PSIPHON_MODE=cdn; fi ;;
		norev) if [ "$PSIPHON" = reverse ]; then PSIPHON=off; else TOR=off; fi ;;
	esac
	return 0
}

# Written as Aether is started: the profile it runs with, and when, so that
# the next start can judge this run. CARRIER_KEY, CARRIER_STEP, CARRIER_GOOD,
# CARRIER_TRIALS, CARRIER_RETRY_AT and CARRIER_PM are as the start left them.
aether_carrier_started() {
	local _cs_now
	_cs_now="$(date +%s 2>/dev/null)" || _cs_now=0
	case "$_cs_now" in ''|*[!0-9]*) _cs_now=0 ;; esac
	aether_carrier_state_write "$ZGZ_RUN/aether-carrier.state" "$CARRIER_KEY" "$CARRIER_STEP" "$CARRIER_GOOD" "$CARRIER_TRIALS" "$CARRIER_RETRY_AT" "$_cs_now" "$CARRIER_PM"
	return 0
}

# A request through Aether's own listener proves an alternate carrier works.
# Persist that fact now (not on some unrelated later restart), and schedule the
# first preferred-profile trial from this observation. The watcher may call
# this repeatedly; once recorded, the same profile/deadline are left intact.
aether_carrier_record_success() {
	local _rs_key="$1" _rs_file="$ZGZ_RUN/aether-carrier.state" _rs_lock="$ZGZ_RUN/aether-carrier.lock"
	local _rs_line _rs_rc=0 _rs_now _rs_step _rs_good _rs_trials _rs_retry _rs_prev _rs_pm _rs_profile _rs_base
	aether_lock_try "$_rs_lock" || return 0
	_rs_line="$(aether_carrier_state_read "$_rs_file")" || _rs_rc=$?
	if [ "$_rs_rc" = 0 ]; then
		set -- $_rs_line
		[ "$1" = "$_rs_key" ] || { aether_lock_release "$_rs_lock"; return 0; }
		_rs_step="$2"; _rs_good="$3"; _rs_trials="$4"; _rs_retry="$5"; _rs_prev="$6"; _rs_pm="$7"
		if [ "$_rs_step" -gt 0 ]; then
			_rs_profile="${ZGZ_AETHER_CARRIER_PROFILE:-}"
			case "$_rs_profile" in alt|norev) : ;; *) aether_lock_release "$_rs_lock"; return 0 ;; esac
			if [ "$_rs_profile" != "$_rs_good" ]; then
				_rs_now="$(date +%s 2>/dev/null)" || _rs_now=0
				case "$_rs_now" in ''|*[!0-9]*) _rs_now=0 ;; esac
				_rs_base="$(aether_carrier_setting ZGZ_AETHER_CARRIER_RETRY_BASE 1800 60 86400)"
				_rs_retry=$((_rs_now + _rs_base))
				aether_carrier_state_write "$_rs_file" "$_rs_key" "$_rs_step" "$_rs_profile" "$_rs_trials" "$_rs_retry" "$_rs_prev" "$_rs_pm" || :
			fi
		fi
	fi
	aether_lock_release "$_rs_lock"
	return 0
}

# The tunnel this supervisor's state belongs to: the Aether account and the
# two modes as configured. A state written for another key describes another
# tunnel and is not judged.
aether_carrier_key() {
	local _ck_id
	_ck_id="$(bridge_id 2>/dev/null)" || _ck_id=""
	case "$_ck_id" in ''|*[!A-Za-z0-9_]*) return 1 ;; esac
	printf '%s:%s:%s\n' "$_ck_id" "$(aether_field tor)" "$(aether_field psiphon)"
	return 0
}

# Start the waiter beside a start whose first request did not get through
# (zgz-tunnel wait). Detached: it must outlive the init script or the health
# check that started it, and it must not be ended by a ceiling on either.
tunnel_waiter_start() {
	if command -v setsid >/dev/null 2>&1; then
		setsid "${ZGZ_LIB:-/usr/libexec}/zgz-tunnel" wait </dev/null >/dev/null 2>&1 &
	else
		( "${ZGZ_LIB:-/usr/libexec}/zgz-tunnel" wait </dev/null >/dev/null 2>&1 & ) &
	fi
	return 0
}

# How long a start waits for the tunnel's first request before it says so.
# A reverse carrier is the slow case: Tor tries each bridge transport for up
# to 360 seconds after a 75 second direct attempt, and Psiphon is given 180
# seconds, twice when the alternate connection mode is tried, before the
# tunnel is started without the carrier.
aether_bootstrap_budget() {
	local _bb
	_bb="$(aether_carrier_setting ZGZ_TUNNEL_WAIT_BUDGET 0 1 86400)"
	# 0 is "not set".
	[ "$_bb" -gt 0 ] 2>/dev/null || _bb=''
	if bridge_is_aether; then
		case "$(aether_field tor)" in reverse) _bb="${_bb:-1260}" ;; esac
		case "$(aether_field psiphon)" in reverse) [ -n "$_bb" ] || _bb=540 ;; esac
		[ -n "$_bb" ] || _bb=300
	else
		_bb="${_bb:-120}"
	fi
	echo "$_bb"
	return 0
}

# The Aether process of the selected config, as "pid start-tick" lines: the
# process whose command line names that config's identity file after
# --config. The launcher that starts it has no such argument, and neither has
# a private test instance, which runs on a copy of the config under another
# name. Nothing is read from /proc of another user.
aether_running() {
	local _ar_id="${1:-}" _ar_want _ar_proc _ar_hit _ar_pid _ar_tick
	case "$_ar_id" in ''|*[!A-Za-z0-9_]*) return 0 ;; esac
	_ar_want="$ZGZ_ETC/aether/$_ar_id/identity.toml"
	for _ar_proc in /proc/[0-9]*; do
		[ -r "$_ar_proc/cmdline" ] || continue
		_ar_hit="$(tr '\000' '\n' < "$_ar_proc/cmdline" 2>/dev/null | grep -A1 -Fx -- '--config' | tail -1 2>/dev/null)" || continue
		[ "$_ar_hit" = "$_ar_want" ] || continue
		_ar_pid="${_ar_proc#/proc/}"
		_ar_tick="$(aether_pid_start "$_ar_pid" 2>/dev/null)" || continue
		printf '%s %s\n' "$_ar_pid" "$_ar_tick"
	done
	return 0
}

# Stop the Aether of the selected config and nothing else. procd starts it
# again five seconds later, and the start decides what to run this time. The
# process is identified by pid and start tick, read again in the moment
# before the signal, so a pid that has been used again by something else is
# never signalled.
aether_bounce() {
	local _bo_id="$1" _bo_list _bo_pid _bo_tick
	_bo_list="$(aether_running "$_bo_id")"
	# "pid tick" pairs, one process at a time.
	set -- $_bo_list
	while [ "$#" -ge 2 ]; do
		_bo_pid="$1"; _bo_tick="$2"; shift 2
		case "$_bo_pid" in ''|*[!0-9]*) continue ;; esac
		[ "$(aether_pid_start "$_bo_pid" 2>/dev/null)" = "$_bo_tick" ] || continue
		tr '\000' '\n' < "/proc/$_bo_pid/cmdline" 2>/dev/null | grep -A1 -Fx -- '--config' | tail -1 2>/dev/null | grep -Fxq -- "$ZGZ_ETC/aether/$_bo_id/identity.toml" || continue
		kill -TERM "$_bo_pid" 2>/dev/null || true
		log "Aether: stopped (pid $_bo_pid) to be started again with other settings"
	done
	return 0
}

# What the DNS step depends on. Kept beside the ruleset for the same reason.
dns_signature() {
	echo "$(cfg dns_mode dnsmasq) $(cfg_port dns_port 1053) $(cfg_port dnsmasq_port 1054) $(cfg encrypted_dns_policy proxy) $(cfg dns_guard_ports '')"
	echo "$(cfg_bool route_ir 0) $(cfg_bool route_ir_pre 1) $(direct_dns) $(cfg direct_domain '')"
}

# ---------------------------------------------------------------------------
# One decision, made in one place, for the three numbers the combination has
# opinions about. zgz-mkconfig, zgz-aether and the tests all call these, so a
# generated configuration and what diag says about it cannot drift apart.
# ---------------------------------------------------------------------------

# Convert supported UCI duration spellings to a bounded seconds value.
# Invalid, overflowing or over-hour values fall back instead of risking shell
# arithmetic overflow or an unexpectedly frequent probe loop.
aether_duration_seconds() {
	local _ad_raw="$1" _ad_default="$2" _ad_n _ad_mul _ad_s
	case "$_ad_raw" in *[!0-9smh]*|'') echo "$_ad_default"; return 0 ;; esac
	case "$_ad_raw" in
		*s) _ad_n="${_ad_raw%s}"; _ad_mul=1 ;;
		*m) _ad_n="${_ad_raw%m}"; _ad_mul=60 ;;
		*h) _ad_n="${_ad_raw%h}"; _ad_mul=3600 ;;
		*) echo "$_ad_default"; return 0 ;;
	esac
	case "$_ad_n" in ''|*[!0-9]*) echo "$_ad_default"; return 0 ;; esac
	[ "${#_ad_n}" -le 4 ] || { echo "$_ad_default"; return 0; }
	_ad_s=$((_ad_n * _ad_mul))
	[ "$_ad_s" -ge 1 ] && [ "$_ad_s" -le 3600 ] || { echo "$_ad_default"; return 0; }
	echo "$_ad_s"
}

# aether_probe_timeout [RAW]   prints "SECONDS STATUS"
# The probe timeout, in whole seconds, 1-120. With no argument the UCI option
# aether_combo_probe_timeout is read. STATUS says what was done to the value:
#   default      nothing was set: 5
#   ok           used as written
#   clamped-min  0 (or leading zeros only): 1
#   clamped-max  above 120: 120
#   invalid      not a whole non-negative number (text, -1, 2.5, 5s): 5
# A value is never passed on as written unless it is a plain integer in range,
# so it cannot become invalid JSON or an invalid duration.
aether_probe_timeout() {
	local _pt_raw _pt_n
	if [ "$#" -eq 0 ]; then _pt_raw="$(cfg aether_combo_probe_timeout '')"; else _pt_raw="$1"; fi
	case "$_pt_raw" in
		'') echo "5 default"; return 0 ;;
		*[!0-9]*) echo "5 invalid"; return 0 ;;
	esac
	_pt_n="$_pt_raw"
	while :; do case "$_pt_n" in 0?*) _pt_n="${_pt_n#0}" ;; *) break ;; esac; done
	if [ "${#_pt_n}" -gt 4 ]; then echo "120 clamped-max"; return 0; fi
	if [ "$_pt_n" -lt 1 ]; then echo "1 clamped-min"
	elif [ "$_pt_n" -gt 120 ]; then echo "120 clamped-max"
	else echo "$_pt_n ok"; fi
	return 0
}

# aether_backoff_delay ATTEMPT THRESHOLD CAP   prints whole seconds
# ATTEMPT is the number of this start of Aether among the starts that came
# less than the window apart, counting the one that is happening (1 = the
# first start, no earlier one). The first THRESHOLD attempts run at once. From
# attempt THRESHOLD+1 the wait is 2, 4, 8, 16 ... seconds (2^(ATTEMPT-THRESHOLD))
# and never more than CAP. With the defaults (3 and 30): 1-3 -> 0, 4 -> 2,
# 5 -> 4, 6 -> 8, 7 -> 16, 8 and later -> 30. A counter that is not a number
# is a fresh start (0); one with more than four digits counts as 1000; a
# threshold outside 2-10 is 3 and a cap outside 1-300 is 30, so no arithmetic
# ever sees a negative, empty or huge number.
aether_backoff_delay() {
	local _bd_a="$1" _bd_t="$2" _bd_c="$3" _bd_d _bd_e
	case "$_bd_a" in ''|*[!0-9]*) _bd_a=0 ;; esac
	[ "${#_bd_a}" -le 4 ] || _bd_a=1000
	case "$_bd_t" in ''|*[!0-9]*) _bd_t=3 ;; esac
	[ "${#_bd_t}" -le 2 ] && [ "$_bd_t" -ge 2 ] && [ "$_bd_t" -le 10 ] || _bd_t=3
	case "$_bd_c" in ''|*[!0-9]*) _bd_c=30 ;; esac
	[ "${#_bd_c}" -le 3 ] && [ "$_bd_c" -ge 1 ] && [ "$_bd_c" -le 300 ] || _bd_c=30
	if [ "$_bd_a" -le "$_bd_t" ]; then echo 0; return 0; fi
	_bd_e=$((_bd_a - _bd_t)); _bd_d=1
	while [ "$_bd_e" -gt 0 ] && [ "$_bd_d" -lt "$_bd_c" ]; do _bd_d=$((_bd_d * 2)); _bd_e=$((_bd_e - 1)); done
	[ "$_bd_d" -le "$_bd_c" ] || _bd_d="$_bd_c"
	echo "$_bd_d"
	return 0
}

# aether_combo_strategy_resolve REQUESTED GUARD   prints "EFFECTIVE REASON"
# What the combination's balancer really uses, for both cores.
#   leastPing, random, roundRobin       as written                  as-configured
#   urltest (sing-box's name)           leastPing                   urltest-alias
#   leastLoad                           leastPing                   leastload-unsupported
#   anything else, or nothing           leastPing                   invalid
#   random / roundRobin, GUARD=1        leastPing                   guard-upgrade
# leastLoad needs a burst probe that the combination does not run - it has
# exactly one probe, an observatory - and sing-box has no such strategy
# either, so it is never passed on. The guard is the opt-in switch that makes
# a health-blind strategy shed a dead exit; it never makes anything
# health-blind, and a measured strategy is not turned into a blind one when
# it is off: the observatory the combination owns is written either way, so a
# leastPing always has the measurements it ranks by.
aether_combo_strategy_resolve() {
	local _cs_s="${1-}" _cs_g="${2-0}"
	case "$_cs_s" in
		leastPing) echo "leastPing as-configured" ;;
		urltest) echo "leastPing urltest-alias" ;;
		leastLoad) echo "leastPing leastload-unsupported" ;;
		random|roundRobin)
			if [ "$_cs_g" = 1 ]; then echo "leastPing guard-upgrade"; else echo "$_cs_s as-configured"; fi ;;
		*) echo "leastPing invalid" ;;
	esac
	return 0
}

# ---------------------------------------------------------------------------
# aether-health.state: consecutive failures per exit, for one run of one mode.
#
#   #zgz-aether-health 2 <kind>:<tor>:<psiphon>
#   <name> <failures> <epoch of the last check>      (one line per exit)
#   #end
#
# The first line names the schema (2; the headerless file of the first
# release is "version" too) and the operating mode that wrote it, the last line
# proves the write was whole. Counters from another mode, another schema, a
# cut-short or hand-edited file are never read: the caller starts from zero.
# Writes go to a private temporary file and are renamed in, so a reader sees
# the old file or the new one and never half of either.
# ---------------------------------------------------------------------------

# The mode a health history belongs to: kind:tor:psiphon, e.g. combo:chain:reverse.
aether_health_mode_key() {
	local _hk_t _hk_p
	_hk_t="$(aether_field tor)"; _hk_p="$(aether_field psiphon)"
	printf '%s:%s:%s\n' "$(aether_combo_kind "$_hk_t" "$_hk_p")" "$(aether_mode_of "$_hk_t")" "$(aether_mode_of "$_hk_p")" | LC_ALL=C tr -c 'a-z0-9:\n-' '_'
}

# aether_health_state_read FILE MODE [NOW]
# Prints the usable "name count epoch" lines (entries older than an hour, or
# from the future, are dropped when NOW is given). Status: 0 whole and for
# this mode, 1 corrupt, 2 missing, 3 another schema (or no header), 4 another mode.
aether_health_state_read() {
	local _hr_f="$1" _hr_mode="$2" _hr_now="${3:-0}" _hr_sz _hr_h1 _hr_rest _hr_ver _hr_m
	[ -e "$_hr_f" ] || [ -L "$_hr_f" ] || return 2
	[ -f "$_hr_f" ] && [ ! -L "$_hr_f" ] && [ -r "$_hr_f" ] || return 1
	_hr_sz="$(wc -c < "$_hr_f" 2>/dev/null | tr -d ' \t')"
	case "$_hr_sz" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_hr_sz" -gt 0 ] && [ "$_hr_sz" -le 2048 ] || return 1
	if LC_ALL=C grep -q '[[:cntrl:]]' "$_hr_f" 2>/dev/null; then return 1; fi
	case "$_hr_now" in ''|*[!0-9]*) _hr_now=0 ;; esac
	IFS= read -r _hr_h1 < "$_hr_f" || return 1
	case "$_hr_h1" in
		'#zgz-aether-health '*) _hr_rest="${_hr_h1#\#zgz-aether-health }" ;;
		*) return 3 ;;
	esac
	case "$_hr_rest" in *' '*) _hr_ver="${_hr_rest%% *}"; _hr_m="${_hr_rest#* }" ;; *) return 1 ;; esac
	case "$_hr_ver" in
		2) : ;;
		''|*[!0-9]*) return 1 ;;
		*) return 3 ;;
	esac
	[ "$_hr_m" = "$_hr_mode" ] || return 4
	LC_ALL=C awk -v now="$_hr_now" '
	NR == 1 { next }
	$0 == "#end" { if (end) bad = 1; end = 1; next }
	end { bad = 1; next }
	$0 !~ /^[a-z0-9]+ [0-9]+ [0-9]+$/ { bad = 1; next }
	{
		if (length($1) > 24 || length($2) > 4 || length($3) > 10 || ($1 in seen)) { bad = 1; next }
		seen[$1] = 1
		if (now + 0 > 0 && ($3 + 0 > now + 0 || now - $3 > 3600)) next
		out[++n] = $0
	}
	END { if (bad || !end) exit 1; for (k = 1; k <= n; k++) print out[k] }' "$_hr_f" 2>/dev/null || return 1
	return 0
}

# aether_health_state_write FILE MODE   (the "name count epoch" lines on stdin)
aether_health_state_write() {
	local _hw_f="$1" _hw_mode="$2" _hw_tmp
	case "$_hw_mode" in ''|*[!a-z0-9:-]*) return 1 ;; esac
	[ ! -d "$_hw_f" ] || return 1
	_hw_tmp="$_hw_f.$$.new"
	rm -f "$_hw_tmp" 2>/dev/null
	( umask 077; set -C; { printf '#zgz-aether-health 2 %s\n' "$_hw_mode"; cat; printf '#end\n'; } > "$_hw_tmp" ) 2>/dev/null || { rm -f "$_hw_tmp" 2>/dev/null; return 1; }
	mv -f "$_hw_tmp" "$_hw_f" 2>/dev/null || { rm -f "$_hw_tmp" 2>/dev/null; return 1; }
	return 0
}

# A directory lock with the holder's pid inside. mkdir is atomic. A lock whose
# holder is gone is removed only by the one contender that holds DIR.reap, and
# only after re-reading a valid pid inside that mutex. Empty/malformed owner
# files and abandoned reaper directories fail closed: shell and BusyBox find
# offer no portable atomic compare-and-remove operation, so age-based recovery
# could evict a live process paused by the scheduler. Acquisition is bounded.
# Process start ticks distinguish a live PID from a different process that
# reused that PID. /proc is standard on Linux/OpenWrt; if it is temporarily
# unreadable, liveness falls back conservatively to kill -0.
aether_pid_start() {
	local _ps_line _ps_rest _ps_field _ps_i=1
	case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
	[ -r "/proc/$1/stat" ] || return 1
	_ps_line="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1
	case "$_ps_line" in *') '*) _ps_rest="${_ps_line##*) }" ;; *) return 1 ;; esac
	set -- $_ps_rest
	for _ps_field do
		if [ "$_ps_i" -eq 20 ]; then
			case "$_ps_field" in ''|*[!0-9]*) return 1 ;; esac
			printf '%s\n' "$_ps_field"
			return 0
		fi
		_ps_i=$((_ps_i + 1))
	done
	return 1
}

aether_lock_identity() {
	local _li_start
	_li_start="$(aether_pid_start "$$" 2>/dev/null)" || _li_start=""
	if [ -n "$_li_start" ]; then printf '%s %s\n' "$$" "$_li_start"; else printf '%s\n' "$$"; fi
}

# State of a lock owner file: live, dead, or invalid. Legacy PID-only locks
# remain readable, but new locks include /proc start ticks to detect PID reuse.
aether_lock_owner_state() {
	local _lo_dir="$1" _lo_raw _lo_pid _lo_start _lo_actual
	[ -d "$_lo_dir" ] && [ ! -L "$_lo_dir" ] || { echo invalid; return 0; }
	[ -f "$_lo_dir/pid" ] && [ ! -L "$_lo_dir/pid" ] || { echo invalid; return 0; }
	_lo_raw="$(cat "$_lo_dir/pid" 2>/dev/null)" || { echo invalid; return 0; }
	case "$_lo_raw" in ''|*[!0-9\ ]*) echo invalid; return 0 ;; esac
	set -- $_lo_raw
	[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo invalid; return 0; }
	_lo_pid="$1"; _lo_start="${2:-}"
	[ "${#_lo_pid}" -le 10 ] || { echo invalid; return 0; }
	[ -z "$_lo_start" ] || [ "${#_lo_start}" -le 20 ] || { echo invalid; return 0; }
	if ! kill -0 "$_lo_pid" 2>/dev/null; then echo dead; return 0; fi
	if [ -n "$_lo_start" ]; then
		_lo_actual="$(aether_pid_start "$_lo_pid" 2>/dev/null)" || _lo_actual=""
		# An unavailable proc entry while kill -0 succeeds is treated as live;
		# only a positively observed different start tick proves PID reuse.
		[ -z "$_lo_actual" ] || [ "$_lo_actual" = "$_lo_start" ] || { echo dead; return 0; }
	fi
	echo live
}

# aether_sleep_ms <milliseconds>: sleep a sub-second interval. Returns 0 when the
# requested time was (approximately) slept, and 1 when the platform's sleep only
# understands whole seconds and a full second was used instead. Callers that
# budget by time add the cost that was actually paid, so a coarse platform waits
# less rather than ten times too long.
aether_sleep_ms() {
	local _sm_ms="${1:-0}" _sm_token
	case "$_sm_ms" in ''|*[!0-9]*) _sm_ms=0 ;; esac
	[ "$_sm_ms" -gt 0 ] || return 0
	if [ "$_sm_ms" -ge 1000 ]; then
		sleep $((_sm_ms / 1000))
		return 0
	fi
	# 0.001 .. 0.999 without printf %f, which BusyBox is often built without.
	if [ "$_sm_ms" -lt 10 ]; then
		_sm_token="0.00$_sm_ms"
	elif [ "$_sm_ms" -lt 100 ]; then
		_sm_token="0.0$_sm_ms"
	else
		_sm_token="0.$_sm_ms"
	fi
	sleep "$_sm_token" 2>/dev/null && return 0
	sleep 1
	return 1
}

# aether_lock_acquire DIR [SECONDS]   0 got it, 1 did not
#
# The second argument is patience in seconds, which is what it always meant:
# every retry used to cost one whole second of sleep. What a writer holds these
# locks for is one read-modify-write, so waiting in one-second strides turned a
# short burst of writers into a pile-up - each round only one contender could
# win and the rest wasted the round - and counts were lost. The same budget is
# now spent in 20 ms polls, so every writer in a burst gets its turn, while a
# lock that is genuinely held still costs the caller the same bounded wait.
aether_lock_acquire() {
	local _lk_d="$1" _lk_tries="${2:-5}" _lk_q _lk_r _lk_state _lk_v=0 _lk_wedged=0
	local _lk_spent=0 _lk_steps=0 _lk_budget _lk_cap
	case "$_lk_tries" in ''|*[!0-9]*) _lk_tries=5 ;; esac
	_lk_budget=$((_lk_tries * 1000))
	# A hard iteration cap so a sleep that returns instantly without sleeping
	# (some builds truncate a fraction to zero) still terminates.
	_lk_cap=$((_lk_tries * 200 + 1))
	while :; do
		if mkdir "$_lk_d" 2>/dev/null; then
			if aether_lock_identity > "$_lk_d/pid" 2>/dev/null; then return 0; fi
			rm -f "$_lk_d/pid" 2>/dev/null; rmdir "$_lk_d" 2>/dev/null
			return 1
		fi
		# Something that is not a directory (or a link) in the way is final.
		if [ -L "$_lk_d" ] || { [ -e "$_lk_d" ] && [ ! -d "$_lk_d" ]; }; then return 1; fi
		# Released between our mkdir and this test: just try again (bounded,
		# in case the parent directory is what is missing).
		if [ ! -d "$_lk_d" ]; then
			_lk_v=$((_lk_v + 1)); [ "$_lk_v" -le 50 ] || return 1
			continue
		fi
		_lk_state="$(aether_lock_owner_state "$_lk_d")"
		# An empty or malformed owner is an incomplete lock, not proof of a
		# dead owner. Never infer staleness from a delay or a coarse mtime.
		if [ "$_lk_state" = dead ]; then
			if mkdir "$_lk_d.reap" 2>/dev/null; then
				# Reapers carry the same PID/start-time identity as owners.
				# Abandoned reaper directories fail closed: portable shells lack
				# an atomic compare-and-remove primitive for safe reclamation.
				aether_lock_identity > "$_lk_d.reap/pid" 2>/dev/null || {
					rmdir "$_lk_d.reap" 2>/dev/null
					return 1
				}
				_lk_q="$(aether_lock_owner_state "$_lk_d")"
				if [ -d "$_lk_d" ] && [ ! -L "$_lk_d" ] && [ "$_lk_q" = dead ]; then
					rm -f "$_lk_d/pid" 2>/dev/null
					rmdir "$_lk_d" 2>/dev/null && log "lock: recovered a dead owner"
				fi
				aether_lock_release "$_lk_d.reap"
				continue
			fi
			_lk_r="$(aether_lock_owner_state "$_lk_d.reap")"
			# Said once per attempt. This branch is reached on every poll, so
			# a warning per pass put some two hundred identical lines in the
			# log for a single five-second wait.
			if [ "$_lk_r" = dead ] && [ "$_lk_wedged" = 0 ]; then
				_lk_wedged=1
				warn "lock: $(aether_lock_describe "$_lk_d") - refusing unsafe age-based removal"
			fi
		fi
		if [ "$_lk_spent" -ge "$_lk_budget" ] || [ "$_lk_steps" -ge "$_lk_cap" ]; then
			warn "lock: $(aether_lock_describe "$_lk_d") - not acquired within ${_lk_tries}s"
			return 1
		fi
		aether_sleep_ms 20
		if [ "$?" = 1 ]; then
			_lk_spent=$((_lk_spent + 1000))
		else
			_lk_spent=$((_lk_spent + 20))
		fi
		_lk_steps=$((_lk_steps + 1))
	done
}

# One line that says which lock it is and why it could not be taken. "lock:
# acquisition timed out" on its own named neither the lock nor its holder,
# and the router log showed thirty-nine of them in forty minutes with no way
# to tell a status poll that arrived while another was still measuring from
# a lock left behind by a killed process.
#
#   connectivity.lock is held by process 4123 (zgz-test)
#   connectivity.lock records a dead owner; the next contender recovers it
#   connectivity.lock is wedged: a dead owner under an abandoned recovery marker
#   connectivity.lock has no usable owner identity
aether_lock_describe() {
	local _al_dir="${1:-}" _al_name _al_state _al_pid _al_comm
	_al_name="${_al_dir##*/}"
	case "$_al_name" in ''|.|..|*[!A-Za-z0-9._-]*) _al_name='lock' ;; esac
	case "$_al_dir" in */*) : ;; *) _al_name='lock' ;; esac
	_al_state="$(aether_lock_state "$_al_dir")"
	case "$_al_state" in
		held)
			_al_pid="$(sed -n '1p' "$_al_dir/pid" 2>/dev/null)"
			_al_pid="${_al_pid%% *}"
			case "$_al_pid" in ''|*[!0-9]*) _al_pid='' ;; esac
			[ -n "$_al_pid" ] || { printf '%s is held by another process' "$_al_name"; return 0; }
			_al_comm="$(cat "/proc/$_al_pid/comm" 2>/dev/null)" || _al_comm=''
			case "$_al_comm" in ''|*[!A-Za-z0-9_.+-]*) _al_comm='' ;; esac
			if [ -n "$_al_comm" ]; then
				printf '%s is held by process %s (%s)' "$_al_name" "$_al_pid" "$_al_comm"
			else
				printf '%s is held by process %s' "$_al_name" "$_al_pid"
			fi
			;;
		recoverable) printf '%s records a dead owner; the next contender recovers it' "$_al_name" ;;
		wedged)      printf '%s is wedged: a dead owner under an abandoned recovery marker' "$_al_name" ;;
		free)        printf '%s is free' "$_al_name" ;;
		*)           printf '%s has no usable owner identity' "$_al_name" ;;
	esac
	return 0
}

# aether_lock_try DIR   0 got it, 2 somebody alive holds it, 1 it cannot be used
#
# For the callers that never meant to wait: a status poll that finds its
# check already running wants to know only that, and to leave again without
# a word. Waiting was never going to help - the holder is a probe of the
# same tunnel that is already taking its time over a dead one - so those
# callers asked for zero patience and every collision was logged as a
# timeout. A lock held by a live process is now reported as "busy", quietly.
# What is not normal is still said, and said by name: a dead owner is
# recovered on the spot, and a lock whose ownership cannot be established is
# refused with the reason.
#
# Busy is not entirely silent. A holder that never finishes is a status page
# standing still, so the first caller turned away says so, and then at most
# one line per lock every five minutes.
aether_lock_try() {
	local _at_d="${1:-}" _at_state _at_now _at_last _at_mark _at_rc=1 _at_why
	[ -n "$_at_d" ] || return 1
	if mkdir "$_at_d" 2>/dev/null; then
		if aether_lock_identity > "$_at_d/pid" 2>/dev/null; then return 0; fi
		rm -f "$_at_d/pid" 2>/dev/null; rmdir "$_at_d" 2>/dev/null
		return 1
	fi
	_at_state="$(aether_lock_state "$_at_d")"
	case "$_at_state" in
		held)        _at_rc=2; _at_why='a later caller stepped aside' ;;
		free)        aether_lock_acquire "$_at_d" 1; return $? ;;
		recoverable) aether_lock_acquire "$_at_d" 2; return $? ;;
		*)           _at_rc=1; _at_why='the operation did not run' ;;
	esac
	_at_mark="$ZGZ_RUN/${_at_d##*/}.busy"
	_at_now="$(date +%s 2>/dev/null)" || _at_now=0
	case "$_at_now" in ''|*[!0-9]*) _at_now=0 ;; esac
	_at_last="$(cat "$_at_mark" 2>/dev/null)" || _at_last=0
	case "$_at_last" in ''|*[!0-9]*) _at_last=0 ;; esac
	[ "$_at_now" -ge "$_at_last" ] 2>/dev/null && [ $((_at_now - _at_last)) -lt 300 ] && return "$_at_rc"
	{ printf '%s\n' "$_at_now" > "$_at_mark.$$" && mv -f "$_at_mark.$$" "$_at_mark"; } 2>/dev/null || rm -f "$_at_mark.$$" 2>/dev/null
	warn "lock: $(aether_lock_describe "$_at_d") - $_at_why"
	return "$_at_rc"
}
# Reports the observable state of a lock so a caller (ubus, LuCI, zgz-test) can
# tell the real situations apart instead of guessing:
#   free         - nobody holds it
#   held         - a live process holds it
#   recoverable  - the recorded owner is provably dead; the next contender reclaims it
#   wedged       - ownership cannot be established and a reaper marker is present
#   unknown      - the directory exists but carries no usable identity
# Automatic reclamation of an abandoned reaper marker is deliberately NOT added:
# test/test-aether-state.sh asserts that a stale marker must never be reclaimed
# automatically, and that fail-closed contract is correct. What was missing was
# visibility, so the state is now reportable instead of hidden behind a warning.
aether_lock_state() {
	local _ls_dir="${1:-}" _ls_state
	[ -n "$_ls_dir" ] || { echo unknown; return 0; }
	if [ -L "$_ls_dir" ] || { [ -e "$_ls_dir" ] && [ ! -d "$_ls_dir" ]; }; then
		echo unknown
		return 0
	fi
	if [ ! -e "$_ls_dir" ]; then echo free; return 0; fi
	_ls_state="$(aether_lock_owner_state "$_ls_dir")"
	case "$_ls_state" in
		live) echo held ;;
		dead)
			# Acquisition cannot recover a dead owner while an abandoned
			# reaper exists. Report that accurately, without evicting either.
			if [ -e "$_ls_dir.reap" ] || [ -L "$_ls_dir.reap" ]; then
				if [ "$(aether_lock_owner_state "$_ls_dir.reap")" = live ]; then
					echo held
				else
					echo wedged
				fi
			else
				echo recoverable
			fi ;;

		*)
			if [ -d "$_ls_dir.reap" ]; then echo wedged; else echo unknown; fi
			;;
	esac
}

# Releases the lock only when its complete recorded identity matches this
# process. In particular, a PID-only record is not accepted when this process
# can provide start ticks: that would reintroduce the PID-reuse ambiguity.
aether_lock_release() {
	local _lr_dir="${1:-}" _lr_identity
	[ -n "$_lr_dir" ] || return 1
	[ -d "$_lr_dir" ] && [ ! -L "$_lr_dir" ] || return 0
	[ -f "$_lr_dir/pid" ] && [ ! -L "$_lr_dir/pid" ] || return 0
	_lr_identity="$(aether_lock_identity)" || return 0
	[ "$(cat "$_lr_dir/pid" 2>/dev/null)" = "$_lr_identity" ] || return 0
	if rm -f "$_lr_dir/pid" 2>/dev/null && rmdir "$_lr_dir" 2>/dev/null; then
		return 0
	fi
	warn "lock: failed to remove owned lock directory"
	return 1
}

# Link settings and the older per-node options describe the same entry hop.
aether_entry_setting() {
	case "$1" in fm) _aes_option=aether_exit_finalmask ;; dialMode) _aes_option=aether_exit_dial_mode ;; *) return 1 ;; esac
	_aes_id="$(bridge_id)" || return 1
	uci -q get "zirgozar.$_aes_id.$_aes_option" 2>/dev/null && return 0
	# The link's own setting, from the same strict reader as everything else
	# (a second parser here could accept a document the helper refuses).
	json_top_value "$ZGZ_ETC/bridge.json" "$1"
	return 0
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

# Does the tunnel need its helper program running? For a hysteria2, tuic or
# AmneziaWG node only while Xray is the engine - sing-box speaks those itself.
# For WARP and OpenVPN always.
bridge_wanted() {
	[ -s "$ZGZ_ETC/bridge.json" ] || return 1
	bridge_is_warp && return 0
	bridge_is_ovpn && return 0
	bridge_is_aether && return 0
	bridge_is_l2tp && return 0
	bridge_is_ppp && return 0
	bridge_is_ikev2 && return 0
	bridge_is_own && return 0
	[ "${1:-$(active_engine)}" = "xray" ] && return 0
	return 1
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
sbconfig() {
	_sb_level="$(cfg loglevel warning)"
	_sb_pin=""
	sb_certpin "$(engine_singbox_path)" && _sb_pin=1
	[ "$(cfg_bool log_node 1)" = "1" ] || _sb_level=none
	ucode "$ZGZ_LIB/zgz-sbconfig" \
		geoview="$(geoview_path)" geodir="$(geo_dir 2>/dev/null)" \
		rsdir="$ZGZ_RUN/rs" api="$(cfg_port api_port 10853)" \
		bridge="$ZGZ_ETC/bridge.json" bridgeport="$(cfg_port bridge_port 10808)" etc="$ZGZ_ETC" \
		mark="$ZGZ_OUT_MARK" level="$_sb_level" certpin="$_sb_pin" "$@"
}

# Does this sing-box pin a server's certificate by its hash - 1.15 on?
sb_certpin() {
	[ -n "$1" ] && [ -x "$1" ] || return 1
	core_version_cached "$1" | awk -F. '{ exit !(($1 + 0) > 1 || (($1 + 0) == 1 && ($2 + 0) >= 15)) }'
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
	if [ "${TEST_ENGINE:-$(core_engine)}" = "singbox" ] && _tc_sb="$(engine_singbox_path)" && [ -x "$_tc_sb" ]; then
		if sbconfig mode=test level=none < "$_tc_cfg" > "$_tc_cfg.sb" 2>/dev/null &&
		   "$_tc_sb" check -c "$_tc_cfg.sb" >/dev/null 2>&1; then
			mv -f "$_tc_cfg.sb" "$_tc_cfg"
			echo "singbox $_tc_sb"
			return 0
		fi
		rm -f "$_tc_cfg.sb"
	fi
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
		"$ZGZ_LIB/zgz-mkconfig" "$@"
	fi
}

# The command line that runs a configuration, and the one that only checks it.
core_run_args() {
	if [ "$1" = "singbox" ]; then echo "run -c $2"; else echo "run -config $2"; fi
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
	case "$(cfg core_engine xray)" in
		singbox-lx) singbox_lx_path ;;
		singbox|sing-box) singbox_path ;;
		*)
			if grep -qE '"type"[ 	]*:[ 	]*"(amneziawg|naive)"' "$ZGZ_ETC/bridge.json" 2>/dev/null; then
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
	LC_ALL=C awk -v LIMIT=1000 -f "$ZGZ_LIB/zgz-parse" 2>/dev/null | cut -f3,6 | while IFS="$(printf '\t')" read -r _mc_p _mc_j; do
		case "$_mc_p" in
			hysteria2|hysteria|tuic|anytls|snell|ssh|ssplugin|openconnect|tailscale)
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
				if printf '%s' "$_mc_j" | grep -qE '"(fm|dialMode)":"[^" ]'; then
					[ -x "$(core_dir)/xray-patterniha" ] || echo xray-patterniha
				fi ;;
			openvpn)
				command -v openvpn >/dev/null 2>&1 || [ -x /usr/sbin/openvpn ] || echo OpenVPN ;;
		esac
	done | awk '!seen[$0]++'
	return 0
}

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
# patterniha's build is not among them: it is newer than the official one
# more often than not, and "newest first" made it the core under Auto too,
# and the one the Xray row of the Update page spoke of. It comes last, for a
# configuration no official Xray will take - a VLESS or Trojan without TLS
# to a public address - and first only when the Active core names it (see
# xray_preferred).
xray_by_version() {
	_xbv_p="$(core_dir)/xray-patterniha"
	for _xv in $(xray_paths); do
		[ -x "$_xv" ] || continue
		[ "$_xv" = "$_xbv_p" ] && continue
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
	[ -x "$_xbv_p" ] && echo "$_xbv_p"
	return 0
}

# The newest official Xray, for the Xray row of the Update page: patterniha's
# has a row of its own.
xray_official() {
	for _xo in $(xray_by_version); do
		[ "$_xo" = "$(core_dir)/xray-patterniha" ] && continue
		echo "$_xo"
		return 0
	done
	return 1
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
		*/aether) "$1" --version 2>/dev/null | awk 'NR == 1 { print $2 }' ;;
		# "OpenVPN 2.7.7 arm-openwrt-linux-gnu [SSL (OpenSSL)] ..."
		*openvpn*)  "$1" --version 2>/dev/null | awk 'NR == 1 && $1 == "OpenVPN" { print $2 }' ;;
		*sing-box*) "$1" version 2>/dev/null | sed -n 's/^sing-box version //p' | head -1 ;;
		*geoview*)  "$1" -version 2>/dev/null | awk 'NR == 1 && $1 == "Geoview" { print $2 }' ;;
		# "Mihomo Meta v1.19.32 linux arm ..."
		*mihomo*)   "$1" -v 2>/dev/null | awk 'NR == 1 { print $3 }' ;;
		# "HAProxy version 3.2.21-..."
		*haproxy*) "$1" -v 2>/dev/null | awk 'NR == 1 { sub(/-.*/, "", $3); print $3 }' ;;
		# "shadowsocks 1.25.0"
		*sslocal*)  "$1" --version 2>/dev/null | awk 'NR == 1 { print $2 }' ;;
		# warp-plus says it on stderr, as the tag it was built from:
		# "refs/tags/v1.2.6".
		*warp-plus*|*vwarp*) "$1" version 2>&1 | head -1 | sed 's|^refs/tags/||' ;;
		# Xray prints "Xray 26.9.9 (...)", a sing-box under any file name prints
		# "sing-box version 1.14.2".
		*)          "$1" version 2>/dev/null | head -1 | awk '$1 == "sing-box" { print $3; next } { print $2 }' ;;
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
	df -k "$_p" 2>/dev/null | awk 'NR > 1 && $4 ~ /^[0-9]+$/ { printf "%.0f\n", $4 * 1024; f = 1; exit } END { if (!f) print 0 }'
	return 0
}

# What the server says a download will weigh, without downloading it.
# Redirects are followed: both GitHub raw and the release URLs use them, and
# a HEAD that stops at the redirect reports nothing.
remote_size() {
	curl -fsSLI --connect-timeout 10 --max-time 30 "$1" 2>/dev/null |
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

# download_checked <url> <destination> [expected-bytes]
#
# Downloads beside the destination so that the temporary file and the final
# one share a filesystem - a download into /tmp that is then moved to /etc
# would have checked the space on the wrong disk and filled flash anyway -
# and only replaces the destination once the whole thing has arrived.
download_checked() {
	_url="$1"
	_dest="$2"
	_size="${3:-}"
	_dir="$(dirname "$_dest")"
	mkdir -p "$_dir" || return 1

	[ -n "$_size" ] || _size="$(remote_size "$_url")"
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
	for _dl_try in "$_url" $(mirrors_for "$_url"); do
		if curl -fsSL --connect-timeout 15 --max-time 900 --retry 2 -o "$_dl_part" "$_dl_try"; then
			_dl_ok=1
			[ "$_dl_try" = "$_url" ] || log "$_url was unreachable - took it from $_dl_try instead"
			break
		fi
		rm -f "$_dl_part"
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
ZGZ_GEO_SEARCH="${ZGZ_GEO_SEARCH-/usr/share/xray /usr/local/share/xray /usr/share/v2ray}"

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
# once per boot and remembered.
nft_probe() {
	_what="$1"
	_cache="$ZGZ_RUN/caps.$_what"
	if [ -f "$_cache" ]; then
		[ "$(cat "$_cache" 2>/dev/null)" = "1" ] && return 0
		return 1
	fi

	case "$_what" in
		tproxy) _rule='meta l4proto tcp tproxy ip to 127.0.0.1:65500 accept' ;;
		socket) _rule='meta l4proto tcp socket transparent 1 accept' ;;
		*) return 1 ;;
	esac

	if printf 'table inet zgz_probe {\n chain c {\n  type filter hook prerouting priority mangle; policy accept;\n  %s\n }\n}\n' "$_rule" | nft -f - >/dev/null 2>&1; then
		nft delete table inet zgz_probe >/dev/null 2>&1 || true
		echo 1 > "$_cache" 2>/dev/null || true
		return 0
	fi
	nft delete table inet zgz_probe >/dev/null 2>&1 || true
	echo 0 > "$_cache" 2>/dev/null || true
	return 1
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
#
# aether_lock_recover DIR   0 the lock can now be taken by mkdir, 1 it is held
#
# The recovery the shared protocol refuses on purpose. `aether_lock_acquire`
# fails closed on a lock that carries no usable identity (`unknown`) or whose
# dead owner lies under an abandoned recovery marker (`wedged`), because it
# has no atomic way to claim the abandoned marker. This has one: renaming a
# directory is atomic within a filesystem, so of two callers that each try to
# move the dead marker aside exactly one succeeds, and the other finds
# nothing to move. Only the choosing lock - the one operation without which
# the router can never connect again - is worth this extra step; a status
# poll can simply come back a minute later.
#
# Nothing is removed on the strength of its age. The marker is moved only
# when its recorded owner is provably dead (gone, or a different process on a
# reused pid), and the lock itself only under the marker, after its owner has
# been read again and found not to be alive.
aether_lock_recover() {
	local _rv_dir="${1:-}" _rv_stale _rv_why
	[ -n "$_rv_dir" ] || return 1
	case "$(aether_lock_state "$_rv_dir")" in
		free) return 0 ;;
		held) return 1 ;;
		recoverable) return 0 ;;
	esac
	_rv_why="$(aether_lock_describe "$_rv_dir")"
	if ! mkdir "$_rv_dir.reap" 2>/dev/null; then
		[ "$(aether_lock_owner_state "$_rv_dir.reap")" = dead ] || return 1
		_rv_stale="$_rv_dir.reap.stale.$$"
		mv "$_rv_dir.reap" "$_rv_stale" 2>/dev/null || return 1
		rm -rf "$_rv_stale" 2>/dev/null
		mkdir "$_rv_dir.reap" 2>/dev/null || return 1
	fi
	aether_lock_identity > "$_rv_dir.reap/pid" 2>/dev/null || { rmdir "$_rv_dir.reap" 2>/dev/null; return 1; }
	# Under the marker the lock is read once more, by owner rather than by
	# state: with the marker held by this process the state of a lock whose
	# owner died would read `held`, on account of the marker itself.
	[ "$(aether_lock_owner_state "$_rv_dir")" = live ] || {
		rm -f "$_rv_dir/pid" 2>/dev/null
		rmdir "$_rv_dir" 2>/dev/null && log "lock: recovered - $_rv_why"
	}
	aether_lock_release "$_rv_dir.reap"
	return 0
}

# One lock for choosing and connecting: the web page's Connect, the healer
# and a scheduled start all come through here, and two of them at once would
# measure into the same ports and restart the service under each other.
#
# It keeps the same owner record as every other lock in this program - pid
# and process start tick - and asks the shared lock code what it sees, so:
#
#   held by a live process   the caller is told it is busy, and by whom
#   a dead owner             recovered at once, under the recovery marker, so
#                            two callers cannot both take the same lock over
#   a reused pid             a process that now exists but did not take the
#                            lock is not mistaken for its holder. Before, a
#                            bare `kill -0` was all there was, and the lock
#                            left by pid 900 was handed to whatever pid 900
#                            had since become.
#
# A lock with no usable identity is still given three seconds for its owner
# to appear in: it may be one just taken, between the mkdir and the write of
# the pid. After that it is recovered by `aether_lock_recover` rather than by
# `rm -rf` followed by a second mkdir - between those two steps another
# caller can do the same, and both hold it.
zgz_lock() {
	local _zl_dir="$ZGZ_RUN/lock" _zl_wait=0 _zl_state
	if mkdir "$_zl_dir" 2>/dev/null; then
		aether_lock_identity > "$_zl_dir/pid" 2>/dev/null || { rm -f "$_zl_dir/pid" 2>/dev/null; rmdir "$_zl_dir" 2>/dev/null; return 1; }
		return 0
	fi
	_zl_state="$(aether_lock_state "$_zl_dir")"
	while :; do
		case "$_zl_state" in
			held) return 1 ;;
			free)        aether_lock_acquire "$_zl_dir" 1; return $? ;;
			recoverable) aether_lock_acquire "$_zl_dir" 2; return $? ;;
			wedged) break ;;
		esac
		# No usable owner yet.
		[ "$_zl_wait" -lt 3 ] || break
		sleep 1
		_zl_wait=$((_zl_wait + 1))
		_zl_state="$(aether_lock_state "$_zl_dir")"
	done
	aether_lock_recover "$_zl_dir" || return 1
	aether_lock_acquire "$_zl_dir" 2
}

# Only the lock this process holds, and only for as long as its identity is
# the one recorded: a lock taken over since belongs to someone else now.
zgz_unlock() {
	aether_lock_release "$ZGZ_RUN/lock"
	return 0
}

# Who holds the choosing lock, for the message that says the caller is
# leaving the work to them.
zgz_lock_holder() {
	aether_lock_describe "$ZGZ_RUN/lock"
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

# Is this tunnel's own core running? Matched on the configuration path, so it
# holds for whichever core was chosen and cannot be confused with someone
# else's.
tunnel_running() {
	pgrep -f "run -c(onfig)? $ZGZ_CONFIG_JSON" >/dev/null 2>&1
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
	set -- $(direct_dns)
	[ "$#" = 3 ] || return 1
	# dnsmasq's ordinary upstream transport is UDP. An explicitly TCP-only
	# direct resolver stays in the core instead of silently changing transport.
	[ "$1" = udp ] || return 1
	printf '%s\n' "$2" | awk -F. 'NF != 4 { exit 1 } { for(i=1;i<=4;i++) if($i !~ /^[0-9]+$/ || $i>255) exit 1 }' || return 1
	case "$3" in ''|*[!0-9]*) return 1 ;; esac
	[ "$3" -gt 0 ] && [ "$3" -le 65535 ] || return 1
	printf '%s %s %s\n' "$1" "$2" "$3"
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
		udp|tcp)
			if [ -n "$_dd_v" ]; then
				_dd_a="${_dd_v%%#*}"; _dd_port="53"
				case "$_dd_v" in
					*#*) _dd_port="${_dd_v#*#}" ;;
					*.*.*.*:*) _dd_a="${_dd_v%:*}"; _dd_port="${_dd_v##*:}" ;;
				esac
				_dd_port="$(canon_port "$_dd_port")" || _dd_port=53
				echo "$_dd_p $_dd_a $_dd_port"
				return 0
			fi
			;;
	esac
	# Auto. dnsmasq's own upstream first - but only the
	# plain ones: an entry with a slash in it answers for one domain only.
	for _dd_s in $(uci -q get 'dhcp.@dnsmasq[0].server' 2>/dev/null); do
		case "$_dd_s" in */*|'') continue ;; esac
		_dd_a="${_dd_s%%#*}"; _dd_port="${_dd_s#*#}"
		[ "$_dd_port" = "$_dd_s" ] && _dd_port=53
		case "$_dd_a" in *.*.*.*) : ;; *) continue ;; esac
		_dd_port="$(canon_port "$_dd_port")" || _dd_port=53
		# One of our own listeners is not a way out of the tunnel.
		[ "$_dd_a" = "127.0.0.1" ] && [ "$_dd_port" = "$(cfg_port dns_port 1053)" ] && continue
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

# One name, resolved through the direct resolver rather than the router's own
# - see above for why. Prints the first IPv4 address, or nothing.
resolve_direct_all() {
	local _rd_s _rd_answer
	case "$1" in
		'') return 1 ;;
		*:*)
			case "$1" in *[!0-9A-Fa-f:.]*) return 1 ;; esac
			printf '%s\n' "$1"; return 0 ;;
		*[!0-9.]*) : ;;
		*) echo "$1"; return 0 ;;
	esac
	set -- "$1" ${ZGZ_DDNS:-$(direct_dns)}
	[ -n "${3:-}" ] || return 1
	# busybox nslookup takes the server as its second argument, with its port
	# after a colon; the answer section is everything after the server's own
	# "Address" line. It speaks UDP only, so a resolver set to TCP is asked
	# over UDP, at the same address and port.
	_rd_s="$3"
	case "${4:-53}" in 53|'') : ;; *[!0-9]*) : ;; *) _rd_s="$3:$4" ;; esac
	_rd_answer="$(bounded 4 nslookup "$1" "$_rd_s" 2>/dev/null | awk '
		/^Name:/ { named = 1; next }
		named && /^Address/ {
			for (i = 2; i <= NF; i++)
				if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ ||
				    ($i ~ /:/ && $i ~ /^[0-9A-Fa-f:.]+$/)) print $i
		}')"
	if [ -n "$_rd_answer" ]; then printf '%s\n' "$_rd_answer"; return 0; fi
	# The router resolver remains reachable when DNS protection rejects an
	# unmarked direct query. Do not disable that protection for bootstrap.
	bounded 4 nslookup "$1" 127.0.0.1 2>/dev/null | awk '
		/^Name:/ { named = 1; next }
		named && /^Address/ {
			for (i = 2; i <= NF; i++)
				if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ ||
				    ($i ~ /:/ && $i ~ /^[0-9A-Fa-f:.]+$/)) print $i
		}'
	return 0
}

resolve_direct() {
	resolve_direct_all "$1" | awk '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { print; exit }'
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
		_wn_id="$(json_text_value "$_wn_p" id)"
		case "$_wn_id" in *[!A-Za-z0-9_]*) _wn_id='' ;; esac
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
	_xm_set="$(for _x in $(xray_by_version); do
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
	for _x in $(xray_by_version); do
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
	_mn_id="$(json_text_value "$1" id)"
	case "$_mn_id" in *[!A-Za-z0-9_]*) _mn_id='' ;; esac
	[ -s "$(warp_dir "$_mn_id")/masque_config.json" ] || return 1
	xray_has_masque
}

# The outbound of one hand-added node, tagged chain-<section>, for the
# outbounds that name it as their dialer. Only the first link of the section
# is used, and it is never itself given a dialer: a chain is one hop deep, so
# two sections naming each other cannot become a loop.
chain_outbound() {
	_co_link="$(uci -q get "zirgozar.$1.link" 2>/dev/null)" || _co_link=""
	if [ -n "$_co_link" ]; then
		# A WARP node is read with its section, which names its account.
		_co_link="$(section_links "$1")"
		_co="$(printf '%s\n' "$_co_link" | LC_ALL=C awk -v LIMIT=1 -f "$ZGZ_LIB/zgz-parse" 2>/dev/null | head -1)"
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
	case "$(printf '%s' "$_co" | cut -f3)" in
		# A pre-proxy Xray cannot speak cannot be dialled through by Xray.
		hysteria2|hysteria|tuic|anytls|snell|naive|openconnect|tailscale|ssh|ssplugin|ssr|ssrust|mieru|shadowquic|trusttunnel|openvpn|amneziawg|l2tp|pptp|sstp|ikev2|aether) return 1 ;;
	esac
	printf '%s\n' "$_co" | cut -f6- | DOMSTRAT="${DOMSTRAT:-}" decorate |
		sed -e "s/^{/{\"tag\":\"chain-$1\",/"
	return 0
}

# Every chain-<section> the given outbounds dial through, as outbounds of
# their own, one per line, each once.
chain_outbounds() {
	local dependencies
	dependencies="$(printf '%s\n' "$1" | grep -o '"dialerProxy":"chain-[A-Za-z0-9_]*"' | sort -u |
		sed 's/.*"chain-\([A-Za-z0-9_]*\)"/\1/' | while read -r _cs; do
			[ -n "$_cs" ] || continue
			chain_outbound "$_cs" || warn "the pre-proxy '$_cs' could not be read - it has been deleted, or Xray cannot speak it"
		done)"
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
NODE_EXTRA_KEYS="ech ech_repack tls_pin cert_name tls_pem cipher_suites user_agent finalmask dial_mode tcp_fast_open tcp_mptcp domain_strategy happy_eyeballs warpplus ws_heartbeat grpc_idle grpc_health grpc_window grpc_permit kcp_mtu kcp_tti kcp_uplink kcp_downlink kcp_read kcp_write kcp_congestion sb_mux sb_mux_streams sb_mux_padding sb_brutal_up sb_brutal_down wg_system ssrust hy_portmap"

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
section_links() {
	_sl_link="$(uci -q get "zirgozar.$1.link" 2>/dev/null)" || return 1
	[ -n "$_sl_link" ] || return 1
	_sl_name="$(uci -q get "zirgozar.$1.name" 2>/dev/null)" || _sl_name=""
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
' get "zirgozar.$1.balancing_node" 2>/dev/null
}

node_records() {
	local stored_record
	stored_record="$(uci -q get "zirgozar.$1.record" 2>/dev/null)" || stored_record=''
	if [ -n "$stored_record" ]; then
		printf '%s\n' "$stored_record" | awk -F'\t' -v label="$(uci -q get "zirgozar.$1.name")" 'BEGIN {OFS="\t"} {if (label!="") $2=label; print}'
		return 0
	fi
	_nd_link="$(uci -q get "zirgozar.$1.link" 2>/dev/null)" || _nd_link=""
	_nd_label="$(uci -q get "zirgozar.$1.name" 2>/dev/null)" || _nd_label="$1"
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
	_nd_recs="$(section_links "$1" | LC_ALL=C awk -v LIMIT="${2:-300}" -f "$ZGZ_LIB/zgz-parse" 2>/dev/null)"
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
	case "$release/$target/$dir" in *[!A-Za-z0-9._~/-]*|'') return 1 ;; esac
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
	http="$(curl -fsSL --connect-timeout 8 --max-time 30 --retry 1 -w '%{http_code}' -o "$index" "$candidate" 2>"$ZGZ_RUN/kmods-fetch.log")" || code=$?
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
		apk) bounded 180 apk add dnsmasq-full || rc=$? ;;
		opkg)
			mkdir -p "$keep/cache"
			bounded 180 opkg --cache "$keep/cache" install --download-only dnsmasq-full || exit 1
			if opkg list-installed dnsmasq 2>/dev/null | grep -q '^dnsmasq '; then
				(cd "$keep/cache" && bounded 60 opkg download dnsmasq) || exit 1
				old=""
				for package in "$keep/cache"/dnsmasq_*.ipk; do [ ! -s "$package" ] || old="$package"; done
				[ -n "$old" ] || exit 1
				# Existing Zirgozar versions depend on the virtual dnsmasq
				# provider. Keep them installed during this offline replacement.
				bounded 60 opkg --force-depends remove dnsmasq || exit 1
			fi
			bounded 180 opkg --cache "$keep/cache" install dnsmasq-full || rc=$?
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
# Use the shared guarded directory-lock implementation so package operations
# get the same bounded wait and fail-closed handling of incomplete owners.
pkg_lock() {
	local lock="$ZGZ_RUN/package.lock"
	aether_lock_acquire "$lock" 5 || { echo "Another package operation is still running." >&2; return 1; }
	ZGZ_PACKAGE_LOCKED=1
	return 0
}

pkg_unlock() {
	if [ "${ZGZ_PACKAGE_LOCKED:-0}" = 1 ]; then
		aether_lock_release "$ZGZ_RUN/package.lock"
		ZGZ_PACKAGE_LOCKED=0
	fi
	return 0
}

pkg_failure() {
	local file="$1" message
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
	tail -n 8 "$file" 2>/dev/null | while IFS= read -r detail; do warn "packages: $detail"; done
	return 0
}

pkg_refresh() {
	local manager="$1" file="$2" attempt partial="${3:-}"
	for attempt in 1 2; do
		if bounded 180 "$manager" update >>"$file" 2>&1; then return 0; fi
		# A missing optional feed must not block signed packages from healthy
		# feeds. Only the dependency installer opts in; core updates stay strict.
		if [ "$manager" = apk ] && [ "$partial" = partial ] &&
		   grep -qE '[1-9][0-9]* unavailable, 0 stale;' "$file" &&
		   grep -qE '[1-9][0-9]* distinct packages available' "$file" &&
		   ! grep -qiE 'signature|untrusted|certificate|SSL.*error|TLS.*error' "$file"; then
			warn "Some package indexes are unavailable; trying required packages from the available signed indexes."
			return 0
		fi
		[ "$attempt" = 1 ] && grep -qiE 'timed? out|timeout|connection|temporary error|name resolution|DNS|resolve' "$file" || break
		sleep 1
	done
	pkg_failure "$file"
	return 1
}
