#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# What the parser and the configuration generator do, checked against a real
# Xray rather than against my opinion of what Xray accepts.
#
#   RIG_XRAY=/path/to/xray sh test/test-config.sh [list-file]
#
# Without RIG_XRAY the JSON is still checked for shape; with it, every single
# outbound the parser emits is put in front of the binary that will have to
# run it. That is the check that matters: "valid JSON" and "a configuration
# Xray will accept" are not the same thing, and the difference is a router
# that installs cleanly and never connects.

. "$(dirname "$0")/rig.sh"

rig_setup

LIST="${1:-}"
WORK="$RIG/work"
mkdir -p "$WORK"

if [ -z "$LIST" ]; then
	LIST="$WORK/list.txt"
	cat > "$LIST" <<'LINKS'
vless://11111111-2222-3333-4444-555555555555@example.com:443?encryption=none&security=tls&sni=a.example.com&type=ws&path=%2Fws&host=a.example.com&fp=chrome#WS TLS
vless://11111111-2222-3333-4444-555555555555@1.2.3.4:8443?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=OO2OqOYyZ2fdqXTWku23mRI0Hz7-1eYEoFsKANj6hn8&sid=abcd1234&flow=xtls-rprx-vision&type=tcp#REALITY
vless://11111111-2222-3333-4444-555555555555@5.6.7.8:443?encryption=none&security=tls&type=grpc&serviceName=svc&sni=g.example.com#GRPC
vless://11111111-2222-3333-4444-555555555555@9.9.9.9:443?encryption=none&security=tls&type=xhttp&path=%2Fx&mode=auto&host=x.example.com#XHTTP
trojan://hunter2@t.example.com:443?sni=t.example.com&type=tcp#TROJAN
ss://YWVzLTI1Ni1nY206aHVudGVyMg==@ss.example.com:8388#SS-SIP002
ss://YWVzLTEyOC1nY206cGFzc3dvcmRAMS4yLjMuNDoxMjM0#SS-LEGACY
hysteria2://hunter2@hy.example.com:443?sni=hy.example.com&insecure=1#HY2
tuic://11111111-2222-3333-4444-555555555555:hunter2@tu.example.com:443?sni=tu.example.com&congestion_control=bbr#TUIC
socks5://dXNlcjpwYXNz@sk.example.com:1080#SOCKS
anytls://hunter2@at.example.com:443?sni=at.example.com&fp=chrome#ANYTLS
snell://hunter2@sn.example.com:8443?version=5&obfs=http&obfs-host=bing.com#SNELL
snell://hunter2@sn3.example.com:8443?version=3#SNELL-V3
naive+quic://user:pass@nv.example.com:443#NAIVE
openconnect://user:pass@oc.example.com/staff?flavor=gp#OC
tailscale://tskey-auth-1@controlplane.tailscale.com?exit_node=100.64.0.1#TS
tailscale://tskey-auth-1@controlplane.tailscale.com#TS-NOEXIT
hysteria2://hunter2@hp.example.com:443?sni=hp.example.com&mport=20000-30000&hop_interval=20&upmbps=50&downmbps=100#HY2-HOP
hysteria://h1.example.com:443?auth=hunter2&peer=h1.example.com&obfsParam=xyz&upmbps=20#HY1
tuic://11111111-2222-3333-4444-555555555555:hunter2@tu2.example.com:443?sni=tu2.example.com&udp_relay_mode=quic&reduce_rtt=1&heartbeat=10s#TUIC-OPTS
ssh://root:hunter2@sh.example.com#SSH
ss://YWVzLTEyOC1nY206aHVudGVyMg==@sp.example.com:443?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dbing.com#SS-OBFS
ss://YWVzLTEyOC1nY206aHVudGVyMg==@st.example.com:443?plugin=shadow-tls%3Bhost%3Dbing.com%3Bpassword%3Dp2%3Bversion%3D3#SS-STLS
ss://YWVzLTEyOC1nY206aHVudGVyMg==@sx.example.com:443?plugin=kcptun#SS-KCPTUN
ssr://c3NyLmV4YW1wbGUuY29tOjgzODg6YXV0aF9hZXMxMjhfbWQ1OmFlcy0yNTYtY2ZiOnRsczEuMl90aWNrZXRfYXV0aDpjR0U2YzNNLz9vYmZzcGFyYW09WW1sdVp5NWpiMjAmcHJvdG9wYXJhbT1NVEk2WVdKaiZyZW1hcmtzPVUxTlNJRzV2WkdV
hysteria2+realm://tok123@rv.example.com/myrealm?auth=pw&obfs=gecko&obfs-password=op&stun=stun.a.com:3478#HY2-REALM
vmess://YXV0bzoxMTExMTExMS0yMjIyLTMzMzMtNDQ0NC01NTU1NTU1NTU1NTVAc3IuZXhhbXBsZS5jb206NDQz?remarks=ROCKET&obfsParam=cdn.example.com&path=/ws&obfs=websocket&tls=1&peer=sni.example.com&alterId=0
anytls://hunter2@pn.example.com:443?sni=pn.example.com&pinSHA256=AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89#PINNED
mierus://bob:pw@mi.example.com?profile=MIERU&port=2999&protocol=TCP&port=3000-3010&protocol=UDP&multiplexing=MULTIPLEXING_HIGH
sq://u:p@sq.example.com:10443?sni=sq.example.com&udp_mode=datagram&zero_rtt&alpn=h3#SQUIC
tt://?AAEBAQ92cG4uZXhhbXBsZS5jb20CCzEuMi4zLjQ6NDQzAgw1LjYuNy44Ojg0NDMFBWFsaWNlBgZzZWNyZXQHAQAJAQIMAlRU
# a comment, and below it two things that must be refused rather than guessed at
vless://not-a-link
ss://bm9wZQ==
LINKS
	# Two fingerprints: one Xray has ("unsafe" is a real one, however it
	# reads) and one it does not. The real one must survive; the invented one
	# must be dropped, because Xray refuses the whole outbound over it and
	# that would cost a working server for the sake of a cosmetic field.
	echo 'vless://11111111-2222-3333-4444-555555555555@good.example.com:443?encryption=none&security=tls&sni=good.example.com&fp=unsafe#GOODFP' >> "$LIST"
	echo 'vless://11111111-2222-3333-4444-555555555555@bad.example.com:443?encryption=none&security=tls&sni=bad.example.com&fp=madeupvalue#BADFP' >> "$LIST"
	# REALITY with the post-quantum check of the server, "pqv": a real
	# ML-DSA-65 key is 2603 characters, and one that is not a key must cost
	# the check, not the node.
	PQVKEY=$(awk 'BEGIN { while (n++ < 2603) printf "A" }')
	echo "vless://11111111-2222-3333-4444-555555555555@pq.example.com:443?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=OO2OqOYyZ2fdqXTWku23mRI0Hz7-1eYEoFsKANj6hn8&sid=abcd1234&pqv=$PQVKEY&type=tcp#PQV" >> "$LIST"
	echo 'vless://11111111-2222-3333-4444-555555555555@pqbad.example.com:443?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome&pbk=OO2OqOYyZ2fdqXTWku23mRI0Hz7-1eYEoFsKANj6hn8&sid=abcd1234&pqv=Zm9vYmFy&type=tcp#PQVBAD' >> "$LIST"
fi

echo "== parsing $(grep -c . "$LIST") lines"
LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$LIST" > "$WORK/cand.tsv"
N=$(wc -l < "$WORK/cand.tsv" | tr -d ' ')
echo "== $N servers parsed"

[ "$N" -gt 0 ] && ok "the parser found servers" || bad "the parser found nothing"

# Every record must have exactly six columns and a numeric port. A short row
# silently shifts every column after it, which is the kind of fault that
# shows up much later as a server nobody can explain.
COLS=$(awk -F'\t' '{ if (NF != 6) c++ } END { print c + 0 }' "$WORK/cand.tsv")
check "$COLS" "0" "every record has six columns"

PORTS=$(awk -F'\t' '$5 !~ /^[0-9]+$/ || $5 + 0 <= 0 || $5 + 0 > 65535 { c++ } END { print c + 0 }' "$WORK/cand.tsv")
check "$PORTS" "0" "every port is a real port number"

TAGS=$(cut -f1 "$WORK/cand.tsv" | sort -u | wc -l | tr -d ' ')
check "$TAGS" "$N" "every tag is unique"

# The fingerprint Xray will not accept must not reach it...
BADFP=$(grep -c '"fingerprint":"madeupvalue"' "$WORK/cand.tsv" || true)
check "$BADFP" "0" "an unknown TLS fingerprint is dropped, not passed on"

# ...and the one it will accept must not be thrown away with it.
GOODFP=$(grep -c '"fingerprint":"unsafe"' "$WORK/cand.tsv" || true)
check "$GOODFP" "1" "a real fingerprint is kept"

# pqv is Xray's mldsa65Verify, and one link's is not the next one's.
PQV=$(grep -c "\"mldsa65Verify\":\"A\{2603\}\"" "$WORK/cand.tsv" || true)
check "$PQV" "1" "a REALITY link's pqv becomes mldsa65Verify, on that node only"
PQVBAD=$(grep 'pqbad.example.com' "$WORK/cand.tsv" | grep -c 'mldsa65Verify' || true)
check "$PQVBAD" "0" "a pqv that is not a key is left out"
check "$(grep -c 'pqbad.example.com' "$WORK/cand.tsv")" "1" "and the node is kept without it"

# Removed from Xray in 26.x, and its presence makes the core refuse the whole
# outbound rather than merely relaxing a check.
AI=$(grep -c 'allowInsecure' "$WORK/cand.tsv" || true)
check "$AI" "0" "allowInsecure is never written"

# The sing-box-only kinds: described for zgz-bridge, and refused when sing-box
# could not run them.
pl() { awk -F'\t' -v l="$1" '$2 == l { print $3 " " $6 }' "$WORK/cand.tsv"; }
case "$(pl ANYTLS)" in 'anytls {"type":"anytls","server":"at.example.com","port":443,"password":"hunter2","sni":"at.example.com","fp":"chrome"'*) ok "an anytls link is read" ;; *) bad "an anytls link is read: $(pl ANYTLS)" ;; esac
case "$(pl SNELL)" in *'"version":4,"obfs":"http","obfs_host":"bing.com"'*) ok "a snell v5 link is read as v4" ;; *) bad "a snell v5 link is read as v4: $(pl SNELL)" ;; esac
check "$(pl SNELL-V3)" "" "a snell version sing-box does not speak is refused"
case "$(pl NAIVE)" in 'naive {"type":"naive","server":"nv.example.com","port":443,"username":"user","password":"pass","sni":"","quic":true}') ok "a naive+quic link is read" ;; *) bad "a naive+quic link is read: $(pl NAIVE)" ;; esac
case "$(pl OC)" in *'"port":443,"path":"/staff"'*'"flavor":"gp"'*) ok "an openconnect link without a port is on 443" ;; *) bad "an openconnect link without a port is on 443: $(pl OC)" ;; esac
case "$(pl TS)" in *'"exit_node":"100.64.0.1"'*'"state":"ts'*) ok "a tailscale link is read" ;; *) bad "a tailscale link is read: $(pl TS)" ;; esac
check "$(pl TS-NOEXIT)" "" "a tailscale link without an exit node is refused"
case "$(pl HY2-HOP)" in *'"ports":"20000-30000","hop_interval":"20s","up_mbps":50,"down_mbps":100'*) ok "a hysteria2 link with port hopping is read" ;; *) bad "a hysteria2 link with port hopping is read: $(pl HY2-HOP)" ;; esac
case "$(pl HY1)" in 'hysteria {"type":"hysteria","server":"h1.example.com","port":443,"auth":"hunter2","sni":"h1.example.com","obfs":"xyz"'*'"up_mbps":20'*'"down_mbps":50'*) ok "a hysteria v1 link is read, with a default download" ;; *) bad "a hysteria v1 link is read: $(pl HY1)" ;; esac
case "$(pl TUIC-OPTS)" in *'"udp_relay_mode":"quic","zero_rtt":true,"heartbeat":"10s"'*) ok "a tuic link's relay mode, 0-RTT and heartbeat are read" ;; *) bad "a tuic link's options are read: $(pl TUIC-OPTS)" ;; esac
case "$(pl SSH)" in 'ssh {"type":"ssh","server":"sh.example.com","port":22,"user":"root","password":"hunter2"'*) ok "an ssh link without a port is on 22" ;; *) bad "an ssh link without a port is on 22: $(pl SSH)" ;; esac
case "$(pl SS-OBFS)" in *'"plugin":"obfs-local","plugin_opts":"obfs=http;obfs-host=bing.com"'*) ok "a shadowsocks link with obfs is read" ;; *) bad "a shadowsocks link with obfs is read: $(pl SS-OBFS)" ;; esac
case "$(pl SS-STLS)" in *'"plugin":"shadow-tls","plugin_opts":"host=bing.com;password=p2;version=3"'*) ok "a shadowsocks link with ShadowTLS is read" ;; *) bad "a shadowsocks link with ShadowTLS is read: $(pl SS-STLS)" ;; esac
check "$(pl SS-KCPTUN)" "" "a shadowsocks plugin that is not shipped is refused"
MC="$(printf '%s
' 'hysteria2://pw@h.example:443#a' 'hysteria://h1.example:443?auth=pw&upmbps=20#legacy' 'mierus://u:p@m.example?port=1&protocol=TCP' 'sq://u:p@q.example:443?sni=q#q' 'vless://11111111-2222-3333-4444-555555555555@v.example:443?security=tls#v' |
	sh -c '. "$ZGZ_LIB/zgz-common.sh"; missing_cores' | tr '
