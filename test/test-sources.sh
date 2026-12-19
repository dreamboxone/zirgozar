#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>

. "$(dirname "$0")/rig.sh"
rig_setup

# A failing producer must not truncate an existing private configuration.
(
	. "$RIG/lib/zgz-common.sh"
	umask 022
	dest="$RIG/private-runtime.json"
	printf 'old\n' > "$dest"
	chmod 0644 "$dest"
	private_generate "$dest" printf '%s\n' 'new' || exit 1
	[ "$(stat -c %a "$dest")" = 600 ] || exit 1
	[ "$(cat "$dest")" = new ] || exit 1
	failed_producer() { printf 'partial\n'; return 1; }
	if private_generate "$dest" failed_producer; then exit 1; fi
	[ "$(cat "$dest")" = new ] || exit 1
	target="$RIG/private-sentinel"
	printf 'unrelated\n' > "$target"
	rm -f "$dest"
	ln -s "$target" "$dest"
	private_generate "$dest" printf '%s\n' 'replacement' || exit 1
	[ ! -L "$dest" ] && [ "$(cat "$target")" = unrelated ] || exit 1
	rm -f "$dest"
	ln "$target" "$dest"
	private_generate "$dest" printf '%s\n' 'replacement' || exit 1
	[ "$(stat -c %h "$target")" = 1 ] && [ "$(cat "$target")" = unrelated ] || exit 1
	[ "$(stat -c %a "$dest")" = 600 ] || exit 1
	[ "$(find "$RIG" -name 'private-runtime.json.private.*' | wc -l)" = 0 ] || exit 1
)
check "$?" 0 'private runtime generation is atomic and does not follow destination links'
sed -i "s|^\. /lib/functions.sh|. $RIG_SRC/test/functions-stub.sh|" "$RIG/lib/zgz-nodes"
ZGZ_TEST_SECTIONS="$RIG/sections"
export ZGZ_TEST_SECTIONS
mkdir -p "$RIG/run/subs"
manual='vless://11111111-2222-3333-4444-555555555555@manual.example:443?security=tls#manual'
subscription='vless://11111111-2222-3333-4444-555555555555@sub.example:443?security=tls#subscription'

sections() {
	printf 'm\tnode\nm\t.link\t%s\nm\t.enabled\t%s\ns\tsubscription\ns\t.enabled\t%s\n' "$manual" "$2" "$1" > "$ZGZ_TEST_SECTIONS"
}
build_check() {
	rig_set sources "$1"
	sh "$RIG/lib/zgz-nodes" build > "$RIG/build.log" 2>&1
	check "$?" "$3" "$4: exit status"
	check "$(cut -f4 "$RIG/run/candidates.tsv" | paste -sd, -)" "$2" "$4: candidates"
}

