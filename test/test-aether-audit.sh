#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# The audit round after a7b405a, one regression test for each thing it fixed or
# added: every Aether field and the account id read by the one strict scanner
# (no sed, grep, jsonfilter or ucode left beside it), the router's own ports
# kept clear of Aether's, of the scan's and URL test's, and of the balancing
# slots', the probe owner's strategy kept apart from the combination's,
# diag/health JSON that stays valid with a control byte in a value, the plain
# Aether measured as the tunnel it is, and the pre-flight check's new lines.

. "$(dirname "$0")/rig.sh"
rig_setup
export ZGZ_LOG="$RIG/run/audit.log"
. "$ZGZ_LIB/zgz-common.sh"
export ZGZ_AETHER_RESTART_GUARD=0
WORK="$RIG/audit-test"
mkdir -p "$WORK/pt"
cat > "$WORK/aether" <<'CORE'
#!/bin/sh
case "$1" in
 --help) printf '%s\n' "${FAKE_AETHER_HELP:---gool-peer --upstream --h2 --tor --tor-reverse --tor-only --tor-bind --psiphon --psiphon-reverse --psiphon-only --psiphon-bind --masque-sni --tls-ciphers --disable-grease}"; exit 0 ;;
 --version) echo "${FAKE_AETHER_VERSION:-aether 2.4.0}"; exit 0 ;;
esac
printf '%s\n' "$@" > "$ZGZ_RUN/aether-argv"
CORE
chmod +x "$WORK/aether"
printf '#!/bin/sh\nexit 0\n' > "$WORK/pt/psiphon-tunnel-core"; cp "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/lyrebird"
chmod +x "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/lyrebird"
rig_set core_aether "$WORK/aether"
rig_set node a1
export ZGZ_AETHER_PORT_WAIT=0
SRC="$RIG_SRC/package/zirgozar/files"
COMBO_LINK='protocol=masque&transport=h2&tor=chain&psiphon=chain'

use_link() {
	rig_set a1.link "aether://?$1#audit"
	"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
}
bridge_json() { printf '%s\n' "$1" > "$ZGZ_ETC/bridge.json"; }
aether() { "$ZGZ_LIB/zgz-aether" "$@"; }
start_listener() {
	node -e 'require("net").createServer().on("error",()=>{}).listen(Number(process.argv[1]),"127.0.0.1")' "$1" >/dev/null 2>&1 &
	echo "$!"
}
wait_listener() {
	_t=0
	while [ "$_t" -lt 40 ]; do tcp_port_in_use "$1" && return 0; sleep 0.25; _t=$((_t + 1)); done
	return 1
}
stop_listener() { kill "$1" 2>/dev/null; wait "$1" 2>/dev/null; return 0; }

echo "== one reader: the account id is a top-level member, never the last \"id\" on the line"
bridge_json '{"type":"aether","id":"a1"}'
check "$(bridge_id)" a1 'a plain id is read'
bridge_json '{"type":"aether","id":"a1","extra":{"id":"evil"}}'
check "$(bridge_id)" a1 'an id inside a nested object never wins (the old sed took the last one)'
bridge_json '{"type":"aether","extra":{"id":"evil"},"id":"a1"}'
check "$(bridge_id)" a1 'and the order of the members does not matter'
bridge_json '{"type":"aether","id":"a1","id":"b2"}'
check "$(bridge_id)" b2 'a repeated id: the last one wins, as in every JSON parser'
bridge_json '{ "type" : "aether" , "id" : "a1" }'
check "$(bridge_id)" a1 'spacing does not matter'
bridge_json '{"type":"aether","id":"a b"}'
bridge_id >/dev/null 2>&1 && bad 'an id that is not a plain identifier was accepted' || ok 'an id that is not a plain identifier is refused (status 1)'
bridge_json '{"type":"aether","id":"a1"'
check "$(bridge_id 2>/dev/null)" '' 'a document cut short gives no id'
bridge_json '{"type":"aether","id":"a1"} trailing'
check "$(bridge_id 2>/dev/null)" '' 'text after the object gives no id'
bridge_json '{"type":"aether","id":7}'
bridge_id >/dev/null 2>&1 && ok 'a bare number is a plain identifier' || bad 'a numeric id was refused'
rm -f "$ZGZ_ETC/bridge.json"
bridge_id >/dev/null 2>&1 && bad 'a missing file gave an id' || ok 'a missing bridge.json gives no id'

