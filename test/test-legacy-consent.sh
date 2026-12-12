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
generated="$(printf '%s\n' "$payload" | LC_ALL=C awk -v OVPNCONF=1 -f "$ZGZ_LIB/zgz-parse")"
printf '%s\n' "$generated" | grep -qx 'tls-groups x25519:secp256r1:x448:secp521r1:secp384r1' &&
	ok 'OpenVPN supplies strong TLS groups by default' || bad 'missing OpenVPN TLS groups'
for option in 'tls-groups X25519:secp192r1' '"ecdh-curve" "secp192r1"'; do
	payload="$(printf 'client\nremote 192.0.2.1 1194\n%s\n' "$option" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
	if legacy_allowed "$payload"; then bad 'weak OpenVPN group allowed by default'; else ok 'weak OpenVPN group requires approval'; fi
	digest="$(legacy_digest "$(legacy_reason "$payload")" "$payload")"
	legacy_approve "$payload" "$digest" 1 && legacy_allowed "$payload" && ok 'existing weak group can be approved' || bad 'legacy compatibility lost'
	rig_set block_legacy_crypto 1
	if legacy_allowed "$payload"; then bad 'strict policy allowed weak OpenVPN group'; else ok 'strict policy blocks weak OpenVPN group'; fi
	rig_set block_legacy_crypto 0
done
payload="$(printf 'client\nremote 192.0.2.1 1194\ntls-groups secp384r1:secp256r1\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
generated="$(printf '%s\n' "$payload" | LC_ALL=C awk -v OVPNCONF=1 -f "$ZGZ_LIB/zgz-parse")"
check "$(printf '%s\n' "$generated" | grep '^tls-groups ')" 'tls-groups secp384r1:secp256r1' 'OpenVPN preserves an explicit strong group list'
payload="$(printf 'l2tp+ipsec://u:p@192.0.2.1?psk=test-only-shared-key\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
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
for prefix in 'ikev2://192.0.2.1' 'l2tp+ipsec://u:p@192.0.2.1'; do
	short="$(printf '%s?psk=1234567890123\n' "$prefix" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
	minimum="$(printf '%s?psk=12345678901234\n' "$prefix" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
	[ -n "$short" ] && [ -n "$minimum" ] || { bad 'IPsec boundary fixture failed to parse'; continue; }
	reason="$(legacy_reason "$short")"
	check "$reason" 'The IPsec pre-shared key is shorter than 14 bytes.' '13-byte IPsec key requires consent'
	digest="$(legacy_digest "$reason" "$short")"
	rig_set block_legacy_crypto 1
	for remember in 0 1; do
		if legacy_approve "$short" "$digest" "$remember"; then bad 'blocked approval saved'; else ok 'strict policy refuses new approval'; fi
	done
	legacy_allowed "$minimum" && ok '14-byte IPsec key meets length floor' || bad 'minimum length rejected'
	rig_set block_legacy_crypto 0
	if legacy_allowed "$short"; then bad 'blocked approval survived policy change'; else ok 'no latent consent'; fi
done
for payload in \
	'{"protocol":"vmess"}' \
	'{"type":"xray-profile","config":{"outbounds":[{"protocol":"vmess"}]}}' \
	'{"protocol":"trojan","streamSettings":{"tlsSettings":{"minVersion":"1.0"}}}' \
	'{"type":"tuic","native":{"tls":{"insecure":true}}}' \
	'{"protocol":"shadowsocks","settings":{"servers":[{"method":"rc4-md5"}]}}' \
	'{"type":"ssrust","method":"none"}' \
	'{"type":"ikev2","psk":"short-key"}' \
	'{"type":"l2tp","ipsec":true,"psk":"short-key"}'; do
	if legacy_allowed "$payload"; then bad 'legacy crypto allowed by default'; else ok 'legacy crypto needs approval'; fi
	reason="$(legacy_reason "$payload")"
	digest="$(legacy_digest "$reason" "$payload")"
	legacy_approve "$payload" "$digest" 1 && legacy_allowed "$payload" && ok 'compatibility approval works' || bad 'approval failed'
	rig_set block_legacy_crypto 1
	if legacy_allowed "$payload"; then bad 'strict setting accepted prior approval'; else ok 'strict setting overrides approval'; fi
	rig_set block_legacy_crypto 0
