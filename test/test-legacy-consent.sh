#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
. "$(dirname "$0")/rig.sh"
rig_setup
rig_set crypto_policy review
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
 'setenv opt tls-version-min 1.0' '"tls-cert-profile" "legacy"' '--allow-compression asym' 'compress lz4' \
 'tls-cipher ECDHE-RSA-AES128-GCM-SHA256:@SECLEVEL=0' 'tls-ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_128_CCM_8_SHA256'; do
 payload="$(printf 'client\nremote 192.0.2.1 1194\n%s\n' "$config" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
 if legacy_allowed "$payload"; then bad 'legacy OpenVPN option allowed'; else ok 'legacy OpenVPN option blocked'; fi
done
payload="$(printf 'client\nremote 192.0.2.1 1194\ntls-cipher ECDHE-RSA-AES128-GCM-SHA256\ntls-ciphersuites TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256\n' |
 LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
reason="$(printf '%s\n' "$payload" | LC_ALL=C awk -v LEGACY_CHECK=1 -f "$ZGZ_LIB/zgz-parse")"
check "$reason" '' 'explicit modern OpenVPN TLS suites permit secure defaults'
payload="$(printf 'client\nremote 192.0.2.1 1194\ndata-ciphers AES-256-GCM\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
if legacy_allowed "$payload"; then bad 'OpenVPN certificate strengths bypass review'; else ok 'delegated OpenVPN certificate policy requires review'; fi
payload="$(printf 'l2tp+ipsec://u:p@192.0.2.1?psk=fixture\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
if legacy_allowed "$payload"; then bad 'IPsec bypasses cryptography review'; else ok 'IPsec requires review'; fi
payload="$(printf 'ikev2://192.0.2.1?psk=test-only-shared-key\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
if legacy_allowed "$payload"; then bad 'IKEv2 PSK bypasses cryptography review'; else ok 'IKEv2 PSK requires review'; fi
payload="$(printf 'ikev2://u:p@192.0.2.1\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
printf '%s\n' "$payload" > "$ZGZ_ETC/bridge.json"
if "$ZGZ_LIB/zgz-ikev2" run >"$RIG/ikev2.log" 2>&1; then
 bad 'direct IKEv2 startup bypassed consent'
elif grep -q '^The router rejected this configuration' "$RIG/ikev2.log"; then
 ok 'direct IKEv2 startup checks consent before dependencies'
else
 bad 'direct IKEv2 startup did not reject missing consent'
fi
check "$(printf '%s\n' "$payload" | "$ZGZ_LIB/zgz-ikev2" test url 2>/dev/null)" -2 'direct IKEv2 test rejects missing consent'
rig_report
