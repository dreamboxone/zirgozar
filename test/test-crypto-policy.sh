#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
# Remove the fixture compatibility setting to exercise the shipped default.
: > "$ZGZ_TEST_UCI"
check "$(crypto_policy)" review 'unset policy uses per-configuration review'
legacy_allowed '{"protocol":"freedom"}' && ok 'direct routing without optional settings makes no cryptographic claim' || bad 'valid direct routing blocked'
private=AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=
public=AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=
wg="{\"protocol\":\"wireguard\",\"settings\":{\"secretKey\":\"$private\",\"address\":[\"10.7.0.2/32\"],\"peers\":[{\"publicKey\":\"$public\",\"endpoint\":\"192.0.2.1:51820\"}]}}"
legacy_allowed "$wg" && ok 'fixed-size WireGuard keys pass default review' || bad 'valid WireGuard blocked'
for proto in vmess vless trojan shadowsocks socks http; do
 payload="{\"protocol\":\"$proto\",\"settings\":{}}"
 if legacy_allowed "$payload"; then bad "$proto bypassed review"; else ok "$proto requires explicit approval"; fi
done
for payload in \
 "$(printf '%s' "$wg" | sed "s/$private/short/")" \
 "$(printf '%s' "$wg" | sed "s/$public/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=/")" \
 "$(printf '%s' "$wg" | sed 's/"settings":{/"settings":{"cipher":"rc4",/')" \
 "$(printf '%s' "$wg" | sed 's/"peers":/"secretKey":"short","peers":/')"; do
 if legacy_allowed "$payload"; then bad 'invalid or extended WireGuard bypassed review'; else ok 'unverified WireGuard requires review'; fi
done
payload='{"protocol":"vmess","settings":{}}'
reason="$(legacy_reason "$payload")"
digest="$(legacy_digest "$reason" "$payload")"
legacy_approve "$payload" "$digest" 1 && legacy_allowed "$payload" && ok 'explicit individual approval works' || bad 'individual approval failed'
rig_set crypto_policy strict
if legacy_allowed "$payload"; then bad 'strict honored an old approval'; else ok 'strict ignores remembered approvals'; fi
if legacy_approve "$payload" "$digest" 1; then bad 'strict accepted a new exception'; else ok 'strict rejects new exceptions'; fi
legacy_allowed "$wg" && ok 'strict still permits WireGuard' || bad 'strict blocked WireGuard'
printf '%s\n' "$payload" > "$ZGZ_BEST"
printf 'protocol=balancing\n' > "$ZGZ_BEST_META"
if crypto_selected_allowed; then bad 'cached native node bypassed strict'; else ok 'cached native node is checked independently of metadata'; fi
rig_set unsafe.record "$(printf 'unsafe\tunsafe\tvmess\t192.0.2.1\t443\t%s' "$payload")"
if chain_outbound unsafe; then bad 'chain bypassed strict'; else ok 'chain member is checked before decoration'; fi
if printf 'unsafe\tunsafe\tvmess\t192.0.2.1\t443\t%s\n' "$payload" | "$ZGZ_LIB/zgz-balancing" prepare 1; then
 bad 'balancing bypassed strict'
else ok 'balancing member cannot bypass strict'; fi
rig_set crypto_policy compatibility
legacy_allowed "$payload" && ok 'global acceptance permits compatibility profiles' || bad 'global acceptance failed'
rm -rf "$ZGZ_LEGACY_ETC" "$ZGZ_LEGACY_RUN"
export CRYPTO_TEST_PAYLOAD="$payload"
if sh -c '. "$ZGZ_LIB/zgz-common.sh"; legacy_allowed "$CRYPTO_TEST_PAYLOAD"'; then
 ok 'global acceptance survives a fresh process without runtime approvals'
else bad 'global acceptance did not persist'; fi
rig_set crypto_policy strict
if legacy_allowed "$payload"; then bad 'turning off compatibility retained global acceptance'; else ok 'strict revokes the global exception immediately'; fi
eval "$(sed -n '/^reload_service() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zirgozar.init")"
rig_set enabled 1
STARTED_FLAG="$ZGZ_RUN/instance-opened"
touch "$STARTED_FLAG"
restart() { : > "$RIG/policy-restarted"; }
reload_service
[ -f "$RIG/policy-restarted" ] && ok 'revocation restarts old instances before validating replacement settings' || bad 'revocation left old instances running'
rig_set crypto_policy invalid
check "$(crypto_policy)" strict 'unknown policies fail closed'
rig_report
