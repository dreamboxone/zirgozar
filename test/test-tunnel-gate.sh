#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Two things the router log showed missing. A reverse carrier that never came
# up was started again with the same settings every 191 seconds, for good;
# and the network was sent into the tunnel the moment its port listened.

. "$(dirname "$0")/rig.sh"
rig_setup
export ZGZ_LOG="$RIG/run/zirgozar.log"
. "$ZGZ_LIB/zgz-common.sh"
STATE="$ZGZ_RUN/aether-carrier.state"
NOW=1000000

check "$(aether_duration_seconds 30s 30)" 30 'watch interval parses seconds'
check "$(aether_duration_seconds 2m 30)" 120 'watch interval parses minutes'
check "$(aether_duration_seconds 1h 30)" 3600 'watch interval parses hours'
check "$(aether_duration_seconds 100h 30)" 30 'watch interval rejects values above one hour'
check "$(aether_duration_seconds 999999999999s 30)" 30 'watch interval rejects oversized arithmetic input'

# judge KEY STEP GOOD TRIALS RETRY_AT PREV_AGO CAR_AGO UNC_AGO ALT PM
# Writes the state and the two marks, decides, and prints the answer.
judge() {
	rm -f "$STATE" "$ZGZ_RUN/tunnel.carried" "$ZGZ_RUN/tunnel.uncarried"
	[ "$6" = none ] || aether_carrier_state_write "$STATE" "$1" "$2" "$3" "$4" "$5" "$((NOW - $6))" "${10}"
	[ "$7" = none ] || { echo x > "$ZGZ_RUN/tunnel.carried"; touch -d "@$((NOW - $7))" "$ZGZ_RUN/tunnel.carried"; }
	[ "$8" = none ] || { echo x > "$ZGZ_RUN/tunnel.uncarried"; touch -d "@$((NOW - $8))" "$ZGZ_RUN/tunnel.uncarried"; }
	aether_carrier_decide "$STATE" "$NOW" "${JKEY:-$1}" "$9" "${10}" \
		"$(aether_file_time "$ZGZ_RUN/tunnel.carried")" "$(aether_file_time "$ZGZ_RUN/tunnel.uncarried")"
	echo "$CARRIER_STEP $CARRIER_GOOD $CARRIER_TRIALS $CARRIER_MOVE $CARRIER_RESULT"
}

echo "== what the run before decided"
rm -f "$STATE"
judge k 0 - 0 0 none none none 1 auto; check "$?" 0 'a missing state is not an error'
printf 'v1 k 9\n' > "$STATE"

echo "== what a profile starts"
TOR=chain; PSIPHON=reverse; CARRIER_STEP=2; CARRIER_HAS_ALT=1; CARRIER_PM=auto; aether_carrier_apply
check "$TOR $PSIPHON $CARRIER_PROFILE" 'chain off norev' 'without the carrier: the chain stays, the reverse carrier goes'
TOR=reverse; PSIPHON=chain; CARRIER_STEP=1; CARRIER_HAS_ALT=0; aether_carrier_apply
check "$TOR $PSIPHON $CARRIER_PROFILE" 'off chain norev' 'the same for a Tor carrier'
PSIPHON=reverse; CARRIER_STEP=1; CARRIER_HAS_ALT=1; CARRIER_PM=cdn; aether_carrier_apply
check "$CARRIER_PROFILE $CARRIER_PSIPHON_MODE" 'alt auto' 'the other connection mode of cdn is auto'
CARRIER_PM=auto; aether_carrier_apply
check "$CARRIER_PROFILE $CARRIER_PSIPHON_MODE" 'alt cdn' 'the other connection mode of auto is cdn'
aether_carrier_state_write "$STATE" k 1 norev 2 5 6 cdn
check "$(aether_carrier_state_read "$STATE")" 'k 1 norev 2 5 6 cdn' 'the state is written and read whole'
printf 'v1 k 1 nor\n' > "$STATE"
aether_carrier_state_read "$STATE" >/dev/null; check "$?" 1 'a state cut short is refused'