' ' ')"
check "$MC" "sing-box Mihomo " "the programs new configs need and the router lacks are named, each once"
if command -v ucode >/dev/null 2>&1; then
	MC_NATIVE="$(printf '%s\n' 'hysteria2://pw@h.example:443#a' |
		sh -c '. "$ZGZ_LIB/zgz-common.sh"; xray_hysteria2_available() { return 0; }; missing_cores')"
	check "$MC_NATIVE" "" "native Hysteria2 does not request sing-box"
	MC_FALLBACK="$(printf '%s\n' 'hysteria2://pw@h.example:443#a' |
		sh -c '. "$ZGZ_LIB/zgz-common.sh"; xray_hysteria2_available() { return 1; }; missing_cores')"
	check "$MC_FALLBACK" "sing-box" "Hysteria2 without native Xray support requests sing-box"
fi
case "$(pl 'MIERU TCP')" in 'mieru {"type":"mieru","server":"mi.example.com","port":2999,"transport":"TCP","username":"bob","password":"pw","multiplexing":"MULTIPLEXING_HIGH"}') ok "a mieru link is read, a node for each port" ;; *) bad "a mieru link is read: $(pl 'MIERU TCP')" ;; esac
case "$(pl 'MIERU UDP')" in *'"port":3000,"port_range":"3000-3010","transport":"UDP"'*) ok "and a range of ports is kept" ;; *) bad "a mieru port range is kept: $(pl 'MIERU UDP')" ;; esac
case "$(pl SQUIC)" in 'shadowquic {"type":"shadowquic","server":"sq.example.com","port":10443,"username":"u","password":"p","sni":"sq.example.com","udp_over_stream":false,"zero_rtt":true,"alpn":"h3"}') ok "a ShadowQUIC link is read" ;; *) bad "a ShadowQUIC link is read: $(pl SQUIC)" ;; esac
case "$(pl 'TT 2')" in 'trusttunnel {"type":"trusttunnel","server":"5.6.7.8","port":8443,"username":"alice","password":"secret","sni":"vpn.example.com","insecure":false,"quic":true}') ok "a TrustTunnel link is read, a node for each address" ;; *) bad "a TrustTunnel link is read: $(pl 'TT 2')" ;; esac
case "$(pl ROCKET)" in 'vmess {"protocol":"vmess"'*'"address":"sr.example.com","port":443'*'"network":"ws","security":"tls","tlsSettings":{"serverName":"sni.example.com","minVersion":"1.2"},"wsSettings":{"path":"/ws","headers":{"Host":"cdn.example.com"}}'*) ok "a Shadowrocket vmess link is read with TLS 1.2 or newer" ;; *) bad "a Shadowrocket vmess link is read: $(pl ROCKET)" ;; esac
case "$(pl PINNED)" in *'"pin":"abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789"'*) ok "a pinned certificate is kept, without its colons" ;; *) bad "a pinned certificate is kept: $(pl PINNED)" ;; esac
case "$(pl 'SSR node')" in 'ssr {"type":"ssr","server":"ssr.example.com","port":8388,"protocol":"auth_aes128_md5","method":"aes-256-cfb","obfs":"tls1.2_ticket_auth","password":"pa:ss","obfs_param":"bing.com","protocol_param":"12:abc"}') ok "an ssr link is read" ;; *) bad "an ssr link is read: $(pl 'SSR node')" ;; esac
case "$(pl HY2-REALM)" in *'"realm":"realm://tok123@rv.example.com:443/myrealm","password":"pw"'*'"obfs":"gecko"'*'"stun":"stun.a.com:3478"'*) ok "a hysteria2 realm link is read" ;; *) bad "a hysteria2 realm link is read: $(pl HY2-REALM)" ;; esac
SSRUST="$(printf '%s\n' '#!zgz-x.ssrust=1' 'ss://YWVzLTEyOC1nY206aHVudGVyMg==@sr.example.com:443#R' | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f3,6)"
check "$SSRUST" 'ssrust	{"type":"ssrust","server":"sr.example.com","port":443,"method":"aes-128-gcm","password":"hunter2"}' "a shadowsocks node set to shadowsocks-rust is its client's"
SSRUSTSUB="$(printf 'n0	x	shadowsocks	q.example	443	{"protocol":"shadowsocks","settings":{"servers":[{"address":"q.example","port":443,"method":"aes-128-gcm","password":"p","uot":true}]},"streamSettings":{"network":"tcp"}}\n' | SSRUST=1 LC_ALL=C awk -v DECORATE=1 -f "$RIG/lib/zgz-parse" | cut -f3,6)"
check "$SSRUSTSUB" 'ssrust	{"type":"ssrust","server":"q.example","port":443,"method":"aes-128-gcm","password":"p"}' "and so is a subscription's, when the subscription says so"

# IKEv2: a username and password, or a shared key alone, at the standard port
# unless the link gives one; a link with neither is no account.
IKE="$(printf '%s\n' 'ikev2://ali%40x:p%3Ass@vpn.example.com?id=gw.example.com#E' \
	'ikev2://1.2.3.4:4500?psk=k&local_id=me&ca=LS0t_-#P' 'ikev2://vpn.example.com#N' 'ikev2://u:p@bad%20host#B' |
	LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f2,3,6)"
check "$IKE" 'E	ikev2	{"type":"ikev2","server":"vpn.example.com","port":500,"username":"ali@x","password":"p:ss","psk":"","remote_id":"gw.example.com","mtu":1400}
P	ikev2	{"type":"ikev2","server":"1.2.3.4","port":4500,"username":"","password":"","psk":"k","local_id":"me","ca":"LS0t_-","mtu":1400}' \
	"an IKEv2 link is read, with a password or a shared key"
IKE_FILE="$(printf '%s\n' \
	'ikev2://test:@vpn.example.com?id=vpn.example.com&credential_ref=office#F' \
	'ikev2://test:bad@vpn.example.com?id=vpn.example.com&credential_ref=office#B' \
	'ikev2://test:@vpn.example.com?credential_ref=office#M' \
	'ikev2://test:@vpn.example.com?id=%25any&credential_ref=office#W' \
	'ikev2://test:@vpn.example.com?id=vpn.example.com&credential_ref=..%2Foffice#T' \
	'ikev2://test:@vpn.example.com?id=vpn.example.com&psk=bad&credential_ref=office#P' |
	LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f2,3,6)"
check "$IKE_FILE" 'F	ikev2	{"type":"ikev2","server":"vpn.example.com","port":500,"username":"test","password":"","psk":"","credential_ref":"office","remote_id":"vpn.example.com","mtu":1400}' \
	"local IKEv2 reference is parsed without a secret and unsafe references are refused"
IKE_PSK_FILE="$(printf '%s\n' \
	'ikev2://vpn.example.com?id=vpn.example.com&local_id=router.example.com&credential_ref=office&credential_kind=psk#F' \
	'ikev2://vpn.example.com?id=vpn.example.com&credential_ref=office&credential_kind=psk#M' \
	'ikev2://u:@vpn.example.com?id=vpn.example.com&local_id=router.example.com&credential_ref=office&credential_kind=psk#U' \
	'ikev2://vpn.example.com?id=vpn.example.com&local_id=router.example.com&psk=bad&credential_ref=office&credential_kind=psk#P' |
	LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f2,3,6)"
check "$IKE_PSK_FILE" 'F	ikev2	{"type":"ikev2","server":"vpn.example.com","port":500,"username":"","password":"","psk":"","credential_ref":"office","credential_kind":"psk","remote_id":"vpn.example.com","local_id":"router.example.com","mtu":1400}' \
	"local IKEv2 PSK reference requires explicit identities and no inline secret"

# A server is a name or an address: one with a quote or a backslash in it
# would go on unescaped into the core's configuration and the page's list.
BADHOST="$(printf '%s\n' 'vless://11111111-1111-1111-1111-111111111111@ho"st.example:443?security=none#Q' \
	'trojan://p@back\slash.example:443#B' 'vless://11111111-1111-1111-1111-111111111111@[2001:db8::1]:443?security=none#V6' \
	'ss://YWVzLTEyOC1nY206cA@my_host.example:8388#U' | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f2,4 | tr '\t\n' ' ,')"
check "$BADHOST" 'V6 2001:db8::1,U my_host.example,' "a server with a quote or backslash is dropped, an IPv6 or underscored one kept"

# A JSON \u escape is the character it names, a surrogate pair one character;
# and a sing-box Hysteria 1 stays Hysteria 1, with its auth_str.
SBJ="$(printf '%s\n' '{"outbounds":[{"type":"trojan","tag":"سلام 😀","server":"t.example.com","server_port":443,"password":"pass"},{"type":"hysteria","tag":"H1","server":"h.example.com","server_port":443,"auth_str":"real-password","obfs":"xp","up_mbps":20,"down_mbps":100,"tls":{"enabled":true,"server_name":"sni.example","alpn":["h3"],"insecure":true}}]}' |
	LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f2,3,6)"
case "$SBJ" in *'سلام 😀	trojan	'*'"password":"pass"'*) ok "a JSON \\u escape is decoded, in a name and a password" ;; *) bad "a JSON \\u escape is decoded: $SBJ" ;; esac
case "$SBJ" in *'H1	hysteria	{"type":"hysteria","server":"h.example.com","port":443,"auth":"real-password","sni":"sni.example","obfs":"xp","alpn":"h3","insecure":true,"up_mbps":20,"down_mbps":100}'*) ok "a sing-box Hysteria 1 stays Hysteria 1" ;; *) bad "a sing-box Hysteria 1 stays Hysteria 1: $SBJ" ;; esac

# base64 in awk has to agree with base64 everywhere else.
if command -v base64 >/dev/null 2>&1; then
	IN='the quick brown fox jumps over the lazy dog, 0123456789'
	ENC=$(printf '%s' "$IN" | base64 | tr -d '\n')
	DEC=$(printf '%s' "$ENC" | LC_ALL=C awk -v DECODE=1 -f "$RIG/lib/zgz-parse")
	check "$DEC" "$IN" "the built-in base64 decoder agrees with base64"
fi

# A subscription handed over as one base64 blob has to come back as links.
BLOB=$(printf 'vless://11111111-2222-3333-4444-555555555555@b64.example.com:443?encryption=none&security=none#B64\n' | base64 | tr -d '\n')
printf '%s' "$BLOB" | LC_ALL=C awk -v DECODE=1 -f "$RIG/lib/zgz-parse" > "$WORK/dec.txt"
if grep -q 'b64.example.com' "$WORK/dec.txt"; then
	ok "a base64 subscription decodes to links"
else
	bad "a base64 subscription decodes to links"
fi

if command -v busybox >/dev/null 2>&1; then
	test_proto="$(LC_ALL=C busybox awk -v LIMIT=1 -f "$RIG/lib/zgz-parse" "$WORK/dec.txt" | cut -f3)"
	check "$test_proto" vless 'BusyBox imports a VLESS share link'
	test_proto="$(printf '%s' "$BLOB" | LC_ALL=C busybox awk -v DECODE=1 -f "$RIG/lib/zgz-parse" |
		LC_ALL=C busybox awk -v LIMIT=1 -f "$RIG/lib/zgz-parse" | cut -f3)"
	check "$test_proto" vless 'BusyBox imports a base64 VLESS subscription'
fi

# ------------------------------------------------------ subscriptions in JSON

tailcat_record() {
	printf '{"type":"tailcat","tag":"Tailcat","server_public_key":"fixture","server_disco_key":"fixture"%s}\n' "$1" |
		LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f3
}
check "$(tailcat_record ',"derp_region":1')" tailcat 'Tailcat accepts a DERP region'
check "$(tailcat_record ',"derp_servers":["localhost"]')" tailcat 'Tailcat accepts custom DERP servers'
check "$(tailcat_record '')" '' 'Tailcat rejects a missing DERP configuration'
check "$(tailcat_record ',"derp_servers":[]')" '' 'Tailcat rejects an empty DERP server list'
check "$(tailcat_record ',"derp_servers":["localhost"],"derp_region":1')" '' 'Tailcat rejects conflicting DERP choices'
check "$(tailcat_record ',"derp_servers":["localhost"],"http_client":{}')" '' 'Tailcat rejects HTTP client settings with custom DERP servers'
#
# A provider hands back a configuration as often as a list now: an Xray file,
# a sing-box file, a Clash proxy list, an array of nodes. And one of the
# things those carry - WireGuard - has no share link in most of them.

echo "== a subscription that is a configuration rather than a list"

cat > "$WORK/xray.json" <<'JSON'
{ "outbounds": [
  { "tag": "direct", "protocol": "freedom" },
  { "tag": "JSON VLESS", "protocol": "vless",
    "settings": { "vnext": [ { "address": "jx.example.com", "port": 443,
      "users": [ { "id": "11111111-2222-3333-4444-555555555555", "encryption": "none" } ] } ] },
    "streamSettings": { "network": "ws", "security": "tls",
      "tlsSettings": { "serverName": "jx.example.com", "allowInsecure": true },
      "wsSettings": { "path": "/ws" } } },
  { "tag": "JSON WG", "protocol": "wireguard",
    "settings": { "secretKey": "aGVsbG8gd29ybGQgdGhpcyBpcyBub3QgYSBrZXkxMjM=",
      "address": ["172.16.0.2/32"], "mtu": 1280, "reserved": [78, 251, 145],
      "peers": [ { "publicKey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
        "endpoint": "wg.example.com:2408", "keepAlive": 25 } ] } }
] }
JSON

