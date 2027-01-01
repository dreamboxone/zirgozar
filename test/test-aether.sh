#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar

. "$(dirname "$0")/rig.sh"
rig_setup
node "$RIG_SRC/test/test-aether-scan.js" || bad 'Aether scan result parsing failed'
node "$RIG_SRC/test/test-aether-ui.js" || bad 'Aether UI corrupts share links'
. "$ZGZ_LIB/zgz-common.sh"
WORK="$RIG/aether-test"
mkdir -p "$WORK"
cat > "$WORK/aether" <<'CORE'
#!/bin/sh
case "$1" in
 --help) if [ -s "$ZGZ_RUN/aether-help" ]; then cat "$ZGZ_RUN/aether-help"; else printf '%s\n' '--gool-peer --upstream --h2 --tor-only --psiphon-only --masque-sni --tls-ciphers --disable-grease'; fi; exit 0 ;;
 --version) printf 'aether %s\n' "$(cat "$ZGZ_RUN/aether-version" 2>/dev/null || echo 2.3.0)"; exit 0 ;;
esac
for arg in "$@"; do
	case "$arg" in --no-fragment|--psiphon-no-bundled) echo "unsupported option: $arg" >&2; exit 1 ;; esac
done
printf '%s\n' "$@" > "$ZGZ_RUN/aether-argv"
printf '%s\n' "$@" >> "$ZGZ_RUN/aether-calls"
env | grep '^AETHER_' > "$ZGZ_RUN/aether-env"
printf '%s\n' "${AETHER_MASQUE_H2_FRAGMENT:-}" > "$ZGZ_RUN/aether-fragment"
CORE
chmod +x "$WORK/aether"
rig_set core_aether "$WORK/aether"
printf '%s\n' 'aether://?protocol=masque&fm=%7B%22tcp%22%3A%5B%5D%2C%22note%22%3A%22path%5C%5Ckey%22%7D' | awk -f "$ZGZ_LIB/zgz-parse" | cut -f6- > "$WORK/quoted.json"
if node -e 'let d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));let m=JSON.parse(d.fm);if(m.note!=="path\\key")process.exit(1)' "$WORK/quoted.json"; then ok 'Aether share-link FinalMask preserves JSON quotes and backslashes'; else bad 'Aether FinalMask JSON escaping failed'; fi
PROFILE="$RIG_SRC/test/fixtures/aether-command.json"
check "$(LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" < "$PROFILE" | cut -f3)" aether 'multiline Aether JSON parses as a document'
rig_set a1.link "$(node -e 'process.stdout.write(JSON.stringify(require(process.argv[1])))' "$PROFILE")"
rig_set node a1
node_records a1 1 > "$WORK/import.tsv"
check "$(cut -f3 "$WORK/import.tsv")" aether 'whole JSON imports one Aether node, not its local SOCKS helper'
check "$(cut -f4,5 "$WORK/import.tsv")" "$(printf '162.159.198.201\t443')" 'JSON Aether preserves the remote endpoint'
if cut -f6- "$WORK/import.tsv" | grep -q '"id":"a1"'; then ok 'JSON Aether has its own persistent identity'; else bad 'JSON Aether lost its identity'; fi
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
"$ZGZ_LIB/zgz-aether" run
node "$RIG_SRC/test/test-aether.js" imported "$ZGZ_RUN/aether-argv" || bad 'JSON Aether command was not reproduced'
for MUTATION in shell unknown quote upstream bind; do
 node "$RIG_SRC/test/test-aether.js" "$MUTATION" "$PROFILE" > "$WORK/invalid.json"
 check "$(LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" < "$WORK/invalid.json")" '' "unsupported JSON Aether $MUTATION is rejected without fallback"
done
rm -f "$ZGZ_RUN/aether-argv"
rig_set n1.link 'socks5://127.0.0.1:39080#entry'
rig_set a1.link 'aether://?protocol=wg-over-masque&scan=balanced&ip=v4&transport=h2&outer=162.159.198.204%3A443#aether'
rig_set node a1
node_records a1 1 > "$WORK/record.tsv"
check "$(cut -f3 "$WORK/record.tsv")" aether 'sample link is an Aether node'
check "$(cut -f4,5 "$WORK/record.tsv")" "$(printf '162.159.198.204\t443')" 'outer endpoint is URL-decoded'
if cut -f6- "$WORK/record.tsv" | grep -q '"id":"a1"'; then ok 'Aether identity belongs to its node'; else bad 'Aether identity has no node id'; fi
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
check "$(bridge_type)" aether 'selected Aether is stored as a bridge'
check "$(wanted_engine)" xray 'Aether does not force a second routing engine'
if bridge_wanted singbox; then ok 'Aether is also a helper under sing-box'; else bad 'sing-box dropped the Aether helper'; fi
if "$ZGZ_LIB/zgz-aether" check; then ok 'Aether validates without starting a tunnel'; else bad 'Aether validation failed'; fi
[ ! -e "$ZGZ_RUN/aether-argv" ] && ok 'validation does not launch Aether' || bad 'validation launched a tunnel'
"$ZGZ_LIB/zgz-aether" run
node "$RIG_SRC/test/test-aether.js" argv "$ZGZ_RUN/aether-argv" || bad 'wrong Gool, transport or socket mark arguments'
ok 'helper command completed'