echo "== successful fallback is persisted by its first end-to-end request"
_NOW="$(date +%s)"
aether_carrier_state_write "$STATE" k 1 - 0 0 "$_NOW" auto
ZGZ_AETHER_CARRIER_PROFILE=alt aether_carrier_record_success k
_line="$(aether_carrier_state_read "$STATE")"
set -- $_line
check "$3" alt 'the working alternate profile is persisted immediately'
check "$4" 0 'a first success does not count as a preferred-profile trial'
[ "$5" -gt "$_NOW" ] && [ "$5" -le "$((_NOW + 1800))" ] && ok 'the first preferred retry is scheduled after the base interval' || bad 'the preferred retry deadline is absent or premature'
ZGZ_AETHER_CARRIER_PROFILE=alt aether_carrier_record_success k
check "$(aether_carrier_state_read "$STATE")" "$_line" 'repeated watcher success does not move the deadline'
ZGZ_AETHER_CARRIER_PROFILE=pref aether_carrier_record_success k
check "$(aether_carrier_state_read "$STATE")" "$_line" 'the preferred profile cannot be recorded as a fallback'

echo "== the start that waits for a request"
cat > "$RIG/lib/zgz-test" <<'EOF'
#!/bin/sh
n="$(cat "$ZGZ_RUN/live.calls" 2>/dev/null || echo 0)"; n=$((n + 1)); echo "$n" > "$ZGZ_RUN/live.calls"
[ "$1" = live ] || exit 2
[ "$n" -ge 2 ] || exit 1
echo 120
EOF
for _s in rules dns stats; do printf '#!/bin/sh\necho "$1" >> "%s/%s.calls"\n' "$ZGZ_RUN" "$_s" > "$RIG/lib/zgz-$_s"; done
chmod +x "$RIG/lib/zgz-test" "$RIG/lib/zgz-rules" "$RIG/lib/zgz-dns" "$RIG/lib/zgz-stats"
rm -f "$ZGZ_RUN"/*.calls "$ZGZ_RUN/tunnel.gate.lock"
echo connecting > "$ZGZ_STATUS"
ZGZ_TUNNEL_WAIT_BUDGET=30 ZGZ_TUNNEL_WAIT_SLEEP=1 sh "$ZGZ_LIB/zgz-tunnel" wait; check "$?" 0 'the waiter ends cleanly'
check "$(cat "$ZGZ_STATUS")" ready 'a request that gets through puts the network through the tunnel'
check "$(cat "$ZGZ_RUN/live.calls")" 2 'the first request failed and the second got through'
check "$(tr '\n' ' ' < "$ZGZ_RUN/rules.calls")" 'up dump status ' 'the rules went in, then were written down'
check "$(cat "$ZGZ_RUN/dns.calls")" up 'and the DNS guard'
[ -s "$ZGZ_RUN/dns.applied" ] && ok 'what was put in place was recorded' || bad 'dns.applied was not written'
[ ! -d "$ZGZ_RUN/tunnel.gate.lock" ] && ok 'the waiter released its lock' || bad 'the waiter kept its lock'
grep -q 'Running complete!' "$ZGZ_LOG" && ok 'the start is logged as complete' || bad 'no completion line'

echo "== a start that never carries"
cat > "$RIG/lib/zgz-test" <<'EOF'
#!/bin/sh
[ "$1" = live ] || exit 2
exit 1
EOF
chmod +x "$RIG/lib/zgz-test"
rm -f "$ZGZ_RUN/rules.calls" "$ZGZ_RUN/dns.calls"
echo connecting > "$ZGZ_STATUS"
ZGZ_TUNNEL_WAIT_BUDGET=1 ZGZ_TUNNEL_WAIT_SLEEP=1 sh "$ZGZ_LIB/zgz-tunnel" wait; check "$?" 1 'the wait runs out'
check "$(cat "$ZGZ_STATUS")" failed 'and the start is said to have failed'
[ ! -e "$ZGZ_RUN/rules.calls" ] && ok 'the network was never put through the tunnel' || bad 'the rules went in for a tunnel that carries nothing'

rig_report
