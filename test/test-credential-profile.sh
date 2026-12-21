#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors

if [ "$(id -u)" != 0 ] || ! command -v ucode >/dev/null 2>&1; then
	echo 'skip - local credential profiles need root and ucode'; exit 0
fi
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
mkdir -m 700 "$ZGZ_ETC/profiles" "$ZGZ_ETC/secrets" "$ZGZ_ETC/secrets/profile-office"
cat > "$ZGZ_ETC/profiles/office.json" <<'JSON'
{"version":1,"profile":{"outbounds":[{"type":"trojan","server":"vpn.example","server_port":443,"password":{"$credential":"password"},"tls":{"enabled":true,"server_name":"vpn.example"}}]}}
JSON
printf '%s\n' '{"password":"first-fixture"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
chmod 600 "$ZGZ_ETC/profiles/office.json" "$ZGZ_ETC/secrets/profile-office/credentials.json"
rig_set n1.link profile+file://office
rig_set node n1
row="$(node_records n1 1)"
check "$(printf '%s' "$row" | cut -f3)" trojan 'local template becomes a real Trojan node record'
chain="$(chain_outbound n1)"
case "$chain" in *first-fixture*) ok 'chain outbound reads the separate credential' ;; *) bad 'chain outbound lost its credential' ;; esac
rig_set n1.record "$row"
check "$(node_records n1 1)" '' 'stored node records cannot bypass template resolution'
rig_set n1.record ''
rig_set n1.xray_full_profile 1
check "$(node_records n1 1)" '' 'full-profile mode cannot bypass template resolution'
rig_set n1.xray_full_profile 0
# These fixture variables are consumed by dynamically loaded production functions.
# shellcheck disable=SC2034
config_get() {
	case "$1" in link) link="$(uci -q get "zirgozar.$2.$3")" ;; name) name=Local ;; esac
}
# These fixture variables are consumed by dynamically loaded production functions.
# shellcheck disable=SC2034
config_get_bool() { enabled=1; }
for fn in add_node record_sources cmd_origin; do
	eval "$(sed -n "/^$fn() {/,/^}/p" "$RIG_SRC/package/zirgozar/files/zgz-nodes")"
done
CHAIN_TSV="$RIG/candidate-test.tsv"
: > "$CHAIN_TSV"
: > "$ZGZ_RUN/candidate-sources.new"
add_node n1
check "$(wc -l < "$CHAIN_TSV" | tr -d ' ')" 1 'automatic candidate build includes the local template'
cp "$CHAIN_TSV" "$ZGZ_CANDIDATES"
cp "$ZGZ_RUN/candidate-sources.new" "$ZGZ_RUN/candidate-sources.tsv"
uci() {
	case "$*" in '-q get zirgozar.n1') echo node ;; *) "$RIG/bin/uci" "$@" ;; esac
}
candidate_tag="$(cut -f1 "$CHAIN_TSV")"
check "$(cmd_origin "$candidate_tag")" n1 'automatic candidate records the template source'
count() { echo 0; }
# These fixture variables are consumed by dynamically loaded production functions.
# shellcheck disable=SC2034
ALIVE=/dev/null
eval "$(sed -n '/^select_row() (/,/^)/p' "$RIG_SRC/package/zirgozar/files/zgz-probe")"
select_row "$row" 0 n1
if credential_profile_selected_valid; then ok 'selected template cache validates'; else bad 'selected template cache rejected'; fi
rig_set crypto_policy strict
if crypto_selected_allowed; then bad 'credential template bypassed strict policy'; else ok 'credential templates retain the normal strict-policy checks'; fi
rig_set crypto_policy compatibility
if crypto_selected_allowed; then ok 'compatible credential template passes the ordinary selection policy'; else bad 'compatible credential template rejected'; fi
rig_set node ''
if credential_profile_selected_valid; then ok 'automatic selection retains the local source binding'; else bad 'automatic selection lost the source binding'; fi
printf '%s\n' '{"password":"rotated-fixture"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
chain="$(chain_outbound n1)"
case "$chain" in *first-fixture*) bad 'chain retained the old credential' ;; *rotated-fixture*) ok 'chain rebuild reads the rotated credential' ;; *) bad 'chain rebuild lost the rotated credential' ;; esac
mv "$ZGZ_ETC/secrets/profile-office/credentials.json" "$RIG/held-credentials.json"
if chain_outbound n1 >/dev/null 2>&1; then bad 'chain accepted a missing credential'; else ok 'missing credential refuses chain construction'; fi
mv "$RIG/held-credentials.json" "$ZGZ_ETC/secrets/profile-office/credentials.json"
check "$(cmd_origin "$candidate_tag")" n1 'credential rotation does not erase the candidate source binding'
if credential_profile_selected_valid; then bad 'stale secret cache accepted'; else ok 'credential rotation invalidates the cached selection'; fi
if sh "$ZGZ_LIB/zgz-mkconfig" nogeo > "$RIG/stale.json" 2>/dev/null || [ -s "$RIG/stale.json" ]; then
	bad 'configuration generation exposed a stale credential'
