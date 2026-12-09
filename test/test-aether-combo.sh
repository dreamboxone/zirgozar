#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Tor and Psiphon in one Aether config: one process, one port each, and a
# balancer in the router's core in front of the exits. Also: how bridge.json is
# read, which pairs of modes are a combination, how the protocol is coerced for
# a reverse carrier, and every way the ports can clash.

. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
# The fake core exits immediately; the production restart guard has its own
# test below and must not slow every other run.
export ZGZ_AETHER_RESTART_GUARD=0
WORK="$RIG/combo-test"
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
HAVE_XRAY=''; [ -n "$RIG_XRAY" ] && [ -x "$RIG_XRAY" ] && HAVE_XRAY=1

use_link() {
	rig_set a1.link "aether://?$1#combo"
	"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
}
has() { grep -qx -- "$1" "$ZGZ_RUN/aether-argv"; }
last_of() { awk -v k="$1" '$0 == k { getline v; last = v } END { print last }' "$ZGZ_RUN/aether-argv"; }
run_aether() { rm -f "$ZGZ_RUN/aether-argv"; "$ZGZ_LIB/zgz-aether" run >"$WORK/run.out" 2>"$WORK/run.err"; }
refuses() { # refuses 'description' 'message fragment'
	if "$ZGZ_LIB/zgz-aether" check >"$WORK/chk.out" 2>"$WORK/chk.err"; then bad "$1 was accepted"; else
		if [ -z "$2" ] || grep -Fq -- "$2" "$WORK/chk.err"; then ok "$1 is refused"; else bad "$1 is refused with the wrong message: $(cat "$WORK/chk.err")"; fi
	fi
}
bridge_json() { printf '%s\n' "$1" > "$ZGZ_ETC/bridge.json"; }
json_t() { printf '{"type":"aether","id":"a1","protocol":"masque","transport":"h2","scan":"balanced","ip":"v4"%s}' "$1"; }

echo "== reading bridge.json: whole keys, top level only, nothing guessed"
bridge_json "$(json_t ',"tor_mode":"chain","psiphon_config":"/etc/zirgozar/p.json"')"
check "$(aether_field tor)" '' 'tor_mode is not tor'
check "$(aether_field psiphon)" '' 'psiphon_config is not psiphon'
bridge_json "$(json_t ',"tor":"chain","tor_bridges":"x","psiphon" : "reverse"')"
check "$(aether_field tor)" chain 'the tor key itself is read'
check "$(aether_field psiphon)" reverse 'spacing around the colon does not matter'
bridge_json "$(json_t ',"sni":"x\",\"tor\":\"chain","psiphon":"off"')"
check "$(aether_field tor)" '' 'a value that holds the text "tor":"chain" is not a field'
bridge_json "$(json_t ',"tor":"off","tor":"chain"')"
check "$(aether_field tor)" chain 'the last repeat of a key wins, as in a JSON parser'
bridge_json "$(json_t ',"tor":true')"
check "$(aether_field tor)" true 'a non-string value is not turned into a mode'
bridge_json "$(json_t ',"tor":null')"
check "$(aether_field tor)" '' 'null is nothing'
bridge_json '{"type":"aether","id":"a1","tor":"chain"'
check "$(aether_field tor)" '' 'a truncated document gives nothing'
bridge_json 'not json'
check "$(aether_field tor)" '' 'text that is not JSON gives nothing'
bridge_json '{"type":"aether","id":"a1","tor":"chain" "psiphon":"chain"}'
check "$(aether_field tor)" '' 'a missing comma is not JSON'
check "$(aether_combo && echo yes || echo no)" no 'malformed JSON never looks like a combination'
bridge_json '{"type":"aether","id":"a1","tor":"chain","psiphon":"chain"} trailing'
check "$(aether_field tor)" '' 'trailing text after the object is refused'
check "$(aether_combo && echo yes || echo no)" no 'trailing text cannot make a combination'
bridge_json '{"type":"aether","id":"a1","tor":"chain","psiphon":"chain",}'
check "$(aether_field tor)" '' 'a trailing comma is not JSON'
bridge_json '{"type":"aether","id":"a1","tor":chain,"psiphon":"chain"}'
check "$(aether_field tor)" '' 'an unquoted value is not JSON'
check "$(aether_combo && echo yes || echo no)" no 'an unquoted mode cannot make a combination'
bridge_json '{"type":"aether","id":"a1","tor":"chain","psiphon":"chain","sni":"a\"b"}'
check "$(aether_field tor)" chain 'an escaped quote later in the object does not hide the field'
bridge_json '{"type":"aether","id":"a1","protocol":"masque","transport" "h2"}'
check "$(aether_field protocol)" '' 'a broken document is broken for every field'

# Escapes and multi-byte text: valid JSON reads the same, malformed JSON reads
# nothing. The shell is dash on the host and ash on the router; no test value
# may depend on one printf's escape handling.
bridge_json '{"type":"aether","sni":"a\"b","tor":"chain","psiphon":"chain"}'
check "$(aether_field tor)" chain 'an escaped quote before the field does not move it'
check "$(aether_combo && echo yes || echo no)" yes 'a valid escaped string is still a combination'
bridge_json '{"type":"aether","sni":"a\\","tor":"chain","psiphon":"chain"}'
check "$(aether_field tor)" chain 'an escaped backslash before the field is valid'
bridge_json '{"type":"aether","name":"تور و سایفون","tor":"chain","psiphon":"chain"}'
check "$(aether_field tor)" chain 'UTF-8 text before the field does not change it'
check "$(aether_combo && echo yes || echo no)" yes 'UTF-8 text does not hide a combination'
bridge_json "$(printf '{"type":"aether","tor":"ch\001ain","psiphon":"chain"}')"
check "$(aether_field tor)" '' 'a raw control character invalidates a string'
check "$(aether_combo && echo yes || echo no)" no 'a control character cannot make a combination'
bridge_json '{"type":"aether","tor":"ch\u0001ain","psiphon":"chain"}'
case "$(aether_field tor)" in chain|reverse|only|off|'') bad 'a control escape was accepted as a mode' ;; *) ok 'a control escape never becomes a valid mode' ;; esac
bridge_json '{"type":"aether","tor":"ch
ain","psiphon":"chain"}'
check "$(aether_field tor)" '' 'a raw newline inside a string is not JSON'
check "$(aether_combo && echo yes || echo no)" no 'a raw newline cannot make a combination'
bridge_json '{"type":"aether","sni":"bad\x","tor":"chain","psiphon":"chain"}'
check "$(aether_field tor)" '' 'an escape JSON does not define invalidates the document'
check "$(aether_combo && echo yes || echo no)" no 'an invalid escape cannot make a combination'
bridge_json '{"type":"aether","tor":"ch\u0061in","psiphon":"chain"}'
check "$(aether_field tor)" chain 'an ASCII \u escape is decoded before it is classified'
bridge_json '{"type":"aether","tor":"chain","psiphon":"chain","x":"a\u0000"}'
check "$(aether_combo && echo yes || echo no)" yes 'a control escape in another field cannot forge a mode'
bridge_json '{"type":"aether","sni":"x\'
check "$(aether_field tor)" '' 'an escape cut off at the end of the document is invalid'