# Local file references resolve only for administrator-configured nodes.
(
	. "$RIG/lib/zgz-common.sh"
	umask 077
	dir="$ZGZ_ETC/secrets/wireguard-office"
	mkdir -p "$dir"
	profile='wireguard+file://office@vpn.example:51820?address=10.0.0.2%2F32&publickey=AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI%3D&psk_file=1'
	private='AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE='
	psk='AwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwM='
	printf '%s\n' "$profile" > "$dir/identity"
	printf '%s\n' "$private" > "$dir/private.key"
	printf '%s\n' "$psk" > "$dir/preshared.key"
	rig_set localwg.link "$profile#Office"
	rig_set node localwg
	[ -z "$(printf '%s\n' "$profile" | LC_ALL=C awk -f "$RIG/lib/zgz-parse")" ] || exit 1
	record="$(node_records localwg 1 0 1)" || exit 1
	if node_records localwg 1 >/dev/null; then exit 1; fi
	if node_records localwg 1 1 1 >/dev/null; then exit 1; fi
	if section_links localwg >/dev/null; then exit 1; fi
	[ "$(printf '%s\n' "$record" | cut -f3,4,5)" = "$(printf 'wireguard\tvpn.example\t51820')" ] || exit 1
	printf '%s\n' "$record" | grep -qF "\"secretKey\":\"$private\"" || exit 1
	printf '%s\n' "$record" | grep -qF "\"preSharedKey\":\"$psk\"" || exit 1
	sh "$RIG/lib/zgz-probe" use localwg >/dev/null 2>&1 || exit 1
	[ "$(cat "$ZGZ_LOCAL_WG_MARK")" = localwg ] || exit 1
	wireguard_local_selected_valid || exit 1
	printf '%s\n' "$psk" > "$dir/rotated"
	mv "$dir/rotated" "$dir/private.key"
	if wireguard_local_selected_valid; then exit 1; fi
	sh "$RIG/lib/zgz-probe" use localwg >/dev/null 2>&1 || exit 1
	wireguard_local_selected_valid || exit 1
	record="$(node_records localwg 1 0 1)" || exit 1
	printf '%s\n' "$record" | grep -qF "\"secretKey\":\"$psk\"" || exit 1
	for invalid in "$profile&psk_file=1" "$profile&presharedkey=unsafe" \
		"$(printf '%s' "$profile" | sed 's/vpn\.example/other.example/')" \
		"$(printf '%s' "$profile" | sed 's/:51820/:65536/')" \
		"$(printf '%s' "$profile" | sed 's/office@/..%2Foffice@/')"; do
		if wireguard_local_link "$invalid" >/dev/null; then exit 1; fi
	done
	chmod 0644 "$dir/private.key"
	if node_records localwg 1 0 1 >/dev/null; then exit 1; fi
	chmod 0600 "$dir/private.key"
	printf '%s\000' "$psk" > "$dir/private.key"
	if node_records localwg 1 0 1 >/dev/null; then exit 1; fi
	printf '%s\n' "$psk" > "$dir/private.key"
	mv "$dir/private.key" "$dir/saved"
	ln -s "$dir/saved" "$dir/private.key"
	if node_records localwg 1 0 1 >/dev/null; then exit 1; fi
	rm "$dir/private.key"
	ln "$dir/saved" "$dir/private.key"
	if node_records localwg 1 0 1 >/dev/null; then exit 1; fi
	rm "$dir/saved"
	mv "$dir/preshared.key" "$dir/preshared.saved"
	if node_records localwg 1 0 1 >/dev/null; then exit 1; fi
	if wireguard_local_selected_valid; then exit 1; fi
	sh "$RIG/lib/zgz-probe" use localwg >/dev/null 2>&1
	[ "$?" = 2 ] || exit 1
	mv "$dir/preshared.saved" "$dir/preshared.key"
	rig_set sources own
	printf 'localwg\tnode\nlocalwg\t.link\t%s\nlocalwg\t.enabled\t1\n' "$profile#Office" > "$ZGZ_TEST_SECTIONS"
	# Fixed-only credentials are never included in the automatic pool.
	sh "$RIG/lib/zgz-nodes" build > "$RIG/localwg.log" 2>&1 || true
	[ ! -s "$ZGZ_CANDIDATES" ] || exit 1
	rig_clear
	if wireguard_local_selected_valid; then exit 1; fi
	if crypto_selected_allowed; then exit 1; fi
	rm -f "$ZGZ_BEST" "$ZGZ_BEST_META" "$ZGZ_LOCAL_WG_MARK"
	rm -rf "$dir"
)
check "$?" 0 'local WireGuard keys, rotation, identity binding and fixed-only cache validation'

sections 1 1
printf '%s\n' "$subscription" > "$RIG/run/subs/s.links"
build_check own manual.example 0 'manual only'
mkdir -p "$ZGZ_ETC/subs" "$ZGZ_ETC/profile-edits"
chmod 0755 "$ZGZ_ETC/subs" "$ZGZ_ETC/profile-edits" "$ZGZ_RUN/subs"
printf '%s\n' "$subscription" > "$ZGZ_ETC/nodes.cache"
chmod 0644 "$ZGZ_ETC/nodes.cache"
sh "$RIG/lib/zgz-nodes" status >/dev/null 2>&1
check "$?" 0 'existing caches can still be read'
for dir in "$ZGZ_ETC/subs" "$ZGZ_ETC/profile-edits" "$ZGZ_RUN/subs"; do
	check "$(stat -c %a "$dir")" 700 'cache directory mode repaired'