cat > "$WORK/singbox.json" <<'JSON'
{ "outbounds": [
  { "type": "direct", "tag": "direct" },
  { "type": "trojan", "tag": "SB Trojan", "server": "sb.example.com", "server_port": 8443,
    "password": "hunter2",
    "tls": { "enabled": true, "server_name": "sb.example.com", "alpn": ["h2","http/1.1"] },
    "transport": { "type": "ws", "path": "/tj", "headers": { "Host": "sb.example.com" } } }
], "endpoints": [
  { "type": "wireguard", "tag": "SB WARP", "address": ["172.16.0.2/32"],
    "private_key": "aGVsbG8gd29ybGQgdGhpcyBpcyBub3QgYSBrZXkxMjM=", "mtu": 1280,
    "peers": [ { "address": "162.159.192.1", "port": 2408,
      "public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
      "persistent_keepalive_interval": 25, "reserved": [1,2,3] } ] }
] }
JSON

cat > "$WORK/clash.json" <<'JSON'
{ "proxies": [
  { "name": "CL VMess", "type": "vmess", "server": "cl.example.com", "port": 443,
    "uuid": "11111111-2222-3333-4444-555555555555", "alterId": 0, "cipher": "auto",
    "tls": true, "servername": "cl.example.com", "network": "ws",
    "ws-opts": { "path": "/cl", "headers": { "Host": "cl.example.com" } } },
  { "name": "CL SS", "type": "ss", "server": "cs.example.com", "port": 8388,
    "cipher": "aes-256-gcm", "password": "hunter2" }
] }
JSON

cat > "$WORK/links.json" <<'JSON'
{ "remarks": "carried links",
  "links": [
    "vless://11111111-2222-3333-4444-555555555555@jl.example.com:443?encryption=none&security=tls&type=tcp#FROM LINKS",
    { "name": "named by its object", "url": "trojan://hunter2@jo.example.com:443?sni=jo.example.com" }
  ] }
JSON

: > "$WORK/json.tsv"
for f in xray singbox clash links; do
	LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$WORK/$f.json" >> "$WORK/json.tsv" 2>/dev/null || true
done

for want in "JSON VLESS" "JSON WG" "SB Trojan" "SB WARP" "CL VMess" "CL SS" \
            "FROM LINKS" "named by its object"; do
	if cut -f2 "$WORK/json.tsv" | grep -qx "$want"; then
		ok "read out of JSON: $want"
	else
		bad "read out of JSON: $want"
	fi
done

# A service outbound is part of a configuration, not a server in it.
if cut -f2 "$WORK/json.tsv" | grep -qx "direct"; then
	bad "the service outbounds are left out"
else
	ok "the service outbounds are left out"
fi

# allowInsecure was removed in Xray 26 and is refused outright, so a file
# written for an older core must not carry it through.
if grep -q 'allowInsecure' "$WORK/json.tsv"; then
	bad "allowInsecure is dropped on the way through"
else
	ok "allowInsecure is dropped on the way through"
fi

# The WireGuard peer's endpoint is what has to be measured and connected to.
if grep -q '	wireguard	wg.example.com	2408	' "$WORK/json.tsv"; then
	ok "a WireGuard peer's endpoint becomes the address and port"
else
	bad "a WireGuard peer's endpoint becomes the address and port"
fi
if grep -q '"reserved":\[78,251,145\]' "$WORK/json.tsv"; then
	ok "and its reserved bytes survive as numbers"
else
	bad "and its reserved bytes survive as numbers"
fi

# ------------------------------------------------- against the real binary

if [ -x "$RIG/core/xray" ]; then
	echo "== the JSON-derived outbounds, against the core"
	jrej=0
	jtot=0
	while IFS='	' read -r tag label proto host port payload; do
		[ -n "$tag" ] || continue
		case "$proto" in hysteria2|hysteria|tuic|anytls|snell|naive|openconnect|tailscale|ssh|ssplugin|ssr|ssrust|mieru|shadowquic|trusttunnel) continue ;; esac
		jtot=$((jtot + 1))
		printf '{"log":{"loglevel":"none"},"outbounds":[%s]}' \
			"$(printf '%s' "$payload" | sed 's/^{/{"tag":"proxy",/')" > "$WORK/j.json"
		if ! "$RIG/core/xray" run -test -config "$WORK/j.json" >"$WORK/j.err" 2>&1; then
			jrej=$((jrej + 1))
			echo "     rejected: $proto $label"
			grep -o 'common/errors:.*\|infra/conf:.*' "$WORK/j.err" | tail -1 | cut -c1-160
		fi
	done < "$WORK/json.tsv"
	check "$jrej" "0" "all $jtot of them are accepted"
fi

if [ -x "$RIG/core/xray" ]; then
	echo "== checking every outbound against $("$RIG/core/xray" version 2>/dev/null | head -1)"
	rej=0
	tot=0
	while IFS='	' read -r tag label proto host port payload; do
		[ -n "$tag" ] || continue
		case "$proto" in hysteria2|hysteria|tuic|anytls|snell|naive|openconnect|tailscale|ssh|ssplugin|ssr|ssrust|mieru|shadowquic|trusttunnel) continue ;; esac
		tot=$((tot + 1))
		printf '{"log":{"loglevel":"none"},"outbounds":[%s]}' \
			"$(printf '%s' "$payload" | sed 's/^{/{"tag":"proxy",/')" > "$WORK/one.json"
		if ! "$RIG/core/xray" run -test -config "$WORK/one.json" >"$WORK/one.err" 2>&1; then
			rej=$((rej + 1))
			echo "     rejected: $proto $host:$port"
			grep -o 'common/errors:.*' "$WORK/one.err" | tail -1 | cut -c1-160
		fi
	done < "$WORK/cand.tsv"
	check "$rej" "0" "all $tot Xray-native outbounds are accepted by the core"

	# And the configuration built around one of them.
	head -1 "$WORK/cand.tsv" | cut -f6 > "$RIG/etc/best.json"

	rig_clear
	sh "$RIG/lib/zgz-mkconfig" > "$WORK/cfg.json" 2>"$WORK/cfg.err" || bad "mkconfig failed: $(cat "$WORK/cfg.err")"
	if "$RIG/core/xray" run -test -config "$WORK/cfg.json" >"$WORK/t.err" 2>&1; then
		ok "the generated configuration is accepted with the split off"
	else
		bad "the generated configuration is accepted with the split off"
		grep -o 'common/errors:.*\|failed to.*' "$WORK/t.err" | tail -2
	fi

	# The stats plumbing has to be there, because the traffic page reads it
	# and an absent api tag is a page that silently shows zero for ever.
	for want in '"tag": "api"' 'statsOutboundUplink' '"tag": "api-in"'; do
		if grep -q "$want" "$WORK/cfg.json"; then
			ok "config carries $want"
		else
			bad "config carries $want"
		fi
	done

	# With the split on and no geo files, the geo rules must NOT appear -
	# Xray refuses to start when asked for a geoip file that is not there, so
	# writing them anyway turns a missing optional download into no internet.
	#
	# ZGZ_GEO_SEARCH is emptied because "missing" has to mean missing. A
	# router that already runs another front-end has that project's geoip.dat
	# and geosite.dat in /usr/share, geo_dir finds them there on purpose - it
	# is twenty-five megabytes not worth downloading twice - and this test
	# would then be measuring that router's files rather than the case it
	# means to describe.
	rig_set route_ir 1
	rig_set geo_dir "$RIG/etc/nowhere"
	ZGZ_GEO_SEARCH="" sh "$RIG/lib/zgz-mkconfig" > "$WORK/cfg_nogeo.json" 2>/dev/null
	if grep -q 'geoip:ir' "$WORK/cfg_nogeo.json"; then
		bad "the split stays out when the geo files are missing"
	else
		ok "the split stays out when the geo files are missing"
	fi
	if "$RIG/core/xray" run -test -config "$WORK/cfg_nogeo.json" >/dev/null 2>&1; then
		ok "and the configuration still starts"
	else
		bad "and the configuration still starts"
	fi

	# With the files actually present, the rules must appear and the core
	# must accept them.
	if [ -s "$ZGZ_GEO_DIR/geoip.dat" ] && [ -s "$ZGZ_GEO_DIR/geosite.dat" ]; then
		rig_set geo_dir "$ZGZ_GEO_DIR"
		sh "$RIG/lib/zgz-mkconfig" > "$WORK/cfg_geo.json" 2>/dev/null
		if grep -q 'geoip:ir' "$WORK/cfg_geo.json" && grep -q 'geosite:ir' "$WORK/cfg_geo.json"; then
			ok "the split is written when the geo files are present"
		else
			bad "the split is written when the geo files are present"
		fi
		if XRAY_LOCATION_ASSET="$ZGZ_GEO_DIR" "$RIG/core/xray" run -test -config "$WORK/cfg_geo.json" >"$WORK/g.err" 2>&1; then
			ok "the core reads geoip:ir and geosite:ir from the downloaded files"
		else
			bad "the core reads geoip:ir and geosite:ir from the downloaded files"
			grep -o 'common/errors:.*\|failed to.*' "$WORK/g.err" | tail -2
		fi
	else
		echo "  skip - no geo files to test the split against (set ZGZ_GEO_DIR)"
	fi
	rig_clear

	# A batch is offered to the core as one configuration, so one unusable
	# server refuses the whole batch and takes nine working ones down with it.
	# These two are the shapes that actually turn up: a REALITY key that is
	# not a key, and a cipher Xray dropped. Both must be dropped individually
	# and the good ones must survive.
	{
		printf 'bad1\tbadkey\tvless\t1.2.3.4\t8443\t{"protocol":"vless","settings":{"vnext":[{"address":"1.2.3.4","port":8443,"users":[{"id":"11111111-2222-3333-4444-555555555555","encryption":"none"}]}]},"streamSettings":{"network":"tcp","security":"reality","realitySettings":{"serverName":"a.com","publicKey":"not-a-key","shortId":"ab"}}}\n'
		printf 'bad2\tbadcipher\tshadowsocks\t1.2.3.4\t1234\t{"protocol":"shadowsocks","settings":{"servers":[{"address":"1.2.3.4","port":1234,"method":"rc4-md5","password":"x","uot":true}]},"streamSettings":{"network":"tcp"}}\n'
		head -3 "$WORK/cand.tsv"
	} > "$WORK/batch.tsv"
	before=$(wc -l < "$WORK/batch.tsv" | tr -d ' ')
	: > "$RIG/run/rejected"
	sh "$RIG/lib/zgz-probe" prune "$WORK/batch.tsv" >/dev/null 2>&1 || true
	after=$(wc -l < "$WORK/batch.tsv" | tr -d ' ')
	check "$after" "$((before - 2))" "a batch survives the two servers the core cannot use"
	if grep -qx bad1 "$RIG/run/rejected" && grep -qx bad2 "$RIG/run/rejected"; then
		ok "and both are written down so they are never offered again"
	else
		bad "and both are written down so they are never offered again"
	fi
	if grep -q '^bad' "$WORK/batch.tsv"; then
		bad "neither bad entry is left in the batch"
	else
		ok "neither bad entry is left in the batch"
	fi
else
	echo "  skip - no core to check against (set RIG_XRAY)"
fi

# A WireGuard .conf, exactly as a provider hands it out. This is the shape of
# WireGuard the program could not read: wireguard:// links and WireGuard
# inside somebody else's JSON both worked, and the file people are actually
# given did not.
echo "== a shunt rule that is inverted, and one with a rule-set"
# The invert, which only sing-box has. Under Xray the rule is left out
# - run the right way round it would send exactly the other traffic - and a
# sing-box rule-set means nothing to Xray either. For sing-box both go across.
rig_clear
echo '{"protocol":"vless","settings":{"vnext":[{"address":"1.2.3.4","port":443,"users":[{"id":"11111111-2222-3333-4444-555555555555","encryption":"none"}]}]},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"serverName":"a.com"}}}' > "$RIG/etc/best.json"
printf 'tag=n0\nlabel=N\nprotocol=vless\nhost=1.2.3.4\nport=443\n' > "$RIG/etc/best.meta"
ZGZ_TEST_SECTIONS="$WORK/sections.tsv"
printf 'r1\tshunt_rules\nr1\t.node\t_direct\nr1\t.domain_list\tdomain:a.com\\nrule-set:local:/x/geosite-x.srs\n' > "$ZGZ_TEST_SECTIONS"
printf 'r2\tshunt_rules\nr2\t.node\t_blackhole\nr2\t.invert\t1\nr2\t.domain_list\tdomain:b.com\nr2\t.ip_list\t5.6.7.0/24\n' >> "$ZGZ_TEST_SECTIONS"
export ZGZ_TEST_SECTIONS
ZGZ_FUNCTIONS="$RIG_SRC/test/functions-stub.sh" sh "$RIG/lib/zgz-mkconfig" > "$WORK/inv-x.json" 2>/dev/null || bad "mkconfig failed"
INVX="$(tr -d ' \n' < "$WORK/inv-x.json")"
case "$INVX" in *'"domain":["domain:a.com"]'*) ok "under Xray the rule is there, without its rule-set line" ;; *) bad "under Xray the rule is there, without its rule-set line" ;; esac
case "$INVX" in *b.com*|*5.6.7.0*|*rule-set:*) bad "under Xray the inverted rule and the rule-set are left out" ;; *) ok "under Xray the inverted rule and the rule-set are left out" ;; esac
if [ -x "$RIG/core/xray" ]; then
	"$RIG/core/xray" run -test -config "$WORK/inv-x.json" >/dev/null 2>&1 && ok "and Xray accepts it" || bad "and Xray accepts it"
