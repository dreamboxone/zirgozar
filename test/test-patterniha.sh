#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
WORK="$RIG/work"
mkdir -p "$WORK"
LINK='vless://11111111-2222-3333-4444-555555555555@example.com:443?security=tls&fp=chrome'
rig_set sample.link "$LINK"
rig_set sample.dial_mode 'oob.0,_,12'
rig_set sample.tls_session_resumption 1
node_records sample | cut -f6- > "$WORK/node.json"
python3 - "$WORK/node.json" <<'PY'
import json,sys
n=json.load(open(sys.argv[1]))
assert n['streamSettings']['sockopt']['dialMode']=='oob.0,_,12'
assert n['streamSettings']['tlsSettings']['enableSessionResumption'] is True
PY
[ "$?" = 0 ] && ok 'OOB sequence and TLS resumption reach the node' || bad 'node settings lost'
rig_set sample.tls_session_resumption 0
node_records sample | cut -f6- > "$WORK/node-off.json"
grep -q '"enableSessionResumption":false' "$WORK/node-off.json" && ok 'TLS resumption can be disabled' || bad 'TLS false lost'

python3 - > "$WORK/pattng-links" <<'PY'
import base64, json, urllib.parse

uuid = "11111111-2222-3333-4444-555555555555"
helper = {"tag": "ech-dns", "protocol": "freedom"}
options = {"security": "tls", "sni": "example.com", "cp": "X25519,P-256", "esr": "1",
           "tut": "15000", "dialMode": "oob._", "ech": "example.com+https://1.1.1.1/dns-query",
           "echOutbound": json.dumps(helper), "vcn": "example.com"}
print(f"vless://{uuid}@example.com:443?{urllib.parse.urlencode(options)}#PattNG")
vmess = {"ps": "VMess", "add": "example.com", "port": "443", "id": uuid, "net": "tcp",
         "tls": "tls", "cp": "P-256", "esr": "0", "tut": "42"}
print("vmess://" + base64.b64encode(json.dumps(vmess).encode()).decode())
print(f"vless://{uuid}@example.com:443?type=xhttp&security=tls&alpn=h3&tut=900#QUIC")
print("masque://example.com:443?alpn=h2&tut=3000&path=%2Fmasque&dns=1.1.1.1#MASQUE")
print(f"vless://{uuid}@example.com:443?tcpUserTimeout=2147483648#Overflow")
print(f"vless://{uuid}@plain.example.com:443#Plain")
PY
LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" "$WORK/pattng-links" > "$WORK/pattng-records"
python3 - "$WORK/pattng-records" "$WORK/pattng-config.json" <<'PY'
import json, sys

nodes = {}
for line in open(sys.argv[1]):
    _, name, _, _, _, payload = line.rstrip("\n").split("\t", 5)
    nodes[name] = json.loads(payload)
vless = nodes["PattNG"]["streamSettings"]
assert vless["sockopt"] == {"dialMode": "oob._", "tcpUserTimeout": 15000}
assert vless["tlsSettings"]["curvePreferences"] == ["X25519", "P-256"]
assert vless["tlsSettings"]["verifyPeerCertByName"] == "example.com"
vmess = nodes["VMess"]["streamSettings"]
assert vmess["tlsSettings"]["enableSessionResumption"] is False
assert vmess["sockopt"]["tcpUserTimeout"] == 42
assert nodes["MASQUE"]["streamSettings"]["sockopt"]["tcpUserTimeout"] == 3000
assert nodes["MASQUE"]["settings"]["remoteDNS"] == ["1.1.1.1"]
for name in ["QUIC", "Overflow", "Plain"]:
    assert "tcpUserTimeout" not in nodes[name]["streamSettings"].get("sockopt", {}), name
json.dump({"outbounds": [{"tag": "ech-dns", "protocol": "freedom"}, nodes["PattNG"],
                         nodes["PattNG"], nodes["MASQUE"]]}, open(sys.argv[2], "w"))
PY
[ "$?" = 0 ] && ok 'PattNG links preserve TLS, TCP and MASQUE fields without leaking to other nodes' || bad 'PattNG link fields lost'
if [ -s "$WORK/pattng-config.json" ] && xray_flatten_config "$WORK/pattng-config.json"; then
 python3 - "$WORK/pattng-config.json" <<'PY'
