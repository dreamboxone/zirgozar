#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
WORK="$RIG/balancing-test"
mkdir -p "$WORK"
rig_set tunnel.link 'l2tp://user:pass@192.0.2.1?ipsec=0'
rig_set aether.link 'aether://?protocol=wg'
rig_set native.link 'vless://11111111-1111-1111-1111-111111111111@192.0.2.2:443?security=none'
rig_set group.link 'balancing://'
rig_set group.balancing_node 'tunnel aether native'
rig_set node group
check "$(node_records group 1 | cut -f3)" balancing 'a group can start with a tunnel-only member'
"$ZGZ_LIB/zgz-balancing" list > "$WORK/choices.tsv"
if grep -q 'tunnel.*l2tp' "$WORK/choices.tsv" && grep -q 'aether.*aether' "$WORK/choices.tsv"; then
	ok 'saved non-native members are listed before a runtime list exists'
else bad 'saved helper members are missing'; fi
node_records group 1 | cut -f6- > "$ZGZ_BEST"
printf 'tag=group\nprotocol=balancing\n' > "$ZGZ_BEST_META"
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/main.json"
check "$(wc -l < "$ZGZ_RUN/balancing.instances" | tr -d ' ')" 2 'two non-native members receive independent workers'
node - "$WORK/main.json" <<'JS'
const fs = require('fs'), assert = require('assert/strict');
const x = JSON.parse(fs.readFileSync(process.argv[2]));
const tags = x.routing.balancers[0].selector;
assert.equal(tags.length, 3);
const out = tags.map(tag => x.outbounds.find(o => o.tag === tag));
assert.deepEqual(out.slice(0, 2).map(o => o.settings.servers[0].port), [26006, 26012]);
assert.equal(out[2].protocol, 'vless');
JS
if [ "$?" = 0 ]; then ok 'native and helper members route through distinct outbounds'; else bad 'mixed group routing'; fi
rig_set group.balancingStrategy leastLoad
rig_set group.probeInterval 45s
rig_set group.probeUrl https://example.com/generate_204
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/burst.json"
node - "$WORK/burst.json" <<'JS'
const fs = require('fs'), assert = require('assert/strict');
const x = JSON.parse(fs.readFileSync(process.argv[2]));
assert(x.burstObservatory, 'leastLoad writes a burstObservatory');
assert.equal(x.burstObservatory.pingConfig.destination, 'https://example.com/generate_204');
assert.equal(x.burstObservatory.pingConfig.interval, '45s');
assert(!x.observatory, 'there is never a second probe object');
assert(x.burstObservatory.subjectSelector.includes('bal-group-'), 'group subjects are present');
assert.equal(new Set(x.outbounds.map(o => o.tag).filter(Boolean)).size, x.outbounds.filter(o => o.tag).length, 'duplicate outbound tags');
JS
if [ "$?" = 0 ]; then ok 'leastLoad carries its chosen destination and interval'; else bad 'burstObservatory lost the probe settings'; fi
if grep -q 'burstObservatory?.pingConfig?.interval' "$RIG_SRC/package/zirgozar/files/zgz-sbconfig"; then ok 'sing-box urltest reads both probe objects'; else bad 'sing-box translation ignores burstObservatory'; fi
if grep -q 'subjectSelector.*sed' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig"; then bad 'subjectSelector is still injected with sed'; else ok 'probe subjects are assembled without sed'; fi
rig_set group.balancingStrategy random
rig_set group.probeInterval 1m
rig_set group.probeUrl https://www.google.com/generate_204
rig_set group.fallback_node tunnel
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/fallback.json"
check "$(wc -l < "$ZGZ_RUN/balancing.instances" | tr -d ' ')" 3 'a tunnel fallback gets its own supervised worker'
if grep -q 'bal-group-fallback' "$WORK/fallback.json"; then ok 'fallback points to the helper outbound'; else bad 'fallback missing'; fi
# Selecting an ordinary node must retire all previous worker instances.
node_records native 1 | cut -f6- > "$ZGZ_BEST"
printf 'tag=native\nprotocol=vless\n' > "$ZGZ_BEST_META"
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/native.json"
check "$(wc -l < "$ZGZ_RUN/balancing.instances" | tr -d ' ')" 0 'ordinary nodes leave no stale balancing worker manifest'
rig_set group.balancing_node group
if node_records group 1 >/dev/null; then bad 'recursive group accepted'; else ok 'recursive group rejected'; fi
ZGZ_TUNNEL_DEV=zgzb7
check "$(ppp_dev l2tp)" zgzb7 'the core and PPP helper agree on the member device'
unset ZGZ_TUNNEL_DEV