echo "== the exit node and the entry hop follow the same id"
rig_set a1.aether_exit_node x1
rig_set zz.aether_exit_node y1
bridge_json '{"type":"aether","id":"a1","extra":{"id":"zz"}}'
check "$(aether_via)" x1 'aether_via asks for the real account, not for a nested one'
rig_set a1.aether_exit_node _direct
aether_via >/dev/null 2>&1 && bad '_direct was taken for an exit node' || ok '_direct is no exit node'
bridge_json '{"type":"aether","id":"a1","dialMode":"fast","extra":{"fm":"nested"}}'
check "$(aether_entry_setting dialMode)" fast 'a dialMode written in the link is read by the strict reader'
check "$(aether_entry_setting fm)" '' 'a nested fm is not the entry hop'
rig_set a1.aether_exit_dial_mode viaoption
check "$(aether_entry_setting dialMode)" viaoption 'the router option still wins over the link'
rig_set a1.aether_exit_node ''

echo "== no second JSON reader is left beside the strict one"
for _f in zgz-mkconfig zgz-aether-scan; do
	if grep -q "sed -n 's/\.\*\"id\":" "$SRC/$_f"; then bad "$_f still takes the id by sed"; else ok "$_f takes no id by sed"; fi
done
for _fn in aether_via aether_entry_setting; do
	if sed -n "/^$_fn()/,/^}/p" "$SRC/zgz-common.sh" | grep -q "sed -n"; then bad "$_fn still takes the id by sed"; else ok "$_fn takes no id by sed"; fi
done
if grep -n 'jsonfilter -i "\$WORK/etc/bridge.json"' "$SRC/zgz-aether" >/dev/null; then bad 'the URL test still reads bridge.json with jsonfilter'; else ok 'the URL test reads bridge.json with the strict reader'; fi
grep -q 'json_top_value "\$WORK/etc/bridge.json" type' "$SRC/zgz-aether" && ok 'the URL test checks the type with json_top_value' || bad 'the URL test does not use json_top_value'
if grep -q "grep -oE '\"(endpoint|outer" "$SRC/zgz-mkconfig"; then bad 'the bootstrap names are still grepped out of the raw document'; else ok 'the bootstrap names are not grepped out of the raw document'; fi
grep -q 'for _ab_key in endpoint outer inner' "$SRC/zgz-mkconfig" && ok 'each bootstrap name is read as a top-level member' || bad 'the bootstrap names are not read member by member'
if sed -n '/^aether_entry_setting/,/^}/p' "$SRC/zgz-common.sh" | grep -q 'ucode'; then bad 'aether_entry_setting still has a ucode reader'; else ok 'aether_entry_setting has no ucode reader'; fi

echo "== a document the strict reader refuses is named, not read as empty fields"
use_link "$COMBO_LINK"
cp "$ZGZ_ETC/bridge.json" "$WORK/good-bridge.json"
printf '{"type":"aether","id":"a1","tor":"chain","psiphon":"chain"' > "$ZGZ_ETC/bridge.json"
aether check >/dev/null 2>"$WORK/chk.err"; _rc=$?
[ "$_rc" -ne 0 ] && grep -q 'not a valid JSON object' "$WORK/chk.err" && ok 'check names a bridge.json that is cut short' || bad "check on a cut-short bridge.json: rc=$_rc $(cat "$WORK/chk.err")"
aether preflight > "$WORK/pf-bad.out" 2>/dev/null; _rc=$?
check "$_rc" 1 'preflight refuses it'
grep -q '^preflight.config=fail' "$WORK/pf-bad.out" && ok 'and names the config line' || bad 'preflight.config is missing'
aether diag > "$WORK/dg-bad.out" 2>/dev/null
grep -qx 'node.type=none' "$WORK/dg-bad.out" && ok 'diag sees no node type either: the readers agree' || bad 'diag and check disagree about a cut-short document'
printf '{"type":"aether"' | aether test a1 > "$WORK/url-bad.out" 2>/dev/null
check "$(tail -1 "$WORK/url-bad.out")" -2 'the URL test refuses it and leaves no lock behind'
[ ! -d "$ZGZ_RUN/aether-url.lock" ] && ok 'the URL test lock is released' || bad 'the URL test left its lock'
cp "$WORK/good-bridge.json" "$ZGZ_ETC/bridge.json"
aether check >/dev/null 2>&1 && ok 'the whole document is accepted again' || bad 'a good document was refused'
aether preflight > "$WORK/pf-good.out" 2>/dev/null
grep -qx 'preflight.config=ok' "$WORK/pf-good.out" && ok 'preflight.config is ok for a good document' || bad 'preflight.config is not ok'