import json, sys

out = json.load(open(sys.argv[1]))["outbounds"]
assert len(out) == 5
assert out[-1]["tag"] == "ech-dns-2"
assert out[-1]["streamSettings"]["sockopt"]["mark"] == 255
for node in out[1:3]:
    tls = node["streamSettings"]["tlsSettings"]
    assert tls["echSockopt"]["dialerProxy"] == "ech-dns-2"
    assert "echOutbound" not in tls
PY
 [ "$?" = 0 ] && ok 'ECH outbound is linked once with a unique tag and the router bypass mark' || bad 'ECH outbound is linked incorrectly'
 if [ -n "$RIG_PATTERNIHA_XRAY" ]; then
  if "$RIG_PATTERNIHA_XRAY" run -test -config "$WORK/pattng-config.json" > "$WORK/pattng-core.log" 2>&1; then
   ok 'patterniha accepts TCP, TLS, custom ECH and MASQUE options'
  else
   bad 'patterniha rejects new options'; cat "$WORK/pattng-core.log"
  fi
 fi
else
 bad 'PattNG config could not be prepared'
fi
rig_set sample.target_strategy UseIPv6
check "$(node_records sample | grep -o '"targetStrategy":"UseIPv6"')" '"targetStrategy":"UseIPv6"' 'the outbound target strategy reaches Xray'
if command -v ucode >/dev/null 2>&1; then
 printf '%s\n' '{"type":"aether","protocol":"masque","transport":"h2","tut":"3000"}' > "$ZGZ_ETC/bridge.json"
 check "$(aether_entry_timeout)" 3000 'Aether applies the TCP user timeout to MASQUE over HTTP/2'
 printf '%s\n' '{"type":"aether","protocol":"masque","transport":"h3","tut":"3000"}' > "$ZGZ_ETC/bridge.json"
 check "$(aether_entry_timeout)" '' 'Aether ignores the timeout for HTTP/3'
 printf '%s\n' '{"type":"aether","protocol":"wg","tor":"only","tut":"3000"}' > "$ZGZ_ETC/bridge.json"
 check "$(aether_entry_timeout)" 3000 'Aether applies the TCP user timeout to standalone Tor'
 rm -f "$ZGZ_ETC/bridge.json"
fi

for mode in 'oob.0,_,12' 'oob._' 'oob.255,0' 'custom-mode'; do
 valid_dial_mode "$mode" && ok "valid dialMode: $mode" || bad "valid mode rejected: $mode"
done
for mode in 'oob.' 'oob.256' 'oob.1,,2' 'oob.-1' 'oob.1,' 'custom,mode' 'mode;command'; do
 valid_dial_mode "$mode" && bad "invalid mode accepted: $mode" || ok "invalid dialMode rejected: $mode"
 rig_set sample.dial_mode "$mode"
 node_records sample | cut -f6- > "$WORK/invalid.json"
 grep -q '"dialMode"' "$WORK/invalid.json" && bad 'invalid mode reached node' || ok 'invalid mode omitted from node'
done
cp "$WORK/node.json" "$ZGZ_BEST"
rig_set route_ir 0
sh "$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/default.json"
python3 - "$WORK/default.json" <<'PY'
import json,sys
c=json.load(open(sys.argv[1]))
assert 'skipHostsWhenFakeEnable' not in c['dns']
assert 'close' not in next(o for o in c['outbounds'] if o['tag']=='direct')['settings']
PY
[ "$?" = 0 ] && ok 'optional features remain absent by default' || bad 'default settings changed'
if command -v ucode >/dev/null 2>&1; then
 rig_set freedom_close '{"rewriteHost":"example.net","originalHostHeader":"X-Original-Host","setHeaders":{"X-Test":"set"},"overrideHeaders":{"User-Agent":"test"},"addHeaders":{"X-Extra":"add"},"appendHeaders":{"X-Append":"append"},"removeHeaders":["X-Remove"],"timeoutMs":1000,"onTimeout":"pass","nonHTTP":"pass","noHost":"pass"}'
 rig_set dns_skip_hosts_when_fake 1
 sh "$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/enabled.json"
 python3 - "$WORK/enabled.json" <<'PY'
