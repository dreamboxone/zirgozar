#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# rig.sh - stand the router's scripts up somewhere that is not a router.
#
# Sourced by the tests. It lays the real scripts out in a throwaway tree,
# points every root at it, and puts a stand-in `uci` on the path so that
# settings can be varied without a router to vary them on.
#
# The point is that the tests exercise the shipped scripts themselves. A test
# that reimplements what it is testing proves only that two things agree.

RIG_SRC="$(cd "$(dirname "$0")/.." && pwd)"
# A per-process default keeps independently launched suites from deleting or
# overwriting one another's fixtures; UID in the name also avoids sudo leftovers.
RIG="${RIG_ROOT:-${TMPDIR:-/tmp}/zgz-rig-$(id -u 2>/dev/null || echo 0)-$$}"

rig_setup() {
	rm -rf "$RIG" 2>/dev/null || true
	if [ -e "$RIG" ] && [ ! -w "$RIG" ]; then
		# A tree we cannot remove (left by another user): start a fresh one.
		RIG="$(mktemp -d "${TMPDIR:-/tmp}/zgz-rig.XXXXXX")"
	fi
	mkdir -p "$RIG/lib" "$RIG/etc" "$RIG/run" "$RIG/bin" "$RIG/core" "$RIG/var/etc"

	for f in "$RIG_SRC"/package/zirgozar/files/zgz-*; do
		cp "$f" "$RIG/lib/$(basename "$f")"
	done
	chmod +x "$RIG"/lib/* 2>/dev/null || true

	: > "$RIG/uci.conf"

	cat > "$RIG/bin/uci" <<'UCI'
#!/bin/sh
# Stand-in for uci. Understands exactly what these scripts ask of it.
#
# The main section is written as "key=value"; any other section - a node
# added by hand, named as a pre-proxy - as "section.key=value". A get of a
# section that has nothing exits 1, as the real one does: that is how the
# scripts tell a node that is there from one that is not.
_get=""; _key=""; _delimiter=""; _next_delimiter=0
for a in "$@"; do
	if [ "$_next_delimiter" = 1 ]; then _delimiter="$a"; _next_delimiter=0; continue; fi
	case "$a" in
		-d) _next_delimiter=1 ;;
		get) _get=1 ;;
		zirgozar.config.*) _key="${a#zirgozar.config.}" ;;
		zirgozar.*.*) _key="${a#zirgozar.}" ;;
	esac
done
# A show lists the sections a node is written into, as the real one does.
case " $* " in
	*" show "*)
		sed -n 's/^\([A-Za-z0-9_]*\)\.link=.*/zirgozar.\1=node/p' "${ZGZ_TEST_UCI:-/dev/null}" 2>/dev/null
		exit 0 ;;
esac
if [ -n "$_get" ] && [ -n "$_key" ]; then
	_v="$(awk -v k="$_key" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "${ZGZ_TEST_UCI:-/dev/null}" 2>/dev/null)"
	[ -n "$_v" ] || exit 1
	if [ -n "$_delimiter" ]; then
		case "$_key" in *.balancing_node) printf '%s\n' "$_v" | tr ' ' "$_delimiter"; exit 0 ;; esac
	fi
	printf '%s\n' "$_v"
fi
exit 0
UCI
	chmod +x "$RIG/bin/uci"

	# A core the scripts can find and run. On a machine where the real binary
	# has a different name or extension, this is what bridges the gap.
	if [ -n "$RIG_XRAY" ] && [ -x "$RIG_XRAY" ]; then
		printf '#!/bin/sh\nexec "%s" "$@"\n' "$RIG_XRAY" > "$RIG/core/xray"
		chmod +x "$RIG/core/xray"
	fi

	ZGZ_LIB="$RIG/lib"
	ZGZ_ETC="$RIG/etc"
	ZGZ_RUN="$RIG/run"
	ZGZ_OWN_DIR="$RIG/core"
	ZGZ_CONFIG_JSON="$RIG/var/etc/zirgozar.json"
	ZGZ_TEST_UCI="$RIG/uci.conf"
	PATH="$RIG/bin:$PATH"
	# The watcher Aether starts beside itself (zgz-tunnel watch) is started by
	# no suite unless the suite says so: it would go on probing a stand-in
	# Aether's port for as long as the stand-in runs.
	ZGZ_AETHER_CARRIER_WATCH="${ZGZ_AETHER_CARRIER_WATCH:-0}"
	export ZGZ_LIB ZGZ_ETC ZGZ_RUN ZGZ_OWN_DIR ZGZ_CONFIG_JSON ZGZ_TEST_UCI PATH ZGZ_AETHER_CARRIER_WATCH
}