echo "== the router's own ports: one list for everyone"
rig_set tproxy_port 12345
rig_set api_port 010853
check "$(router_port_clashes 12345 9)" 'tproxy_port=12345' 'a clash with the transparent proxy is named'
check "$(router_port_clashes 10853)" 'api_port=10853' 'a leading zero is decimal, not octal'
check "$(router_port_clashes 9 10)" '' 'ports that are free give nothing'
check "$(router_port_clashes)" '' 'no ports given, no clash'
mkdir -p "$WORK/ubin"
# What `uci show` really prints: named and anonymous sections, the type on the
# section line, options quoted, and other section types with a port of their own.
cat > "$WORK/ubin/uci" <<UCIW
#!/bin/sh
case " \$* " in
	*" show "*) printf "zirgozar.config=zirgozar\nzirgozar.config.port='7777'\nzirgozar.socks1=socks\nzirgozar.socks1.port='1080'\nzirgozar.socks1.http_port='1081'\nzirgozar.@socks[0]=socks\nzirgozar.@socks[0].port='1090'\nzirgozar.@socks[0].enabled='1'\nzirgozar.socks2=socks\nzirgozar.socks2.port='bad'\nzirgozar.node1=node\nzirgozar.node1.port='4444'\nzirgozar.cfg0a1b2c=socks\nzirgozar.cfg0a1b2c.port=1100\n"; exit 0 ;;
esac
exec "$RIG/bin/uci" "\$@"
UCIW
chmod +x "$WORK/ubin/uci"
_oldpath="$PATH"; PATH="$WORK/ubin:$PATH"
check "$(router_socks_ports | tr '\n' ' ')" '1080 1081 1090 1100 ' 'the SOCKS and HTTP ports of every socks section, named or anonymous, are read'
check "$(router_port_clashes 1080 1081)" 'socks=1080 socks=1081' 'and they are in the router clash list'
check "$(router_port_clashes 1090 1100)" 'socks=1090 socks=1100' 'an anonymous section and an unquoted value count'
check "$(router_port_clashes 4444 7777 1082)" '' 'a node, the main section and a value that is not a port are no listener'
for _awk in mawk bb; do
	if [ "$_awk" = mawk ]; then _ap=/usr/bin/mawk; else _ap=/usr/bin/busybox; fi
	[ -x "$_ap" ] || continue
	mkdir -p "$WORK/awk-$_awk"
	if [ "$_awk" = mawk ]; then ln -sf "$(readlink -f "$_ap")" "$WORK/awk-$_awk/awk"; else ln -sf "$_ap" "$WORK/awk-$_awk/awk"; fi
	check "$(PATH="$WORK/awk-$_awk:$PATH" router_socks_ports | tr '\n' ' ')" '1080 1081 1090 1100 ' "the same SOCKS ports from $_awk"
done
PATH="$_oldpath"
rig_set tproxy_port ''; rig_set api_port ''

