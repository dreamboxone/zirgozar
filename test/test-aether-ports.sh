#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Ports are numbers, and a number has one spelling: 010810 is 10810. Every
# listener port that reaches generated JSON, a comparison or shell arithmetic is
# canonical, and every collision is found whatever the spelling. Also: a
# balancing member's account is named by its own top-level id, and a combo with
# the fallback off fails closed. The generated documents are read by a real
# JSON parser (node), and by a real Xray when RIG_XRAY is set.

. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
export ZGZ_AETHER_RESTART_GUARD=0 ZGZ_AETHER_PORT_WAIT=0
WORK="$RIG/ports-test"; mkdir -p "$WORK"
JS="$RIG_SRC/test/test-aether-ports.js"
HAVE_XRAY=''; [ -n "$RIG_XRAY" ] && [ -x "$RIG_XRAY" ] && HAVE_XRAY=1
cat > "$WORK/aether" <<'CORE'
#!/bin/sh
case "$1" in
 --help) printf '%s\n' '--gool-peer --upstream --h2 --tor --tor-reverse --tor-only --tor-bind --psiphon --psiphon-reverse --psiphon-only --psiphon-bind --masque-sni --tls-ciphers --disable-grease'; exit 0 ;;
 --version) echo 'aether 2.4.0'; exit 0 ;;
esac
printf '%s\n' "$@" > "$ZGZ_RUN/aether-argv"
CORE
chmod +x "$WORK/aether"
mkdir -p "$WORK/pt"; printf '#!/bin/sh\nexit 0\n' > "$WORK/pt/psiphon-tunnel-core"; cp "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/lyrebird"; chmod +x "$WORK/pt/"*
rig_set core_aether "$WORK/aether"
rig_set node a1
use_link() { rig_set a1.link "aether://?$1#ports"; "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1; }
reset_ports() { for k in bridge_port aether_upstream_port aether_aux_port aether_tor_port aether_psiphon_port tproxy_port redir_port dns_port api_port node_socks_port node_http_port aether_combo_fallback; do sed -i "/^$k=/d" "$RIG/uci.conf"; done; }
build() { "$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/$1.json" 2> "$WORK/$1.err"; }
valid_json() { node -e 'JSON.parse(require("fs").readFileSync(process.argv[1]))' "$1" 2>/dev/null; }
xray_ok() { [ -z "$HAVE_XRAY" ] || "$RIG_XRAY" run -test -config "$1" >"$WORK/xray.out" 2>&1; }

echo "== canon_port: one spelling, strict range"
for v in 1 80 010810 0000080 65535 065535 00000001; do
	case "$v" in 1|00000001) w=1 ;; 80|0000080) w=80 ;; 010810) w=10810 ;; 65535|065535) w=65535 ;; esac
	check "$(canon_port "$v")" "$w" "'$v' is $w"
done
for v in '' 0 00 000 65536 99999 -1 +80 abc 1e3 ' 80' '80 ' 8.0 0x50 123456789 0000000080 '8 0' '८०'; do
	if canon_port "$v" >/dev/null 2>&1; then bad "'$v' was accepted as a port"; else ok "'$v' is refused"; fi
done
check "$(cfg_port bridge_port 10808)" 10808 'cfg_port gives the default when the option is unset'
rig_set bridge_port 010808; check "$(cfg_port bridge_port 10808)" 10808 'cfg_port normalizes a leading zero'
rig_set bridge_port 99999; check "$(cfg_port bridge_port 10808)" 10808 'cfg_port replaces an out-of-range port by the default'
rig_set bridge_port abc;   check "$(cfg_port bridge_port 10808)" 10808 'cfg_port replaces text by the default'
reset_ports
rig_set tproxy_port 01082; check "$(cfg tproxy_port 1082)" 1082 'cfg itself returns the canonical form of a router port'
check "$(poison_port)" 1084 'poison_port does not read 01082 as octal'
rig_set tproxy_port abc;  check "$(cfg tproxy_port 1082)" abc 'cfg passes a non-number on for valid_port to refuse'
reset_ports

echo "== collisions are found whatever the spelling"
ports_distinct 010808 10808 && bad '010808 and 10808 look different' || ok '010808 and 10808 are the same port'
ports_distinct 010809 010810 010811 010812 10808 && ok 'five different ports are distinct' || bad 'distinct ports reported as a clash'
for pair in 010809:10809 010810:10810 010811:10811 010812:10812; do
	ports_distinct "${pair%:*}" "${pair#*:}" && bad "${pair%:*} vs ${pair#*:} not detected" || ok "${pair%:*} collides with ${pair#*:}"