node -e 'const fs=require("fs"); const c=JSON.parse(fs.readFileSync(process.argv[1])); c.aetherCommand+=" --api-host api.devices.cloudflare.com --tls13-ciphers TLS_AES_128_GCM_SHA256 --disable-sct --route-block port:25,full:blocked.example --ech auto"; process.stdout.write(JSON.stringify(c));' "$PROFILE" > "$WORK/advanced.json"
LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" < "$WORK/advanced.json" > "$WORK/advanced.tsv"
if grep -q '"api_host":"api.devices.cloudflare.com"' "$WORK/advanced.tsv" && grep -q '"disable_sct":"1"' "$WORK/advanced.tsv" && grep -q '"route_block":"port:25,full:blocked.example"' "$WORK/advanced.tsv" && grep -q '"ech":"1"' "$WORK/advanced.tsv"; then ok 'JSON command preserves new TLS, API, routing and ECH options'; else bad 'JSON command dropped advanced options'; fi

if grep -qx -- '--upstream' "$ZGZ_RUN/aether-argv"; then bad 'a plain Aether config is sent back through the core'; else ok 'a plain Aether config goes straight out, marked'; fi
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/direct.json"
if node "$RIG_SRC/test/test-aether.js" direct "$WORK/direct.json"; then ok 'direct Aether keeps marked egress and bootstrap DNS outside its tunnel'; else bad 'direct Aether has a bootstrap loop'; fi

# Isolated Aether scan configuration.
"$ZGZ_LIB/zgz-mkconfig" aether-scan > "$WORK/isolated-direct.json"

if node -e '
const assert = require("node:assert/strict");
const c = require(process.argv[1]);
assert.equal(c.inbounds.length, 1);
assert.equal(c.inbounds[0].tag, "aether-via");
assert.equal(c.inbounds[0].listen, "127.0.0.1");
assert.equal(c.inbounds[0].settings.udp, true);
assert.equal(c.outbounds[0].protocol, "blackhole");
assert.equal(c.outbounds.find(x => x.tag === "direct").streamSettings.sockopt.mark, 255);
assert.ok(c.routing.rules.some(r => r.inboundTag?.includes("aether-via") && r.outboundTag === "direct"));
assert.ok(!c.outbounds.some(x => x.tag === "proxy"));
assert.ok(!c.routing.balancers);
assert.ok(c.dns.servers.length);
' "$WORK/isolated-direct.json"; then
    ok 'isolated Aether scan has only its required entry path'
else
    bad 'isolated Aether scan configuration is incorrect'
fi


OLD_DIRECT_PROTOCOL="$(cfg direct_dns_protocol '')"
OLD_DIRECT_DNS="$(cfg direct_dns '')"
OLD_TLS_NAME="$(cfg direct_dns_tls_server_name cloudflare-dns.com)"

rig_set direct_dns 1.1.1.1
rig_set direct_dns_protocol doh

"$ZGZ_LIB/zgz-mkconfig" aether-scan > "$WORK/isolated-doh.json"

if node -e '
const assert = require("node:assert/strict");
const c = require(process.argv[1]);
const dns = c.dns.servers.find(x => x.tag === "dns-direct");
const url = new URL(dns.address);
assert.equal(url.protocol, "https:");
assert.ok(c.dns.hosts[url.hostname]);
assert.ok(c.routing.rules.some(r =>
    r.inboundTag?.includes("dns-direct") &&
    r.outboundTag === "direct"));
' "$WORK/isolated-doh.json"; then
    ok 'isolated scan preserves encrypted DoH and pinned bootstrap'
else
    bad 'isolated scan lost secure DoH settings'
fi

rig_set direct_dns_protocol tls
rig_set direct_dns_tls_server_name cloudflare-dns.com

"$ZGZ_LIB/zgz-mkconfig" aether-scan > "$WORK/isolated-dot.json"

if node -e '
const assert = require("node:assert/strict");
const c = require(process.argv[1]);
const o = c.outbounds.find(x => x.tag === "dns-tls-direct");
assert.equal(o.streamSettings.security, "tls");
assert.equal(o.streamSettings.tlsSettings.allowInsecure, false);
assert.equal(o.streamSettings.tlsSettings.minVersion, "1.2");
assert.equal(o.streamSettings.sockopt.mark, 255);
assert.ok(c.routing.rules.some(r =>
    r.inboundTag?.includes("dns-direct") &&
    r.outboundTag === "dns-tls-direct"));