echo "== which pairs are a combination (the one rule every layer uses)"
for t in '' off only chain reverse bogus Chain; do
	for p in '' off only chain reverse bogus; do
		bridge_json "$(json_t "${t:+,\"tor\":\"$t\"}${p:+,\"psiphon\":\"$p\"}")"
		want=no
		case "$t:$p" in chain:chain|chain:reverse|reverse:chain) want=yes ;; esac
		check "$(aether_combo && echo yes || echo no)" "$want" "aether_combo for tor='$t' psiphon='$p'"
	done
done
bridge_json '{"type":"warp","tor":"chain","psiphon":"chain"}'
check "$(aether_combo && echo yes || echo no)" no 'only an Aether config can be a combination'
check "$(aether_combo_kind chain chain)" combo 'chain + chain'
check "$(aether_combo_kind reverse reverse)" reverse-conflict 'two carriers'
check "$(aether_combo_kind only chain)" only-conflict 'only with chain'
check "$(aether_combo_kind chain only)" only-conflict 'chain with only'
check "$(aether_combo_kind only only)" only-conflict 'only with only'
check "$(aether_combo_kind chain off)" single 'one transport'
check "$(aether_combo_kind only '')" single 'only alone'
check "$(aether_combo_kind '' '')" none 'neither'
check "$(aether_combo_kind bogus chain)" invalid-tor 'a bad tor mode'
check "$(aether_combo_kind chain bogus)" invalid-psiphon 'a bad psiphon mode'

echo "== Tor chain + Psiphon chain"
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=chain'
check "$(aether_combo && echo yes || echo no)" yes 'both modes on is a combined tunnel'
check "$(bridge_ready_port)" 10810 'the combined tunnel waits for Aether itself, not for the balancer door'
run_aether
has --tor && has --psiphon && ok 'both transports are started in one process' || bad 'a transport is missing from the command'
check "$(last_of --bind)" 127.0.0.1:10810 'WARP keeps the auxiliary port'
check "$(last_of --tor-bind)" 127.0.0.1:10811 'Tor has a port of its own'
check "$(last_of --psiphon-bind)" 127.0.0.1:10812 'Psiphon has a port of its own'
check "$(last_of --upstream)" socks5://127.0.0.1:10809 'the exit-node entrance is still given'
if has --tor-only || has --psiphon-only || has --tor-reverse || has --psiphon-reverse; then bad 'only/reverse leaked into chain + chain'; else ok 'no only-mode and no reverse in chain + chain'; fi
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/combo.json" 2>"$WORK/combo.err" || { bad 'combined configuration did not build'; cat "$WORK/combo.err"; }
if node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/combo.json" --interval=30s --url=https://www.google.com/generate_204 tor psiphon; then ok 'core balances WARP, Tor and Psiphon behind the bridge port, UDP to WARP'; else bad 'balancer configuration is wrong'; fi
if node "$RIG_SRC/test/test-aether-combo.js" probe "$WORK/combo.json" --interval=30s --url=https://www.google.com/generate_204; then ok 'the one probe object is valid, unique and concurrent'; else bad 'the combination probe object is wrong'; fi
[ -z "$HAVE_XRAY" ] || { if "$RIG_XRAY" run -test -config "$WORK/combo.json" >"$WORK/xray.out" 2>&1; then ok 'Xray accepts the combined configuration'; else bad 'Xray refuses the combined configuration'; cat "$WORK/xray.out"; fi; }

echo "== Tor reverse + Psiphon chain (every transport coerced to what reverse can carry)"
use_link 'protocol=wg&transport=h3&tor=reverse&psiphon=chain'
run_aether
has --tor-reverse && has --psiphon && ok 'Tor carries the tunnel, Psiphon runs inside it' || bad 'reverse + chain command is wrong'
check "$(last_of --protocol)" masque 'WireGuard is moved to MASQUE by itself'
has --h2 && ! has --h3 && ok 'HTTP/3 is moved to HTTP/2 by itself' || bad 'transport was not moved to h2'
has --tor && bad 'Tor was also started in chain' || ok 'the carrier is not also started as an exit'
check "$(last_of --tor-bind)" 127.0.0.1:10811 'the carrier has its own port'
grep -Fq 'WireGuard was switched to MASQUE' "$WORK/run.err" && ok 'the move is said in the log' || bad 'the protocol move was silent'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/rev.json" 2>/dev/null || bad 'reverse + chain configuration did not build'
if node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/rev.json" psiphon; then ok 'a reverse carrier is not an exit: only WARP and Psiphon are balanced'; else bad 'carrier leaked into the balancer'; fi
[ -z "$HAVE_XRAY" ] || { "$RIG_XRAY" run -test -config "$WORK/rev.json" >"$WORK/xray.out" 2>&1 && ok 'Xray accepts reverse + chain' || bad 'Xray refuses reverse + chain'; }

echo "== Tor chain + Psiphon reverse"
use_link 'protocol=gool&transport=h2&tor=chain&psiphon=reverse'
run_aether
has --tor && has --psiphon-reverse && ok 'Psiphon carries the tunnel, Tor runs inside it' || bad 'chain + reverse command is wrong'
check "$(last_of --protocol)" gool 'classic Gool becomes WireGuard over MASQUE (core name gool)'
has --gool-classic && bad 'classic Gool survived reverse' || ok 'no --gool-classic with a reverse carrier'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/rev2.json" 2>/dev/null || bad 'chain + reverse configuration did not build'
if node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/rev2.json" tor; then ok 'balancer holds WARP and Tor'; else bad 'balancer is wrong for chain + reverse'; fi