else
	ok 'configuration generation refuses a stale credential without emitting JSON'
fi
mv "$ZGZ_ETC/secrets/profile-office/credentials.json" "$RIG/held-credentials.json"
if sh "$ZGZ_LIB/zgz-mkconfig" nogeo > "$RIG/missing.json" 2>/dev/null || [ -s "$RIG/missing.json" ]; then
	bad 'configuration generation accepted a missing credential'
else
	ok 'configuration generation refuses a missing credential without emitting JSON'
fi
mv "$RIG/held-credentials.json" "$ZGZ_ETC/secrets/profile-office/credentials.json"
row="$(node_records n1 1)"
select_row "$row" 0 n1
if credential_profile_selected_valid; then ok 'reapplying the rendered node accepts the rotated credential'; else bad 'rotated credential rejected'; fi
if [ -n "${RIG_XRAY:-}" ] && [ -x "$RIG_XRAY" ]; then
	if sh "$ZGZ_LIB/zgz-mkconfig" nogeo > "$RIG/rendered.json" 2> "$RIG/rendered.err" &&
		"$RIG_XRAY" run -test -config "$RIG/rendered.json" >> "$RIG/rendered.err" 2>&1; then
		ok 'Xray accepts the generated configuration after credential rotation'
	else
		bad 'Xray rejected the generated configuration after credential rotation'
		cat "$RIG/rendered.err"
	fi
	if grep -q 'rotated-fixture' "$RIG/rendered.json" && ! grep -q 'first-fixture' "$RIG/rendered.json"; then
		ok 'generated configuration contains only the current synthetic credential'
	else
		bad 'generated configuration has a missing or stale credential'
	fi
else
	echo 'skip - generated configuration validation needs RIG_XRAY'
fi
cat > "$ZGZ_ETC/profiles/office.json" <<'JSON'
{"version":1,"format":"openvpn","profile":{"config":"client\nremote vpn.example 1194\ndev tun","username":"fixture-user","password":{"$credential":"password"},"private_key":{"$credential":"key"},"keypass":{"$credential":"keypass"}}}
JSON
printf '%s\n' '{"password":"openvpn-first","key":"synthetic-private-key","keypass":"synthetic-passphrase"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
row="$(node_records n1 1)"
check "$(printf '%s' "$row" | cut -f3)" openvpn 'local template becomes an OpenVPN node record'
select_row "$row" 0 n1
if credential_profile_selected_valid; then ok 'OpenVPN cache validates against separate credentials'; else bad 'OpenVPN cache rejected'; fi
(umask 077; AUTHFILE="$RIG/ovpn.auth" PASSFILE="$RIG/ovpn.pass" awk -v OVPNCONF=1 -f "$ZGZ_LIB/zgz-parse" < "$ZGZ_ETC/bridge.json" > "$RIG/ovpn.conf")
check "$(cat "$RIG/ovpn.auth")" "$(printf 'fixture-user\nopenvpn-first')" 'OpenVPN receives separate credentials in its runtime auth file'
check "$(stat -c %a "$RIG/ovpn.auth")" 600 'OpenVPN runtime auth file is private'
check "$(cat "$RIG/ovpn.pass")" synthetic-passphrase 'OpenVPN receives the separate key passphrase'
if grep -q synthetic-private-key "$RIG/ovpn.conf"; then ok 'OpenVPN receives the separate private key in its runtime profile'; else bad 'OpenVPN lost the separate private key'; fi
rig_set n1.ovpn_pass inline-override
check "$(node_records n1 1)" '' 'inline OpenVPN settings cannot override separate credentials'
rig_set n1.ovpn_pass ''
printf '%s\n' '{"password":"openvpn-rotated","key":"synthetic-replacement-key","keypass":"replacement-passphrase"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
if credential_profile_selected_valid; then bad 'OpenVPN accepted stale credentials'; else ok 'OpenVPN credential rotation invalidates its selected cache'; fi
row="$(node_records n1 1)"
select_row "$row" 0 n1
(umask 077; AUTHFILE="$RIG/ovpn.auth" PASSFILE="$RIG/ovpn.pass" awk -v OVPNCONF=1 -f "$ZGZ_LIB/zgz-parse" < "$ZGZ_ETC/bridge.json" > "$RIG/ovpn.conf")
check "$(cat "$RIG/ovpn.auth")" "$(printf 'fixture-user\nopenvpn-rotated')" 'OpenVPN runtime auth file receives the rotated credential'
if grep -q synthetic-replacement-key "$RIG/ovpn.conf" && ! grep -q synthetic-private-key "$RIG/ovpn.conf"; then ok 'OpenVPN runtime profile receives only the replacement key'; else bad 'OpenVPN retained a stale private key'; fi
cat > "$ZGZ_ETC/profiles/office.json" <<'JSON'
{"version":1,"format":"aether","profile":{"aetherCommand":"aether --masque --h2 --bind 127.0.0.1:10808","outbounds":[{"protocol":"socks","settings":{"address":"127.0.0.1","port":10808}}],"access_token":{"$credential":"token"}}}
JSON
printf '%s\n' '{"token":"aether-first"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
row="$(node_records n1 1)"
check "$(printf '%s' "$row" | cut -f3)" aether 'local template becomes an Aether node record'
select_row "$row" 0 n1
if credential_profile_selected_valid; then ok 'Aether cache validates against its separate token'; else bad 'Aether cache rejected'; fi
# The session-key function reads these fixture variables dynamically.
# shellcheck disable=SC2034
NODE="$ZGZ_ETC/bridge.json" BIN=/usr/bin/false
eval "$(sed -n '/^aether_session_key() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zgz-aether")"
first_session="$(aether_session_key)"
printf '%s\n' '{"token":"aether-rotated"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
if credential_profile_selected_valid; then bad 'Aether accepted a stale token'; else ok 'Aether rotation invalidates the selected token cache'; fi
row="$(node_records n1 1)"
select_row "$row" 0 n1
if [ "$(aether_session_key)" != "$first_session" ]; then ok 'Aether rotation changes the reusable session identity'; else bad 'Aether retained its old session identity'; fi
if grep -q aether-rotated "$ZGZ_ETC/bridge.json" && ! grep -q aether-first "$ZGZ_ETC/bridge.json"; then ok 'Aether runtime node contains only the replacement token'; else bad 'Aether runtime node has a stale token'; fi
cat > "$RIG/bin/aether-fixture" <<'CORE'
#!/bin/sh
case "$1" in
 --help) echo '--gool-peer --upstream --access-token --masque-sni'; exit 0 ;;
 --version) echo 'aether 2.5.0'; exit 0 ;;