' "$WORK/isolated-dot.json"; then
    ok 'isolated scan preserves authenticated DoT'
else
    bad 'isolated scan lost secure DoT settings'
fi

if [ -n "${RIG_XRAY:-}" ] && [ -x "$RIG_XRAY" ]; then
    for KIND in doh dot; do
        if "$RIG_XRAY" run -test \
            -config "$WORK/isolated-$KIND.json" \
            > "$WORK/isolated-secure.log" 2>&1; then
            ok "Xray accepts isolated Aether $KIND DNS"
        else
            bad "Xray rejects isolated Aether $KIND DNS"
            cat "$WORK/isolated-secure.log"
        fi
    done
fi

rig_set direct_dns_protocol unsupported

if "$ZGZ_LIB/zgz-mkconfig" aether-scan >/dev/null 2>&1; then
    bad 'isolated scan accepts invalid DNS protocol'
else
    ok 'isolated scan rejects invalid DNS without fallback'
fi

rig_set direct_dns "$OLD_DIRECT_DNS"
rig_set direct_dns_protocol "$OLD_DIRECT_PROTOCOL"
rig_set direct_dns_tls_server_name "$OLD_TLS_NAME"

OLD_REMOTE_DNS="$(cfg remote_dns_protocol tcp)"

rig_set remote_dns_protocol invalid

if "$ZGZ_LIB/zgz-mkconfig" aether-scan > "$WORK/isolated-invalid-remote.json" 2>/dev/null &&
   cmp -s "$WORK/isolated-direct.json" "$WORK/isolated-invalid-remote.json"; then
    ok 'isolated scan ignores unrelated invalid Remote DNS'
else
    bad 'isolated scan depends on Remote DNS'
fi

rig_set remote_dns_protocol "$OLD_REMOTE_DNS"

rig_set a1.aether_exit_node n1

"$ZGZ_LIB/zgz-mkconfig" aether-scan > "$WORK/isolated-chain.json"

if node -e '
const assert = require("node:assert/strict");
const c = require(process.argv[1]);
assert.ok(c.outbounds.some(x => x.tag === "chain-n1"));
assert.ok(c.routing.rules.some(r => r.inboundTag?.includes("aether-via") && r.outboundTag === "chain-n1"));
' "$WORK/isolated-chain.json"; then
    ok 'isolated scan preserves selected upstream'
else
    bad 'isolated scan lost its selected upstream'
fi

rig_set a1.aether_exit_node missing_scan_node

if "$ZGZ_LIB/zgz-mkconfig" aether-scan >/dev/null 2>&1; then
    bad 'isolated scan accepts a missing upstream'
else
    ok 'isolated scan rejects missing upstream without direct fallback'
fi

rig_set a1.aether_exit_node _direct

if [ -n "${RIG_XRAY:-}" ] && [ -x "$RIG_XRAY" ]; then
    for KIND in direct chain; do
        if "$RIG_XRAY" run -test -config "$WORK/isolated-$KIND.json" > "$WORK/isolated-core.log" 2>&1; then
            ok "Xray accepts isolated Aether $KIND configuration"
        else
            bad "Xray rejects isolated Aether $KIND configuration"
            cat "$WORK/isolated-core.log"
        fi
    done
fi

rig_set a1.aether_exit_node n1
"$ZGZ_LIB/zgz-aether" run
node "$RIG_SRC/test/test-aether.js" upstream "$ZGZ_RUN/aether-argv" || bad 'wrong upstream direction'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/chained.json"
if node "$RIG_SRC/test/test-aether.js" config "$WORK/chained.json"; then ok 'exit-node gets a separate SOCKS inlet and routing rule'; else bad 'Aether upstream routing is invalid'; fi
if [ -n "$RIG_XRAY" ] && [ -x "$RIG_XRAY" ]; then
 if "$RIG_XRAY" run -test -config "$WORK/chained.json" > "$WORK/core.log" 2>&1; then ok 'Xray accepts chained Aether routing'; else bad 'Xray refuses Aether routing'; cat "$WORK/core.log"; fi