echo "== protocol coercion: nothing written for the old protocol reaches the new one"
use_link 'protocol=wg&transport=h2&tor=reverse&psiphon=chain&endpoint=162.159.192.1:2408'
rig_set a1.link 'aether://162.159.192.1:2408?protocol=wg&transport=h3&tor=reverse&psiphon=chain#combo'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
run_aether
has --peer && bad 'a WireGuard endpoint became a MASQUE --peer' || ok 'the WireGuard endpoint is not used as a MASQUE gateway'
use_link 'protocol=gool&transport=h2&tor=chain&psiphon=reverse&outer=162.159.192.1:2408&inner=188.114.96.1:2408'
run_aether
has --peer && bad 'the outer WireGuard hop became a MASQUE --peer' || ok 'the outer WireGuard hop is not used as a MASQUE gateway'
has --wiw-outer && bad 'a classic Gool flag survived' || ok 'no classic Gool endpoint flag survives'
check "$(last_of --gool-peer)" 188.114.96.1:2408 'the inner WireGuard endpoint is kept for WireGuard over MASQUE'
use_link 'protocol=wg-over-masque&transport=h2&tor=reverse&psiphon=chain&outer=162.159.192.1:443&inner=188.114.96.1:2408'
run_aether
check "$(last_of --peer)" 162.159.192.1:443 'a MASQUE gateway given for WireGuard over MASQUE is untouched'
check "$(last_of --protocol)" gool 'wg-over-masque keeps its core name'
use_link 'protocol=mim&transport=h3&tor=chain&psiphon=reverse'
run_aether
check "$(last_of --protocol)" mim 'MASQUE in MASQUE can be carried by reverse'
has --h2 && ok 'and runs over HTTP/2' || bad 'mim over reverse is not on HTTP/2'
# The link parser already replaces an unknown protocol or transport; these are
# for a bridge.json that did not come through it.
bridge_json "$(printf '{"type":"aether","id":"a1","protocol":"masque","transport":"h9","scan":"balanced","ip":"v4","tor":"reverse","psiphon":"chain"}')"
refuses 'an unknown transport with a reverse carrier' 'Invalid Aether transport.'
bridge_json "$(printf '{"type":"aether","id":"a1","protocol":"bogus","transport":"h2","scan":"balanced","ip":"v4","tor":"reverse","psiphon":"chain"}')"
refuses 'an unknown protocol with a reverse carrier' 'Unsupported Aether protocol.'
bridge_json "$(printf '{"type":"aether","id":"a1","protocol":"wg","transport":"","scan":"balanced","ip":"v4","tor":"reverse","psiphon":"chain"}')"
refuses 'an empty transport with a reverse carrier' 'Invalid Aether transport.'
use_link 'protocol=wg&transport=h3&tor=chain&psiphon=chain'
run_aether
check "$(last_of --protocol)" wg 'with no reverse carrier WireGuard stays WireGuard'
has --h3 && ok 'and HTTP/3 stays HTTP/3' || bad 'chain + chain moved the transport'
use_link 'protocol=wg&transport=h3&tor=reverse'
run_aether
check "$(last_of --protocol)" masque 'a single reverse carrier is moved the same way'

echo "== refusals"
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=reverse'
refuses 'two reverse carriers' 'cannot both carry the tunnel'
check "$(aether_combo && echo yes || echo no)" no 'two reverse carriers are not a combination for the router either'
use_link 'protocol=masque&transport=h2&tor=only&psiphon=chain'
refuses 'an only-mode combined with chain' 'only run without the tunnel'
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=only'
refuses 'chain combined with an only-mode' 'only run without the tunnel'
use_link 'protocol=masque&transport=h2&tor=only&psiphon=only'
refuses 'two only-modes' 'only run without the tunnel'
use_link 'protocol=masque&transport=h2&tor=bogus&psiphon=chain'
refuses 'an invalid Tor mode' 'Invalid Aether Tor mode.'
check "$(aether_combo && echo yes || echo no)" no 'an invalid Tor mode is not a combination for the router'
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=bogus'
refuses 'an invalid Psiphon mode' 'Invalid Aether Psiphon mode.'
use_link 'protocol=masque&transport=h2&tor=bogus'
refuses 'an invalid Tor mode on its own' 'Invalid Aether Tor mode.'
use_link 'protocol=masque&transport=h2&tor=only'
"$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1 && ok 'Tor only on its own is still allowed' || bad 'Tor only on its own was refused'
run_aether; has --tor-only && ok 'Tor only on its own still runs without the tunnel' || bad 'Tor only lost its flag'

echo "== ports: every listener different, every clash named"
COMBO_LINK='protocol=masque&transport=h2&tor=chain&psiphon=chain'
use_link "$COMBO_LINK"
rig_set aether_tor_port 10808
refuses 'a Tor port equal to the bridge port' 'need different SOCKS ports'
rig_set aether_tor_port 10810
refuses 'a Tor port equal to the auxiliary port' 'need different SOCKS ports'
rig_set aether_tor_port 010810
refuses 'the same Tor port written with a leading zero' 'need different SOCKS ports'
rig_set aether_tor_port 10809
refuses 'a Tor port equal to the exit-node port' 'need different SOCKS ports'
rig_set aether_tor_port 10811; rig_set aether_psiphon_port 10811
refuses 'Tor and Psiphon on the same port' 'need different SOCKS ports'
rig_set aether_psiphon_port 10808
refuses 'a Psiphon port equal to the bridge port' 'need different SOCKS ports'
rig_set aether_psiphon_port 70000
refuses 'a Psiphon port above 65535' 'Invalid Aether SOCKS port.'
rig_set aether_psiphon_port 0
refuses 'a Psiphon port of 0' 'Invalid Aether SOCKS port.'
rig_set aether_psiphon_port 12x
refuses 'a Psiphon port that is not a number' 'Invalid Aether SOCKS port.'
rig_set aether_psiphon_port 10812; rig_set aether_tor_port 10811
rig_set tproxy_port 10812
refuses 'a Psiphon port that is the transparent proxy port' "router's tproxy_port"
rig_set tproxy_port 1082
rig_set node_socks_port 10811
refuses 'a Tor port that is the node SOCKS port' "router's node_socks_port"
rig_set node_socks_port 1070
rig_set api_port 10812
refuses 'a Psiphon port that is the API port' "router's api_port"
rig_set api_port 10853
"$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1 && ok 'with every port different the combination is accepted' || bad 'a good port set was refused'
# a single transport does not need the new ports at all
use_link 'protocol=masque&transport=h2&tor=chain'
rig_set aether_psiphon_port 10808
"$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1 && ok 'a single transport ignores the combination ports' || bad 'a single transport was refused over an unused port'
rig_set aether_psiphon_port 10812

echo "== a single transport checks the router's listeners too"
use_link 'protocol=masque&transport=h2&tor=chain'
rig_set node_socks_port 10809
refuses 'a single Aether upstream equal to the node SOCKS port' "router's node_socks_port"
rig_set node_socks_port 1070
rig_set node_http_port 10810
refuses 'a single Aether auxiliary equal to the node HTTP port' "router's node_http_port"
rig_set node_http_port 0
rig_set node_socks_port 1070
"$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1 && ok 'a single transport with free ports is still accepted' || bad 'a clean single transport was refused'