echo "== the scan and the URL test keep clear of the router's ports"
grep -q 'router_port_clashes 24923 24924 24925 24926 24927' "$SRC/zgz-aether-scan" && ok 'the scan checks all five of its ports against the router' || bad 'the scan does not check the router'
grep -q 'router_port_clashes 24920 24921 24922 24928 24929' "$SRC/zgz-aether" && ok 'the URL test checks all five of its ports against the router' || bad 'the URL test does not check the router'
_scan_ln="$(grep -n 'router_port_clashes' "$SRC/zgz-aether-scan" | head -1 | cut -d: -f1)"
_scan_uci="$(grep -n '^UCI_BIN=' "$SRC/zgz-aether-scan" | head -1 | cut -d: -f1)"
[ -n "$_scan_ln" ] && [ -n "$_scan_uci" ] && [ "$_scan_ln" -lt "$_scan_uci" ] && ok 'the scan looks before it copies the configuration' || bad 'the scan checks too late'

echo "== a balancing slot never takes a port somebody has set"
ROW="$(printf 'n1\tnode one\tvless\texample.org\t443\t{"id":"n1"}')"
rig_set tproxy_port 26006
: > "$ZGZ_LOG"
printf '%s\n' "$ROW" | "$ZGZ_LIB/zgz-balancing" prepare 1 n1 > "$WORK/bal1.out" 2>/dev/null; _rc=$?
check "$_rc" 1 'slot 1 (26006-26011) is refused when the transparent proxy is on 26006'
grep -Fq 'Balancing member 1 is left out' "$ZGZ_LOG" && grep -Fq 'tproxy_port=26006' "$ZGZ_LOG" && ok 'and the log says which port' || bad 'the refusal is silent'
[ ! -d "$ZGZ_RUN/balancing" ] || [ -z "$(ls "$ZGZ_RUN/balancing" 2>/dev/null)" ] && ok 'no member directory is made for it' || bad 'a refused slot left a directory'
rig_set tproxy_port 26011
printf '%s\n' "$ROW" | "$ZGZ_LIB/zgz-balancing" prepare 1 n1 >/dev/null 2>&1; check "$?" 1 'the last port of the slot (+5) counts too'
rig_set tproxy_port 26012
printf '%s\n' "$ROW" | "$ZGZ_LIB/zgz-balancing" prepare 1 n1 > "$WORK/bal2.out" 2>/dev/null; check "$?" 0 'the next slot'"'"'s first port is not slot 1'"'"'s'
grep -q '"port":26006' "$WORK/bal2.out" && ok 'a free slot hands out its base port' || bad 'a free slot gave another port'
rig_set tproxy_port ''
rig_set aether_tor_port 26008
printf '%s\n' "$ROW" | "$ZGZ_LIB/zgz-balancing" prepare 1 n1 >/dev/null 2>&1; check "$?" 1 'the main tunnel'"'"'s Aether ports are kept clear of a slot too'
grep -Fq 'aether_tor_port=26008' "$ZGZ_LOG" && ok 'and named' || bad 'the main Aether port clash is not named'
rig_set aether_tor_port 10811
printf '%s\n' "$ROW" | "$ZGZ_LIB/zgz-balancing" prepare 2 n1 >/dev/null 2>&1; check "$?" 0 'with the defaults every slot is free'

echo "== the probe owner's strategy is not the combination's"
use_link "$COMBO_LINK"
rig_set aether_combo_strategy random; rig_set aether_combo_health_guard 1
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/own.json" 2>/dev/null
PSF="$ZGZ_RUN/aether-probe.state"
for _l in owner=combo strategy.requested=random strategy.effective=leastPing combo_strategy.requested=random combo_strategy.effective=leastPing combo_fallback=combo-warp; do
	grep -qx "$_l" "$PSF" && ok "the state of a combination owner holds $_l" || bad "the state lacks $_l"