done
check "$(stat -c %a "$ZGZ_ETC/nodes.cache")" 600 'persistent node cache mode repaired'
rm -f "$ZGZ_ETC/nodes.cache"
mv "$ZGZ_ETC/subs" "$ZGZ_ETC/subs.saved"
mkdir "$RIG/unrelated"
chmod 0755 "$RIG/unrelated"
ln -s "$RIG/unrelated" "$ZGZ_ETC/subs"
sh "$RIG/lib/zgz-nodes" status >/dev/null 2>&1
check "$?" 1 'linked persistent cache directory refused'
check "$(stat -c %a "$RIG/unrelated")" 755 'unrelated directory mode unchanged'
rm "$ZGZ_ETC/subs"
mv "$ZGZ_ETC/subs.saved" "$ZGZ_ETC/subs"
build_check both manual.example,sub.example 0 'all sources'
build_check subs sub.example 0 'usable subscription excludes manual nodes'
sections 0 1
build_check subs manual.example 0 'all subscriptions disabled'
sections 1 1
rm -f "$RIG/run/subs/s.links"
build_check subs manual.example 0 'enabled subscription missing its list'
: > "$RIG/run/subs/s.links"
build_check subs manual.example 0 'enabled subscription has an empty list'
printf 'not a config\n' > "$RIG/run/subs/s.links"
build_check subs manual.example 0 'enabled subscription cannot be parsed'
check "$(uci -q get zirgozar.config.sources)" subs 'fallback preserves subscription preference'
sections 1 0
build_check subs '' 1 'disabled manual node is not a fallback'
sections 1 1
printf '%s\n' "$subscription" > "$RIG/run/subs/s.links"
build_check subs sub.example 0 'recovered subscription replaces fallback'
printf 'n0\n' > "$RIG/run/rejected"
build_check subs sub.example 0 'unchanged candidate list'
check "$(cat "$RIG/run/rejected")" n0 'unchanged list preserves rejected nodes'
build_check own manual.example 0 'source switch reassigns n0 to a manual node'
if [ ! -e "$RIG/run/rejected" ]; then ok 'changed list clears rejected tags'; else bad 'changed list clears rejected tags'; fi
printf 'n0\n' > "$RIG/run/rejected"
sections 1 0
build_check own '' 1 'candidate list becomes empty'
if [ ! -e "$RIG/run/rejected" ]; then ok 'empty list clears rejected tags'; else bad 'empty list clears rejected tags'; fi
printf '#!/bin/sh\nexit 0\n' > "$RIG/bin/pgrep"
chmod +x "$RIG/bin/pgrep"
printf 'ready\n' > "$RIG/run/status"
build_check own '' 1 'empty future list while connected'
check "$(cat "$RIG/run/message" 2>/dev/null)" '' 'active tunnel clears stale empty-list warning'
printf 'A different warning\n' > "$RIG/run/message"
build_check own '' 1 'empty future list preserves other warnings'
check "$(cat "$RIG/run/message")" 'A different warning' 'unrelated warning remains visible'
rm -f "$RIG/bin/pgrep" "$RIG/run/status" "$RIG/run/message"

rig_set old.link "$manual"
rig_set old.name original
check "$(printf '%s\n' "$manual" | sh "$RIG/lib/zgz-nodes" dupof)" "$(printf 'old\toriginal')" 'existing node is a duplicate'
check "$(printf '%s\n' "$manual" | DUP_SCOPE=new sh "$RIG/lib/zgz-nodes" dupof)" '' 'pending deletion excluded from duplicates'
check "$(printf '%s\n' "$manual" | DUP_SCOPE='' sh "$RIG/lib/zgz-nodes" dupof)" '' 'empty staged list excludes committed nodes'
check "$(printf '%s\n' "$manual" | DUP_SCOPE=old,new sh "$RIG/lib/zgz-nodes" dupof)" "$(printf 'old\toriginal')" 'visible existing duplicate still rejected'
printf 'client\nproto udp\nremote vpn.example 1194\n' > "$RIG/profile.ovpn"
mv "$RIG/bin/uci" "$RIG/bin/uci-original"
cat > "$RIG/bin/uci" <<'UCI'
#!/bin/sh
case "$*" in
  *' get zirgozar.vpn.link') cat "$ZGZ_RUN/../profile.ovpn" ;;
  *' get zirgozar.vpn.name') echo Office ;;
  *' show zirgozar') echo 'zirgozar.vpn=node' ;;
  *) exec "$(dirname "$0")/uci-original" "$@" ;;