import json,sys
c=json.load(open(sys.argv[1]))
assert c['dns']['skipHostsWhenFakeEnable'] is True
s=next(o for o in c['outbounds'] if o['tag']=='direct')['settings']['close']
assert s['rewriteHost']=='example.net' and s['setHeaders']=={'X-Test':'set'}
assert s['removeHeaders']==['X-Remove'] and s['onTimeout']=='pass'
PY
 [ "$?" = 0 ] && ok 'Freedom close and FakeDNS settings reach the generated config' || bad 'global settings lost'
 if find_xray "$WORK/enabled.json" >/dev/null 2>&1; then bad 'official core silently accepted fork settings'; else ok 'fork settings require patterniha'; fi
 printf '#!/bin/sh\necho "Xray 26.11.1"\nexit 0\n' > "$RIG/core/xray-patterniha"
 chmod +x "$RIG/core/xray-patterniha"
 if find_xray "$WORK/enabled.json" >/dev/null 2>&1; then bad 'old fork silently accepted new settings'; else ok 'old patterniha cannot silently ignore new settings'; fi
 rm -f "$RIG/core/xray-patterniha"
 if ucode "$ZGZ_LIB/zgz-sbconfig" mode=test < "$WORK/enabled.json" >/dev/null 2>&1; then bad 'sing-box silently dropped fork settings'; else ok 'sing-box rejects unsupported fork settings'; fi
 if [ -n "$RIG_PATTERNIHA_XRAY" ]; then
  cp "$RIG_PATTERNIHA_XRAY" "$RIG/core/xray-patterniha"
  if "$RIG_PATTERNIHA_XRAY" run -test -config "$WORK/enabled.json" > "$WORK/core.log" 2>&1; then ok 'patterniha accepts the generated config'; else bad 'patterniha refused config'; cat "$WORK/core.log"; fi
  check "$(find_xray "$WORK/enabled.json")" "$RIG/core/xray-patterniha" 'fork settings select the compatible core'
 fi
 for invalid in '[]' 'null' '{broken'; do
  rig_set freedom_close "$invalid"
  sh "$ZGZ_LIB/zgz-mkconfig" nogeo >/dev/null 2>&1 && bad 'invalid Freedom JSON accepted' || ok 'invalid Freedom JSON rejected'
 done
fi

if command -v ucode >/dev/null 2>&1; then
 if python3 - "$ZGZ_LIB" <<'PY'
import json, os, subprocess, sys

lib = sys.argv[1]
env = {**os.environ, 'SOMARK': '255', 'IFACE': 'wan', 'DOMSTRAT': 'UseIP'}

def decorate(stream, **overrides):
    outbound = {'protocol': 'vless', 'streamSettings': stream}
    result = subprocess.check_output(['awk', '-v', 'DECORATE=1', '-f', lib + '/zgz-parse'],
                                     input=json.dumps(outbound) + '\n', text=True, env={**env, **overrides})
    return json.loads(result)['streamSettings']

download = {'address': 'dl.example.com', 'sockopt': {'tcpFastOpen': True}}
stream = {'network': 'xhttp', 'xhttpSettings': {'extra': {'downloadSettings': download}}}
def download_sock(stream):
    return stream['xhttpSettings']['extra']['downloadSettings']['sockopt']

assert download_sock(decorate(stream)) == {'tcpFastOpen': True, 'interface': 'wan', 'domainStrategy': 'UseIP', 'mark': 255}
assert download_sock(decorate(stream, DIALER='upstream')) == {'tcpFastOpen': True, 'dialerProxy': 'upstream', 'mark': 255}
download['sockopt']['dialerProxy'] = 'download-only'
assert download_sock(decorate(stream, DIALER='upstream')) == {'tcpFastOpen': True, 'dialerProxy': 'download-only', 'mark': 255}
assert decorate({'network': 'xhttp', 'xhttpSettings': {'path': '/'}})['xhttpSettings'] == {'path': '/'}

