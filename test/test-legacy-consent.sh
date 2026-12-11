#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
ssr="$(printf '192.0.2.1:8388:origin:rc4-md5:plain:cA==' | base64 | tr -d '\n')"
for entry in 'pptp://u:p@192.0.2.1' 'sstp://u:p@192.0.2.1' 'l2tp://u:p@192.0.2.1?ipsec=0' \
 'ikev2://u:p@192.0.2.1' "ssr://$ssr"; do
 payload="$(printf '%s\n' "$entry" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
 [ -n "$payload" ] || { bad 'fixture failed to parse'; continue; }
 reason="$(legacy_reason "$payload")"
 [ -n "$reason" ] && ok 'legacy transport identified' || bad 'missing warning'
 if legacy_allowed "$payload"; then bad 'legacy accepted without consent'; else ok 'blocked by default'; fi
 digest="$(legacy_digest "$reason" "$payload")"
 if legacy_approve "$payload" "$digest" 1 && legacy_allowed "$payload"; then ok 'remember exact configuration'; else bad 'approval failed'; fi
 changed="$(printf '%s' "$payload" | sed 's/192\.0\.2\.1/192.0.2.2/g')"
 if legacy_allowed "$changed"; then bad 'changed configuration inherited approval'; else ok 'changed configuration requires new consent'; fi
 if legacy_approve "$changed" "$digest" 1; then bad 'stale digest accepted'; else ok 'stale digest refused'; fi
done
rm -rf "$ZGZ_LEGACY_ETC" "$ZGZ_LEGACY_RUN"
payload="$(printf 'l2tp://u:p@192.0.2.1?ipsec=0\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
digest="$(legacy_digest "$(legacy_reason "$payload")" "$payload")"
legacy_approve "$payload" "$digest" 0 && legacy_allowed "$payload" && ok 'temporary approval works' || bad 'temporary approval failed'
[ ! -e "$ZGZ_LEGACY_ETC/$digest" ] && ok 'temporary approval does not persist' || bad 'temporary approval persisted'
rm -rf "$ZGZ_LEGACY_RUN"
if legacy_allowed "$payload"; then bad 'cleared approval still works'; else ok 'revocation blocks later use'; fi
rig_set a1.link 'l2tp://u:p@192.0.2.1?ipsec=0'
if "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1; then bad 'manual selection bypassed consent'; else ok 'manual selection blocked'; fi
row="$(node_records a1 1)"
if printf '%s\n' "$row" | "$ZGZ_LIB/zgz-balancing" prepare 1 >/dev/null 2>&1; then bad 'balancing bypassed consent'; else ok 'balancing blocked'; fi
if printf '%s\n' "$row" | "$ZGZ_LIB/zgz-acl-tunnel" prepare 1 >/dev/null 2>&1; then bad 'ACL bypassed consent'; else ok 'ACL blocked'; fi
"$ZGZ_LIB/zgz-test" url a1
check "$(cat "$ZGZ_RUN/tests/a1.url")" -2 'test cannot authenticate without consent'
for config in 'cipher BF-CBC' 'auth MD5' 'tls-version-min 1.0' 'data-ciphers AES-256-GCM:DES-CBC' \
 'setenv opt tls-version-min 1.0' '"tls-cert-profile" "legacy"' '--allow-compression asym' 'compress lz4'; do
 payload="$(printf 'client\nremote 192.0.2.1 1194\n%s\n' "$config" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
 if legacy_allowed "$payload"; then bad 'legacy OpenVPN option allowed'; else ok 'legacy OpenVPN option blocked'; fi
done
payload="$(printf 'client\nremote 192.0.2.1 1194\ndata-ciphers AES-256-GCM\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
legacy_allowed "$payload" && ok 'normal modern OpenVPN profile allowed' || bad 'modern profile blocked'
payload="$(printf 'l2tp+ipsec://u:p@192.0.2.1?psk=fixture\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
legacy_allowed "$payload" && ok 'L2TP with IPsec unaffected by this policy' || bad 'IPsec blocked'
payload="$(printf 'ikev2://192.0.2.1?psk=test-only-shared-key\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
[ -n "$payload" ] && legacy_allowed "$payload" && ok 'IKEv2 PSK does not use password authentication' || bad 'IKEv2 PSK blocked'
payload="$(printf 'ikev2://u:p@192.0.2.1\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
printf '%s\n' "$payload" > "$ZGZ_ETC/bridge.json"
if "$ZGZ_LIB/zgz-ikev2" run >"$RIG/ikev2.log" 2>&1; then
 bad 'direct IKEv2 startup bypassed consent'
elif grep -q '^Security consent required\.' "$RIG/ikev2.log"; then
 ok 'direct IKEv2 startup checks consent before dependencies'
else
 bad 'direct IKEv2 startup did not reject missing consent'