fi
ZGZ_FOR_SINGBOX=1 ZGZ_FUNCTIONS="$RIG_SRC/test/functions-stub.sh" sh "$RIG/lib/zgz-mkconfig" > "$WORK/inv-s.json" 2>/dev/null || bad "mkconfig failed"
INVS="$(tr -d ' \n' < "$WORK/inv-s.json")"
case "$INVS" in *'"domain":["domain:b.com"],"ip":["5.6.7.0/24"],"invert":true'*) ok "for sing-box the inverted rule is one rule, names and addresses together" ;; *) bad "for sing-box the inverted rule is one rule, names and addresses together" ;; esac
if command -v ucode >/dev/null 2>&1; then
	ucode "$RIG/lib/zgz-sbconfig" level=none < "$WORK/inv-s.json" > "$WORK/inv-sb.json" 2>/dev/null
	INVSB="$(tr -d ' \n\t' < "$WORK/inv-sb.json")"
	case "$INVSB" in *'"type":"logical","mode":"or","rules":[{'*'"domain_suffix":["b.com"]},{'*'"ip_cidr":["5.6.7.0/24"]}],"invert":true'*) ok "and sing-box gets one logical rule, inverted" ;; *) bad "and sing-box gets one logical rule, inverted" ;; esac
	case "$INVSB" in *'"tag":"user-rs-1","type":"local","format":"binary","path":"/x/geosite-x.srs"'*) ok "and the rule-set as one of its own" ;; *) bad "and the rule-set as one of its own" ;; esac
else
	echo "  skip - no ucode to translate it for sing-box"
fi
unset ZGZ_TEST_SECTIONS
rm -f "$RIG/etc/best.json" "$RIG/etc/best.meta"

echo "== a wireguard .conf, as it comes"

WG="$RIG/work/wg.conf"
mkdir -p "$RIG/work"
cat > "$WG" <<'CONF'
# home wireguard
[Interface]
PrivateKey = aGVsbG93b3JsZGhlbGxvd29ybGRoZWxsb3dvcmxkMTI=
Address = 10.66.0.2/32, fd00::2/128
DNS = 1.1.1.1
MTU = 1420
Reserved = 78,251,145

[Peer]
PublicKey = cHVia2V5cHVia2V5cHVia2V5cHVia2V5cHVia2V5MQ=
PresharedKey = cHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrMTI=
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 188.114.97.3:2408
PersistentKeepalive = 25
CONF

WGOUT="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$WG")"

check "$(printf '%s\n' "$WGOUT" | wc -l | tr -d ' ')" "1" \
	"one node comes out of it"
check "$(printf '%s' "$WGOUT" | cut -f3)" "wireguard" \
	"and it is a wireguard node"
check "$(printf '%s' "$WGOUT" | cut -f4)" "188.114.97.3" \
	"the endpoint becomes the address"
check "$(printf '%s' "$WGOUT" | cut -f5)" "2408" \
	"and the port"
check "$(printf '%s' "$WGOUT" | cut -f2)" "home wireguard" \
	"the leading comment is the name"

for want in '"secretKey":"aGVsbG93b3JsZGhlbGxvd29ybGRoZWxsb3dvcmxkMTI="' \
            '"address":["10.66.0.2/32","fd00::2/128"]' \
            '"mtu":1420' \
            '"reserved":[78,251,145]' \
            '"preSharedKey":"cHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrMTI="' \
            '"keepAlive":25'; do
	if printf '%s' "$WGOUT" | grep -qF "$want"; then
		ok "carried through: $want"
	else
		bad "carried through: $want"
	fi
done

# AllowedIPs and DNS are the peer's opinion about routing and name lookups,
# and both of those are this program's own settings. Passing them on would be
# a second answer to a question already answered.
if printf '%s' "$WGOUT" | grep -q 'allowedIPs\|"dns"'; then
	bad "AllowedIPs and DNS are left out"
else
	ok "AllowedIPs and DNS are left out"
fi

# The primary outbound is read as one object, even if it is spread over lines.
{ printf '\n'; printf '%s\n' "$WGOUT" | cut -f6- | sed 's/^{/{\n/'; } > "$RIG/etc/best.json"
printf 'protocol=wireguard\nhost=192.0.2.24\nport=51820\n' > "$RIG/etc/best.meta"
if "$RIG/lib/zgz-mkconfig" nogeo > "$WORK/wg-selected.json" &&
   grep -q '"tag":"proxy","protocol":"wireguard"' "$WORK/wg-selected.json"; then
	ok 'a stored multiline WireGuard outbound remains the primary proxy'
	if [ -n "$RIG_XRAY" ]; then
		"$RIG_XRAY" run -test -config "$WORK/wg-selected.json" >/dev/null 2>&1 &&
			ok 'Xray accepts the generated WireGuard config' || bad 'Xray refused the generated WireGuard config'
	fi
else
	bad 'the stored WireGuard outbound is missing from the generated config'
fi
printf '\n   \n' > "$RIG/etc/best.json"
if "$RIG/lib/zgz-mkconfig" nogeo > "$WORK/wg-selected.json" 2> "$WORK/wg-selected.err" ||
   [ -s "$WORK/wg-selected.json" ] || ! grep -q 'does not contain a readable outbound' "$WORK/wg-selected.err"; then
	bad 'an empty selected outbound should fail before emitting JSON'
else
	ok 'an empty selected outbound fails before emitting JSON'
fi
rm -f "$RIG/etc/best.json" "$RIG/etc/best.meta"

# Half a file is not half a node.
printf '[Interface]\nPrivateKey = abc\n' > "$WG"
if [ -z "$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$WG")" ]; then
	ok "a .conf with no peer produces nothing"
else
	bad "a .conf with no peer produces nothing"
fi

# An OpenVPN profile: the whole file is one node, and what is put in front of it
# as comments - the settings of the node - reaches it.
echo "== an OpenVPN .ovpn profile"
OV="$RIG/work/p.ovpn"
printf '#!zgz-user=bob
#!zgz-pass=secret
# Office
client
proto tcp
remote 203.0.113.9 1194
verify-x509-name srv name
auth SHA256
data-ciphers AES-128-GCM
<ca>
-----BEGIN CERTIFICATE-----
AAAA
-----END CERTIFICATE-----
</ca>
<tls-crypt>
KKKK
</tls-crypt>
' > "$OV"
OVOUT="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$OV")"
check "$(printf '%s' "$OVOUT" | cut -f2-5 | tr '	' ' ')" "Office openvpn 203.0.113.9 1194" "the profile is one node, named by its leading comment"
for want in '"network":"tcp"' '"username":"bob"' '"password":"secret"' '"profile":"'; do
	if printf '%s' "$OVOUT" | grep -q "$want"; then ok "carried through: $want"; else bad "carried through: $want"; fi
done
# The profile itself, as OpenVPN will be given it: whole, but for what would
# act on the router rather than on the connection.
printf 'up /etc/x.sh
script-security 2
redirect-gateway def1
socks-proxy 127.0.0.1 1080
' >> "$OV"
OVRUN="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$OV" | cut -f6- |
	AUTHFILE="$RIG/work/ov.auth" LC_ALL=C awk -v OVPNCONF=1 -f "$RIG/lib/zgz-parse")"
for want in 'verify-x509-name srv name' '<tls-crypt>' 'KKKK' 'socks-proxy 127.0.0.1 1080' "auth-user-pass $RIG/work/ov.auth"; do
	if printf '%s\n' "$OVRUN" | grep -qF "$want"; then ok "the profile keeps: $want"; else bad "the profile keeps: $want"; fi
done
for gone in 'up /etc/x.sh' 'script-security 2' 'redirect-gateway'; do
	if printf '%s\n' "$OVRUN" | grep -qF "$gone"; then bad "the profile drops: $gone"; else ok "the profile drops: $gone"; fi
done
check "$(cat "$RIG/work/ov.auth" 2>/dev/null | tr '\n' ' ')" "bob secret " "the user name and password go to a file of their own"

OVRUN="$(printf '%s\n' '--client' '<connection>' 'remote "203.0.113.9" 1194' '</connection>' 'setenv opt "verb" 6' |
	LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f6- | LC_ALL=C awk -v OVPNCONF=1 -f "$RIG/lib/zgz-parse")"
printf '%s\n' "$OVRUN" | grep -qx 'remote "203.0.113.9" 1194' && ok 'quoted address in an OpenVPN connection block is preserved' || bad 'missing OpenVPN connection block'
if printf '%s\n' "$OVRUN" | grep -q 'verb'; then bad 'profile overrides router-managed verbosity'; else ok 'optional router-managed directives are dropped'; fi

OVBODY="$(printf '%s\n' 'client' 'remote 203.0.113.9 1194' '--verb 6' | base64 | tr -d '\n')"
OVRUN="$(printf '{"type":"openvpn","profile":"%s"}\n' "$OVBODY" | LC_ALL=C awk -v OVPNCONF=1 -f "$RIG/lib/zgz-parse")"
if printf '%s\n' "$OVRUN" | grep -q 'verb'; then bad 'saved profile overrides router-managed verbosity'; else ok 'previously saved profiles are filtered on render'; fi

# A profile made for Windows, or for an old server: directives OpenVPN 2.6
# refuses the whole file over. sing-box passed over them, and so must this.
printf 'client
remote 203.0.113.9 1194
tls-remote srvname
key-method 2
keysize 128
ip-win32 dynamic
route-method exe
dhcp-renew
ns-cert-type server
<ca>
AAAA
</ca>
' > "$OV"
OVRUN="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$OV" | cut -f6- | LC_ALL=C awk -v OVPNCONF=1 -f "$RIG/lib/zgz-parse")"
for gone in 'tls-remote' 'key-method' 'keysize' 'ip-win32' 'route-method' 'dhcp-renew'; do
	if printf '%s\n' "$OVRUN" | grep -q "^$gone"; then bad "a directive OpenVPN 2.6 refuses is dropped: $gone"; else ok "a directive OpenVPN 2.6 refuses is dropped: $gone"; fi
done
for want in 'verify-x509-name srvname name' 'ns-cert-type server'; do
	if printf '%s\n' "$OVRUN" | grep -qxF "$want"; then ok "and kept as OpenVPN 2.6 says it: $want"; else bad "and kept as OpenVPN 2.6 says it: $want"; fi
done

# The names of the servers OpenVPN dials are looked up directly, never through
# the tunnel OpenVPN is opening: the core's way out for this node is OpenVPN's
# own device.
printf 'client
remote vpn.example.com 1194 udp
remote vpn2.example.net 443 tcp
<ca>
AAAA
</ca>
' > "$OV"
rig_clear
LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$OV" | cut -f6- > "$RIG/etc/bridge.json"
printf '{"protocol":"freedom","settings":{},"streamSettings":{"sockopt":{"interface":"zgzovpn","mark":255,"domainStrategy":"UseIP"}}}\n' > "$RIG/etc/best.json"
printf 'tag=n0\nlabel=OV\nprotocol=openvpn\nhost=vpn.example.com\nport=1194\n' > "$RIG/etc/best.meta"
sh "$RIG/lib/zgz-mkconfig" > "$WORK/ovdns.json" 2>"$WORK/ovdns.err" || bad "mkconfig failed: $(cat "$WORK/ovdns.err")"
OVDNS="$(tr -d ' \n' < "$WORK/ovdns.json")"
if printf '%s' "$OVDNS" | grep -qF '"tag":"dns-direct"' &&
   printf '%s' "$OVDNS" | grep -o '"tag":"dns-direct"[^]]*]' | grep -qF '"full:vpn.example.com","full:vpn2.example.net"'; then
	ok "every OpenVPN server name is looked up by the direct resolver"
else
	bad "every OpenVPN server name is looked up by the direct resolver"
fi

# A server too old to negotiate a cipher: OpenVPN 2.6 no longer offers the
# profile's "cipher" by itself, and the server refuses with "no shared cipher".
# zgz-bridge offers it and falls back on it, as sing-box did.
if command -v openvpn >/dev/null 2>&1; then
	printf 'client
remote 203.0.113.9 1194
cipher AES-128-CBC
<ca>
AAAA
</ca>
' > "$OV"
	LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$OV" | cut -f6- > "$RIG/etc/bridge.json"
	( . "$RIG/lib/zgz-common.sh"; legacy_payload="$(cat "$RIG/etc/bridge.json")"; legacy_approve "$legacy_payload" "$(legacy_digest "$(legacy_reason "$legacy_payload")" "$legacy_payload")" 1 ) || exit 1
	ZGZ_BRIDGE_JSON="$WORK/ovb.json" sh "$RIG/lib/zgz-bridge" config >/dev/null 2>&1 || bad "zgz-bridge config failed"
	if grep -qx 'data-ciphers AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305:AES-128-CBC' "$WORK/ovb.json.ovpn" 2>/dev/null &&
	   grep -qx 'data-ciphers-fallback AES-128-CBC' "$WORK/ovb.json.ovpn"; then
		ok "the profile's cipher is offered and fallen back on"
	else
		bad "the profile's cipher is offered and fallen back on"
	fi