alias = {'network': 'splithttp', 'splithttpSettings': {'downloadSettings': {'address': 'dl.example.com'}}}
assert decorate(alias)['splithttpSettings']['downloadSettings']['sockopt']['mark'] == 255
for original in (stream, alias):
    record = {'config': {'outbounds': [{'protocol': 'vless', 'streamSettings': original}]}}
    result = subprocess.check_output(['ucode', lib + '/zgz-xray-profile', 'prepare', '10808', '255'],
                                     input=json.dumps(record), text=True)
    changed = json.loads(result)['outbounds'][0]['streamSettings']
    assert changed['sockopt'] == {'mark': 255}
    if original is stream:
        assert download_sock(changed) == {**download['sockopt'], 'mark': 255}
    else:
        assert changed['splithttpSettings']['downloadSettings']['sockopt'] == {'mark': 255}
PY
 then ok 'XHTTP download sockets inherit routing defaults in normal and imported profiles'
 else bad 'XHTTP download socket routing differs from the expected configuration'; fi
 if printf '%s\n' '{"tag":"only","protocol":"freedom","settings":{"domainStrategy":"UseIPv4"}}' |
    PROFILE_ID=outbound ucode "$ZGZ_LIB/zgz-xray-profile" record | cut -f6- |
    ucode "$ZGZ_LIB/zgz-xray-profile" prepare 10808 255 | grep -q 'UseIPv4'; then
  ok 'a single custom outbound runs as an Xray profile'
 else
  bad 'single custom outbound could not be prepared'
 fi
 rig_set custom.name 'Complete Xray'
 rig_set custom.xray_full_profile 1
 rig_set custom.xray_profile_entry internal
 rig_set custom.link '{"inbounds":[{"tag":"original","listen":"0.0.0.0","port":9999,"protocol":"socks"},{"tag":"internal","port":9998,"protocol":"http"}],"outbounds":[{"tag":"direct","protocol":"freedom"},{"tag":"blocked","protocol":"blackhole"}],"dns":{"servers":["https://1.1.1.1/dns-query"]},"routing":{"rules":[{"type":"field","inboundTag":["internal"],"outboundTag":"direct"}]}}'
 check "$(node_records custom | cut -f3)" xray-profile 'complete JSON is stored as a single Xray profile'
 if node_records custom 1 1 >/dev/null; then bad 'complete Xray profile accepted as a composite member'; else ok 'complete Xray profile is a standalone selection'; fi
 if "$ZGZ_LIB/zgz-probe" use custom >/dev/null 2>&1; then
  check "$(bridge_type)" xray-profile 'selected Xray profile uses the dedicated bridge'
  if ucode "$ZGZ_LIB/zgz-xray-profile" prepare 10808 255 < "$ZGZ_ETC/bridge.json" > "$WORK/custom.json"; then
   python3 - "$WORK/custom.json" <<'PY'
import json, sys

cfg = json.load(open(sys.argv[1]))
assert cfg['inbounds'] == [{'tag': 'internal', 'listen': '127.0.0.1', 'port': 10808,
                            'protocol': 'socks', 'settings': {'udp': True}}]
assert cfg['dns']['servers'] == ['https://1.1.1.1/dns-query']
assert cfg['routing']['rules'][0]['inboundTag'] == ['internal']
assert all(out['streamSettings']['sockopt']['mark'] == 255 for out in cfg['outbounds'])
PY
   [ "$?" = 0 ] && ok 'custom DNS and routing survive the loopback inbound conversion' || bad 'custom Xray configuration was altered incorrectly'
   if [ -n "$RIG_PATTERNIHA_XRAY" ]; then
    [ -x "$RIG/core/xray" ] || ln -s "$RIG_PATTERNIHA_XRAY" "$RIG/core/xray"
    if "$ZGZ_LIB/zgz-bridge" command > "$WORK/custom-command"; then
     grep -q '^.* run -config .*/xray-profile\.json$' "$WORK/custom-command" && ok 'the real Xray accepts the bridge profile' || bad 'invalid Xray bridge command'
    else
     bad 'could not start the Xray profile bridge'
    fi
   fi
  else
   bad 'custom Xray configuration could not be prepared'
  fi
 else
  bad 'could not select the complete Xray profile'
 fi
fi
rig_report