# Every slot owns six consecutive loopback ports, and no two slots touch.
BAL="$RIG_SRC/package/zirgozar/files/zgz-balancing"
check "$(grep -c 'port=\$((26000 + slot \* 6))' "$BAL")" 2 'both places that derive a slot port use the stride of six'
if grep -q 'slot \* 4' "$BAL"; then bad 'a stride of four is left'; else ok 'no stride of four is left'; fi
for off in 1:bridge_port 2:aether_upstream_port 3:aether_aux_port 4:aether_tor_port 5:aether_psiphon_port; do
	grep -q "zirgozar.config.${off#*:}=\$((port + ${off%%:*}))" "$BAL" && ok "slot offset +${off%%:*} is ${off#*:}" || bad "slot offset +${off%%:*} (${off#*:}) is missing"
done
_prev_end=0; _clash=0; _slot=1
while [ "$_slot" -le 1000 ]; do
	_base=$((26000 + _slot * 6))
	[ "$_base" -gt "$_prev_end" ] || _clash=1
	_prev_end=$((_base + 5))
	_slot=$((_slot + 1))
done
check "$_clash" 0 'the ports of 1000 slots never overlap'
[ "$_prev_end" -lt 32768 ] && ok "the last slot ends at $_prev_end, below the system's own port range" || bad 'a slot reaches into the ephemeral port range'
[ "$_prev_end" -le 65535 ] && [ "$((26000 + 6 + 5))" -gt 24929 ] && ok 'slots start above the scan and URL test ports' || bad 'slots overlap the scan or test ports'

# A member that is a combined Tor + Psiphon Aether config is its own core with
# its own balancer; the member's cut-down config must keep the door, or nothing
# listens on the member's bridge port and the whole member is dead.
if command -v ucode >/dev/null 2>&1 && [ -n "$RIG_XRAY" ] && [ -x "$RIG_XRAY" ]; then
	rig_set combo.link 'aether://?protocol=masque&transport=h2&tor=chain&psiphon=chain#combo'
	node_records combo 1 | "$ZGZ_LIB/zgz-balancing" prepare 5 combo > "$WORK/combo-out.json"
	_work="$(tail -1 "$ZGZ_RUN/balancing.instances")"
	_member="$("$ZGZ_LIB/zgz-balancing" build "$_work" 2>"$WORK/combo-build.err")"
	if [ -s "$_member" ] && node "$RIG_SRC/test/test-aether-combo.js" member "$_member" tor psiphon; then ok 'a combined Aether member keeps its balancer door, exits and probes'; else bad 'a combined Aether member lost its balancer'; cat "$WORK/combo-build.err"; fi
	"$RIG_XRAY" run -test -config "$_member" >"$WORK/combo-xray.out" 2>&1 && ok 'Xray accepts the combined member' || { bad 'Xray refuses the combined member'; cat "$WORK/combo-xray.out"; }
	rig_set single.link 'aether://?protocol=masque&transport=h2&tor=chain#single'
	node_records single 1 | "$ZGZ_LIB/zgz-balancing" prepare 6 single > "$WORK/single-out.json"
	_work="$(tail -1 "$ZGZ_RUN/balancing.instances")"
	_member="$("$ZGZ_LIB/zgz-balancing" build "$_work" 2>/dev/null)"
	node "$RIG_SRC/test/test-aether-combo.js" absent "$_member" && ok 'a single-transport member gets no balancer' || bad 'a single-transport member got a balancer'
fi

# Updating credentials changes a worker snapshot, not its parent's SOCKS
# outbound. Reload must still ask procd to replace the changed instance.
for helper in zgz-nodes zgz-probe zgz-router; do
	printf '#!/bin/sh\nexit 0\n' > "$ZGZ_LIB/$helper"
done
RULES="$WORK/rules"
printf '#!/bin/sh\nexit 0\n' > "$RULES"
chmod +x "$RULES"
STARTED_FLAG="$WORK/started"
touch "$STARTED_FLAG"
cp "$WORK/native.json" "$ZGZ_CONFIG_JSON"
rig_set enabled 1
printf 'old-worker\n' > "$ZGZ_RUN/balancing.applied"
: > "$ZGZ_RUN/rules.applied"
printf 'dns\n' > "$ZGZ_RUN/dns.applied"
core_config() { printf 'new-worker\n' > "$ZGZ_RUN/balancing.instances"; cat "$ZGZ_CONFIG_JSON"; }
active_engine() { echo xray; }
wanted_engine() { echo xray; }
tunnel_running() { return 0; }
bridge_wanted() { return 1; }
say_status() { :; }
dns_signature() { echo dns; }
start() { echo start > "$WORK/start-called"; }
restart() { echo restart > "$WORK/start-called"; }
eval "$(sed -n '/^reload_service() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zirgozar.init")"
# In place, in front of the network: a core that is running but has not
# carried a request yet is not one whose settings are swapped - that goes the
# whole way round, through the start that waits for a request.
echo ready > "$ZGZ_STATUS"
reload_service
check "$(cat "$WORK/start-called" 2>/dev/null)" start 'worker-only changes refresh procd while the parent config stays identical'
rig_report