fi
rig_set a1.aether_exit_node _direct
rig_set a1.aether_exit_finalmask '{"tcp":[{"type":"fragment","settings":{"packets":"tlshello","lengths":["6","98","1"],"delays":["0"],"maxSplit":"0"}}]}'
"$ZGZ_LIB/zgz-aether" run
if grep -qx -- '--upstream' "$ZGZ_RUN/aether-argv"; then ok 'Aether with an entry mask actually dials through Xray'; else bad 'entry mask is bypassed'; fi
rig_set core_engine singbox
check "$(wanted_engine)" xray 'Aether entry masks select Xray instead of dropping the mask in sing-box'
rig_set core_engine xray
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/masked.json"
node -e 'const c=require(process.argv[1]); const a=c.outbounds.find(x=>x.tag==="aether-entry"); if(!a?.streamSettings.finalmask.tcp.length || a.streamSettings.sockopt.mark!==255 || !c.routing.rules.some(r=>r.inboundTag?.includes("aether-via")&&r.outboundTag==="aether-entry")) process.exit(1);' "$WORK/masked.json" && ok 'entry mask and socket mark reach the outbound carrying Aether' || bad 'entry mask was applied to the wrong outbound'
if find_xray "$WORK/masked.json" >/dev/null 2>&1; then bad 'entry mask silently fell back to an unrelated Xray'; else ok 'entry mask requires the compatible patterniha core'; fi
mkdir -p "$(core_dir)"
printf '#!/bin/sh\nexit 0\n' > "$(core_dir)/xray-patterniha"; chmod +x "$(core_dir)/xray-patterniha"
check "$(find_xray "$WORK/masked.json")" "$(core_dir)/xray-patterniha" 'entry mask chooses patterniha'
rm -f "$(core_dir)/xray-patterniha"
for INVALID in null '[]' '{broken'; do
 rig_set a1.aether_exit_finalmask "$INVALID"
 if "$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1; then bad 'invalid entry mask accepted'; else ok 'invalid entry mask rejected'; fi
done
rig_set a1.aether_exit_finalmask ''
rig_set a1.aether_exit_dial_mode custom-core-mode
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/dial-mode.json"
node -e 'const c=require(process.argv[1]); if(c.outbounds.find(x=>x.tag==="aether-entry")?.streamSettings.sockopt.dialMode!=="custom-core-mode") process.exit(1)' "$WORK/dial-mode.json" && ok 'custom dialMode reaches the Aether entry socket' || bad 'dialMode was lost'
rig_set a1.aether_exit_dial_mode ''
rig_set a1.link 'aether://?protocol=masque&transport=h2&tut=3000#tcp-timeout'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
"$ZGZ_LIB/zgz-aether" run
if grep -qx -- '--upstream' "$ZGZ_RUN/aether-argv"; then ok 'Aether uses Xray when its direct entry has a TCP user timeout'; else bad 'Aether bypassed the TCP timeout'; fi
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/tcp-timeout.json"
node -e 'const c=require(process.argv[1]); if(c.outbounds.find(x=>x.tag==="aether-entry")?.streamSettings.sockopt.tcpUserTimeout!==3000) process.exit(1)' "$WORK/tcp-timeout.json" && ok 'TCP timeout reaches the Aether entry socket' || bad 'TCP timeout was lost'
rig_set a1.aether_exit_node n1
for KIND in tor psiphon; do
 rig_set a1.link "aether://?protocol=masque&transport=h2&$KIND=only#exit"
 "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
 "$ZGZ_LIB/zgz-aether" run
 if grep -qx -- "--$KIND-only" "$ZGZ_RUN/aether-argv" && grep -qx 'socks5://127.0.0.1:10809' "$ZGZ_RUN/aether-argv"; then ok "selected-config carries $KIND"; else bad "$KIND lost the selected-config upstream"; fi
done
for PAIR in chain:reverse reverse:chain; do
 rig_set a1.link "aether://?protocol=masque&transport=h2&tor=${PAIR%:*}&psiphon=${PAIR#*:}#nested"
 "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
 if "$ZGZ_LIB/zgz-aether" run &&
  grep -qx '127.0.0.1:10808' "$ZGZ_RUN/aether-argv" &&
  grep -qx '127.0.0.1:10810' "$ZGZ_RUN/aether-argv" &&
  grep -qx '127.0.0.1:0' "$ZGZ_RUN/aether-argv"; then
  ok "nested $PAIR uses separate ports for WARP and both carriers"
 else
  bad "nested $PAIR has a missing or overlapping listener"
 fi
done
printf '%s\n' '[*] psiphon can leave from: FR' '[*] psiphon can leave from: US DE US invalid' > "$ZGZ_RUN/aether-url-a1.log"
check "$("$ZGZ_LIB/zgz-aether" regions a1)" "$(printf 'US\nDE')" 'Psiphon region suggestions use the last report without duplicates'
rig_set a1.aether_exit_node a1
_rc=0
timeout -k 1 3 "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1 || _rc=$?
check "$_rc" 1 'self-reference is rejected without hanging'
rig_set a1.aether_exit_node missing
if "$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/missing.json" 2>/dev/null; then bad 'missing exit-node silently went direct'; else ok 'missing exit-node stops configuration'; fi
rig_set a1.aether_exit_node n1
rig_set aether_upstream_port 10808
if "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1; then bad 'Aether accepted overlapping ports'; else ok 'overlapping helper and upstream ports are rejected'; fi
for LINK in 'aether://?protocol=unknown' 'aether://?protocol=masque&scan=unknown' 'aether://?protocol=masque&transport=h9'; do
 check "$(printf '%s\n' "$LINK" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse")" '' 'invalid Aether options are ignored without a partial record'
