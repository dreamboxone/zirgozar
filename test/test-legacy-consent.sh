#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
for entry in 'pptp://u:p@192.0.2.1' 'sstp://u:p@192.0.2.1' 'l2tp://u:p@192.0.2.1?ipsec=0'; do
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
# VMess requires consent even with AEAD.
for aid in 0 64; do
 payload="$(printf '{"protocol":"vmess","settings":{"address":"192.0.2.1","port":443,"id":"11111111-1111-4111-8111-111111111111","alterId":%s,"security":"auto"}}' "$aid")"
 reason="$(legacy_reason "$payload")"
 case "$reason" in
  *MD5*) ok "VMess alterId=$aid identified" ;;
  *) bad "VMess warning missing" ;;
 esac
 if legacy_allowed "$payload"; then
  bad "VMess accepted without consent"
 else
  ok "VMess blocked without consent"
 fi
 digest="$(legacy_digest "$reason" "$payload")"
 if legacy_approve "$payload" "$digest" 1 && legacy_allowed "$payload"; then
  ok "VMess explicit approval works"
 else
  bad "VMess approval failed"
 fi
 changed="$(printf '%s' "$payload" | sed 's/192\.0\.2\.1/192.0.2.2/g')"
 if legacy_allowed "$changed"; then
  bad "Changed VMess inherited consent"
 else
  ok "Changed VMess requires new consent"
 fi
done


# IKEv2 password authentication consent.
rm -rf "$ZGZ_LEGACY_ETC" "$ZGZ_LEGACY_RUN"

payload="$(printf 'ikev2://u:p@192.0.2.1:500\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"

[ -n "$payload" ] || { bad 'IKEv2 fixture failed'; exit 1; }

reason="$(legacy_reason "$payload")"

case "$reason" in
 *MD4*) ok 'IKEv2 legacy authentication identified' ;;
 *) bad 'IKEv2 warning missing' ;;
esac

if legacy_allowed "$payload"; then
 bad 'IKEv2 accepted without consent'
else
 ok 'IKEv2 blocked without consent'
fi

digest="$(legacy_digest "$reason" "$payload")"

legacy_approve "$payload" "$digest" 1 &&
legacy_allowed "$payload" &&
ok 'IKEv2 explicit approval works' ||
bad 'IKEv2 approval failed'

changed="$(printf '%s' "$payload" | sed 's/192\.0\.2\.1/192.0.2.2/g')"

if legacy_allowed "$changed"; then
 bad 'Changed IKEv2 inherited consent'
else
 ok 'Changed IKEv2 requires new consent'
fi

payload="$(printf 'ikev2://192.0.2.1:500?psk=fixture-key\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"

[ -n "$payload" ] || { bad 'IKEv2 PSK fixture failed'; exit 1; }

legacy_allowed "$payload" &&
ok 'IKEv2 PSK unaffected by EAP policy' ||
bad 'IKEv2 PSK incorrectly blocked'



# TLS security consent regression.

for payload in \
 '{"type":"hysteria2","insecure":true}' \
 '{"type":"tuic","insecure":true}' \
 '{"type":"anytls","insecure":true}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"allowInsecure":true}}}' \
 '{"type":"native","native":{"tls":{"insecure":true}}}' \
 '{"type":"hysteria2","tls_options":{"min_version":"1.0"}}' \
 '{"type":"hysteria2","tls_options":{"min_version":"1.1"}}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"minVersion":"1.0"}}}' \
 '{"sbNative":{"outbounds":[{"tls":{"insecure":true}}]}}' \
 '{"skip-cert-verify":true}'; do

    reason="$(legacy_reason "$payload")"

    case "$reason" in
        TLS*) ok 'Unsafe TLS configuration identified' ;;
        *) bad 'Unsafe TLS configuration not identified' ;;
    esac

    if legacy_allowed "$payload"; then
        bad 'Unsafe TLS accepted without consent'
    else
        ok 'Unsafe TLS blocked without consent'
    fi
done

for payload in \
 '{"type":"hysteria2","insecure":false}' \
 '{"type":"hysteria2","tls_options":{"min_version":"1.2"}}' \
 '{"type":"hysteria2","tls_options":{"min_version":"1.3"}}' \
 '{"protocol":"vless","streamSettings":{"tlsSettings":{"minVersion":"1.2"}}}' \
 '{"type":"wireguard"}'; do

    legacy_allowed "$payload" &&
        ok 'Modern secure configuration allowed' ||
        bad 'Modern secure configuration incorrectly blocked'
done

# Explicit consent and configuration changes.
payload='{"type":"hysteria2","server":"192.0.2.1","insecure":true}'
reason="$(legacy_reason "$payload")"
digest="$(legacy_digest "$reason" "$payload")"

legacy_approve "$payload" "$digest" 1 &&
legacy_allowed "$payload" &&
ok 'Explicit TLS consent works' ||
bad 'Explicit TLS consent failed'

changed="$(printf '%s' "$payload" | sed 's/192\.0\.2\.1/192.0.2.2/g')"

if legacy_allowed "$changed"; then
    bad 'Changed TLS configuration inherited consent'
else
    ok 'Changed TLS configuration requires new consent'
fi

# JSON-encoded nested outbound.
payload='{"streamSettings":{"tlsSettings":{"echOutbound":"{\"tls\":{\"insecure\":true}}"}}}'

if legacy_allowed "$payload"; then
    bad 'Nested JSON TLS configuration bypassed consent'
else
    ok 'Nested JSON TLS configuration blocked'
fi


rig_report