else
	echo "  skip - no openvpn to check the cipher fallback against"
fi
rm -f "$RIG/etc/bridge.json" "$RIG/etc/best.json" "$RIG/etc/best.meta"
# A static key: no certificate authority, and still a node now that OpenVPN
# itself carries it.
printf 'dev tun
remote 203.0.113.9 1194
ifconfig 10.8.0.2 10.8.0.1
<secret>
SSSS
</secret>
' > "$OV"
if [ -n "$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$OV")" ]; then
	ok "a static-key profile is a node"
else
	bad "a static-key profile is a node"
fi
printf 'client
proto udp
<ca>
AAAA
</ca>
' > "$OV"
if [ -z "$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$OV")" ]; then
	ok "a profile with no server produces nothing"
else
	bad "a profile with no server produces nothing"
fi

# A MASQUE account as Xray's own outbound: Vwarp's masque_config.json, the
# server's PEM key reduced to the base64 Xray reads.
echo "== WARP over MASQUE, carried by Xray"
MQ="$RIG/work/masque_config.json"
printf '{"private_key":"MHcCAQEE","endpoint_v4":"162.159.198.2","endpoint_pub_key":"-----BEGIN PUBLIC KEY-----\\nMFkwEw==\\n-----END PUBLIC KEY-----\\n","ipv4":"172.16.0.2","ipv6":"2606:4700::2"}' > "$MQ"
MQOUT="$(PAYLOAD='{"type":"warp","mode":"masque","id":"x","endpoint":"","noize":""}' TAG=t LABEL=m \
	LC_ALL=C awk -v WARPWG=1 -f "$RIG/lib/zgz-parse" < "$MQ")"
check "$(printf '%s' "$MQOUT" | cut -f3-5 | tr '\t' ' ')" "masque 162.159.198.2 443" "the account's own endpoint, on 443"
for want in '"protocol":"masque"' '"network":"masque"' '"alpn":["h2"]' '"publicKey":"MFkwEw=="' '"privateKey":"MHcCAQEE"' '"address":["172.16.0.2","2606:4700::2"]'; do
	if printf '%s' "$MQOUT" | grep -qF "$want"; then ok "into the outbound: $want"; else bad "into the outbound: $want"; fi
done

# The two shapes people are actually handed, and the two this could not read.
#
# A Clash file and a hysteria file are both YAML, and the parser only treated a
# file as a configuration when it began with { or [ - so `proxies:` fell
# through to the line reader, which found no links in it and produced nothing
# at all, silently.
echo "== a clash .yaml, block style and flow style together"

Y="$RIG/work/clash.yaml"
mkdir -p "$RIG/work"
cat > "$Y" <<'YAML'
# my provider
port: 7890
mode: rule
proxies:
  - name: "سرور خانه"
    type: vmess
    server: 1.2.3.4
    port: 443
    uuid: aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee
    alterId: 0
    cipher: auto
    tls: true
    servername: sni.example.com
    network: ws
    ws-opts:
      path: /mypath
      headers:
        Host: h.example.com
  - {name: t2, type: trojan, server: 5.6.7.8, port: 8443, password: "sec ret", sni: s.example.com}
  - name: ss1
    type: ss
    server: 9.9.9.9
    port: 8388
    cipher: aes-128-gcm
    password: pw     # trailing comment
rules:
  - MATCH,DIRECT
YAML

CY="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$Y")"
check "$(printf '%s\n' "$CY" | wc -l | tr -d ' ')" "3" "three proxies come out of it"
check "$(printf '%s\n' "$CY" | sed -n '1p' | cut -f2)" "سرور خانه" "a Persian name survives"
check "$(printf '%s\n' "$CY" | sed -n '1p' | cut -f3)" "vmess" "block style is read"
check "$(printf '%s\n' "$CY" | sed -n '2p' | cut -f3)" "trojan" "and flow style on one line"
check "$(printf '%s\n' "$CY" | sed -n '3p' | cut -f4)" "9.9.9.9" "and a trailing comment does not eat the value"

for want in '"path":"/mypath"' '"Host":"h.example.com"' '"serverName":"sni.example.com"'; do
	if printf '%s' "$CY" | grep -qF "$want"; then
		ok "nested maps survive: $want"
	else
		bad "nested maps survive: $want"
	fi
done

# Clash writes `tls: true` on vmess and leaves it off trojan, because trojan
# has no other mode. Read literally, every trojan in every Clash file came out
# with security "none" and could not connect to anything.
if printf '%s\n' "$CY" | sed -n '2p' | grep -q '"security":"tls"'; then
	ok "a clash trojan is TLS even though the file never says so"
else
	bad "a clash trojan is TLS even though the file never says so"
fi
if printf '%s\n' "$CY" | sed -n '3p' | grep -q '"password":"pw"'; then
	ok "and the comment is not part of the password"
else
	bad "and the comment is not part of the password"
fi

echo "== a hysteria2 .yaml"
cat > "$Y" <<'YAML'
server: hy.example.com:8443
auth: mypassword
tls:
  sni: hy.example.com
  insecure: true
obfs:
  type: salamander
  salamander:
    password: obfspw
bandwidth:
  up: 20 mbps
  down: 100 mbps
YAML
HY="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$Y")"
check "$(printf '%s' "$HY" | cut -f3)" "hysteria2" "it is read as one hysteria2 node"
check "$(printf '%s' "$HY" | cut -f4)" "hy.example.com" "the host"
check "$(printf '%s' "$HY" | cut -f5)" "8443" "and the port"
for want in '"password":"mypassword"' '"sni":"hy.example.com"' '"obfs":"salamander"' \
            '"obfs_password":"obfspw"' '"insecure":true'; do
	if printf '%s' "$HY" | grep -qF "$want"; then
		ok "carried through: $want"
	else
		bad "carried through: $want"
	fi
done

# A bare host means 443 to hysteria, and a password of "no" is a password and
# not the boolean false.
printf 'server: hy.example.com\nauth: "no"\n' > "$Y"
HY2="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$Y")"
check "$(printf '%s' "$HY2" | cut -f5)" "443" "a bare host means port 443"
if printf '%s' "$HY2" | grep -q '"password":"no"'; then
	ok "and a password of \"no\" stays a password"
else
	bad "and a password of \"no\" stays a password"
fi

echo "== a sing-box-lx configuration"
cat > "$Y" <<'JSON'
{ "outbounds": [
    { "type": "vless", "tag": "lx", "server": "a.example.com", "server_port": 443,
      "uuid": "11111111-2222-3333-4444-555555555555",
      "transport": { "type": "xhttp", "host": "a.example.com", "path": "/xh", "mode": "packet-up" } },
    { "type": "wireguard", "tag": "plain", "server": "8.8.8.8", "server_port": 51820,
      "private_key": "k", "peer_public_key": "p", "address": ["10.0.0.2/32"] } ],
  "endpoints": [
    { "type": "wireguard", "tag": "amnezia", "server": "9.9.9.9", "server_port": 51820,
      "private_key": "k", "peer_public_key": "p", "address": ["10.0.0.2/32"],
      "jc": 10, "s1": 20 } ] }
JSON
LX="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$Y")"
check "$(printf '%s\n' "$LX" | wc -l | tr -d ' ')" "3" "the three nodes: two an Xray can run and the AmneziaWG one"
if printf '%s' "$LX" | grep -q '"mode":"packet-up"'; then
	ok "xhttp keeps its mode, which decides whether it works at all"
else
	bad "xhttp keeps its mode"
fi
# AmneziaWG is WireGuard with the packets disguised, and Xray cannot speak it.
# It is a node of its own kind, carried by sing-box-lx, and not a plain
# WireGuard one: that would measure like any other and connect to nothing.
if printf '%s' "$LX" | grep -q 'amneziawg.*"jc":10'; then
	ok "AmneziaWG is a node of its own kind, with its parameters"
else
	bad "AmneziaWG is a node of its own kind, with its parameters"
fi
echo "== an AmneziaWG .conf"
AW="$RIG/work/awg.conf"
printf '[Interface]\nPrivateKey = abc\nAddress = 10.8.1.2/32\nJc = 5\nJmin = 10\nJmax = 50\nS1 = 77\nH1 = 1234-5678\nI1 = <b 0xc2><r 8>\n[Peer]\nPublicKey = def\nEndpoint = 203.0.113.7:51820\nPersistentKeepalive = 25\n' > "$AW"
AWOUT="$(LC_ALL=C awk -f "$RIG/lib/zgz-parse" < "$AW")"
check "$(printf '%s' "$AWOUT" | cut -f3-5 | tr '\t' ' ')" "amneziawg 203.0.113.7 51820" "a .conf with the AmneziaWG lines is an AmneziaWG node"
for want in '"jc":5' '"h1":"1234-5678"' '"i1":"<b 0xc2><r 8>"' '"keepalive":25'; do
	if printf '%s' "$AWOUT" | grep -qF "$want"; then ok "carried through: $want"; else bad "carried through: $want"; fi
done

# ------------------------------------------------------------------- WARP
#
# A WARP node is warp-plus's: the parser describes it, zgz-bridge writes the
# configuration warp-plus reads, and where Xray has to hold the node itself -
# a chain, a shunt rule - the account warp-plus registered becomes Xray's own
# WireGuard outbound.
echo "== WARP"
WP1="$(printf 'warp://auto?mode=gool&ipv=4#Mine\n' | LC_ALL=C awk -f "$RIG/lib/zgz-parse")"
check "$(printf '%s' "$WP1" | cut -f2-5 | tr '\t' ' ')" "Mine warp 162.159.192.1 2408" "a warp:// link is a WARP node"
for want in '"mode":"gool"' '"scan":true' '"ipv":"4"' '"id":"default"'; do
	if printf '%s' "$WP1" | grep -qF "$want"; then ok "carried through: $want"; else bad "carried through: $want"; fi
done
WP2="$(printf 'warp://LIC-123@162.159.195.5:878?mode=cfon&country=de#P\n' | LC_ALL=C awk -f "$RIG/lib/zgz-parse")"
for want in '"mode":"psiphon"' '"country":"DE"' '"key":"LIC-123"' '"endpoint":"162.159.195.5:878"' '"scan":false'; do
	if printf '%s' "$WP2" | grep -qF "$want"; then ok "Hiddify's shape, licence and endpoint: $want"; else bad "Hiddify's shape, licence and endpoint: $want"; fi
done
check "$(printf 'warp://auto?mode=nonsense\n' | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | wc -l | tr -d ' ')" "0" "a mode warp-plus does not have is refused"

WCONF="$(printf '%s' "$WP2" | cut -f6- | BIND=127.0.0.1:10808 CACHE=/etc/zirgozar/warp/x MARK=255 \
	LC_ALL=C awk -v WARPCONF=1 -f "$RIG/lib/zgz-parse")"
for want in '"bind":"127.0.0.1:10808"' '"fwmark":"255"' '"cfon":true' '"country":"DE"' '"key":"LIC-123"' '"endpoint":"162.159.195.5:878"'; do
	if printf '%s' "$WCONF" | grep -qF "$want"; then ok "warp-plus is told: $want"; else bad "warp-plus is told: $want"; fi
done
if printf '%s' "$WCONF" | grep -q '"scan"\|"gool"\|"4"'; then
	bad "and nothing it was not asked for"
else
	ok "and nothing it was not asked for"
fi

rig_clear
rig_set cfgwg.link 'wireguard://cHJpdg%3D%3D@203.0.113.9:51820?publickey=UFVC&address=10.0.0.2/32&reserved=1,2,3#WG'
rig_set cfgwg.warpplus 1
WGR="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgwg' | head -1)"
check "$(printf '%s' "$WGR" | cut -f3-5 | tr '\t' ' ')" "warp 203.0.113.9 51820" "a WireGuard node carried by warp-plus is warp-plus's"
printf '%s' "$WGR" | cut -f6- | BIND=127.0.0.1:1 CACHE=/x WGFILE="$WORK/wg.conf" LC_ALL=C awk -v WARPCONF=1 -f "$RIG/lib/zgz-parse" > "$WORK/wg.json"
if grep -q '^Endpoint = 203.0.113.9:51820$' "$WORK/wg.conf" 2>/dev/null && grep -q '^Reserved = 1,2,3$' "$WORK/wg.conf" &&
   grep -qF "\"wgconf\":\"$WORK/wg.conf\"" "$WORK/wg.json"; then
	ok "and is handed to it as the .conf it reads"
else
	bad "and is handed to it as the .conf it reads"
fi