esac
printf '%s\n' "$@" > "$ZGZ_RUN/aether-credential-argv"
CORE
chmod +x "$RIG/bin/aether-fixture"
rig_set core_aether "$RIG/bin/aether-fixture"
if "$ZGZ_LIB/zgz-aether" run && grep -qx aether-rotated "$ZGZ_RUN/aether-credential-argv" &&
   ! grep -qx aether-first "$ZGZ_RUN/aether-credential-argv"; then
	ok 'Aether helper passes only the replacement token to the engine'
else
	bad 'Aether helper did not pass the replacement token'
fi
printf '%s\n' '{"password":"rotated-fixture"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
cat > "$ZGZ_ETC/profiles/office.json" <<'JSON'
{"version":1,"profile":{"outbounds":[{"type":"hysteria2","server":"vpn.example","server_port":443,"password":{"$credential":"password"},"tls":{"enabled":true,"server_name":"vpn.example"}}]}}
JSON
row="$(node_records n1 1)"
check "$(printf '%s' "$row" | cut -f3)" hysteria2 'local template supports a native bridge protocol'
select_row "$row" 0 n1
if credential_profile_selected_valid; then ok 'native bridge cache validates against its credential profile'; else bad 'native bridge cache rejected'; fi
rm "$ZGZ_ETC/secrets/profile-office/credentials.json"
if credential_profile_selected_valid; then bad 'missing secret accepted'; else ok 'missing credential refuses cached startup'; fi
select_row "$(printf 'direct\tDirect\tfreedom\t\t0\t%s\n' '{"protocol":"freedom","settings":{}}')" 0 ''
check "$([ -e "$ZGZ_LOCAL_PROFILE_MARK" ] && echo yes || echo no)" no 'selecting an ordinary node clears the credential cache marker'
check "$(printf '%s\n' profile+file://office | awk -f "$ZGZ_LIB/zgz-parse")" '' 'subscription parser cannot resolve a local credential reference'
printf '%s\n' '{"password":"synthetic-only"}' > "$ZGZ_ETC/secrets/profile-office/credentials.json"
chmod 600 "$ZGZ_ETC/secrets/profile-office/credentials.json"
cat > "$ZGZ_ETC/profiles/office.json" <<'JSON'
{"version":1,"profile":{"outbounds":[{"type":"trojan","server":"one.example","server_port":443,"password":{"$credential":"password"}},{"type":"trojan","server":"two.example","server_port":443,"password":{"$credential":"password"}}]}}
JSON
check "$(node_records n1 1)" '' 'a multi-node template is rejected even when the caller requests one record'
rig_report