esac
UCI
chmod +x "$RIG/bin/uci"
check "$(sh "$RIG/lib/zgz-nodes" dupof < "$RIG/profile.ovpn")" "$(printf 'vpn\tOffice')" 'OpenVPN profile duplicate detected'
check "$(DUP_SCOPE=old,new sh "$RIG/lib/zgz-nodes" dupof < "$RIG/profile.ovpn")" '' 'deleted OpenVPN profile can be imported again'
mv "$RIG/bin/uci-original" "$RIG/bin/uci"
echo '== subscription choices from links and parsed JSON records'
sections 1 1
rm -f "$RIG/run/subs/s.tsv"
printf '%s\n' "$subscription" > "$RIG/run/subs/s.links"
sh "$RIG/lib/zgz-nodes" subnodes > "$RIG/choices.tsv"
check "$(cut -f4 "$RIG/choices.tsv")" sub.example 'link subscription appears in choices'
LC_ALL=C awk -f "$RIG/lib/zgz-parse" <<'JSON' > "$RIG/run/subs/s.tsv"
[{"remarks":"Custom JSON","outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"json.example","port":443,"users":[{"id":"11111111-2222-3333-4444-555555555555","encryption":"none"}]}]},"streamSettings":{"network":"xhttp","security":"tls","tlsSettings":{"serverName":"json.example"},"xhttpSettings":{"path":"/custom","mode":"auto"}}}]}]
JSON
sh "$RIG/lib/zgz-nodes" subnodes > "$RIG/choices.tsv"
check "$(cut -f4 "$RIG/choices.tsv")" json.example 'parsed JSON takes precedence over cached link choices'
check "$(cut -f6 "$RIG/choices.tsv")" 'Custom JSON' 'profile name survives subscription choice'
if awk -F'\t' 'NF == 7 && $7 ~ /^[0-9a-f]+$/ { found=1 } END { exit !found }' "$RIG/choices.tsv"; then
	ok 'JSON choice includes the fingerprint used to resolve the selected node'
else bad 'JSON choice fingerprint missing'; fi
rm -f "$RIG/run/subs/s.links"
sh "$RIG/lib/zgz-nodes" subnodes > "$RIG/choices.tsv"
check "$(cut -f4 "$RIG/choices.tsv")" json.example 'JSON choices work without a links file'
mkdir "$RIG/resolve"
ref='sub:s:vless|json.example|443|Custom JSON'
check "$(ZGZ_RESOLVE_DIR="$RIG/resolve" "$RIG/lib/zgz-nodes" resolve "$ref" | cut -f4)" json.example 'balancing resolution captures the parsed list'
rm -f "$RIG/run/subs/s.tsv"
check "$(ZGZ_RESOLVE_DIR="$RIG/resolve" "$RIG/lib/zgz-nodes" resolve "$ref" | cut -f4)" json.example 'balancing members share the same list during a refresh'
cp "$RIG/resolve/s.tsv" "$RIG/run/subs/s.tsv"
sections 0 1
check "$(sh "$RIG/lib/zgz-nodes" subnodes | wc -l | tr -d ' ')" 0 'disabled JSON subscription is excluded'
echo '== concurrent list writers'
sections 1 1
rig_set sources both
rm -f "$RIG/run/subs/s.tsv"
printf '%s\n' "$subscription" > "$RIG/run/subs/s.links"
real_awk=$(command -v awk)
export real_awk RIG
cat > "$RIG/bin/awk" <<'AWK'
#!/bin/sh
case "$*" in *'/zgz-parse'*) sleep 0.2 ;; esac
exec "$real_awk" "$@"
AWK
chmod +x "$RIG/bin/awk"
pids=''
for n in 1 2 3 4 5 6; do
 sh "$RIG/lib/zgz-nodes" build > "$RIG/build-$n.log" 2>&1 &
 pids="$pids $!"
done
writers_ok=1
for pid in $pids; do wait "$pid" || writers_ok=0; done
check "$writers_ok" 1 'all simultaneous builds finish successfully'
check "$(cut -f4 "$RIG/run/candidates.tsv" | paste -sd, -)" manual.example,sub.example 'simultaneous builds preserve the full list'
rm -f "$RIG/bin/awk"
mkdir "$RIG/run/nodes-write.lock"
echo 999999999 > "$RIG/run/nodes-write.lock/pid"
build_check both manual.example,sub.example 0 'recover interrupted writer lock'
if [ ! -d "$RIG/run/nodes-write.lock" ]; then ok 'writer lock released'; else bad 'writer lock leaked'; fi
printf 's\tsubscription\ns\t.enabled\t1\ns\t.content\t%s\n' "$subscription" > "$ZGZ_TEST_SECTIONS"
printf '\nconfig_list_foreach() { :; }\n' >> "$RIG/lib/zgz-common.sh"
: > "$RIG/run/candidates.tsv"
sh "$RIG/lib/zgz-nodes" fetch all > "$RIG/fetch.log" 2>&1
check "$?" 0 'subscription fetch succeeds'
check "$(cut -f4 "$RIG/run/candidates.tsv")" sub.example 'subscription fetch publishes its nodes without reconnecting'
echo '== subscription provenance and independent deletion'
printf 'm\tnode\nm\t.link\t%s\nm\t.enabled\t1\ns\tsubscription\ns\t.enabled\t1\ns\t.name\tAlpha "one"\nt\tsubscription\nt\t.enabled\t1\nt\t.name\tBeta\n' "$manual" > "$ZGZ_TEST_SECTIONS"
printf '%s\n' "$subscription" > "$RIG/run/subs/s.links"
printf '%s\n%s\n' "$subscription" 'vless://11111111-2222-3333-4444-555555555555@third.example:443?security=tls#third' > "$RIG/run/subs/t.links"
build_check both manual.example,sub.example,third.example 0 'multiple active subscriptions'
. "$RIG/lib/zgz-common.sh"
meta_get() { :; }
eval "$(sed -n '/^method_nodes() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/luci.zirgozar")"
method_nodes > "$RIG/groups.json"
python3 - "$RIG/groups.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]));nodes={n['host']:n for n in d['nodes']}
assert nodes['manual.example']['sources']==['manual']
assert nodes['sub.example']['sources']==['sub:s','sub:t']
assert nodes['third.example']['sources']==['sub:t']
assert next(g for g in d['groups'] if g['id']=='sub:s')['name']=='Alpha "one"'
PY
check "$?" 0 'RPC keeps exact source membership and escaped subscription names'
edit_tag="$(awk -F'\t' '$4=="sub.example" {print $1}' "$RIG/run/candidates.tsv")"
printf 'n0\tEdited\tvless\tedited.example\t8443\t{"protocol":"vless","settings":{"vnext":[{"address":"edited.example","port":8443,"users":[]}]}}\n' | sh "$RIG/lib/zgz-nodes" save-record sub:s "$edit_tag" >/dev/null 2>&1
check "$?" 0 'edit a node inside one subscription'
method_nodes > "$RIG/edited.json"
python3 - "$RIG/edited.json" <<'PY'
import json,sys
nodes={n['host']:n for n in json.load(open(sys.argv[1]))['nodes']}
assert nodes['edited.example']['sources']==['sub:s']
assert nodes['edited.example']['port']==8443
assert nodes['sub.example']['sources']==['sub:t']
assert nodes['manual.example']['sources']==['manual']
PY
check "$?" 0 'subscription edit leaves shared original and manual configs unchanged'
edit_tag="$(awk -F'\t' '$4=="edited.example" {print $1}' "$RIG/run/candidates.tsv")"
printf 'n0\tEdited again\tvless\tsecond.example\t443\t{}\n' | sh "$RIG/lib/zgz-nodes" save-record sub:s "$edit_tag" >/dev/null 2>&1
check "$?" 0 'edit the same subscription node again'
check "$(wc -l < "$RIG/etc/subs/s.edited" | tr -d ' ')" 1 'second edit replaces the first override'
rm -f "$RIG/etc/subs/s.edited"
sh "$RIG/lib/zgz-nodes" build >/dev/null 2>&1
shared_tag="$(awk -F'\t' '$4=="sub.example" {print $1}' "$RIG/run/candidates.tsv")"
sh "$RIG/lib/zgz-nodes" drop-sub-node s "$shared_tag" >/dev/null 2>&1
check "$?" 0 'delete one subscription node'
method_nodes > "$RIG/deleted-one.json"
python3 - "$RIG/deleted-one.json" <<'PY'
import json,sys
nodes={n['host']:n for n in json.load(open(sys.argv[1]))['nodes']}
assert nodes['sub.example']['sources']==['sub:t']
assert nodes['third.example']['sources']==['sub:t']
assert nodes['manual.example']['sources']==['manual']
PY
check "$?" 0 'individual deletion preserves other subscription membership and unrelated nodes'
sh "$RIG/lib/zgz-nodes" forget s >/dev/null 2>&1
method_nodes > "$RIG/groups-after.json"
python3 - "$RIG/groups-after.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]));nodes={n['host']:n for n in d['nodes']}
assert len(nodes)==3
assert nodes['sub.example']['sources']==['sub:t']
assert nodes['manual.example']['sources']==['manual']
PY
check "$?" 0 'clearing one subscription keeps manual nodes and shared nodes from other subscriptions'
echo '== the bundled subscription is removed on upgrade'
check "$(grep -c "^config subscription '" "$RIG_SRC/package/zirgozar/files/zirgozar.config")" 0 'new installs ship without a subscription'
export STOCK_PATTERNIHA="$RIG/stock-patterniha"
cat > "$STOCK_PATTERNIHA" <<'UCI'
zirgozar.patterniha=subscription
zirgozar.patterniha.name='Patterniha-F'
zirgozar.patterniha.url='https://raw.githubusercontent.com/patterniha/Free-Configs/main/configs.txt'
zirgozar.patterniha.enabled='1'
zirgozar.patterniha.update_week_mode='refresh'
zirgozar.patterniha.update_minute_offset='0'
UCI
mv "$RIG/bin/uci" "$RIG/bin/uci-original"
cat > "$RIG/bin/uci" <<'UCI'
#!/bin/sh
case "$*" in
	'-q show zirgozar.patterniha') cat "$STOCK_PATTERNIHA" 2>/dev/null ;;
	'-q get zirgozar.patterniha') [ -f "$STOCK_PATTERNIHA" ] && echo subscription ;;
	'-q get zirgozar.patterniha.url') sed -n "s/^zirgozar.patterniha.url='\(.*\)'$/\1/p" "$STOCK_PATTERNIHA" ;;
	'-q delete zirgozar.patterniha') rm -f "$STOCK_PATTERNIHA"; sed -i '/^patterniha[[:space:]]/d' "$ZGZ_TEST_SECTIONS" ;;
	'-q delete zirgozar.config.node') sed -i '/^node=/d' "$ZGZ_TEST_UCI" ;;
	*) exec "$(dirname "$0")/uci-original" "$@" ;;