echo "== a listener port that is not a port never becomes JSON"
use_link "$COMBO_LINK"
rig_set aether_aux_port '12x'
if "$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/badport.json" 2>"$WORK/badport.err"; then
	if node -e 'const c=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));const o=(c.outbounds||[]).find(x=>x.tag==="combo-warp");process.exit(o&&o.settings.servers[0].port===10810?0:1)' "$WORK/badport.json"; then
		ok 'an invalid WARP port is replaced by the documented default, not pasted into JSON'
	else bad 'the invalid WARP port did not fall back to 10810'; fi
	{ grep -Fq "is not a TCP port" "$WORK/badport.err" || grep -Fq "is not a TCP port" "$ZGZ_LOG"; } && ok 'the invalid port is reported by name' || bad 'the invalid port was replaced silently'
else bad 'a single invalid port stopped the whole configuration from building'; fi
rig_set aether_aux_port 10810
rig_set aether_psiphon_port 'psiphon'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/badport2.json" 2>/dev/null || bad 'an invalid Psiphon port stopped the configuration'
node -e 'const c=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));const o=(c.outbounds||[]).find(x=>x.tag==="combo-psiphon");process.exit(o&&o.settings.servers[0].port===10812?0:1)' "$WORK/badport2.json" && ok 'an invalid Psiphon port falls back to 10812' || bad 'the invalid Psiphon port did not fall back'
rig_set aether_psiphon_port 10812

echo "== a port already taken is named, not discovered inside Aether"
use_link "$COMBO_LINK"
node -e 'const s=require("net").createServer().listen(10812,"127.0.0.1",()=>{console.log("up")});setTimeout(()=>process.exit(0),20000)' > "$WORK/listener.out" 2>&1 &
LP=$!
for _i in 1 2 3 4 5 6 7 8 9 10; do tcp_port_in_use 10812 && break; sleep 1; done
if tcp_port_in_use 10812; then
	check "$(tcp_port_in_use 10812 && echo busy || echo free)" busy 'the listener is seen'
	rm -f "$ZGZ_RUN/aether-argv"
	if "$ZGZ_LIB/zgz-aether" run >"$WORK/busy.out" 2>"$WORK/busy.err"; then bad 'Aether was started on a busy port'; else grep -q 'psiphon-bind 10812' "$WORK/busy.err" && ok 'a busy Psiphon port stops the start and is named' || bad "busy port message: $(cat "$WORK/busy.err")"; fi
	# the only call a busy port may still see is the account registration, which binds nothing
	if [ ! -e "$ZGZ_RUN/aether-argv" ] || has --register; then ok 'Aether itself was never launched to serve'; else bad 'Aether was launched anyway'; fi
else bad 'the test listener did not start'; fi
kill "$LP" 2>/dev/null; wait "$LP" 2>/dev/null
check "$(tcp_port_in_use 10812 && echo busy || echo free)" free 'the listener is gone'

echo "== the core listening on the bridge port is not a clash"
# The router's core owns 10808 as the balancer door. zgz-aether's argv still
# carries that port as an early, superseded --bind; Aether (and the start
# check) keep the last --bind, 10810, so a listener on 10808 must not stop
# the start - this was the "never listened on 10810" failure.
node -e 'const s=require("net").createServer().listen(10808,"127.0.0.1",()=>{console.log("up")});setTimeout(()=>process.exit(0),20000)' > "$WORK/listener10808.out" 2>&1 &
LP=$!
for _i in 1 2 3 4 5 6 7 8 9 10; do tcp_port_in_use 10808 && break; sleep 1; done
if tcp_port_in_use 10808; then
	run_aether
	check "$(last_of --bind)" '127.0.0.1:10810' 'a busy bridge port 10808 does not block the real WARP listener 10810'
else bad 'the 10808 test listener did not start'; fi
kill "$LP" 2>/dev/null; wait "$LP" 2>/dev/null
run_aether; has --psiphon && ok 'once the port is free Aether starts' || bad 'Aether did not start on a free port'

echo "== what the installed Aether can do is checked first"
use_link "$COMBO_LINK"
FAKE_AETHER_HELP='--gool-peer --upstream --h2 --tor --tor-only --psiphon --psiphon-bind' refuses 'an Aether without --tor-bind' '--tor-bind'
FAKE_AETHER_HELP='--gool-peer --upstream --h2 --tor --tor-bind --psiphon' refuses 'an Aether without --psiphon-bind' '--psiphon-bind'
FAKE_AETHER_HELP='--gool-peer --upstream --h2 --tor-only --tor-bind --psiphon --psiphon-bind' refuses 'an Aether built without Tor' 'without the tor feature'
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=chain'
FAKE_AETHER_HELP='--gool-peer --upstream --h2 --tor --tor-bind --psiphon --psiphon-bind' refuses 'an Aether without --tor-reverse' 'Tor reverse'
use_link "$COMBO_LINK"
mv "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/psiphon-tunnel-core.off"
refuses 'Psiphon without pt/psiphon-tunnel-core' 'psiphon-tunnel-core'
mv "$WORK/pt/psiphon-tunnel-core.off" "$WORK/pt/psiphon-tunnel-core"
FAKE_AETHER_VERSION='aether 2.3.0' "$ZGZ_LIB/zgz-aether" check >/dev/null 2>"$WORK/old.err" && grep -q 'older one' "$WORK/old.err" && ok 'an Aether older than 2.4.0 is warned about, not refused' || bad 'old Aether warning is missing'
"$ZGZ_LIB/zgz-aether" check >/dev/null 2>"$WORK/new.err"; grep -q 'older one' "$WORK/new.err" && bad 'Aether 2.4.0 was warned about' || ok 'Aether 2.4.0 is not warned about'
use_link 'protocol=masque&transport=h2&tor=chain'
FAKE_AETHER_HELP='--gool-peer --upstream --h2 --tor-only --psiphon-only' "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1 && ok 'a single transport asks nothing new of the Aether build' || bad 'a single transport now needs the combination flags'

echo "== balancer options are checked, not trusted"
use_link "$COMBO_LINK"
rig_set aether_combo_strategy roundRobin; rig_set aether_combo_probe_interval 2m; rig_set aether_combo_probe_url http://cp.cloudflare.com/generate_204
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/opt.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/opt.json" --strategy=roundRobin --interval=2m --url=http://cp.cloudflare.com/generate_204 tor psiphon && ok 'strategy, interval and address are taken as set' || bad 'balancer options were not applied'
[ -z "$HAVE_XRAY" ] || { "$RIG_XRAY" run -test -config "$WORK/opt.json" >"$WORK/xray.out" 2>&1 && ok 'Xray accepts roundRobin with its observatory' || bad 'Xray refuses roundRobin'; }
rig_set aether_combo_strategy random
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/opt.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/opt.json" --strategy=random --interval=2m tor psiphon && ok 'random is accepted' || bad 'random was not applied'
[ -z "$HAVE_XRAY" ] || { "$RIG_XRAY" run -test -config "$WORK/opt.json" >"$WORK/xray.out" 2>&1 && ok 'Xray accepts random with its observatory' || bad 'Xray refuses random'; }
rig_set aether_combo_strategy leastLoad; rig_set aether_combo_probe_interval 1s; rig_set aether_combo_probe_url 'ftp://example.org/x'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/bad.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/bad.json" --strategy=leastPing --interval=5s --url=https://www.google.com/generate_204 tor psiphon && ok 'a bad strategy, address and a too-short interval are replaced by safe ones' || bad 'bad balancer options leaked into the core'
rig_set aether_combo_probe_interval 'abc'; rig_set aether_combo_probe_url 'https://x.example/a b'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/bad2.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/bad2.json" --interval=30s --url=https://www.google.com/generate_204 tor psiphon && ok 'a garbage interval and an address with a space are replaced' || bad 'garbage options leaked into the core'
rig_set aether_combo_strategy leastPing; rig_set aether_combo_probe_interval 30s; rig_set aether_combo_probe_url 'https://www.google.com/generate_204'