done
ports_distinct 1 65535 && ok 'the boundary ports 1 and 65535 are distinct' || bad 'boundaries clash'
rig_set dns_port 010811
check "$(router_port_clashes 10811 10900)" 'dns_port=10811' 'a router listener spelled with a zero meets the plain port'
check "$(router_port_clashes 010811)" 'dns_port=10811' 'and the other way round'
reset_ports

echo "== zgz-aether refuses a collision spelled differently"
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=chain'
chk() { "$ZGZ_LIB/zgz-aether" check >"$WORK/chk.out" 2>"$WORK/chk.err"; }
for pair in aether_tor_port:010810 aether_psiphon_port:010810 aether_tor_port:010808 aether_psiphon_port:010809; do
	reset_ports; rig_set "${pair%:*}" "${pair#*:}"
	if chk; then bad "${pair%:*}=${pair#*:} was accepted next to the default ports"; else ok "${pair%:*}=${pair#*:} is refused"; fi
done
reset_ports; rig_set aether_tor_port 010811; rig_set dns_port 10811
if chk; then bad 'an Aether port spelled with a zero was allowed onto the router DNS port'; else ok 'an Aether port spelled with a zero is refused when the router listens on it'; fi
reset_ports; rig_set aether_tor_port 65536
if chk; then bad 'port 65536 accepted'; else ok 'port 65536 is refused'; fi
reset_ports

echo "== the generated configuration is valid JSON with leading-zero settings"
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=chain'
reset_ports
rig_set bridge_port 010808; rig_set aether_upstream_port 010809; rig_set aether_aux_port 010810; rig_set aether_tor_port 010811; rig_set aether_psiphon_port 010812
rig_set tproxy_port 01082; rig_set redir_port 01085; rig_set dns_port 01053; rig_set api_port 010853; rig_set node_socks_port 01070; rig_set node_http_port 01071
build lz || bad 'the configuration did not build'
valid_json "$WORK/lz.json" && ok 'the whole document parses as JSON' || bad 'the document is not JSON'
node "$JS" literals "$WORK/lz.json" && ok 'no numeric literal has a leading zero' || bad 'a numeric literal has a leading zero'
node "$JS" ports "$WORK/lz.json" aether-combo=10808 aether-via=10809 tproxy-in=1082 redir-in=1085 dns-in=1053 api-in=10853 socks-in=1070 http-in=1071 && ok 'every listener is its canonical integer' || bad 'a listener port is wrong'
node -e '
const c=JSON.parse(require("fs").readFileSync(process.argv[1]));
const p=t=>c.outbounds.find(o=>o.tag===t).settings.servers[0].port;
process.exit(p("combo-warp")===10810&&p("combo-tor")===10811&&p("combo-psiphon")===10812?0:1)' "$WORK/lz.json" && ok 'the exits carry 10810, 10811 and 10812' || bad 'an exit port is not canonical'
if xray_ok "$WORK/lz.json"; then ok 'Xray accepts the leading-zero configuration'; else bad 'Xray refuses it'; cat "$WORK/xray.out"; fi
check "$(grep -c 'is not a TCP port' "$WORK/lz.err")" 0 'a leading zero is not reported as a bad port'

echo "== reverse + chain and ordinary Aether too"
use_link 'protocol=wg&transport=h3&tor=reverse&psiphon=chain'
build rv; valid_json "$WORK/rv.json" && node "$JS" literals "$WORK/rv.json" && node "$JS" ports "$WORK/rv.json" aether-combo=10808 && ok 'reverse + chain is valid with leading zeros' || bad 'reverse + chain broke'
xray_ok "$WORK/rv.json" && ok 'Xray accepts reverse + chain' || { bad 'Xray refuses reverse + chain'; cat "$WORK/xray.out"; }
use_link 'protocol=masque&transport=h2'
build pl; valid_json "$WORK/pl.json" && node "$JS" literals "$WORK/pl.json" && node "$JS" ports "$WORK/pl.json" aether-via=10809 && ok 'a plain Aether is valid with leading zeros' || bad 'plain Aether broke'
xray_ok "$WORK/pl.json" && ok 'Xray accepts a plain Aether' || { bad 'Xray refuses a plain Aether'; cat "$WORK/xray.out"; }

echo "== invalid and boundary values never reach the JSON"
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=chain'
for bad_v in 99999 0 -1 abc 65536 12345678901 '1 2' ''; do
	reset_ports; rig_set aether_tor_port "$bad_v"; rig_set aether_psiphon_port "$bad_v"; rig_set aether_upstream_port "$bad_v"; rig_set node_socks_port "$bad_v"; rig_set tproxy_port "$bad_v"; rig_set dns_port "$bad_v"
	if build bv && valid_json "$WORK/bv.json" && node "$JS" literals "$WORK/bv.json" && node "$JS" ports "$WORK/bv.json" aether-combo=10808; then ok "'$bad_v' as a port still gives a valid configuration"; else bad "'$bad_v' as a port broke the configuration"; fi