done
rig_set aether_upstream_port 10809
node "$RIG_SRC/test/test-aether-v240.js" help > "$ZGZ_RUN/aether-help"
rig_set a1.link "$(node "$RIG_SRC/test/test-aether-v240.js" link)"
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
"$ZGZ_LIB/zgz-aether" run
node "$RIG_SRC/test/test-aether-v240.js" argv "$ZGZ_RUN/aether-argv" "$ZGZ_RUN/aether-env" || bad 'Aether 2.4 options lost between link and command'
ok 'Aether 2.4 TLS, transport, tuning and account options reach the core'
echo '--opener --nat64 --handshake-via --insecure --psiphon-tactics --disable-extension-permutation' >> "$ZGZ_RUN/aether-help"
rig_set a1.link 'aether://?protocol=wg-over-masque&transport=h3&opener=stun&nat64=NL%2C64%3Aff9b%3A%3A%2F96&handshake_via=DE&sni=one.example%2Ctwo.example&insecure=1&psiphon_tactics=on'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
"$ZGZ_LIB/zgz-aether" run
for arg in --opener stun --nat64 NL,64:ff9b::/96 --handshake-via DE --masque-sni one.example,two.example --psiphon-tactics --disable-extension-permutation; do
 grep -Fxq -- "$arg" "$ZGZ_RUN/aether-argv" || bad "missing Aether 2.5 argument $arg"
done
if grep -Fxq -- '--insecure' "$ZGZ_RUN/aether-argv"; then bad 'link disabled certificate verification'; fi
ok 'Aether 2.5 options reach the core without trusting insecure links'

# 2.5.2 adds IPv6 handoff. A copied IPv4 cache must not mask that change.
printf '%s\n' '--enable-grease-sigalgs' 'AETHER_PSIPHON_READY_SECS how long to wait' >> "$ZGZ_RUN/aether-help"
rig_set a1.link 'aether://?protocol=masque&transport=h3&scan=stealth&ip=v6&handshake_via=DE&enable_grease_sigalgs=1&psiphon_ready_secs=90'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
echo 2.5.0 > "$ZGZ_RUN/aether-version"
if "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1; then bad '2.5.0 accepted v6 handoff'; fi
mkdir -p "$ZGZ_ETC/aether/a1"
printf '%s\n' 'peer = "162.159.198.1:8095"' > "$ZGZ_ETC/aether/a1/identity-masque-lastconn.toml"
for VERSION in 2.5.2 2.5.4; do
 echo "$VERSION" > "$ZGZ_RUN/aether-version"
 "$ZGZ_LIB/zgz-aether" run || bad "IPv6 handoff refused on Aether $VERSION"
 for ARG in --handshake-via DE v6 verified --no-quick-reconnect; do
  grep -Fxq -- "$ARG" "$ZGZ_RUN/aether-argv" || bad "IPv6 handoff omitted $ARG on $VERSION"
 done
 grep -Fxq 'AETHER_PSIPHON_READY_SECS=90' "$ZGZ_RUN/aether-env" || bad 'handoff timeout not forwarded'
 if [ "$VERSION" = 2.5.4 ]; then
  if grep -Fxq -- '--enable-grease-sigalgs' "$ZGZ_RUN/aether-argv"; then bad 'obsolete GREASE setting forwarded'; fi
 else
  grep -Fxq -- '--enable-grease-sigalgs' "$ZGZ_RUN/aether-argv" || bad 'legacy GREASE setting dropped'
 fi
done
ok 'IPv6 handoff uses the selected scan family and GREASE follows core capabilities'
for TACTICS in auto on off; do
 rig_set a1.link "aether://?protocol=masque&transport=h3&ip=both&handshake_via=DE&psiphon_tactics=$TACTICS"
 "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
 "$ZGZ_LIB/zgz-aether" run || bad "Psiphon tactics $TACTICS failed"
 case "$TACTICS" in
  auto) if grep -Fxq -- '--psiphon-tactics' "$ZGZ_RUN/aether-argv"; then bad 'Auto overrides Psiphon tactics'; fi ;;
  on|off)
   WANT=0; [ "$TACTICS" != on ] || WANT=1
   check "$(awk '/^--psiphon-tactics$/ { getline; print; exit }' "$ZGZ_RUN/aether-argv")" "$WANT" "Psiphon tactics $TACTICS" ;;
 esac
done
rig_set a1.aether_exit_node n1
"$ZGZ_LIB/zgz-aether" run || bad 'country handoff cannot use an Aether exit node'
for ARG in --handshake-via DE --upstream socks5://127.0.0.1:10809; do
 grep -Fxq -- "$ARG" "$ZGZ_RUN/aether-argv" || bad "country handoff with an exit node omitted $ARG"