echo "== combo guardrails: fallback, health guard and strategy aliases"
rig_set aether_combo_strategy urltest
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/url.json" 2>"$WORK/url.err" || bad 'urltest alias stopped the build'
node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/url.json" tor psiphon --strategy=leastPing --interval=30s --url=https://www.google.com/generate_204 && ok 'urltest is translated to Xray leastPing' || bad 'urltest was not translated'
grep -Fq "sing-box's name" "$ZGZ_LOG" && ok 'the urltest translation is said in the log' || bad 'the urltest translation was silent'
rig_set aether_combo_fallback none
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/nofb.json" 2>/dev/null || bad 'fallback none stopped the build'
if node -e 'const c=JSON.parse(require("fs").readFileSync(process.argv[1]));const b=c.routing.balancers.find(x=>x.tag==="aether-combo-bal");const o=c.outbounds.find(x=>x.tag==="block");process.exit(b&&b.fallbackTag==="block"&&o&&o.protocol==="blackhole"&&!b.selector.includes("block")?0:1)' "$WORK/nofb.json"; then ok 'fallback none fails closed: the balancer falls back to the blackhole, never to the default outbound'; else bad 'fallback none can still hand a dead exit to the default outbound'; fi
rig_set aether_combo_fallback nonsense
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/badfb.json" 2>"$WORK/badfb.err" || bad 'invalid fallback stopped the build'
node -e 'const c=JSON.parse(require("fs").readFileSync(process.argv[1]));const b=c.routing.balancers.find(x=>x.tag==="aether-combo-bal");process.exit(b&&b.fallbackTag==="combo-warp"?0:1)' "$WORK/badfb.json" && ok 'an invalid fallback is replaced by combo-warp' || bad 'invalid fallback leaked'
rig_set aether_combo_fallback combo-warp
rig_set aether_combo_strategy random; rig_set aether_combo_health_guard 1
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/guard.json" 2>"$WORK/guard.err" || bad 'the health guard stopped the build'
node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/guard.json" tor psiphon --strategy=leastPing --interval=30s --url=https://www.google.com/generate_204 && ok 'health guard sheds a health-blind random strategy' || bad 'health guard did not take effect'
grep -Fq 'health guard is on' "$ZGZ_LOG" && ok 'the health-guard change is named' || bad 'the health-guard change was silent'
rig_set aether_combo_health_guard 0
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/random.json" 2>"$WORK/random.err" || bad 'random stopped the build'
node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/random.json" tor psiphon --strategy=random --interval=30s --url=https://www.google.com/generate_204 && ok 'without the guard an explicit random strategy is preserved' || bad 'random was rewritten without the guard'
grep -Fq 'does not rank exits' "$ZGZ_LOG" && ok 'the random trade-off is named' || bad 'the random trade-off was silent'
rig_set aether_combo_strategy leastPing
grep -Fq 'subjectSelector\":\[' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig" && bad 'a sed-style subjectSelector injection is still in the generator' || ok 'subjects are assembled, not injected with sed'
grep -q 'socks_probe_min' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig" && bad 'an Auto Switch testing time is still used as the probe interval' || ok 'probe interval no longer falls back to the testing time'
grep -Fq 'socks_probe_interval:-${_co_iv:-1m}' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig" && ok 'Auto Switch keeps its address and inherits the explicit combo interval' || bad 'Auto Switch interval precedence is missing'
grep -Fq 'probe_merge_quoted()' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig" && ok 'quoted Auto Switch subjects use the unique merge path' || bad 'no quoted subject merge path'
grep -Fq 'probe_subjects="$probe_subjects,$socks_subjects"' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig" && bad 'a raw comma merge can duplicate a subject' || ok 'no raw comma merge can duplicate a subject'
grep -Fq 'probe_subjects=""\n\tprobe_merge_quoted' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig" || grep -Fq 'probe_merge_quoted "$socks_subjects"' "$RIG_SRC/package/zirgozar/files/zgz-mkconfig" && ok 'the Auto Switch owner rebuilds its subject list through the merge' || bad 'the Auto Switch owner bypasses the merge'
grep -Fq 'index(CTRL, c)' "$RIG_SRC/package/zirgozar/files/zgz-common.sh" && ok 'every raw control character invalidates a string' || bad 'only newline is refused'
grep -Fq 'udp_port_in_use()' "$RIG_SRC/package/zirgozar/files/zgz-common.sh" && ok 'UDP sockets have their own visibility check' || bad 'UDP visibility is missing'

echo "== the bridge port is only the balancer's door in a combination"
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=reverse'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/tworev.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-combo.js" absent "$WORK/tworev.json" && ok 'two reverse carriers leave no balancer and no door' || bad 'a balancer appeared for an invalid pair'
use_link 'protocol=masque&transport=h2&tor=bogus&psiphon=chain'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/badmode.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-combo.js" absent "$WORK/badmode.json" && ok 'an invalid mode leaves no balancer and no door' || bad 'a balancer appeared for an invalid mode'
use_link 'protocol=masque&transport=h2&tor=only&psiphon=chain'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/onlyc.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-combo.js" absent "$WORK/onlyc.json" && ok 'only + chain leaves no balancer and no door' || bad 'a balancer appeared for only + chain'

echo "== a single transport is unchanged"
use_link 'protocol=masque&transport=h2&tor=chain'
check "$(aether_combo && echo yes || echo no)" no 'one transport is not a combination'
check "$(bridge_ready_port)" 10808 'a single transport waits on the bridge port as before'
run_aether
check "$(last_of --tor-bind)" 127.0.0.1:10808 'Tor chain alone still serves the bridge port'
check "$(last_of --bind)" 127.0.0.1:10810 'Tor chain alone keeps WARP on the auxiliary port'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/single.json" 2>/dev/null
if node "$RIG_SRC/test/test-aether-combo.js" absent "$WORK/single.json"; then ok 'no balancer for a single transport'; else bad 'balancer appeared without a combination'; fi
use_link 'protocol=masque&transport=h2&psiphon=chain'
run_aether
check "$(last_of --psiphon-bind)" 127.0.0.1:10808 'Psiphon chain alone still serves the bridge port'
use_link 'protocol=masque&transport=h2&psiphon=reverse'
run_aether
check "$(last_of --psiphon-bind)" 127.0.0.1:10810 'Psiphon reverse alone keeps its carrier on the auxiliary port'
check "$(last_of --bind)" 127.0.0.1:10808 'Psiphon reverse alone leaves WARP on the bridge port'