done
reset_ports; rig_set aether_tor_port 1; rig_set aether_psiphon_port 65535
build bd; node "$JS" ports "$WORK/bd.json" aether-combo=10808 && node -e '
const c=JSON.parse(require("fs").readFileSync(process.argv[1]));
const p=t=>c.outbounds.find(o=>o.tag===t).settings.servers[0].port;
process.exit(p("combo-tor")===1&&p("combo-psiphon")===65535?0:1)' "$WORK/bd.json" && ok 'ports 1 and 65535 are kept' || bad 'a boundary port was changed'
xray_ok "$WORK/bd.json" && ok 'Xray accepts ports 1 and 65535' || bad 'Xray refuses the boundary ports'
reset_ports

echo "== a balancing member's account is named by its own top-level id"
BAL="$ZGZ_LIB/zgz-balancing"
TAB="$(printf '\t')"
mkdir -p "$ZGZ_ETC/aether/real" "$ZGZ_ETC/aether/decoy"
member_dir() { # member_dir 'payload' -> the account directory the member was given, or none
	rm -rf "$ZGZ_ETC/balancing-state"; : > "$ZGZ_RUN/balancing.instances"
	printf 'sec%sname%saether%sh%s1%s%s\n' "$TAB" "$TAB" "$TAB" "$TAB" "$TAB" "$1" | "$BAL" prepare 3 ref >/dev/null 2>"$WORK/prep.err"
	_md="$(ls "$ZGZ_ETC"/balancing-state/*/aether 2>/dev/null | tr '\n' ' ')"
	printf '%s' "${_md:-none}" | sed 's/ $//'
}
check "$(member_dir '{"type":"aether","id":"real"}')" real 'a plain id'
check "$(member_dir '{"type":"aether","id":"real","extra":{"id":"decoy"}}')" real 'a nested id after the real one does not win'
check "$(member_dir '{"type":"aether","extra":{"id":"decoy"},"id":"real"}')" real 'a nested id before the real one does not win'
check "$(member_dir '{"type":"aether","extra":[{"id":"decoy"}],"id":"real"}')" real 'an id inside an array is not the account'
check "$(member_dir '{"type":"aether","id":"decoy","id":"real"}')" real 'a repeated top-level id: the last one wins, as in every JSON parser'
check "$(member_dir '{"type":"aether","note":"x\",\"id\":\"decoy","id":"real"}')" real 'an id inside a string value is text, not a field'
check "$(member_dir '{"type":"aether","extra":{"id":"decoy"}}')" none 'no top-level id: nothing is taken from a nested one'
check "$(member_dir '{"type":"aether","id":""}')" none 'an empty id is no id'
check "$(member_dir '{"type":"aether","id":"../decoy"}')" none 'a path is not an id'
check "$(member_dir '{"type":"aether","id":"re al"}')" none 'a space is not allowed in an id'
check "$(member_dir '{"type":"aether","id":"real\u0022"}')" none 'a smuggled quote makes the id invalid'
check "$(member_dir '{"type":"aether","id":7}')" none 'a number is not an id'
check "$(member_dir '{"type":"aether","id":null}')" none 'null is not an id'
check "$(member_dir '{"type":"aether","id":"real"')" none 'a truncated document names no account'
check "$(member_dir '{"type":"aether","id":"real"} x')" none 'trailing data names no account'
check "$(member_dir '{"type":"aether","id":"real",}')" none 'a trailing comma names no account'
check "$(member_dir '{"type":"aether" "id":"real"}')" none 'a missing comma names no account'
check "$(member_dir '{"type":"aether","id":"real","n":"\uZZZZ"}')" none 'an invalid unicode escape names no account'
check "$(member_dir '{"type":"aether","id":"real","n":"a'"$(printf '\001')"'b"}')" none 'a raw control character names no account'
_deep="$(awk 'BEGIN{for(i=0;i<70;i++)printf "{\"a\":";printf "1";for(i=0;i<70;i++)printf "}"}')"
check "$(member_dir "{\"type\":\"aether\",\"id\":\"real\",\"d\":$_deep}")" none 'nesting deeper than 64 names no account'
_deep="$(awk 'BEGIN{for(i=0;i<60;i++)printf "{\"a\":";printf "1";for(i=0;i<60;i++)printf "}"}')"
check "$(member_dir "{\"type\":\"aether\",\"id\":\"real\",\"d\":$_deep}")" real 'nesting within the limit is fine'
check "$(member_dir '{"type":"aether","id":"re\u0061l"}')" real 'an escaped letter is the letter, as JSON.parse reads it'
grep -q "sed -n 's/.\*\"id\":" "$RIG_SRC/package/zirgozar/files/zgz-balancing" && bad 'zgz-balancing still extracts an id with sed' || ok 'zgz-balancing no longer extracts an id with sed'
for f in zgz-common.sh zgz-nodes zgz-balancing zgz-aether-scan zgz-aether; do
	if grep -n "sed -n 's/\.\*\"id\":" "$RIG_SRC/package/zirgozar/files/$f" >/dev/null 2>&1; then bad "$f still reads an \"id\" with sed"; else ok "$f reads no \"id\" with sed"; fi