done
check "$(aether_probe_state_valid "$PSF" && echo valid)" valid 'the written state still passes its validator'
aether diag > "$WORK/own.out" 2>/dev/null
grep -qx 'combo.strategy.requested=random' "$WORK/own.out" && grep -qx 'combo.strategy.effective=leastPing' "$WORK/own.out" && ok 'diag reports the combination'"'"'s own strategy' || bad 'combo.strategy is wrong'
# A balancing node or an Auto Switch port owns the probe: its strategy stays.
printf 'version=1\nowner=balancing\nkind=burst\nurl=https://x.test/\ninterval=1m\nconcurrency=true\nstrategy.requested=leastLoad\nstrategy.effective=leastLoad\nhealth_guard=1\nfallback=n/a\ncombo_strategy.requested=random\ncombo_strategy.effective=leastPing\ncombo_fallback=combo-warp\nsubjects=bal-x-,combo-\ncombo=1\nend=1\n' > "$PSF"
aether diag > "$WORK/own2.out" 2>/dev/null
grep -qx 'probe.owner=balancing' "$WORK/own2.out" && grep -qx 'probe.strategy.effective=leastLoad' "$WORK/own2.out" && ok 'a balancing owner keeps its own strategy in probe.strategy' || bad 'the balancing owner'"'"'s strategy was replaced'
grep -qx 'combo.strategy.effective=leastPing' "$WORK/own2.out" && grep -qx 'combo.strategy.requested=random' "$WORK/own2.out" && ok 'and the combination'"'"'s strategy is its own line' || bad 'combo.strategy was lost beside a balancing owner'
# A state written before these keys existed has no combo values: predicted.
printf 'version=1\nowner=auto\nkind=observatory\nurl=https://x.test/\ninterval=1m\nstrategy.requested=leastPing\nstrategy.effective=leastPing\ncombo=1\nend=1\n' > "$PSF"
aether diag > "$WORK/own3.out" 2>/dev/null
grep -qx 'probe.owner=auto' "$WORK/own3.out" && grep -qx 'combo.strategy.effective=leastPing' "$WORK/own3.out" && ok 'an older state without the combination'"'"'s keys is predicted, not guessed blank' || bad 'older state handling is wrong'
grep -q 'probe_strategy_requested=leastPing' "$SRC/zgz-mkconfig" && ok 'an Auto Switch owner records leastPing, which is what its balancers use' || bad 'the Auto Switch owner has no strategy'
rm -f "$PSF"
rig_set aether_combo_strategy leastPing; rig_set aether_combo_health_guard 0
echo "== no combination: nothing to predict"
use_link 'protocol=masque&transport=h2&tor=chain'
rm -f "$PSF"
aether diag > "$WORK/nc.out" 2>/dev/null
grep -qx 'probe.strategy.requested=n/a' "$WORK/nc.out" && grep -qx 'probe.strategy.effective=n/a' "$WORK/nc.out" && ok 'a single transport has no probe strategy' || bad 'a single transport reports a strategy'
grep -qx 'combo.strategy.effective=n/a' "$WORK/nc.out" && ok 'and no combination strategy' || bad 'combo.strategy is not n/a'

echo "== diag: only the ports Aether binds in this mode are remediations"
rm -f "$RIG/bin/pgrep"
LT="$(start_listener 10811)"; wait_listener 10811 || bad 'listener 10811 did not start'
aether diag > "$WORK/pr1.out" 2>/dev/null
grep -qx 'tcp.10811=in-use' "$WORK/pr1.out" && ok 'a single transport still shows the Tor port as in use' || bad 'tcp.10811 is not shown'
grep -q '^remediation\.port\.10811=' "$WORK/pr1.out" && bad 'a single transport is told about a port it never binds' || ok 'but it is not a remediation: Aether does not bind it outside a combination'
use_link "$COMBO_LINK"
aether diag > "$WORK/pr2.out" 2>/dev/null
grep -q '^remediation\.port\.10811=' "$WORK/pr2.out" && ok 'in a combination the same stranger is a remediation' || bad 'a combination does not report its Tor port'
check "$(grep -c '^remediation\.port\.10811=' "$WORK/pr2.out")" 1 'once'
stop_listener "$LT"
rig_set aether_tor_port 10810
LT="$(start_listener 10810)"; wait_listener 10810 || bad 'listener 10810 did not start'
aether diag > "$WORK/pr3.out" 2>/dev/null
check "$(grep -c '^remediation\.port\.10810=' "$WORK/pr3.out")" 1 'a number two listeners share is one stranger, counted once'
_listed="$(grep '^remediation\.' "$WORK/pr3.out" | grep -vc '^remediation\.count=')"
grep -qx "remediation.count=$_listed" "$WORK/pr3.out" && ok "and remediation.count ($_listed) still equals the lines printed" || bad 'the count disagrees with the lines'
stop_listener "$LT"
rig_set aether_tor_port 10811