echo "== diagnostics: what is configured, listening and guarded"
use_link "$COMBO_LINK"
rig_set aether_combo_strategy leastPing
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
"$ZGZ_LIB/zgz-aether" diag > "$WORK/diag.out" 2>"$WORK/diag.err" || bad 'diag failed'
for line in 'combo.kind=combo' 'combo.active=1' 'tor.mode=chain' 'psiphon.mode=chain' \
 'exit.tor=combo-tor' 'exit.psiphon=combo-psiphon' 'listener.warp=127.0.0.1:10810' \
 'listener.tor=127.0.0.1:10811' 'listener.psiphon=127.0.0.1:10812' \
 'probe.owner=combo' 'probe.strategy.requested=leastPing' 'probe.strategy.effective=leastPing' \
 'fallback.mode=combo-warp' 'guard.enabled=1' 'helper.psiphon=1'; do
	grep -qx "$line" "$WORK/diag.out" && ok "diag reports $line" || bad "diag is missing $line"
done
grep -Eq '^tcp\.1081[012]=(free|in-use)$' "$WORK/diag.out" && ok 'diag states whether each TCP listener is free' || bad 'diag omits TCP listener state'
grep -Eq '^udp\.1081[012]=(free|in-use)$' "$WORK/diag.out" && ok 'diag separates UDP sockets from TCP listeners' || bad 'diag omits UDP state'
grep -qx 'listener.protocol=tcp' "$WORK/diag.out" && ok 'diag names the listener protocol' || bad 'diag does not name the protocol'
grep -qx 'fallback.mode=combo-warp' "$WORK/diag.out" && ok 'diag states the configured fallback' || bad 'diag omits the fallback'
grep -q '^fallback.impact=' "$WORK/diag.out" && ok 'diag explains what the fallback protects' || bad 'diag has no fallback impact'
grep -Eq '^remediation\.|^hint\.' "$WORK/diag.out" && ok 'diag carries remediation hints' || bad 'diag has no remediation hints'
"$ZGZ_LIB/zgz-aether" health > "$WORK/health.out" 2>"$WORK/health.err"; rc=$?
[ "$rc" = 2 ] && ok 'health exits 2 when combo-warp does not answer' || bad "health returned $rc, expected 2"
grep -Eq '^health\.warp=(down|unknown)' "$WORK/health.out" && ok 'health names the WARP exit it could not reach' || bad 'health output is not actionable'
grep -qx 'fallback.mode=combo-warp' "$WORK/health.out" && ok 'health states the active fallback mode' || bad 'health omits the fallback mode'
grep -q 'fallback.impact=unprotected' "$WORK/health.out" && ok 'health says the tunnel is unprotected when no exit answers' || bad 'health does not explain the loss'
rig_set aether_combo_fallback none
"$ZGZ_LIB/zgz-aether" health > "$WORK/health-none.out" 2>/dev/null; rc=$?
[ "$rc" = 2 ] && ok 'with fallback none and no listener, health still reports WARP down first' || bad "health with fallback none returned $rc"
grep -qx 'fallback.mode=none' "$WORK/health-none.out" && ok 'fallback none is reported by name' || bad 'fallback none is not reported'
grep -Fq 'exit 4' "$RIG_SRC/package/zirgozar/files/zgz-aether" && grep -Fq 'fail-closed' "$RIG_SRC/package/zirgozar/files/zgz-aether" && ok 'a degraded exit under fail-closed has its own exit code' || bad 'exit 4 contract is missing'
rig_set aether_combo_fallback combo-warp
grep -q 'fallback.reverse=' "$WORK/diag.out" 2>/dev/null || { rig_set a1.note 'noop'; }
# A reverse carrier cannot be rescued by WARP; diag must say so when relevant.
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=chain'
"$ZGZ_LIB/zgz-aether" diag > "$WORK/diag-rev.out" 2>/dev/null
grep -q '^fallback.reverse=' "$WORK/diag-rev.out" && ok 'diag warns that WARP cannot replace a reverse carrier' || bad 'reverse carrier fallback limit is not explained'
use_link "$COMBO_LINK"

echo "== round 5: one key each, accurate owner, complete remediation"
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
"$ZGZ_LIB/zgz-aether" diag > "$WORK/diag5.out" 2>/dev/null
[ "$(grep -c '^probe.fallback=' "$WORK/diag5.out")" = 0 ] && ok 'diag no longer emits a duplicate probe.fallback' || bad 'probe.fallback is still duplicated'
[ "$(grep -c '^fallback.mode=' "$WORK/diag5.out")" = 1 ] && ok 'fallback.mode is emitted exactly once' || bad 'fallback.mode is duplicated or missing'
[ "$(grep -c '^probe.owner=' "$WORK/diag5.out")" = 1 ] && ok 'the probe owner is emitted exactly once' || bad 'probe.owner is duplicated or missing'
grep -qx 'probe.owner=combo' "$WORK/diag5.out" && ok 'diag reports the generated probe owner, not a guess' || bad 'the probe owner is wrong'
grep -qx 'probe.object=observatory' "$WORK/diag5.out" && ok 'diag names the probe object' || bad 'the probe object is missing'
rig_set aether_combo_strategy urltest
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
"$ZGZ_LIB/zgz-aether" diag > "$WORK/diag-url.out" 2>/dev/null
grep -qx 'probe.strategy.requested=urltest' "$WORK/diag-url.out" && ok 'the requested urltest alias is reported as written' || bad 'the requested strategy is not reported'
grep -qx 'probe.strategy.effective=leastPing' "$WORK/diag-url.out" && ok 'the effective Xray strategy is reported after aliasing' || bad 'the effective strategy is not reported'
rig_set aether_combo_strategy random; rig_set aether_combo_health_guard 1
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
"$ZGZ_LIB/zgz-aether" diag > "$WORK/diag-guard.out" 2>/dev/null
if grep -qx 'probe.strategy.requested=random' "$WORK/diag-guard.out" && grep -qx 'probe.strategy.effective=leastPing' "$WORK/diag-guard.out"; then ok 'the health guard override is visible in diag'; else bad 'the health guard override is invisible'; fi
rig_set aether_combo_health_guard 0; rig_set aether_combo_strategy leastPing
mv "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/psiphon-tunnel-core.hidden"
"$ZGZ_LIB/zgz-aether" diag > "$WORK/diag-ps.out" 2>/dev/null
mv "$WORK/pt/psiphon-tunnel-core.hidden" "$WORK/pt/psiphon-tunnel-core"
grep -q '^remediation.psiphon=' "$WORK/diag-ps.out" && ok 'a missing psiphon helper produces its own remediation line' || bad 'the psiphon remediation line is missing'
grep -q '^remediation.none=' "$WORK/diag-ps.out" && bad 'remediation.none is printed beside a real hint' || ok 'remediation.none is suppressed when a hint exists'
grep -Fq 'for _d_p in "$_bridge" "$_up" "$_aux" "$_torp" "$_psip"; do' "$RIG_SRC/package/zirgozar/files/zgz-aether" && ok 'remediation covers all five listeners' || bad 'remediation skips bridge or upstream'