done

echo "== a balancing slot meets the router's listeners, whatever the spelling"
pslot() { printf 'sec%sname%saether%sh%s1%s{"type":"aether","id":"real"}\n' "$TAB" "$TAB" "$TAB" "$TAB" "$TAB" | "$BAL" prepare "$1" ref >/dev/null 2>"$WORK/slot.err"; }
rm -rf "$ZGZ_ETC/balancing-state"
reset_ports; pslot 1 && ok 'slot 1 starts when nothing is in its way' || bad 'slot 1 refused on a clean router'
for pair in tproxy_port:026006 dns_port:026007 api_port:026008 node_socks_port:026009 redir_port:026010 aether_psiphon_port:026011 bridge_port:26006; do
	reset_ports; rig_set "${pair%:*}" "${pair#*:}"
	if pslot 1; then bad "slot 1 started on ${pair%:*}=${pair#*:}"; else ok "slot 1 is left out for ${pair%:*}=${pair#*:}"; fi
done
reset_ports; pslot 1000 && ok 'the last slot (1000, ports 32000-32005) starts' || bad 'slot 1000 refused'
pslot 0 && bad 'slot 0 accepted' || ok 'slot 0 is refused'
pslot 1001 && bad 'slot 1001 accepted' || ok 'slot 1001 is refused'
pslot 01 && ok 'slot 01 is slot 1' || ok 'slot 01 is refused'

echo "== fail closed: a dead exit is never handed to the default outbound"
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=chain'
reset_ports; rig_set aether_combo_fallback none
build fc; node -e '
const c=JSON.parse(require("fs").readFileSync(process.argv[1]));
const b=c.routing.balancers.find(x=>x.tag==="aether-combo-bal");
const o=c.outbounds.find(x=>x.tag==="block");
process.exit(b.fallbackTag==="block"&&o&&o.protocol==="blackhole"&&!b.selector.some(s=>"block".startsWith(s)||s.startsWith("block"))&&!c.observatory.subjectSelector.some(s=>"block".startsWith(s))?0:1)' "$WORK/fc.json" && ok 'fallback none names the blackhole, outside the selector and the probe subjects' || bad 'fallback none has no explicit fail-closed target'
xray_ok "$WORK/fc.json" && ok 'Xray accepts fallback none' || bad 'Xray refuses fallback none'
reset_ports
build fw; node -e '
const c=JSON.parse(require("fs").readFileSync(process.argv[1]));
process.exit(c.routing.balancers.find(x=>x.tag==="aether-combo-bal").fallbackTag==="combo-warp"?0:1)' "$WORK/fw.json" && ok 'the default fallback is still combo-warp' || bad 'the default fallback changed'
if [ -n "$HAVE_XRAY" ] && command -v curl >/dev/null 2>&1; then
	rig_set aether_combo_fallback none; build fc
	if node "$JS" failclosed "$RIG_XRAY" "$WORK/fc.json" nofallback; then ok 'control (real Xray): without any fallbackTag a dead exit reaches the default outbound'; else bad 'control (real Xray): the leak could not be reproduced'; fi
	if node "$JS" failclosed "$RIG_XRAY" "$WORK/fc.json" generated; then ok 'real Xray: with fallback none and every exit dead, the request is dropped'; else bad 'real Xray: a dead exit leaked to the default outbound'; fi
	reset_ports; build fw
	if node "$JS" failclosed "$RIG_XRAY" "$WORK/fw.json" generated; then ok 'real Xray: with combo-warp as fallback and every exit dead, the request is dropped, not diverted'; else bad 'real Xray: combo-warp fallback leaked'; fi
else
	echo "  skip - real-Xray behaviour needs RIG_XRAY and curl"
fi
reset_ports
rig_report