# rig_set key value
rig_set() {
	sed -i "/^$1=/d" "$RIG/uci.conf" 2>/dev/null || true
	printf '%s=%s\n' "$1" "$2" >> "$RIG/uci.conf"
}

rig_clear() { : > "$RIG/uci.conf"; }

# rig_stateful_uci - replace the stand-in `uci` with one that models UCI's
# staged (delta) and committed state, and that can fail on demand:
#
#   $RIG/txn.fail.set      N   the Nth `uci set` fails (exit 1)
#   $RIG/txn.fail.setfrom  N   every `uci set` from the Nth on fails
#   $RIG/txn.fail.commit   once|always|partial|partialfail
#   $RIG/txn.sig.set       "N SIG"  on the Nth set the stub signals its parent
#   $RIG/txn.ops           running count of sets (delete the file to reset)
#
# Every set/delete/commit is still appended to $ZGZ_RUN/uci.calls as before.
rig_stateful_uci() {
	[ -x "$RIG/bin/uci.real" ] || mv "$RIG/bin/uci" "$RIG/bin/uci.real"
	cat > "$RIG/bin/uci" <<'UCI'
#!/bin/sh
R="$(dirname "$ZGZ_TEST_UCI")"
STG="$R/txn.staged"; CONF="$ZGZ_TEST_UCI"
verb=""; arg=""
for a in "$@"; do
	case "$a" in
		-*) ;;
		set|get|commit|revert|delete) [ -n "$verb" ] || verb="$a" ;;
		*) [ -z "$arg" ] && [ -n "$verb" ] && arg="$a" ;;
	esac
done
key="${arg#zirgozar.config.}"; key="${key%%=*}"
unstage() { [ -f "$STG" ] && { grep -v "^[a-z]* $key " "$STG" > "$STG.n"; mv "$STG.n" "$STG"; }; return 0; }
case "$verb" in
	set)
		echo "$*" >> "$ZGZ_RUN/uci.calls"
		n=$(cat "$R/txn.ops" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$R/txn.ops"
		[ "$(cat "$R/txn.fail.set" 2>/dev/null)" = "$n" ] && exit 1
		sf="$(cat "$R/txn.fail.setfrom" 2>/dev/null)"; [ -n "$sf" ] && [ "$n" -ge "$sf" ] && exit 1
		if [ -f "$R/txn.sig.set" ]; then
			set -- $(cat "$R/txn.sig.set")
			if [ "$1" = "$n" ]; then kill -"$2" "$PPID"; sleep 1; [ "$2" = KILL ] && exit 1; fi
		fi
		unstage; printf 'set %s %s\n' "$key" "${arg#*=}" >> "$STG"; exit 0 ;;
	delete)
		echo "$*" >> "$ZGZ_RUN/uci.calls"; unstage; printf 'del %s \n' "$key" >> "$STG"; exit 0 ;;
	revert) unstage; exit 0 ;;
	get)
		if [ -f "$STG" ]; then
			line="$(grep "^[a-z]* $key " "$STG" | tail -n 1)"
			case "$line" in
				"set $key "*) printf '%s\n' "${line#set $key }"; exit 0 ;;
				"del $key "*) exit 1 ;;
			esac
		fi
		exec uci.real "$@" ;;
	commit)
		echo "$*" >> "$ZGZ_RUN/uci.calls"
		fc="$(cat "$R/txn.fail.commit" 2>/dev/null)"
		if [ "$fc" = always ]; then exit 1; fi
		# partial / partialfail: the commit really writes, then reports failure
		# (partialfail also fails every later commit, so a rollback cannot be written).
		partial=""
		if [ "$fc" = partial ]; then rm -f "$R/txn.fail.commit"; partial=1; fi
		if [ "$fc" = partialfail ]; then echo always > "$R/txn.fail.commit"; partial=1; fi
		if [ "$fc" = once ]; then rm -f "$R/txn.fail.commit"; exit 1; fi
		if [ -f "$STG" ]; then
			while read -r op k v; do
				sed -i "/^$k=/d" "$CONF"
				[ "$op" = set ] && printf '%s=%s\n' "$k" "$v" >> "$CONF"
			done < "$STG"
			: > "$STG"
		fi
		[ -z "$partial" ] || exit 1
		exit 0 ;;
esac
exec uci.real "$@"
UCI
	chmod +x "$RIG/bin/uci"
	: > "$RIG/txn.staged"
}

PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); echo "  ok   - $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL - $1"; }
check() { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (expected [$2], got [$1])"; fi; }

rig_report() {
	echo
	echo "$PASS passed, $FAIL failed"
	[ "$FAIL" -eq 0 ]
}