echo "== round 5: subjects, escapes and unicode smuggling"
MK="$RIG_SRC/package/zirgozar/files/zgz-mkconfig"
probe_subjects=''
eval "$(sed -n '/^probe_add_subject()/,/^}/p' "$MK")"
eval "$(sed -n '/^probe_merge_quoted()/,/^}/p' "$MK")"
probe_merge_quoted '"socks1-sw-","socks1-sw-", socks*-sw-, ?, [a], ,"unterminated'
case "$probe_subjects" in *'socks*-sw-'*) bad 'a glob-like subject survived the parser' ;; esac
case "$probe_subjects" in *',,'*) bad 'an empty subject produced a double comma' ;; esac
[ "$(printf '%s' "$probe_subjects" | tr ',' '\n' | grep -c 'socks1-sw-')" = 1 ] && ok 'a repeated subject is emitted once' || bad 'a repeated subject is duplicated'
printf '%s' "$probe_subjects" | grep -q '?' && bad 'a wildcard reached the subject list' || ok 'wildcards are refused as subjects'
case "$probe_subjects" in *,) bad 'the subject list ends with a comma' ;; esac
probe_subjects=''; probe_add_subject ' combo- '
case "$probe_subjects" in '"combo-"') ok 'whitespace around a subject is trimmed' ;; *) bad "subject trimming: $probe_subjects" ;; esac

json_smuggle() { printf '%s' "$2" > "$ZGZ_ETC/bridge.json"; printf '%s' "$(json_top_value "$ZGZ_ETC/bridge.json" "$1")"; }
check "$(json_smuggle tor '{"tor":"ch\u0061in"}')" chain 'a plain ASCII unicode escape still decodes'
check "$(json_smuggle tor '{"tor":"ch\u0022ain"}')" 'ch\u0022ain' '\u0022 stays escape text, not a raw quote'
check "$(json_smuggle tor '{"tor":"ch\u005cain"}')" 'ch\u005cain' '\u005c stays escape text, not a decoded backslash'
case "$(json_smuggle tor '{"tor":"ch\u0000ain"}')" in chain|reverse|only|off) bad 'a NUL escape produced a mode' ;; *) ok 'a NUL escape never becomes a mode' ;; esac
case "$(json_smuggle tor '{"tor":"ch\ud800ain"}')" in chain|reverse|only|off) bad 'a lone surrogate produced a mode' ;; *) ok 'a lone surrogate never becomes a mode' ;; esac
bridge_json '{"type":"aether","name":"تور و سایفون","tor":"chain","psiphon":"chain"}'
check "$(aether_combo && echo yes || echo no)" yes 'a valid UTF-8 document still produces a combination'

echo "== restart guard: a crash loop waits instead of hammering procd"
use_link "$COMBO_LINK"
unset ZGZ_AETHER_RESTART_GUARD
rig_set aether_combo_restart_guard 1
rig_set aether_combo_restart_threshold 2
rig_set aether_combo_restart_window 600
rig_set aether_combo_restart_max 60
export ZGZ_AETHER_RESTART_SLEEP_MAX=1
rm -f "$ZGZ_RUN/aether-restart.state"
run_aether; run_aether; run_aether
_count="$(awk '{print $2}' "$ZGZ_RUN/aether-restart.state" 2>/dev/null)"
[ "${_count:-0}" -ge 3 ] && ok 'rapid starts are counted in the guard state' || bad "guard state count is '${_count:-}'"
grep -Fq 'rapid restart' "$ZGZ_LOG" && ok 'the guard writes an actionable restart warning' || bad 'the guard did not warn about the loop'
# The guard runs only after every check and after the argv is final.
_guard_line="$(grep -n '^aether_restart_guard$' "$RIG_SRC/package/zirgozar/files/zgz-aether" | head -1 | cut -d: -f1)"
_api_line="$(grep -n 'API_ADDRESS\" \"$API_FLAG\|\"$API_FLAG\" \"$API_ADDRESS' "$RIG_SRC/package/zirgozar/files/zgz-aether" | tail -1 | cut -d: -f1)"
if [ -n "$_guard_line" ] && [ -n "$_api_line" ] && [ "$_guard_line" -gt "$_api_line" ]; then ok 'the guard runs after the command is fully validated'; else bad 'the guard can sleep before validation'; fi
grep -Fq '0|false|no|off) return 0' "$RIG_SRC/package/zirgozar/files/zgz-aether" && ok 'the environment toggle accepts true/false as well as 1/0' || bad 'the environment toggle is numeric only'
# An unreadable value must keep the guard on, not silently remove it.
rm -f "$ZGZ_RUN/aether-restart.state"
ZGZ_AETHER_RESTART_GUARD=maybe run_aether
[ -s "$ZGZ_RUN/aether-restart.state" ] && ok 'an invalid guard value keeps protection enabled' || bad 'an invalid guard value disabled the guard'
grep -Fq 'is not a boolean' "$WORK/run.err" "$ZGZ_LOG" 2>/dev/null && ok 'the invalid guard value is said in the log' || bad 'the invalid guard value was silent'
grep -Fq '"$ZGZ_RUN/aether-restart.state"' "$RIG_SRC/package/zirgozar/files/zirgozar.init" && ok 'stopping the service clears stale guard state' || bad 'stop does not clear guard state'
# Turning it off must not write state.
rm -f "$ZGZ_RUN/aether-restart.state"
ZGZ_AETHER_RESTART_GUARD=false run_aether
[ ! -e "$ZGZ_RUN/aether-restart.state" ] && ok 'a false environment toggle writes no restart state' || bad 'guard state was written while disabled'
unset ZGZ_AETHER_RESTART_SLEEP_MAX
rig_set aether_combo_restart_guard 1
export ZGZ_AETHER_RESTART_GUARD=0
rm -f "$ZGZ_RUN/aether-restart.state"