done
ok 'country handoff uses the selected exit node through the SOCKS5 upstream'
rig_set a1.link 'aether://?protocol=masque&transport=h3&ip=both&handshake_via=socks5%3A%2F%2F%5B%3A%3A1%5D%3A1080'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
rig_set a1.aether_exit_node n1
if "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1; then bad 'URL handoff accepted with an exit node'; fi
rig_set a1.aether_exit_node _direct
# Force the real lifecycle through the registration branch for a new identity.
rig_set a2.link 'aether://?protocol=masque&transport=h3&ip=both&handshake_via=socks5%3A%2F%2F%5B%3A%3A1%5D%3A1080'
"$ZGZ_LIB/zgz-probe" use a2 >/dev/null 2>&1
rm -f "$ZGZ_RUN/aether-calls"
"$ZGZ_LIB/zgz-aether" prepare || bad 'handshake proxy config cannot provision its account'
grep -Fxq -- '--register' "$ZGZ_RUN/aether-calls" || bad 'registration did not run'
if grep -Fxq -- '--handshake-via' "$ZGZ_RUN/aether-calls"; then bad 'registration inherited the separate handshake proxy'; fi
"$ZGZ_LIB/zgz-aether" run || bad 'dual-stack proxy handoff failed'
grep -Fxq 'socks5://[::1]:1080' "$ZGZ_RUN/aether-argv" || bad 'IPv6 proxy URL was lost'
ok 'proxy handoff is applied after registration, on direct entry only'

node -e '
 const d = require(process.argv[1]);
 const bind = d.aetherCommand.match(/--bind (\S+)/)[1];
 d.aetherCommand = "aether --bind " + bind + " --gool --dual --stealth --h3" +
    " --peer [2606:4700:103::1]:8095 --gool-peer 162.159.192.1:2408 --handshake-via DE --psiphon-tactics 0";
 process.stdout.write(JSON.stringify(d));
' "$PROFILE" > "$WORK/dual-command.json"
LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" < "$WORK/dual-command.json" | cut -f6- > "$WORK/dual-record.json"
node -e '
 const assert = require("node:assert/strict");
 const d = require(process.argv[1]);
 assert.equal(d.protocol, "wg-over-masque");
 assert.equal(d.ip, "both");
 assert.equal(d.scan, "verified");
 assert.equal(d.outer, "[2606:4700:103::1]:8095");
 assert.equal(d.inner, "162.159.192.1:2408");
 assert.equal(d.handshake_via, "DE");
 assert.equal(d.psiphon_tactics, "off");
' "$WORK/dual-record.json" || bad 'dual-stack Aether command import lost tunnel settings'
ok 'JSON command preserves the IPv6 outer peer, inner peer and handoff options'

for KEY in AETHER_TOR_DIRECT_SECS AETHER_TOR_STALL_SECS AETHER_TOR_BRIDGE_SECS AETHER_TOR_COUNTRY AETHER_TOR_LOG; do
 printf '%s\n' "$KEY" >> "$ZGZ_RUN/aether-help"
done
rig_set a1.link 'aether://?protocol=masque&transport=h2&tor=only&tor_direct_secs=45&tor_stall_secs=70&tor_bridge_secs=180&tor_country=IR&tor_log=debug'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
"$ZGZ_LIB/zgz-aether" run || bad 'Tor helper settings prevented startup'
for ASSIGNMENT in AETHER_TOR_DIRECT_SECS=45 AETHER_TOR_STALL_SECS=70 AETHER_TOR_BRIDGE_SECS=180 AETHER_TOR_COUNTRY=IR AETHER_TOR_LOG=debug; do
 grep -Fxq "$ASSIGNMENT" "$ZGZ_RUN/aether-env" || bad "missing Tor setting $ASSIGNMENT"
done
ok 'Tor helper receives the configured timeouts, bridge country and log level'

rig_set node a1
rig_set a1.link 'aether://?protocol=wg-over-masque&transport=h3&handshake_via=DE'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
# Inherited environment settings must not weaken TLS verification.
AETHER_TLS_VERIFY=0 AETHER_INSECURE=1 "$ZGZ_LIB/zgz-aether" run
if grep -Fxq 'AETHER_TLS_VERIFY=1' "$ZGZ_RUN/aether-env" &&
   grep -Fxq 'AETHER_INSECURE=0' "$ZGZ_RUN/aether-env" &&
   ! grep -Fxq -- '--insecure' "$ZGZ_RUN/aether-argv"; then
 ok 'Aether enforces secure TLS defaults'
else
 bad 'Inherited environment weakened Aether TLS'
fi

rig_set a1.link 'aether://?protocol=masque&transport=h2&fingerprint=chrome-shuffle'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
"$ZGZ_LIB/zgz-aether" run
if grep -Fxq -- '--disable-extension-permutation' "$ZGZ_RUN/aether-argv"; then
 bad 'PattNG shuffle profile unexpectedly keeps the TLS extension order'
else
 ok 'PattNG shuffle profile overrides the default TLS extension order'
fi