echo "== diag: an Aether port that is also the router's"
rig_set api_port 10811
aether diag > "$WORK/rc.out" 2>/dev/null
grep -qx 'ports.router_clash=api_port=10811' "$WORK/rc.out" && ok 'the clash is a key of its own' || bad "ports.router_clash: $(grep '^ports.router_clash' "$WORK/rc.out")"
grep -q '^remediation\.ports\.router=' "$WORK/rc.out" && grep -q '^remediation\.none=' "$WORK/rc.out" && bad 'remediation.none beside a router clash' || ok 'it is a remediation, and remediation.none is gone'
aether preflight > "$WORK/rc-pf.out" 2>/dev/null; check "$?" 1 'preflight refuses it'
grep -q "^preflight.ports=fail: an Aether port is already the router's api_port=10811" "$WORK/rc-pf.out" && ok 'with the router setting named' || bad "preflight clash text: $(grep '^preflight.ports' "$WORK/rc-pf.out")"
rig_set api_port ''
aether diag > "$WORK/rc2.out" 2>/dev/null
grep -qx 'ports.router_clash=none' "$WORK/rc2.out" && ok 'without a clash it says none' || bad 'ports.router_clash is not none'

echo "== preflight: a port held by a stranger is a warning, not a refusal"
LT="$(start_listener 10812)"; wait_listener 10812 || bad 'listener 10812 did not start'
aether preflight > "$WORK/pl.out" 2>/dev/null; check "$?" 0 'a held port alone does not refuse the start'
grep -q '^preflight.listeners=warn: already in use by another process: 10812' "$WORK/pl.out" && ok 'it is named' || bad "preflight.listeners: $(grep '^preflight.listeners' "$WORK/pl.out")"
stop_listener "$LT"
aether preflight > "$WORK/pl2.out" 2>/dev/null
grep -qx 'preflight.listeners=ok: every port is free' "$WORK/pl2.out" && ok 'and free ports are said to be free' || bad 'free ports are not reported free'

echo "== --json stays one valid object with a control byte in a value"
rig_set aether_combo_probe_interval "$(printf '3\001x\037y')"
aether diag --json > "$WORK/cj.out" 2>/dev/null
node -e '
const t = require("fs").readFileSync(process.argv[1], "utf8");
const j = JSON.parse(t);
const v = j.fields.probe.configured_interval;
if (typeof v !== "string" || !v.includes("\u0001") || !v.includes("\u001f")) process.exit(1);
if (t.trim().split("\n").length !== 1) process.exit(2);
' "$WORK/cj.out" && ok 'a control byte becomes a \u escape and the object parses' || bad 'diag --json broke on a control byte'
aether diag > "$WORK/cj.txt" 2>/dev/null
check "$(grep -c '^probe.configured_interval=' "$WORK/cj.txt")" 1 'the text form still has one line for it'
rig_set aether_combo_probe_interval 30s

echo "== health: a plain Aether is measured as the one-exit tunnel it is"
cat > "$RIG/bin/curl" <<'FAKECURL'
#!/bin/sh
for a in "$@"; do
	case "$a" in socks5h://127.0.0.1:*) p="${a##*:}" ;; esac