fi
check "$(printf '%s\n' "$payload" | "$ZGZ_LIB/zgz-ikev2" test url 2>/dev/null)" -2 'direct IKEv2 test rejects missing consent'
for payload in '{"protocol":"shadowsocks","settings":{"method":"rc4-md5"}}' \
 '{"protocol":"shadowsocks","settings":{"servers":[{"method":"aes-128-gcm"},{"method":"none"}]}}' \
 '{"type":"ssplugin","method":"des-cfb"}' '{"type":"ssrust","method":"plain"}'; do
 if legacy_allowed "$payload"; then bad 'weak Shadowsocks mode allowed'; else ok 'weak Shadowsocks mode requires approval'; fi
done
legacy_allowed '{"protocol":"shadowsocks","settings":{"method":"aes-128-gcm"}}' &&
 ok 'Shadowsocks AEAD remains available' || bad 'Shadowsocks AEAD was blocked'
payload='{"type":"xray-profile","profile":"{}"}'
if legacy_allowed "$payload"; then bad 'full profile bypassed approval'; else ok 'full profile requires approval'; fi
digest="$(legacy_digest "$(legacy_reason "$payload")" "$payload")"
legacy_approve "$payload" "$digest" 1 && legacy_allowed "$payload" &&
 ok 'full profile is available after approval' || bad 'full profile approval failed'
rig_set crypto_strict 1
if legacy_allowed "$payload"; then bad 'strict mode honored legacy approval'; else ok 'strict mode blocks an approved full profile'; fi
rig_set crypto_strict 0
for payload in '{"protocol":"shadowsocks","settings":{"method":"bf-cfb"}}' \
 '{"protocol":"shadowsocks","settings":{"method":"rc4-md5-6"}}' \
 '{"type":"hysteria2","insecure":true}' \
 '{"type":"anytls","tls_options":{"min_version":"1.0"}}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"minVersion":"1.1"}}}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"cipherSuites":"TLS_RSA_WITH_3DES_EDE_CBC_SHA"}}}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"echOutbound":"{}"}}}'; do
 if legacy_allowed "$payload"; then bad 'unsafe override passed without consent'; else ok 'unsafe override requires consent'; fi
 digest="$(legacy_digest "$(legacy_reason "$payload")" "$payload")"
 legacy_approve "$payload" "$digest" 1 && legacy_allowed "$payload" && ok 'exact override can be approved' || bad 'override approval failed'
 rig_set crypto_strict 1
 if legacy_allowed "$payload"; then bad 'strict mode accepted approved override'; else ok 'strict mode rejected override'; fi
 rig_set crypto_strict 0
done
# Exercise real configuration generation and current-node measurement rather
# than relying exclusively on the node-selection UI.
payload='{"protocol":"shadowsocks","settings":{"address":"192.0.2.1","port":8388,"method":"rc4-md5","password":"fixture"},"streamSettings":{"network":"tcp"}}'
printf '%s\n' "$payload" > "$ZGZ_BEST"
if sh "$ZGZ_LIB/zgz-mkconfig" nogeo >/dev/null 2>&1; then bad 'saved outbound bypassed consent'; else ok 'saved outbound blocked at generation'; fi
check "$("$ZGZ_LIB/zgz-test" current 2>/dev/null)" -2 'current-node measurement checks stored outbound'
# Run the actual source functions with a synthetic native row. Their security
# checks must occur before decoration or preparation of an outbound.
(
 eval "$(sed -n '/^acl_outbound() (/,/^)/p' "$ZGZ_LIB/zgz-mkconfig")"
 eval "$(sed -n '/^shunt_outbound() (/,/^)/p' "$ZGZ_LIB/zgz-mkconfig")"
 eval "$(sed -n '/^balancing_payload() {/,/^}/p' "$ZGZ_LIB/zgz-mkconfig")"
 row="$(printf 'id\tname\tshadowsocks\t192.0.2.1\t8388\t%s\n' "$payload")"
 acl_record() { printf '%s\n' "$row"; }
 warp_in_use() { return 1; }
 rig_set pre.link 'vless://11111111-2222-3333-4444-555555555555@192.0.2.1:443?security=tls'
 if acl_outbound fixture "$row" >/dev/null || shunt_outbound fixture pre >/dev/null ||
    balancing_payload 1 "$row" >/dev/null; then exit 1; fi
) && ok 'native ACL, shunt with pre-proxy and balancing reject unapproved rows' ||
 bad 'a composite native outbound bypassed consent'