# Explicit verification bypass must fail before core execution,
# even when global Compatibility is selected.
rig_set a1.link 'aether://?protocol=masque&transport=h3&tls_verify=0'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
for POLICY in review strict compatibility; do
 rig_set crypto_policy "$POLICY"
 for MODE in check prepare run; do
  rm -f "$ZGZ_RUN/aether-calls"
  if "$ZGZ_LIB/zgz-aether" "$MODE" >/dev/null 2>&1 ||
     [ -e "$ZGZ_RUN/aether-calls" ]; then
   bad "Aether TLS bypass accepted under $POLICY/$MODE"
  else
   ok "Aether TLS bypass rejected under $POLICY/$MODE"
  fi
 done
done

rig_set crypto_policy compatibility
rig_set a1.link 'aether://?protocol=masque&transport=h3'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
rig_set a1.aether_insecure 1
rm -f "$ZGZ_RUN/aether-calls"
if "$ZGZ_LIB/zgz-aether" run >/dev/null 2>&1 ||
   [ -e "$ZGZ_RUN/aether-calls" ]; then
 bad 'Aether UCI insecure bypass accepted'
else
 ok 'Aether UCI insecure bypass rejected'
fi
rig_set a1.aether_insecure ''
echo '--route-block --route-direct' >> "$ZGZ_RUN/aether-help"
rig_set a1.link 'aether://?protocol=masque&transport=h3&route_block=blocked.example&route_direct=www.gstatic.com'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
"$ZGZ_LIB/zgz-aether" run
if grep -Fxq -- '--route-direct' "$ZGZ_RUN/aether-argv"; then ok 'normal connections retain direct routing'; else bad 'normal connections lost direct routing'; fi
ZGZ_AETHER_SCAN=1 AETHER_ROUTE_DIRECT=example.org AETHER_ROUTES_FILE=/tmp/unused "$ZGZ_LIB/zgz-aether" run
if grep -Fxq -- 'blocked.example' "$ZGZ_RUN/aether-argv" &&
 ! grep -Fxq -- '--route-direct' "$ZGZ_RUN/aether-argv" &&
 ! grep -Eq '^AETHER_(ROUTE_DIRECT|ROUTES_FILE)=' "$ZGZ_RUN/aether-env"; then
 ok 'scan measures the tunnel while retaining block rules'
else
 bad 'scan could bypass the tunnel or drop block rules'
fi
for LINK in 'aether://?startup_secs=bad' 'aether://?route_sniff=2' 'aether://?routes=%2Fetc%2Fzirgozar%2F..%2Fshadow' 'aether://?psiphon_servers=%2Fetc%2Fzirgozar%2F..%2Fshadow'; do
 rig_set a1.link "$LINK"
 "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
 if "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1; then bad 'invalid Aether advanced value accepted'; else ok 'invalid Aether advanced value rejected'; fi
done
for PROTOCOL in gool mim; do
 rig_set a1.link "aether://?protocol=$PROTOCOL&api_ech=0&api_host=api.devices.cloudflare.com&tls_groups=X25519&team=example&access_token=test-token"
 "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
 rm -f "$ZGZ_RUN/aether-calls"
 "$ZGZ_LIB/zgz-aether" prepare
 EXPECT_REGISTER=gool-classic; [ "$PROTOCOL" != mim ] || EXPECT_REGISTER=mim
 if grep -qx -- "$EXPECT_REGISTER" "$ZGZ_RUN/aether-calls" && grep -qx -- '--api-host' "$ZGZ_RUN/aether-calls" && grep -qx -- '--tls-groups' "$ZGZ_RUN/aether-calls" && grep -qx -- '--team' "$ZGZ_RUN/aether-calls"; then ok 'registration keeps both identities and API/TLS/team settings'; else bad 'registration dropped an identity or account settings'; fi
done
rm -f "$ZGZ_RUN/aether-help"
rig_set a1.aether_exit_node _direct
for PROTOCOL in masque mim wg-over-masque wg gool; do
	rig_set a1.link "aether://?protocol=$PROTOCOL&transport=h2#default-sni"
	if "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1 && "$ZGZ_LIB/zgz-aether" run; then
		SNI="$(awk '$0 == "--masque-sni" { getline; print; exit }' "$ZGZ_RUN/aether-argv")"
		case "$PROTOCOL" in
			masque|mim|wg-over-masque) check "$SNI" chatgpt.com "$PROTOCOL uses the default MASQUE SNI" ;;
			*) check "$SNI" '' "$PROTOCOL does not receive a MASQUE SNI by default" ;;
		esac
	else
		bad "$PROTOCOL could not be started for the SNI check"
	fi