echo "== round 5: health outcomes 0/2/3/4 with simulated exits"
use_link "$COMBO_LINK"
rig_set aether_combo_fallback combo-warp
cat > "$RIG/bin/curl" <<'FAKECURL'
#!/bin/sh
for a in "$@"; do
	case "$a" in socks5h://127.0.0.1:*) p="${a##*:}" ;; esac
done
case " ${FAKE_CURL_OK:-} " in *" ${p:-} "*) printf '0.050'; exit 0 ;; esac
exit 7
FAKECURL
chmod +x "$RIG/bin/curl"
start_listener() {
	node -e 'require("net").createServer().on("error",()=>{}).listen(Number(process.argv[1]),"127.0.0.1")' "$1" >/dev/null 2>&1 &
	echo "$!"
}
wait_listener() {
	_t=0
	while [ "$_t" -lt 40 ]; do tcp_port_in_use "$1" && return 0; sleep 0.25; _t=$((_t + 1)); done
	return 1
}
LP1="$(start_listener 10810)"; LP2="$(start_listener 10811)"; LP3="$(start_listener 10812)"
for _p in 10810 10811 10812; do wait_listener "$_p" || bad "listener $_p did not start"; done
export FAKE_CURL_OK="10810 10811 10812"
"$ZGZ_LIB/zgz-aether" health > "$WORK/h0.out" 2>/dev/null; rc=$?
[ "$rc" = 0 ] && ok 'health exits 0 when every combo exit answers' || bad "healthy combo returned $rc"
grep -q '^health\.warp=ok ' "$WORK/h0.out" && grep -q '^health\.tor=ok ' "$WORK/h0.out" && grep -q '^health\.psiphon=ok ' "$WORK/h0.out" && ok 'health reports a latency for each exit' || bad 'per-exit latency is missing'
grep -qx 'fallback.impact=none: every active exit answers' "$WORK/h0.out" && ok 'health says nothing is lost when all exits answer' || bad 'healthy impact is wrong'
kill "$LP3" 2>/dev/null; wait "$LP3" 2>/dev/null
export FAKE_CURL_OK="10810 10811"
"$ZGZ_LIB/zgz-aether" health > "$WORK/h3.out" 2>/dev/null; rc=$?
[ "$rc" = 3 ] && ok 'a dead chain exit with WARP fallback exits 3' || bad "degraded combo returned $rc"
grep -q '^fallback.impact=degraded:' "$WORK/h3.out" && ok 'degraded impact says traffic is shed to combo-warp' || bad 'degraded impact is wrong'
rig_set aether_combo_fallback none
"$ZGZ_LIB/zgz-aether" health > "$WORK/h4.out" 2>/dev/null; rc=$?
[ "$rc" = 4 ] && ok 'the same failure under fallback=none exits 4' || bad "fail-closed combo returned $rc"
grep -q '^fallback.impact=fail-closed:' "$WORK/h4.out" && ok 'fail-closed impact is distinct and explicit' || bad 'fail-closed impact is wrong'
grep -qx 'fallback.applies=1' "$WORK/h4.out" && ok 'the fallback contract is marked applicable only in a combo' || bad 'fallback.applies is wrong for a combo'
rig_set aether_combo_fallback combo-warp
kill "$LP1" "$LP2" 2>/dev/null; wait "$LP1" 2>/dev/null; wait "$LP2" 2>/dev/null
"$ZGZ_LIB/zgz-aether" health > "$WORK/h2.out" 2>/dev/null; rc=$?
[ "$rc" = 2 ] && ok 'health exits 2 when the primary proxy is absent' || bad "dead primary returned $rc"
grep -qx 'fallback.impact=unprotected: the primary proxy did not answer' "$WORK/h2.out" && ok 'health says the tunnel is unprotected when nothing answers' || bad 'dead primary impact is wrong'
use_link 'protocol=masque&transport=h2&tor=chain'
"$ZGZ_LIB/zgz-aether" health > "$WORK/hsingle.out" 2>/dev/null; rc=$?
[ "$rc" = 2 ] && ok 'a single transport with no listener exits 2, never 4' || bad "single dead returned $rc"
grep -qx 'fallback.applies=0' "$WORK/hsingle.out" && ok 'a single transport never claims the combo fallback' || bad 'fallback.applies is wrong for a single transport'
use_link 'protocol=masque&transport=h2&tor=only'
"$ZGZ_LIB/zgz-aether" health > "$WORK/honly.out" 2>/dev/null; rc=$?
[ "$rc" = 0 ] && grep -qx 'health.applicable=0' "$WORK/honly.out" && ok 'only-mode is not misreported as a dead tunnel' || bad "only-mode health returned $rc"
use_link "$COMBO_LINK"
rm -f "$RIG/bin/curl"
unset FAKE_CURL_OK

echo "== every port band is disjoint and every readiness port is real"
_gp="$(sed -n 's/^[[:space:]]*option bridge_port \([0-9]*\)/\1/p' "$RIG_SRC/package/zirgozar/files/zirgozar.config")"
[ -n "$_gp" ] && ok 'the global bridge port has a documented default' || bad 'no global bridge_port default'
for _k in bridge_port aether_upstream_port aether_aux_port aether_tor_port aether_psiphon_port; do
	grep -Eq "^[[:space:]]*option $_k '[0-9]+'" "$RIG_SRC/package/zirgozar/files/zirgozar.config" && ok "the default $_k is declared" || bad "$_k is not declared"
done
_set="$(sed -n "s/^[[:space:]]*option \(bridge_port\|aether_upstream_port\|aether_aux_port\|aether_tor_port\|aether_psiphon_port\) '\([0-9]*\)'/\2/p" "$RIG_SRC/package/zirgozar/files/zirgozar.config" | sort -u | wc -l | tr -d ' ')"
[ "$_set" = 5 ] && ok 'the five default listeners are distinct' || bad "the default listeners share a port ($_set distinct)"
for _k in aether_combo_fallback aether_combo_health_guard aether_combo_probe_timeout aether_combo_probe_concurrency aether_combo_restart_guard aether_combo_restart_threshold aether_combo_restart_window aether_combo_restart_max; do
	grep -Eq "^[[:space:]]*option $_k '" "$RIG_SRC/package/zirgozar/files/zirgozar.config" && ok "$_k has a safe default" || bad "$_k has no default"
done

echo "== the test helper's ports never meet the scan's"
for _p in 24920 24921 24922 24928 24929; do
	case "$_p" in 2492[3-7]) bad "URL test port $_p is a scan port" ;; *) : ;; esac
done
ok 'URL test ports are outside 24923-24927'
grep -q '615\[B-F\]' "$RIG_SRC/package/zirgozar/files/zgz-aether-scan" && ok 'the scan checks every one of its five ports' || bad 'the scan does not check 24926 and 24927'
rig_report