# Explicit fixed-width key material and TLS override policy are checked before
# the configuration is handed to either core.
for payload in \
 '{"protocol":"wireguard","settings":{"secretKey":"YWJj","peers":[{"publicKey":"YWJj"}]}}' \
 '{"type":"amneziawg","private_key":"YWJj","public_key":"YWJj"}' \
 '{"type":"ssrust","method":"2022-blake3-aes-128-gcm","password":"YWJj"}' \
 '{"protocol":"vless","streamSettings":{"security":"reality","realitySettings":{"publicKey":"YWJj"}}}' \
 '{"protocol":"shadowsocks","settings":{"method":"aes-128-cfb","password":"fixture"}}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"curvePreferences":["secp192r1"]}}}' \
 '{"type":"trusttunnel","native":{"type":"trusttunnel"}}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"cipherSuites":"TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA"}}}'; do
 if legacy_allowed "$payload"; then bad 'short key or unreviewed override passed'; else ok 'short key or unreviewed override blocked by default'; fi
 digest="$(legacy_digest "$(legacy_reason "$payload")" "$payload")"
 legacy_approve "$payload" "$digest" 0 || bad 'could not record explicit compatibility choice'
 rig_set crypto_strict 1
 if legacy_allowed "$payload"; then bad 'strict mode accepted short key or unreviewed override'; else ok 'strict mode rejects approved short key or unreviewed override'; fi
 rig_set crypto_strict 0
done
key='AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE='
for payload in \
 "{\"protocol\":\"wireguard\",\"settings\":{\"secretKey\":\"$key\",\"peers\":[{\"publicKey\":\"$key\"}]}}" \
 '{"type":"ssrust","method":"2022-blake3-aes-128-gcm","password":"AQEBAQEBAQEBAQEBAQEBAQ=="}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"curvePreferences":["X25519","P-256"],"cipherSuites":"TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384"}}}'; do
 legacy_allowed "$payload" && ok 'known key size or AEAD override remains available' || bad 'known key size or AEAD override rejected'
done
# Strict mode is intentionally narrower than compatibility mode. It is
# opt-in and does not erase the user's stored profiles or remembered choices.
key='AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE='
valid="{\"protocol\":\"wireguard\",\"settings\":{\"secretKey\":\"$key\",\"peers\":[{\"publicKey\":\"$key\"}]}}"
rig_set crypto_strict 1
legacy_allowed "$valid" && ok 'strict native WireGuard remains usable' || bad 'strict mode blocked a reviewed WireGuard record'
for payload in \
 '{"protocol":"vless","settings":{},"streamSettings":{"security":"tls"}}' \
 '{"type":"ikev2","psk":"fixture"}' \
 '{"type":"openvpn"}' \
 '{"type":"amneziawg"}' \
 '{"type":"ssh"}' \
 '{"type":"balancing"}' \
 '{"protocol":"socks","settings":{"address":"127.0.0.1","port":10808}}' \
 "{\"protocol\":\"wireguard\",\"settings\":{\"secretKey\":\"$key\",\"peers\":[{\"publicKey\":\"$key\"},{\"publicKey\":\"YWJj\"}]}}" \
 "{\"protocol\":\"wireguard\",\"settings\":{\"secretKey\":\"$key\",\"secretKey\":\"YWJj\",\"peers\":[{\"publicKey\":\"$key\"}]}}" \
 "{\"protocol\":\"wireguard\",\"protocol\":\"vless\",\"settings\":{\"secretKey\":\"$key\",\"peers\":[{\"publicKey\":\"$key\"}]}}" \
 "{\"protocol\":\"wireguard\",\"settings\":{\"secretKey\":\"$key\",\"peers\":[{\"publicKey\":\"$key\",\"preSharedKey\":\"YWJj\"}]}}" \
 "{\"protocol\":\"wireguard\",\"settings\":{\"secretKey\":\"$key\",\"peers\":[{\"publicKey\":\"$key\"}]},\"streamSettings\":{\"security\":\"tls\"}}"; do
 if legacy_allowed "$payload"; then bad 'strict mode accepted unreviewed transport, field or key'; else ok 'strict mode rejects unreviewed transport, field or key'; fi
done
# A stored helper must not be used by generation or current-node measurement
# even if the primary record is a valid WireGuard outbound.
printf '%s\n' "$valid" > "$ZGZ_BEST"
printf '%s\n' '{"type":"ssh"}' > "$ZGZ_ETC/bridge.json"
if sh "$ZGZ_LIB/zgz-mkconfig" nogeo >/dev/null 2>&1; then bad 'strict generation accepted a stored helper'; else ok 'strict generation rejects a stored helper'; fi
check "$("$ZGZ_LIB/zgz-test" current 2>/dev/null)" -2 'strict measurement rejects a stored helper'
rm -f "$ZGZ_ETC/bridge.json"
rig_set crypto_strict 0
legacy_allowed '{"protocol":"vless","settings":{},"streamSettings":{"security":"tls"}}' &&
 ok 'compatibility mode remains unchanged' || bad 'compatibility mode blocked a normal TLS record'
rig_report