done
rig_set a1.link 'aether://?protocol=masque&transport=h2&fragment=0&psiphon=chain&psiphon_bundled=0#test'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
if "$ZGZ_LIB/zgz-aether" run; then ok 'core without negative switches runs with fragmentation and bundled list off'; else bad 'unsupported switches prevent execution'; fi
check "$(cat "$ZGZ_RUN/aether-fragment")" 0 'fragmentation is explicitly disabled through the supported environment'
rig_set remote_dns 1.1.1.1
rig_set remote_dns_protocol udp
rig_set remote_dns_client_ip 203.0.113.24
for DNS_ROUTE in remote direct; do
 rig_set remote_dns_detour "$DNS_ROUTE"
 "$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/psiphon-$DNS_ROUTE.json"
 EXPECTED=1.1.1.1; [ "$DNS_ROUTE" != remote ] || EXPECTED=tcp://1.1.1.1:53
 if node -e 'const cfg=require(process.argv[1]); const s=tag=>cfg.dns.servers.find(s=>s.tag===tag); const boot=s("dns-aether-bootstrap"); if(s("dns-remote").address!==process.argv[2] || boot.address!=="https://1.1.1.1/dns-query" || boot.clientIp || !boot.unexpectedIPs?.length) process.exit(1)' "$WORK/psiphon-$DNS_ROUTE.json" "$EXPECTED"; then
  ok "Psiphon keeps $DNS_ROUTE DNS policy with encrypted bootstrap"
 else
  bad "wrong DNS transport with Psiphon and $DNS_ROUTE"
 fi
done
rig_set remote_dns_detour remote
rig_set remote_dns_protocol doh
rig_set remote_dns_doh 'https://8.8.8.8/dns-query'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/custom-bootstrap.json"
node -e 'const cfg=require(process.argv[1]); const boot=cfg.dns.servers.find(s=>s.tag==="dns-aether-bootstrap"); if(boot.address!=="https://8.8.8.8/dns-query" || boot.clientIp) process.exit(1)' "$WORK/custom-bootstrap.json" &&
 ok 'bootstrap honors a configured encrypted resolver without forwarding ECS' || bad 'configured encrypted bootstrap was not preserved'
rig_set remote_dns_client_ip ''
rig_set remote_dns_protocol tcp
rig_set a1.link 'aether://?protocol=masque&transport=h2&psiphon_servers=%2Ftmp%2Funsafe#test'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
if "$ZGZ_LIB/zgz-aether" check 2>/dev/null; then bad 'external server list path accepted'; else ok 'server list is restricted to persistent application storage'; fi
rig_set a1.link 'aether://?protocol=masque&transport=h2#auto'
mkdir -p "$ZGZ_RUN/tests"
echo 123 > "$ZGZ_RUN/tests/a1.tcp"
"$ZGZ_LIB/zgz-test" ping a1
check "$(cat "$ZGZ_RUN/tests/a1.ping")" -2 'automatic Aether endpoint has no fixed ICMP target'
check "$(cat "$ZGZ_RUN/tests/a1.tcp")" 123 'Aether ping does not overwrite the TCP result'
"$ZGZ_LIB/zgz-test" tcp a1
check "$(cat "$ZGZ_RUN/tests/a1.tcp")" -2 'automatic Aether endpoint has no fixed TCP target'
cat > "$RIG/bin/curl" <<'CURL'
#!/bin/sh
printf '0.123'
exit 56
CURL
chmod +x "$RIG/bin/curl"
rig_set a1.link 'aether://?protocol=wg-over-masque&transport=h2&outer=162.159.198.204%3A443#fixed'
"$ZGZ_LIB/zgz-test" tcp a1
check "$(cat "$ZGZ_RUN/tests/a1.tcp")" 123 'TCP timing is kept when the TLS port rejects a plain HTTP request'
cat > "$ZGZ_LIB/zgz-aether" <<'HELPER'
#!/bin/sh
[ "$1" = test ] && [ "$2" = a1 ] || exit 1
[ "$(cat "$ZGZ_RUN/tests/a1.url")" = -1 ] || exit 1
cat > "$ZGZ_RUN/aether-url-payload"
echo 321
HELPER
chmod +x "$ZGZ_LIB/zgz-aether"
"$ZGZ_LIB/zgz-test" url a1
check "$(cat "$ZGZ_RUN/tests/a1.url")" 321 'URL Test measures the Aether helper while retaining the running marker'
grep -q '"type":"aether"' "$ZGZ_RUN/aether-url-payload" && ok 'URL Test receives the selected Aether configuration' || bad 'URL Test lost the Aether configuration'
printf '%s\n' request > "$ZGZ_RUN/tests/a1.url.stage"
printf '%s\n' invalid > "$ZGZ_RUN/tests/other.url.stage"
if "$ZGZ_LIB/zgz-test" json | node -e 'const d=JSON.parse(require("fs").readFileSync(0,"utf8")); if (d.tests["a1.url"] !== 321 || "a1.url.stage" in d.tests || d.aetherStages["a1.url"] !== "request" || "other.url" in d.aetherStages) process.exit(1)'; then
 ok 'the Aether stage reaches the UI separately from the numeric result'
else
 bad 'the URL Test stage corrupted or disappeared from the result payload'
fi
rig_report