esac
UCI
chmod +x "$RIG/bin/uci"
mkdir -p "$RIG/etc/subs" "$RIG/run/subs"
printf 'saved choices\n' > "$RIG/etc/subs/patterniha.edited"
sh "$RIG/lib/zgz-nodes" retire-patterniha
[ -f "$STOCK_PATTERNIHA" ] && ok 'migration preserves edited subscription nodes' || bad 'migration removed edited nodes'
rm -f "$RIG/etc/subs/patterniha.edited"
printf 'deleted node fixture
' > "$RIG/run/subs/patterniha.deleted"
sh "$RIG/lib/zgz-nodes" retire-patterniha
[ -f "$STOCK_PATTERNIHA" ] && ok 'migration preserves subscription node deletions' || bad 'migration discarded node deletions'
rm -f "$RIG/run/subs/patterniha.deleted"
cp "$STOCK_PATTERNIHA" "$RIG/patterniha.original"
printf "zirgozar.patterniha.chain_proxy='1'\n" >> "$STOCK_PATTERNIHA"
sh "$RIG/lib/zgz-nodes" retire-patterniha
[ -f "$STOCK_PATTERNIHA" ] && ok 'migration preserves a customized subscription' || bad 'migration removed customized settings'
cp "$RIG/patterniha.original" "$STOCK_PATTERNIHA"
printf '%s\n' "$subscription" > "$RIG/run/subs/patterniha.links"
printf '%s\n' "$subscription" > "$RIG/run/subs/user_added.links"
rig_set node 'sub:patterniha:vless|sub.example|443|subscription'
printf 'sub=patterniha\n' > "$RIG/etc/best.meta"
printf '{}\n' > "$RIG/etc/best.json"
sh "$RIG/lib/zgz-nodes" retire-patterniha
check "$?" 0 'upgrade migration succeeds'
[ ! -e "$STOCK_PATTERNIHA" ] && [ ! -e "$RIG/run/subs/patterniha.links" ] && ok 'stock subscription and cache are removed' || bad 'stock subscription survived'
[ -f "$RIG/run/subs/user_added.links" ] && ok 'user-added subscription cache is preserved' || bad 'user-added subscription cache was removed'
check "$(uci -q get zirgozar.config.node)" '' 'selection referencing the stock subscription is cleared'
[ ! -e "$RIG/etc/best.meta" ] && [ ! -e "$RIG/etc/best.json" ] && ok 'active choice from the stock subscription is cleared' || bad 'active choice survived'
sh "$RIG/lib/zgz-nodes" retire-patterniha
check "$?" 0 'migration can run again after removal'
rig_report