# An account, as warp-plus writes one.
mkdir -p "$RIG/etc/warp/cfgwarp/primary"
cat > "$RIG/etc/warp/cfgwarp/primary/wgcf-identity.json" <<'JSON'
{
  "private_key": "aGVsbG8gd29ybGQgaGVsbG8gd29ybGQgaGVsbG8gd28=",
  "account": { "account_type": "free", "warp_plus": false, "license": "AbCd1234-wxyz" },
  "config": {
    "peers": [ { "public_key": "bmZFeT1PNtE6YIgKpo8YgWtdbX5f/yJ8GfJLA1z6gQo=", "endpoint": { "v4": "162.159.192.7:0", "v6": "[2606:4700:d0::a29f:c007]:0" } } ],
    "interface": { "addresses": { "v4": "172.16.0.2", "v6": "2606:4700:110:8a36::1" } },
    "client_id": "Ab+z"
  }
}
JSON
rig_set cfgwarp.link 'warp://auto#W'
rig_set cfgpre.link 'vless://11111111-2222-3333-4444-555555555555@pre.example.com:443?encryption=none&security=tls&sni=pre.example.com&type=ws&path=%2Fp#PRE'
rig_set cfgwarp.chain_proxy 1
rig_set cfgwarp.preproxy_node cfgpre
WREC="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgwarp' | head -1)"
check "$(printf '%s' "$WREC" | cut -f3)" "wireguard" "WARP reached through a pre-proxy is Xray's own WireGuard outbound"
for want in '"dialerProxy":"chain-cfgpre"' '"address":["172.16.0.2/32","2606:4700:110:8a36::1/128"]' '"reserved":[1,191,179]' '"endpoint":"162.159.192.1:2408"'; do
	if printf '%s' "$WREC" | grep -qF "$want"; then ok "from the account: $want"; else bad "from the account: $want"; fi
done
rig_set cfgwarp.chain_proxy ''
rig_set cfgmain.link 'vless://11111111-2222-3333-4444-555555555555@main.example.com:443?encryption=none&security=tls&sni=main.example.com&type=ws&path=%2Fm#MAIN'
rig_set cfgmain.chain_proxy 2
rig_set cfgmain.to_node cfgwarp
LREC="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgmain' | head -1)"
check "$(printf '%s' "$LREC" | cut -f3-4 | tr '\t' ' ')" "wireguard main.example.com" "WARP as a landing node: traffic leaves from WARP"
if printf '%s' "$LREC" | grep -qF '"dialerProxy":"chain-cfgmain"'; then
	ok "after the first hop"
else
	bad "after the first hop"
fi
rig_set cfgwarp.link 'warp://auto?mode=gool#W'
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgwarp | warp_natives' | wc -l | tr -d ' ')" "0" "WARP in WARP is never made into something it is not"
rig_set cfgwarp.link 'warp://auto#W'

# The bridge runs warp-plus with that configuration, and with Xray or
# sing-box alike.
printf '#!/bin/sh\necho refs/tags/v1.2.6 >&2\n' > "$RIG/core/warp-plus"
chmod +x "$RIG/core/warp-plus"
mkdir -p "$RIG/var/etc"
sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgwarp' | head -1 | cut -f6- > "$RIG/etc/bridge.json"
BCMD="$(ZGZ_BRIDGE_JSON="$RIG/var/etc/zirgozar-bridge.json" sh "$RIG/lib/zgz-bridge" command 2>&1)"
check "$BCMD" "$RIG/core/warp-plus -c $RIG/var/etc/zirgozar-bridge.json" "the bridge for a WARP node is warp-plus"
if grep -qF "\"cache-dir\":\"$RIG/etc/warp/cfgwarp\"" "$RIG/var/etc/zirgozar-bridge.json" 2>/dev/null; then
	ok "with the node's own account"
else
	bad "with the node's own account"
fi
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; core_version "$ZGZ_OWN_DIR/warp-plus"')" "v1.2.6" "warp-plus's version is read from what it says"
rig_set core_engine singbox
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; bridge_wanted singbox && echo yes || echo no')" "yes" "warp-plus runs under sing-box too"
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; wanted_engine')" "singbox" "and does not change the engine"
rig_set core_engine xray
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; wanted_engine')" "xray" "nor move Xray aside for sing-box"
WINFO="$(sh "$RIG/lib/zgz-warp" info cfgwarp)"
for want in '"registered":true' '"type":"free"' '"license":"…wxyz"' '"address":"172.16.0.2"'; do
	if printf '%s' "$WINFO" | grep -qF "$want"; then ok "the account, for its page: $want"; else bad "the account, for its page: $want"; fi
done
if [ -x "$RIG/core/xray" ]; then
	printf '{"outbounds":[%s]}' "$(printf '%s' "$WREC" | cut -f6- | sed 's/^{/{"tag":"w",/')" > "$WORK/warp.json"
	if "$RIG/core/xray" run -test -config "$WORK/warp.json" >"$WORK/warp.test" 2>&1; then
		ok "the core accepts WARP's WireGuard outbound"
	else
		bad "the core accepts WARP's WireGuard outbound: $(grep -i 'fail\|error' "$WORK/warp.test" | head -2)"
	fi
fi

# MASQUE, and noize: Vwarp's, given its options on the command line.
WM="$(printf 'warp://auto?mode=masque#M\n' | LC_ALL=C awk -f "$RIG/lib/zgz-parse")"
check "$(printf '%s' "$WM" | cut -f3-5 | tr '\t' ' ')" "warp 162.159.198.1 443" "WARP over MASQUE knocks on Cloudflare's MASQUE address"
if printf '%s' "$WM" | grep -qF '"noize":"medium"'; then ok "and is disguised unless told otherwise"; else bad "and is disguised unless told otherwise"; fi
WMA="$(printf '%s' "$WM" | cut -f6- | VWARP=1 BIND=127.0.0.1:10808 CACHE=/c MARK=255 LC_ALL=C awk -v WARPCONF=1 -f "$RIG/lib/zgz-parse")"
check "$WMA" "--bind 127.0.0.1:10808 --cache-dir /c --fwmark 255 --dns 1.1.1.1 --masque --endpoint 162.159.198.1:443 --noize --noize-preset medium" "Vwarp is told MASQUE, where, and how to disguise it"
check "$(printf '%s' "$WM" | cut -f6- | BIND=x CACHE=y LC_ALL=C awk -v WARPCONF=1 -f "$RIG/lib/zgz-parse" 2>/dev/null | wc -l | tr -d ' ')" "0" "warp-plus is never handed MASQUE"
check "$(printf 'warp://162.159.198.2?mode=masque&noize=off\n' | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | cut -f6- | VWARP=1 BIND=b CACHE=c LC_ALL=C awk -v WARPCONF=1 -f "$RIG/lib/zgz-parse" | grep -o -- '--endpoint [^ ]*\|--noize' | tr '\n' ' ')" "--endpoint 162.159.198.2:443 " "an address alone is on 443, and off is off"
printf '#!/bin/sh\necho refs/tags/v2.2.2 >&2\n' > "$RIG/core/vwarp"
chmod +x "$RIG/core/vwarp"
printf '#!/bin/sh\necho refs/tags/v1.2.6 >&2\n' > "$RIG/core/warp-plus"
chmod +x "$RIG/core/warp-plus"
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; warp_program "$1"' x "$(printf '%s' "$WM" | cut -f6-)")" "vwarp $RIG/core/vwarp" "MASQUE is carried by Vwarp"
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; warp_program "{\"type\":\"warp\",\"mode\":\"warp\",\"noize\":\"\"}"')" "warp-plus $RIG/core/warp-plus" "plain WARP by warp-plus, when it is there"
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; warp_program "{\"type\":\"warp\",\"mode\":\"gool\",\"noize\":\"heavy\"}"')" "vwarp $RIG/core/vwarp" "and by Vwarp once it asks for noize"
printf '%s' "$WM" | cut -f6- > "$RIG/etc/bridge.json"
BV="$(ZGZ_BRIDGE_JSON="$RIG/var/etc/zirgozar-bridge.json" sh "$RIG/lib/zgz-bridge" command 2>&1)"
case "$BV" in
	"$RIG/core/vwarp --bind 127.0.0.1:10808 --cache-dir $RIG/etc/warp/default"*"--masque"*) ok "the bridge runs Vwarp with its options" ;;
	*) bad "the bridge runs Vwarp with its options (got [$BV])" ;;
esac
check "$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; core_version "$ZGZ_OWN_DIR/vwarp"')" "v2.2.2" "Vwarp's version is read like warp-plus's"
if sh -c '. "$ZGZ_LIB/zgz-common.sh"; xray_paths' | grep -q '/xray-patterniha$'; then
	bad "the regular routing pool includes Patterniha"
else
	ok "the regular routing pool excludes Patterniha"
fi

# PattN's share links: the cipher suites in "cs", and a trojan that says it
# has no TLS taken at its word.
CSR="$(printf '%s\n' 'vless://11111111-2222-3333-4444-555555555555@a.example.com:443?encryption=none&security=tls&sni=a.example.com&fp=unsafe&cs=TLS_AES_128_GCM_SHA256:TLS_CHACHA20_POLY1305_SHA256&type=ws&path=%2F#CS' | LC_ALL=C awk -f "$RIG/lib/zgz-parse")"
if printf '%s' "$CSR" | grep -qF '"cipherSuites":"TLS_AES_128_GCM_SHA256:TLS_CHACHA20_POLY1305_SHA256"' &&
   printf '%s' "$CSR" | grep -qF '"fingerprint":"unsafe"'; then
	ok "a link's cipher suites and the unsafe fingerprint reach the outbound"
else
	bad "a link's cipher suites and the unsafe fingerprint reach the outbound"
fi
check "$(printf 'trojan://pw@104.16.1.1:80?security=none&type=ws&path=%%2F#T\n' | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | grep -o '"security":"[a-z]*"')" '"security":"none"' "a trojan that says none has no TLS"
check "$(printf 'trojan://pw@1.2.3.4:443#T\n' | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | grep -o '"security":"[a-z]*"')" '"security":"tls"' "and one that says nothing has TLS"

rm -f "$RIG/etc/bridge.json" "$RIG/core/warp-plus" "$RIG/core/vwarp"
rm -rf "$RIG/etc/warp"
rig_clear

# ------------------------------------------------------------ the Xray tab
#
# Pre-proxy, landing node, fragment, noise and mux, and the DNS tab - all of
# it written into the configuration and offered to the core that will run
# it. Everything here is also what a measurement uses, so a mistake would
# not only fail to start the tunnel: it would measure every node as dead.
echo "== the Xray tab and the DNS tab"
PP='vless://11111111-2222-3333-4444-555555555555@pre.example.com:443?encryption=none&security=tls&sni=pre.example.com&type=ws&path=%2Fp#PRE'
LAND='trojan://pw@land.example.com:443?sni=land.example.com&type=tcp#LAND'
MAIN='vless://11111111-2222-3333-4444-555555555555@main.example.com:443?encryption=none&security=tls&sni=main.example.com&type=ws&path=%2Fm#MAIN'
rig_clear
rig_set cfgpre.link "$PP"
rig_set cfgpre.name "PRE"
rig_set cfgland.link "$LAND"
rig_set cfgmain.link "$MAIN"
rig_set cfgmain.chain_proxy 2
rig_set cfgmain.to_node cfgland

# A landing node: the record keeps the first hop's address, and carries the
# landing node's outbound, dialling out through the first hop.
REC="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgmain')"
check "$(printf '%s' "$REC" | cut -f4)" "main.example.com" "a landing chain is knocked on at its first hop"
check "$(printf '%s' "$REC" | cut -f3)" "trojan" "and speaks the landing node's protocol"
if printf '%s' "$REC" | cut -f6- | grep -q '"dialerProxy":"chain-cfgmain"'; then
	ok "the landing node dials out through the first hop"
else
	bad "the landing node dials out through the first hop"
fi

# The tunnel's own node, with the pre-proxy under it and every mask on.
printf '%s\n' "$MAIN" | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | head -1 | cut -f6 > "$RIG/etc/best.json"
printf 'tag=n0\nlabel=MAIN\nprotocol=vless\nhost=main.example.com\nport=443\n' > "$RIG/etc/best.meta"
rig_set preproxy_enabled 1
rig_set preproxy_node cfgpre
rig_set fragment 1
rig_set noise 1
rig_set mux 1
rig_set direct_dns_protocol udp
rig_set direct_dns 178.22.122.100
rig_set remote_dns_protocol doh
rig_set remote_dns_doh 'https://dns.example.net/dns-query,9.9.9.9'
rig_set remote_dns_client_ip 5.1.2.3
rig_set dns_hosts 'router.lan 192.168.1.1'
sh "$RIG/lib/zgz-mkconfig" > "$WORK/xtab.json" 2>"$WORK/xtab.err" || bad "mkconfig failed: $(cat "$WORK/xtab.err")"

for want in \
	'"tag":"proxy"' \
	'"dialerProxy":"chain-cfgpre"' \
	'"tag":"chain-cfgpre"' \
	'"type":"fragment"' \
	'"mux":{"enabled":true' \
	'"tag":"dns-direct","address":"178.22.122.100","port":53' \
	'"full:pre.example.com"' \
	'"address":"https://dns.example.net/dns-query"' \
	'"clientIp":"5.1.2.3"' \
	'"dns.example.net":"9.9.9.9"' \
	'"router.lan":"192.168.1.1"' \
	'"meedc.net":"78.38.228.130"' \
	'"inboundTag":["dns-remote"],"outboundTag":"proxy"'; do
	if tr -d '\n' < "$WORK/xtab.json" | grep -qF "$want"; then
		ok "carried through: $want"
	else
		bad "carried through: $want"
	fi