done
legacy_allowed '{"protocol":"trojan","streamSettings":{"tlsSettings":{"minVersion":"1.2","allowInsecure":false}}}' &&
	ok 'normal TLS allowed' || bad 'normal TLS blocked'
for method in aes-128-gcm aes-256-gcm chacha20-ietf-poly1305; do
	credential="$(printf '%s' "$method:example-password" | base64 | tr -d '\n')"
	for engine in 0 1; do
		row="$(printf '#!zgz-x.ssrust=%s\nss://%s@192.0.2.1:8388#PlainSSID\n' "$engine" "$credential" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse")"
		expected=shadowsocks
		[ "$engine" = 0 ] || expected=ssrust
		check "$(printf '%s\n' "$row" | cut -f3)" "$expected" 'plain Shadowsocks uses the selected core'
		payload="$(printf '%s\n' "$row" | cut -f6-)"
		for block in 0 1; do
			rig_set block_legacy_crypto "$block"
			if [ -n "$payload" ] && legacy_allowed "$payload"; then
				ok 'plain AEAD Shadowsocks needs no approval'
			else
				bad 'plain AEAD Shadowsocks unexpectedly blocked'
			fi
		done
	done
done
rig_set block_legacy_crypto 0
vmess="$(printf '%s' 'auto:11111111-2222-3333-4444-555555555555@192.0.2.3:443' | base64 | tr -d '\n')"
rig_set pre.link "vmess://$vmess?tls=1"
payload="$(node_records pre 1 | cut -f6-)"
[ -n "$payload" ] || { bad 'VMess fixture failed to parse'; rig_report; exit 1; }
if chain_outbound pre >/dev/null; then bad 'VMess pre-proxy bypassed consent'; else ok 'VMess pre-proxy needs approval'; fi
legacy_approve "$payload" "$(legacy_digest "$(legacy_reason "$payload")" "$payload")" 1 &&
	chain_outbound pre >/dev/null && ok 'approved VMess pre-proxy is usable' || bad 'approved VMess pre-proxy failed'
unseen='{"type":"ssrust","method":"rc4-md5","server":"192.0.2.19"}'
if legacy_allowed "$unseen"; then bad 'unexpected global default'; else ok 'router approval is opt-in'; fi
legacy_approve_router && legacy_allowed "$unseen" && ok 'router consent covers new nodes' || bad 'router approval failed'
if ( . "$ZGZ_LIB/zgz-common.sh"; legacy_allowed '{"protocol":"vmess","tag":"new"}' ); then
	ok 'fresh process reads router consent'
else
	bad 'router approval did not persist'
fi
ZGZ_AMNEZIA_BIN="$RIG/args"
printf '%s\n' '#!/bin/sh' 'echo "${3:-disabled}"' > "$ZGZ_AMNEZIA_BIN"
chmod +x "$ZGZ_AMNEZIA_BIN"
check "$(amnezia_resolve)" '-allow-provider-crypto' 'router approval covers provider provisioning'
rig_set block_legacy_crypto 1
if legacy_allowed "$unseen" || legacy_approve_router; then bad 'strict policy bypassed'; else ok 'strict policy overrides router consent'; fi
check "$(amnezia_resolve)" 'disabled' 'strict policy blocks provider provisioning'
rig_set block_legacy_crypto 0
rm -rf "$ZGZ_LEGACY_ETC" "$ZGZ_LEGACY_RUN"
if legacy_allowed "$unseen"; then bad 'router consent survived revocation'; else ok 'revocation removes router consent'; fi
check "$(amnezia_resolve)" 'disabled' 'revocation restores default provider policy'
rig_report