done
case " ${FAKE_CURL_OK:-} " in *" ${p:-} "*) printf '0.040'; exit 0 ;; esac
exit 7
FAKECURL
chmod +x "$RIG/bin/curl"
rm -f "$ZGZ_RUN/aether-health.state"
use_link 'protocol=masque&transport=h2'
aether health > "$WORK/pl-h0.out" 2>/dev/null; check "$?" 2 'a plain Aether with no listener on the bridge port is not "healthy"'
grep -qx 'fallback.impact=unprotected: the primary proxy did not answer' "$WORK/pl-h0.out" && ok 'and says the primary proxy is silent' || bad 'plain dead impact is wrong'
LB="$(start_listener 10808)"; wait_listener 10808 || bad 'listener 10808 did not start'
export FAKE_CURL_OK="10808"
aether health --json > "$WORK/pl-h1.out" 2>/dev/null; check "$?" 0 'with the proxy answering it is healthy'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/pl-h1.out" --exit=0 --status=healthy --exits=tunnel:ok:none --failures=tunnel:0 && ok 'one exit, measured on the bridge port, in the JSON' || bad 'plain health JSON is wrong'
aether health > "$WORK/pl-h1.txt" 2>/dev/null
grep -qx 'health.tunnel.role=primary' "$WORK/pl-h1.txt" && grep -qx 'fallback.applies=0' "$WORK/pl-h1.txt" && ok 'it is the primary and claims no combo fallback' || bad 'plain health keys are wrong'
unset FAKE_CURL_OK
aether health >/dev/null 2>&1; check "$?" 2 'a proxy that stops answering is down (2)'
stop_listener "$LB"
rm -f "$ZGZ_RUN/aether-health.state"
printf '%s\n' '{"type":"warp","id":"w1"}' > "$ZGZ_ETC/bridge.json"
aether health > "$WORK/pl-h2.out" 2>/dev/null; check "$?" 0 'a config that is not Aether has nothing to measure (0)'
grep -qx 'health.applicable=0' "$WORK/pl-h2.out" && grep -q '^health.reason=the selected config is not an Aether config' "$WORK/pl-h2.out" && ok 'and says why' || bad 'the non-Aether reason is missing'
rm -f "$RIG/bin/curl"

echo "== single transport: the impact line is exact about what is lost"
use_link 'protocol=masque&transport=h2&tor=chain'
cat > "$RIG/bin/curl" <<'FAKECURL'
#!/bin/sh
for a in "$@"; do
	case "$a" in socks5h://127.0.0.1:*) p="${a##*:}" ;; esac
done
case "$p" in 10810) printf '0.040'; exit 0 ;; esac
exit 7
FAKECURL
chmod +x "$RIG/bin/curl"
LW="$(start_listener 10810)"; LT="$(start_listener 10808)"
wait_listener 10810 || bad 'listener 10810 did not start'; wait_listener 10808 || bad 'listener 10808 did not start'
rm -f "$ZGZ_RUN/aether-health.state"
aether health > "$WORK/st.out" 2>/dev/null; check "$?" 3 'WARP answers and the single Tor exit does not: degraded (3)'
grep -q '^fallback.impact=degraded: the single transport did not answer and there is no balancer to shed to' "$WORK/st.out" && ok 'the line says traffic is lost, not shed' || bad "single impact: $(grep '^fallback.impact' "$WORK/st.out")"
if grep '^fallback\.impact=' "$WORK/st.out" | grep -q 'combo-warp'; then bad 'a single transport mentions combo-warp in its impact'; else ok 'and never mentions combo-warp'; fi
stop_listener "$LW"; stop_listener "$LT"
rm -f "$RIG/bin/curl" "$ZGZ_RUN/aether-health.state"

echo "== the code, in the order it runs"
_chk="$(grep -n 'json_top_value "\$NODE" type' "$SRC/zgz-aether" | head -1 | cut -d: -f1)"
_args="$(grep -n '^case "\$MODE" in check) exit 0' "$SRC/zgz-aether" | head -1 | cut -d: -f1)"
[ -n "$_chk" ] && [ -n "$_args" ] && [ "$_chk" -lt "$_args" ] && ok 'the strict-document check runs before any argument is built' || bad 'the strict-document check is out of order'
_guard="$(grep -n '^aether_restart_guard$' "$SRC/zgz-aether" | head -1 | cut -d: -f1)"
_exec="$(grep -n '^exec "\$@"' "$SRC/zgz-aether" | tail -1 | cut -d: -f1)"
[ -n "$_guard" ] && [ -n "$_exec" ] && [ "$_chk" -lt "$_guard" ] && [ "$_guard" -lt "$_exec" ] && ok 'validation, then the restart guard, then exec' || bad 'the restart guard is out of order'

rig_report