done
rig_set dns_hosts 'MEEDC.NET 192.0.2.9'
sh "$RIG/lib/zgz-mkconfig" > "$WORK/meedc-host.json"
if grep -q '"meedc.net":"192.0.2.9"' "$WORK/meedc-host.json" &&
   ! grep -q '"meedc.net":"78.38.228.130"' "$WORK/meedc-host.json"; then
	ok 'user DNS override takes priority for meedc.net'
else
	bad 'bundled meedc.net record overrides the user setting'
fi
rig_set dns_hosts 'router.lan 192.168.1.1'
# The mask goes on the hop that meets the network: the pre-proxy, not the
# node carried inside it.
PROXY_LINE="$(grep '"tag":"proxy"' "$WORK/xtab.json")"
if printf '%s' "$PROXY_LINE" | grep -q '"type":"fragment"'; then
	bad "fragment is left off the node carried inside the pre-proxy"
else
	ok "fragment is left off the node carried inside the pre-proxy"
fi
if grep '"tag":"chain-cfgpre"' "$WORK/xtab.json" | grep -q '"domainStrategy":"UseIP"'; then
	ok "the pre-proxy's own name is resolved through the direct resolver"
else
	bad "the pre-proxy's own name is resolved through the direct resolver"
fi

# FakeDNS is refused in front of dnsmasq, where it would make the router's own
# lookups fake too, and written with lookups sent straight to the tunnel.
rig_set remote_fakedns 1
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | grep -q '"fakedns"' && bad "FakeDNS is refused with dnsmasq in front" || ok "FakeDNS is refused with dnsmasq in front"
rig_set dns_mode direct
if sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | grep -q '"address":"fakedns"'; then
	ok "and used with lookups sent straight to the tunnel"
else
	bad "and used with lookups sent straight to the tunnel"
fi
sh "$RIG/lib/zgz-mkconfig" > "$WORK/xtab-fake.json" 2>/dev/null || true

# Basic and Other Settings: the router's SOCKS port, REDIRECT for TCP, the
# name used for routing only, and a buffer size.
rig_set dns_mode dnsmasq
rig_set remote_fakedns 0
rig_set node_socks_port 1070
rig_set node_socks_bind_local 0
rig_set tcp_proxy_way redirect
rig_set sniffing_override_dest 0
rig_set buffer_size 512
sh "$RIG/lib/zgz-mkconfig" > "$WORK/other.json" 2>"$WORK/other.err" || bad "mkconfig failed: $(cat "$WORK/other.err")"
OTHER="$(tr -d '\n' < "$WORK/other.json")"
for want in \
	'"tag": "socks-in", "listen": "0.0.0.0", "port": 1070' \
	'"tag": "redir-in"' \
	'"tag": "poison-redir",      "listen": "0.0.0.0",      "port": 1086' \
	'"tproxy": "redirect"' \
	'"routeOnly": true' \
	'"bufferSize": 512' \
	'"mark": 255'; do
	if printf '%s' "$OTHER" | grep -qF "$want"; then
		ok "carried through: $want"
	else
		bad "carried through: $want"
	fi
done

# Adult site blocking is opt-in and uses the installed site category.
mkdir -p "$WORK/porn-geo"
echo fixture > "$WORK/porn-geo/geoip.dat"
echo fixture > "$WORK/porn-geo/geosite.dat"
rig_set geo_dir "$WORK/porn-geo"
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | grep -q 'geosite:category-porn' &&
	bad "adult site blocking defaults off" || ok "adult site blocking defaults off"
rig_set block_porn 1
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | grep -q '"domain":\["geosite:category-porn"\],"outboundTag":"block"' &&
	ok "adult site category has a block rule" || bad "adult site category has a block rule"
sh "$RIG/lib/zgz-mkconfig" nogeo 2>/dev/null | grep -q 'geosite:category-porn' &&
	bad "nogeo skips the adult site category" || ok "nogeo skips the adult site category"
rig_set block_porn ''
rig_set geo_dir ''

# BitTorrent is refused only when asked.
rig_set block_torrent ''
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | grep -q '"bittorrent"' &&
	bad "BitTorrent is not refused by default" || ok "BitTorrent is not refused by default"
rig_set block_torrent 1
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | grep -q '"protocol":\["bittorrent"\],"outboundTag":"block"' &&
	ok "and is when turned on" || bad "and is when turned on"
rig_set block_torrent ''

# Unset, TCP goes by REDIRECT; TPROXY only when chosen.
rig_set tcp_proxy_way ''
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | tr -d '\n' | grep -q '"tag": "redir-in"' &&
	ok "REDIRECT by default" || bad "REDIRECT by default"
rig_set tcp_proxy_way tproxy
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | tr -d '\n' | grep -qE '"tag": "(redir-in|poison-redir)"' &&
	bad "no REDIRECT inbound under TPROXY" || ok "no REDIRECT inbound under TPROXY"

# Unset, the sniffed name is for routing only.
rig_set sniffing_override_dest ''
sh "$RIG/lib/zgz-mkconfig" 2>/dev/null | tr -d '
' | grep -q '"tag": "tproxy-in".*"routeOnly": true' &&
	ok "the destination is not overridden by default" || bad "the destination is not overridden by default"

if [ -x "$RIG/core/xray" ]; then
	if "$RIG/core/xray" run -test -config "$WORK/xtab.json" >"$WORK/xtab.test" 2>&1; then
		ok "the core accepts all of it"
	else
		bad "the core accepts all of it: $(grep -i 'fail\|error' "$WORK/xtab.test" | head -2)"
	fi
	if "$RIG/core/xray" run -test -config "$WORK/other.json" >"$WORK/other.test" 2>&1; then
		ok "and the SOCKS port, REDIRECT and the buffer"
	else
		bad "and the SOCKS port, REDIRECT and the buffer: $(grep -i 'fail\|error' "$WORK/other.test" | head -2)"
	fi
	if "$RIG/core/xray" run -test -config "$WORK/xtab-fake.json" >"$WORK/xtab.test" 2>&1; then
		ok "and FakeDNS too"
	else
		bad "and FakeDNS too: $(grep -i 'fail\|error' "$WORK/xtab.test" | head -2)"
	fi
else
	echo "  skip - no core to check the Xray tab against (set RIG_XRAY)"
fi
rig_clear

# ------------------------------------------------------- a node's own settings
#
# What the edit page of a node sets beyond its link, the lower half,
# carried into the outbound - and the node's own resolver into the DNS.
echo "== a node's own settings"
NX='vless://11111111-2222-3333-4444-555555555555@nx.example.com:443?encryption=none&security=tls&sni=nx.example.com&type=ws&path=%2Fw#NX'
rig_clear
rig_set cfgnx.link "$NX"
rig_set cfgnx.ech "AEX+DQBBpQAgACCm6NzGiTKaZ4Yjjn7LEBPHw6OMV9b9qRbwrtPBuD24LgAEAAEAAQASY2xvdWRmbGFyZS1lY2guY29tAAA="
rig_set cfgnx.tls_pin "e9b1bd5c09a1af9dcd2c1a4e9e8f2f6b7a1f0c2d3e4f5a6b7c8d9e0f1a2b3c4d"
rig_set cfgnx.cert_name "nx.example.com"
rig_set cfgnx.cipher_suites "TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384"
rig_set cfgnx.user_agent "Mozilla/5.0 Test"
rig_set cfgnx.tcp_fast_open 1
rig_set cfgnx.tcp_mptcp 1
rig_set cfgnx.domain_strategy UseIPv4
rig_set cfgnx.happy_eyeballs 1
rig_set cfgnx.dns_resolver "udp://1.1.1.1"
rig_set cfgnx.ws_heartbeat 30
rig_set cfgnx.sb_mux h2mux
rig_set cfgnx.sb_mux_padding 1
NXREC="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgnx' | head -1)"
NXOUT="$(printf '%s' "$NXREC" | cut -f6- | tr -d ' ')"
for want in \
	'"echConfigList":"AEX+DQBB' \
	'"pinnedPeerCertSha256":"e9b1bd5c' \
	'"verifyPeerCertByName":"nx.example.com"' \
	'"cipherSuites":"TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384"' \
	'"User-Agent":"Mozilla/5.0Test"' \
	'"tcpFastOpen":true' \
	'"tcpMptcp":true' \
	'"domainStrategy":"UseIPv4"' \
	'"happyEyeballs":{' 	'"heartbeatPeriod":30' 	'"sbMux":{"protocol":"h2mux","padding":true}'; do
	if printf '%s' "$NXOUT" | grep -qF "$want"; then
		ok "into the outbound: $want"
	else
		bad "into the outbound: $want"
	fi
done
NXPLAIN="$(printf '%s\n' "$NX" | LC_ALL=C awk -f "$RIG/lib/zgz-parse" | head -1 | cut -f6- | tr -d ' ')"
if printf '%s' "$NXPLAIN" | grep -qF 'echConfigList'; then
	bad "a node without them has none of it"
else
	ok "a node without them has none of it"
fi

printf '%s' "$NXREC" | cut -f6 > "$RIG/etc/best.json"
printf 'tag=n0\nlabel=NX\nprotocol=vless\nhost=nx.example.com\nport=443\n' > "$RIG/etc/best.meta"
rig_set direct_dns_protocol udp
rig_set direct_dns 178.22.122.100
sh "$RIG/lib/zgz-mkconfig" > "$WORK/nx.json" 2>"$WORK/nx.err" || bad "mkconfig failed: $(cat "$WORK/nx.err")"
NXCONF="$(tr -d ' \n' < "$WORK/nx.json")"
if printf '%s' "$NXCONF" | grep -qF '"tag":"dns-node1","address":"1.1.1.1","port":53,"domains":["full:nx.example.com"]'; then
	ok "the node's name is looked up through its own resolver"
else
	bad "the node's name is looked up through its own resolver"
fi
if printf '%s' "$NXCONF" | grep -qF '"inboundTag":["dns-node1"],"outboundTag":"direct"'; then
	ok "and that resolver is asked directly"
else
	bad "and that resolver is asked directly"
fi
if [ -x "$RIG/core/xray" ]; then
	if "$RIG/core/xray" run -test -config "$WORK/nx.json" >"$WORK/nx.test" 2>&1; then
		ok "the core accepts all of it"
	else
		bad "the core accepts all of it: $(grep -i 'fail\|error' "$WORK/nx.test" | head -2)"
	fi
fi
rig_clear

echo "== ECH DNS TLS repacking"
rig_clear
rig_set cfgech.link "$NX"
rig_set cfgech.ech 'cloudflare-ech.com+udp://1.1.1.1'
rig_set cfgech.ech_repack 1
ECHREC="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgech' | head -1)"
ECHOUT="$(printf '%s\n' "$ECHREC" | cut -f6-)"
printf '%s\n' "$ECHOUT" > "$RIG/etc/best.json"
sh "$RIG/lib/zgz-mkconfig" > "$WORK/ech-repack.json"
if python3 - "$WORK/ech-repack.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
t = c['outbounds'][0]['streamSettings']['tlsSettings']
assert t['echConfigList'] == 'cloudflare-ech.com+h2c://1.1.1.1/dns-query'
assert t['echSockopt'] == {'dialerProxy': 'tls-repack-dns', 'mark': 255}
helpers = [o for o in c['outbounds'] if o.get('tag') == 'tls-repack-dns']
assert len(helpers) == 1
o = helpers[0]
assert o['protocol'] == 'direct'
assert o['settings']['redirect'] == '1.1.1.1:443'
assert o['streamSettings']['sockopt']['mark'] == 255
t = o['streamSettings']['tlsSettings']
assert t['serverName'] == 'www.microsoft.com'
assert t['verifyPeerCertByName'] == 'fromMitM,www.microsoft.com'
assert t['alpn'] == ['fromMitM'] and t['fingerprint'] == 'chrome'
assert not t.get('allowInsecure')
PY
then ok "ECH uses h2c through exactly one verified TLS outbound with a bypass mark"
else bad "ECH repack configuration"; fi
if [ -x "$RIG/core/xray" ]; then
	if "$RIG/core/xray" run -test -config "$WORK/ech-repack.json" > "$WORK/ech-repack.test" 2>&1; then
		ok "the core accepts ECH repacking"
	else bad "ECH repacking: $(tail -3 "$WORK/ech-repack.test")"; fi
