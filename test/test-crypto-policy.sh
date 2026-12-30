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
rig_seed_legacy_digest "$digest" 1 && legacy_allowed "$payload" && ok 'explicit individual approval works' || bad 'individual approval failed'
rig_set crypto_policy strict
if legacy_allowed "$payload"; then bad 'strict honored an old approval'; else ok 'strict ignores remembered approvals'; fi
if command -v legacy_approve >/dev/null 2>&1; then bad 'an approval writer is still available'; else ok 'the backend no longer writes approvals'; fi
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
eval "$(sed -n '/^reload_service() {/,/^}/p; /^reload_settings() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zirgozar.init")"
rig_set enabled 1
STARTED_FLAG="$ZGZ_RUN/instance-opened"
touch "$STARTED_FLAG"
restart() { : > "$RIG/policy-restarted"; }
reload_service
[ -f "$RIG/policy-restarted" ] && ok 'revocation restarts old instances before validating replacement settings' || bad 'revocation left old instances running'
# The two isolated Aether helpers must use the same narrow loopback adapter
# shape as a live selection, while retaining exact original-payload consent.
rig_set crypto_policy review
rig_set bridge_port 24923
original='{"type":"aether","id":"fixture","protocol":"masque","endpoint":"192.0.2.1:443","psiphon":"chain"}'
printf '%s\n' "$original" > "$ZGZ_ETC/bridge.json"
printf '%s\n' '{"protocol":"socks","settings":{"address":"127.0.0.1","port":24923},"streamSettings":{"network":"tcp"}}' > "$ZGZ_BEST"
if crypto_selected_allowed; then bad 'unapproved Aether scan accepted'; else ok 'unapproved Aether scan denied'; fi
rig_seed_legacy_digest "$(legacy_digest "$(legacy_reason "$original")" "$original")" 1 || exit 1
crypto_selected_allowed && ok 'approved original with generated scan adapter accepted' || bad 'approved scan blocked'
derived='{"type":"aether","id":"fixture","protocol":"masque","endpoint":"","psiphon":"off"}'
if legacy_allowed "$derived"; then bad 'derived scan payload inherited approval'; else ok 'scan derivative is not granted persistent consent'; fi
printf '%s\n' "$derived" > "$ZGZ_ETC/bridge.json"
if crypto_selected_allowed; then bad 'unapproved scan derivative used for config generation'; else ok 'config generation still requires exact original consent'; fi
printf '%s\n' "$original" > "$ZGZ_ETC/bridge.json"
printf '%s\n' '{"protocol":"socks","settings":{"address":"127.0.0.1","port":24924},"streamSettings":{"network":"tcp"}}' > "$ZGZ_BEST"
if crypto_selected_allowed; then bad 'wrong adapter port accepted'; else ok 'wrong adapter port rejected'; fi
printf '%s\n' '{"protocol":"socks","settings":{"address":"127.0.0.1","port":24923}}' > "$ZGZ_BEST"
if crypto_selected_allowed; then bad 'incomplete adapter accepted'; else ok 'incomplete adapter rejected'; fi
rig_set bridge_port 24920
printf '%s\n' '{"protocol":"socks","settings":{"address":"127.0.0.1","port":24920},"streamSettings":{"network":"tcp"}}' > "$ZGZ_BEST"
crypto_selected_allowed && ok 'approved original with generated URL-test adapter accepted' || bad 'approved URL-test blocked'
rig_set crypto_policy strict
if crypto_selected_allowed; then bad 'strict accepted Aether scan'; else ok 'strict denies unreviewed Aether'; fi
rig_set crypto_policy compatibility
crypto_selected_allowed && ok 'compatibility still works for Aether' || bad 'compatibility failed'
rig_set crypto_policy invalid
check "$(crypto_policy)" strict 'unknown policies fail closed'

# Check the production wrapper, including policy revocation in a fresh call.
mkdir -p "$RIG/importer"
cat > "$RIG/importer/zgz-amnezia" <<'SH'
#!/bin/sh
printf '%s\n' "$@" > "$IMPORTER_ARGS"
SH
chmod +x "$RIG/importer/zgz-amnezia"
ZGZ_AMNEZIA_BIN="$RIG/importer/zgz-amnezia"
IMPORTER_ARGS="$RIG/importer/args"
export ZGZ_AMNEZIA_BIN IMPORTER_ARGS
for policy in review strict compatibility invalid; do
 rig_set crypto_policy "$policy"
 amnezia_resolve -offline </dev/null
 count="$(grep -c '^-allow-provider-envelope$' "$IMPORTER_ARGS" || true)"
 case "$policy" in
  compatibility) check "$count" 1 'explicit compatibility enables provider envelope' ;;
  *) check "$count" 0 "$policy does not enable provider envelope" ;;
 esac
done
rig_set crypto_policy review
amnezia_resolve -offline </dev/null
check "$(grep -c '^-allow-provider-envelope$' "$IMPORTER_ARGS" || true)" 0 'revoking compatibility removes provider envelope permission'

rig_report