fi
rig_set cfgech.ech 'cloudflare-ech.com+h2c://9.9.9.9/dns-query'
CUSTOM="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgech' | cut -f6-)"
case "$CUSTOM" in *'cloudflare-ech.com+h2c://1.1.1.1/dns-query'*) ok "the preset uses the resolver matched by its TLS redirect" ;; *) bad "ECH resolver does not match TLS redirect" ;; esac
CHAINS="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; chain_outbounds '\''{"streamSettings":{"sockopt":{"dialerProxy":"chain-cfgech"}}}'\''')"
printf '%s\n' "$CHAINS" > "$WORK/ech-chains.jsonl"
if python3 - "$WORK/ech-chains.jsonl" <<'PY'
import json, sys
outbounds = [json.loads(line) for line in open(sys.argv[1]) if line.strip()]
assert [o['tag'] for o in outbounds] == ['chain-cfgech', 'tls-repack-dns']
assert outbounds[0]['streamSettings']['tlsSettings']['echSockopt']['dialerProxy'] == 'tls-repack-dns'
PY
then ok "pre-proxy nodes keep their ECH settings and helper"
else bad "pre-proxy ECH dependency missing"; fi
rig_set cfgech.ech ''
NOSERVER="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgech' | cut -f6-)"
case "$NOSERVER" in *'"echConfigList":"h2c://1.1.1.1/dns-query"'*) ok "without an explicit ECH domain the core uses SNI" ;; *) bad "ECH preset without domain" ;; esac
rig_set cfgech.ech 'cloudflare-ech.com+udp://1.1.1.1'
rig_set cfgech.ech_repack 0
OFF="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; node_records cfgech' | cut -f6-)"
case "$OFF" in *tls-repack-dns*) bad "disabled ECH repacking leaks into node" ;; *) ok "ECH repacking is opt-in" ;; esac
NONE="$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; chain_outbounds "$1"' sh "$OFF")"
[ -z "$NONE" ] && ok "disabled nodes need no helper" || bad "unused ECH helper"
if command -v ucode >/dev/null 2>&1; then
	if ucode "$RIG/lib/zgz-sbconfig" mode=test < "$WORK/ech-repack.json" > "$WORK/ech-singbox.json" 2> "$WORK/ech-singbox.err"; then
		bad "sing-box silently accepted unsupported ECH repacking"
	elif grep -q 'ECH TLS repacking requires Xray' "$WORK/ech-singbox.err"; then
		ok "sing-box refuses to silently drop ECH repacking"
	else bad "sing-box rejection did not explain ECH repacking"; fi
fi
rig_clear
echo "== subscriptions containing complete JSON profiles"
if python3 - "$RIG/lib/zgz-parse" "$WORK/profile-outbounds.json" <<'PY'
import json
import os
import subprocess
import sys

parser, output = sys.argv[1:]
outbound = {
    'tag': 'proxy', 'protocol': 'vless',
    'settings': {'vnext': [{'address': 'profile.example', 'port': 443,
        'users': [{'id': '11111111-2222-3333-4444-555555555555', 'encryption': 'none'}]}]},
    'streamSettings': {'network': 'xhttp', 'security': 'tls',
        'tlsSettings': {'serverName': 'profile.example', 'fingerprint': 'chrome'},
        'xhttpSettings': {'path': '/custom', 'mode': 'auto',
            'extra': {'noGRPCHeader': True, 'scMaxEachPostBytes': 1000000}}}
}
profile = {'remarks': 'Custom profile', 'inbounds': [{'port': 10808}],
    'dns': {'servers': ['localhost']}, 'routing': {'rules': []},
    'outbounds': [outbound, {'tag': 'direct', 'protocol': 'freedom'},
        {'tag': 'block', 'protocol': 'blackhole'}]}

def parse(document, *options):
    result = subprocess.run(['awk', *options, '-f', parser],
        input=json.dumps(document), text=True, capture_output=True,
        env=dict(os.environ, LC_ALL='C'), check=True, timeout=10)
    return [line.split('\t', 5) for line in result.stdout.splitlines()]

second = json.loads(json.dumps(profile))
second['remarks'] = 'Second profile'
second['outbounds'][0]['settings']['vnext'][0]['address'] = 'second.example'
records = parse([profile, second])
assert len(records) == 2
assert [r[1] for r in records] == ['Custom profile', 'Second profile']
expected = {k: v for k, v in outbound.items() if k not in ('tag', 'settings')}
server = outbound['settings']['vnext'][0]
expected['settings'] = {k: v for k, v in server.items() if k != 'users'} | server['users'][0]
assert json.loads(records[0][5]) == expected
assert json.loads(parse(expected)[0][5]) == expected
assert len(parse([profile, second], '-v', 'LIMIT=1')) == 1
assert len(parse([profile, profile])) == 1
assert len(parse(profile)) == 1
assert len(parse([outbound])) == 1
assert len(parse([{'outbounds': []}, {'outbounds': [{}]}, profile])) == 1
nested = profile
for _ in range(12):
    nested = {'outbounds': [nested]}
assert parse(nested) == []
with open(output, 'w') as f:
    json.dump({'outbounds': [json.loads(r[5]) for r in records]}, f)
PY
then ok "profile arrays retain names and XHTTP settings, skip service outbounds, deduplicate and obey limits"
else bad "complete JSON profile import"; fi
if [ -x "$RIG/core/xray" ]; then
	if "$RIG/core/xray" run -test -config "$WORK/profile-outbounds.json" > "$WORK/profile-outbounds.test" 2>&1; then
		ok "Xray accepts imported custom JSON profiles"
	else bad "Xray rejected imported profiles: $(tail -3 "$WORK/profile-outbounds.test")"; fi
fi
if command -v ucode >/dev/null 2>&1; then
	if python3 - "$RIG/lib/zgz-xray-outbound" "$WORK" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

tool, directory = sys.argv[1:]
directory = Path(directory)
base = {
    'api': {'tag': 'api', 'services': ['RoutingService', 'StatsService']},
    'outbounds': [{'tag': 'proxy', 'protocol': 'vless'}],
    'routing': {'rules': [{'inboundTag': ['lan'], 'outboundTag': 'proxy'}]},
    'dns': {'servers': ['127.0.0.1']},
}

def run(*arguments, input=None):
    return subprocess.run(['ucode', tool, *map(str, arguments)], text=True,
                          input=input, capture_output=True)

def prepare(name, config, suffix):
    path = directory / name
    path.write_text(json.dumps(config))
    result = run('prepare', path, suffix)
    result.check_returncode()
    path.write_text(result.stdout)
    return path

current = prepare('live-current.json', base, 'aa')
managed = json.loads(current.read_text())
assert managed['api']['services'][-1] == 'HandlerService'
assert managed['outbounds'][0]['tag'] == 'proxy'
assert managed['routing']['rules'][1] == base['routing']['rules'][0]
assert managed['dns'] == base['dns']
for protocol in ('vless', 'vmess', 'trojan', 'shadowsocks', 'wireguard', 'http', 'socks'):
    next_config = dict(base, outbounds=[{'tag': 'proxy', 'protocol': protocol}])
    target = prepare('live-next.json', next_config, 'bb')
    plan = run('plan', current, target)
    plan.check_returncode()
    assert json.loads(plan.stdout) == {'outbounds': [{'tag': 'zirgozar-exit-bb', 'protocol': protocol}]}

    switch_plan = run('switch-plan', current, target)
    switch_plan.check_returncode()
    old_tag, new_tag, payload = switch_plan.stdout.splitlines()
    assert (old_tag, new_tag) == ('zirgozar-exit-aa', 'zirgozar-exit-bb')
    assert json.loads(payload) == json.loads(plan.stdout)

changed_dns = prepare('live-dns.json', dict(base, dns={'servers': ['127.0.0.2']}), 'cc')
assert run('plan', current, changed_dns).returncode == 2
known = json.dumps({'outbounds': managed['outbounds']})
assert run('cached', 'zirgozar-exit-aa', 'zirgozar-exit-aa', input=known).stdout == 'yes'
assert run('cached', 'zirgozar-exit-aa', 'zirgozar-exit-bb', input=known).stdout == 'no'
PY
	then ok 'Xray live plan changes only the outbound across protocols'
	else bad 'Xray live outbound plan'; fi

	if (
		set -e
		. "$ZGZ_LIB/zgz-common.sh"
		pin=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
		printf '%s\n' "hysteria2://fixture@192.0.2.1:34098?insecure=1&pinSHA256=$pin&obfs=salamander&obfs-password=fixture%40%23%25%24%40pw&upmbps=25#Native-HY2" |
			awk -f "$ZGZ_LIB/zgz-parse" > "$ZGZ_CANDIDATES"
		: > "$ZGZ_RUN/alive.tsv"
		"$ZGZ_LIB/zgz-probe" pick "$(cut -f1 "$ZGZ_CANDIDATES")" >/dev/null
		cat > "$RIG/core/native-xray" <<'CORE'
#!/bin/sh
case "$1" in version) echo 'Xray 26.12.22' ;; run) exit 0 ;; *) exit 1 ;; esac
CORE
		cp "$RIG/core/native-xray" "$RIG/core/xray-patterniha"
		printf '#!/bin/sh\necho "sing-box version 1.15.0"\n' > "$RIG/core/sing-box"
		chmod +x "$RIG/core/native-xray" "$RIG/core/xray-patterniha" "$RIG/core/sing-box"
		rig_set core_xray "$RIG/core/native-xray"
		rig_set preproxy_enabled 0
		for engine in xray xray-patterniha; do
			rig_set core_engine "$engine"
			[ "$(wanted_engine)" = xray ] || exit 1
			if bridge_wanted xray; then exit 1; fi
			core_config xray nogeo > "$WORK/native-hy2.json" || exit 1
			expected="$RIG/core/native-xray"
			[ "$engine" != xray-patterniha ] || expected="$RIG/core/xray-patterniha"
			[ "$(find_xray "$WORK/native-hy2.json")" = "$expected" ] || exit 1
		done
		core_config singbox nogeo > "$WORK/singbox-hy2.json" || exit 1
		python3 - "$WORK/native-hy2.json" "$WORK/singbox-hy2.json" "$pin" <<'PY' || exit 1
import json
from pathlib import Path
import sys

xray, singbox, pin = sys.argv[1:]
proxy = next(o for o in json.loads(Path(xray).read_text())['outbounds'] if o['tag'] == 'proxy')
assert proxy['protocol'] == 'hysteria'
assert proxy['settings'] == {'version': 2, 'address': '192.0.2.1', 'port': 34098}
stream = proxy['streamSettings']
assert stream['hysteriaSettings'] == {'version': 2, 'auth': 'fixture'}
assert stream['tlsSettings']['pinnedPeerCertSha256'] == pin
assert 'allowInsecure' not in stream['tlsSettings'] and stream['sockopt']['mark'] == 255
assert stream['finalmask']['udp'] == [{'type': 'salamander', 'settings': {'password': 'fixture@#%$@pw'}}]
assert stream['finalmask']['quicParams']['brutalUp'] == '25mbps'
proxy = next(o for o in json.loads(Path(singbox).read_text())['outbounds'] if o['tag'] == 'proxy')
assert proxy['type'] == 'hysteria2' and proxy['up_mbps'] == 25
assert proxy['obfs'] == {'type': 'salamander', 'password': 'fixture@#%$@pw'}
PY
		rig_set hysteria_hop_interval 20-40
		for link in \
			"hysteria2://fixture@[2001:db8::1]:4000,4002-4004/?obfs=salamander&obfs-password=fixture&pinSHA256=$pin#Hop" \
			"hysteria2+realm://token@rdv.example/rendezvous?auth=fixture&pinSHA256=$pin&stun=stun.example:3478&stun=%5B2001:db8::2%5D:3478&obfs=gecko&obfs-password=fixture#Realm"; do
			printf '%s\n' "$link" | awk -f "$ZGZ_LIB/zgz-parse" > "$ZGZ_CANDIDATES"
			"$ZGZ_LIB/zgz-probe" pick "$(cut -f1 "$ZGZ_CANDIDATES")" >/dev/null
			[ "$(wanted_engine)" = xray ] || exit 1
			if bridge_wanted xray; then exit 1; fi
			core_config xray nogeo > "$WORK/hy2-${link##*#}.json" || exit 1
		done
		python3 - "$WORK/hy2-Hop.json" "$WORK/hy2-Realm.json" "$pin" <<'PY' || exit 1
import json
from pathlib import Path
import sys

hop, realm, pin = sys.argv[1:]
def native(file):
    config = json.loads(Path(file).read_text())
    proxy = next(o for o in config['outbounds'] if o['tag'] == 'proxy')
    assert proxy['protocol'] == 'hysteria'
    stream = proxy['streamSettings']
    assert stream['tlsSettings']['pinnedPeerCertSha256'] == pin
    return config, proxy['settings'], stream['finalmask']['udp']

_, settings, masks = native(hop)
assert settings['address'] == '2001:db8::1' and settings['port'] == 4000
assert masks == [
    {'type': 'salamander', 'settings': {'password': 'fixture'}},
    {'type': 'udphop', 'settings': {'mode': 'intervallocal,intervalremote',
                                   'remotePorts': '4000,4002-4004', 'interval': '20-40'}}]

config, settings, masks = native(realm)
assert settings['address'] == 'rdv.example'
assert masks == [
    {'type': 'salamander', 'settings': {'password': 'fixture', 'packetSize': '512-1200'}},
    {'type': 'realm', 'settings': {'url': 'realm://token@rdv.example:443/rendezvous',
                                   'stunServers': ['stun.example:3478', '[2001:db8::2]:3478']}}]
assert any('full:stun.example' in s.get('domains', []) for s in config['dns']['servers'] if isinstance(s, dict))
PY
		printf '%s\n' '{"type":"hysteria2","server":"192.0.2.1","port":443,"password":"fixture","ports":"4000-70000"}' > "$ZGZ_ETC/bridge.json"
		! selected_xray_hysteria2 >/dev/null || exit 1
		printf '%s\n' '{"type":"hysteria2","server":"192.0.2.1","port":443,"password":"fixture","insecure":true,"pin":"invalid"}' > "$ZGZ_ETC/bridge.json"
		! selected_xray_hysteria2 >/dev/null || exit 1
		[ "$(wanted_engine)" = singbox ] || exit 1
	); then ok 'Hysteria2 selects either Xray natively and preserves TLS, Salamander and the sing-box path'
	else bad 'native Hysteria2 selection or rendering'; fi
fi
rig_report
