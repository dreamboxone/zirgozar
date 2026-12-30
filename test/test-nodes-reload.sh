#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>

. "$(dirname "$0")/rig.sh"
rig_setup
. "$RIG/lib/zgz-common.sh"
sed -i "s|^\. /lib/functions.sh|. $RIG_SRC/test/functions-stub.sh|" "$RIG/lib/zgz-nodes"
ZGZ_TEST_SECTIONS="$RIG/sections"
export ZGZ_TEST_SECTIONS
rig_set sources own
rig_set node fixed-node
printf '#!/bin/sh\nexit 0\n' > "$RIG/lib/zgz-probe"
chmod +x "$RIG/lib/zgz-probe"
for fn in reload_service reload_settings reload_xray_family xray_live_core_compatible killswitch_signature; do
	eval "$(sed -n "/^$fn() {/,/^}/p" "$RIG_SRC/package/zirgozar/files/zirgozar.init")"
done
say_status() { :; }
restart() { :; }
STARTED_FLAG="$RIG/run/not-started"
DNS="$RIG/lib/zgz-dns"

for enabled in 0 1; do
	rig_set enabled "$enabled"
	printf 'm\tnode\nm\t.link\tvless://11111111-2222-3333-4444-555555555555@manual.example:443#manual\nm\t.enabled\t1\n' > "$ZGZ_TEST_SECTIONS"
	: > "$RIG/run/candidates.tsv"
	reload_service
	check "$(cut -f4 "$RIG/run/candidates.tsv")" manual.example "apply addition with enabled=$enabled and fixed node"
	: > "$ZGZ_TEST_SECTIONS"
	reload_service
	check "$(wc -l < "$RIG/run/candidates.tsv" | tr -d ' ')" 0 "apply last deletion clears cache with enabled=$enabled"
done

# Selecting an existing node must not rebuild unrelated sources.
printf 'm\tnode\nm\t.link\tvless://11111111-2222-3333-4444-555555555555@unrelated.example:443#unrelated\nm\t.enabled\t1\n' > "$ZGZ_TEST_SECTIONS"
: > "$RIG/run/candidates.tsv"
ZGZ_SELECTED_NODE_ONLY=1 reload_service
check "$(wc -l < "$RIG/run/candidates.tsv" | tr -d ' ')" 0 'node selection skips rebuilding unrelated sources'

# Model committed UCI values while leaving the rig's usual get behavior intact.
model_uci() {
	case "$*" in
		'-q show zirgozar')
			printf '%s\n' 'zirgozar.config=zirgozar'
			awk -F= -v quote="'" '$1 !~ /\./ {
				print "zirgozar.config." $1 "=" quote substr($0, index($0, "=") + 1) quote
			}' "$ZGZ_TEST_UCI" ;;
		*) "$RIG/bin/uci" "$@" ;;
	esac
}
uci() { model_uci "$@"; }
printf '%s\n' ready > "$ZGZ_STATUS"
rig_set node first_node
selection_snapshot > "$ZGZ_RUN/settings.applied"
rig_set node second_node
reload_service
check "$(wc -l < "$RIG/run/candidates.tsv" | tr -d ' ')" 0 'Apply with only a node change skips rebuilding unrelated sources'
rig_set node third_node
rig_set sources 'own sub'
reload_service
check "$(cut -f4 "$RIG/run/candidates.tsv")" unrelated.example 'Apply with a node and source change rebuilds the list'
rig_set sources own
unset -f uci

rig_set enabled 1
STARTED_FLAG="$RIG/run/started"
: > "$STARTED_FLAG"
say_status() { printf '%s\n' "$1" > "$ZGZ_STATUS"; }
tunnel_running() { return 0; }
bridge_wanted() { return 1; }
wanted_engine() { echo xray; }
active_engine() { echo xray; }
core_config() {
	cat "$ZGZ_STATUS" > "$RIG/status-during-build"
	echo 'test configuration error' >&2
	return 1
}
say_status ready
if reload_service; then bad 'invalid settings were accepted'; else ok 'invalid settings were rejected'; fi
check "$(cat "$RIG/status-during-build")" ready 'configuration validation keeps the running tunnel ready'
check "$(cat "$ZGZ_STATUS")" ready 'configuration failure keeps the running tunnel ready'

rig_set core_dir "$RIG/core"
touch "$RIG/core/xray-patterniha"
chmod +x "$RIG/core/xray-patterniha"
RULES="$RIG/bin/no-firewall"
printf '#!/bin/sh\nexit 0\n' > "$RULES"
chmod +x "$RULES"
core_config() {
	case "${1:-xray}" in
		singbox) printf '{"engine":"singbox"}\n' ;;
		*) printf '{}\n' ;;
	esac
}
find_xray() { if patterniha_selected; then patterniha_path; else printf '%s/xray\n' "$RIG/core"; fi; }
start() { printf 'start\n' >> "$RIG/core-swaps"; }
dns_signature() { :; }
core_config xray > "$ZGZ_CONFIG_JSON"
for f in balancing.instances balancing.applied rules.applied dns.applied; do : > "$ZGZ_RUN/$f"; done

printf 'path=%s/core/xray\n' "$RIG" > "$ZGZ_RUN/core.info"
rig_set core_engine xray-patterniha
reload_service
check "$(wc -l < "$RIG/core-swaps" | tr -d ' ')" 1 'manual fork selection replaces the running official core with identical JSON'
printf 'path=%s/core/xray-patterniha\n' "$RIG" > "$ZGZ_RUN/core.info"
rig_set core_engine xray
reload_service
check "$(wc -l < "$RIG/core-swaps" | tr -d ' ')" 2 'returning to Auto replaces the running fork with identical JSON'

active_engine() { echo xray; }
wanted_engine() { echo singbox; }
export STATS="$RULES"
bounded() { return 0; }
printf '{"protocol":"freedom"}\n' > "$ZGZ_BEST"
start() {
	printf '%s\n' "${prepared_engine:?}" > "$RIG/prepared-engine"
	cp "${prepared_config:?}" "$RIG/prepared-config"
}
ZGZ_SELECTED_NODE_ONLY=1 reload_service
check "$(cat "$RIG/prepared-engine")" singbox 'manual cross-engine selection uses a prepared core replacement'
check "$(cat "$RIG/prepared-config")" '{"engine":"singbox"}' 'replacement receives the validated target configuration'

if (
	PASS=0 FAIL=0
	uci() { model_uci "$@"; }
	active_engine() { echo xray; }
	wanted_engine() { echo xray; }
	crypto_selected_allowed() { return 0; }
	core_config() { printf 'render\n' >> "$RIG/family-render"; return 1; }
	bounded() { printf '%s\n' "$3" >> "$RIG/family-check"; }
	start() {
		printf '%s\n' "${prepared_program:?}" > "$RIG/family-target"
		printf '%s%s\n' "${reuse_rules:?}" "${reuse_dns:?}" > "$RIG/family-reuse"
		cp "${prepared_config:?}" "$RIG/family-json"
		printf 'live_outbound=1\npath=%s\n' "$prepared_program" > "$ZGZ_RUN/core.info"
	}
	CORE_PIDFILE="$RIG/run/core.pid"
	printf '%s\n' "$$" > "$CORE_PIDFILE"
	printf 'protocol=vless\n' > "$ZGZ_BEST_META"
	cp "$ZGZ_BEST_META" "$ZGZ_RUN/active.meta"
	printf '{"outbounds":[{"protocol":"freedom","tag":"proxy"}]}\n' > "$ZGZ_CONFIG_JSON"
	printf '#!/bin/sh\nexit 1\n' > "$RIG/core/xray"
	chmod +x "$RIG/core/xray"
	rig_set core_xray "$RIG/core/xray"
	rig_set node family_node
	rig_set core_engine xray
	printf 'live_outbound=1\npath=%s/core/xray\n' "$RIG" > "$ZGZ_RUN/core.info"
	dns_signature > "$ZGZ_RUN/dns.applied"
	killswitch_signature > "$ZGZ_RUN/killswitch.applied"
	selection_snapshot > "$ZGZ_RUN/settings.applied"
	selection_snapshot core_engine > "$ZGZ_RUN/xray-family.applied"
	xray_preflight_key "$ZGZ_CONFIG_JSON" "$RIG/core/xray-patterniha" > "$ZGZ_RUN/xray-family.preflight"
	rig_set core_engine xray-patterniha
	reload_service
	check "$(cat "$RIG/family-target")" "$RIG/core/xray-patterniha" 'engine-only Apply switches to Patterniha'
	cmp -s "$RIG/family-json" "$ZGZ_CONFIG_JSON" && ok 'family switch uses the byte-identical running JSON' || bad 'family switch rewrote the JSON'
	check "$(cat "$RIG/family-reuse")" 11 'family switch retains the firewall and DNS'
	[ ! -e "$RIG/family-check" ] && ok 'a matching preflight skips revalidation' || bad 'a matching preflight was ignored'
	[ ! -e "$RIG/family-render" ] && ok 'family switch skips config generation' || bad 'family switch rendered the config'
	rig_set core_engine xray
	reload_service
	check "$(cat "$RIG/family-target")" "$RIG/core/xray" 'engine-only Apply returns to official Xray'
	check "$(cat "$RIG/family-check")" check-core 'a different executable is validated before replacement'
	rig_set core_engine xray-patterniha
	rig_set loglevel debug
	if reload_service; then bad 'mixed engine and config change skipped rendering'; fi
	[ -e "$RIG/family-render" ] && ok 'a simultaneous config change follows the normal render' || bad 'mixed changes did not render a new config'

	active_engine() {
		case "$(sed -n 's/^path=//p' "$ZGZ_RUN/core.info")" in
			*/singbox*) echo singbox ;;
			*) echo xray ;;
		esac
	}
	wanted_engine() { core_engine; }
	engine_singbox_path() { printf '%s/core/%s\n' "$RIG" "$(cfg core_engine singbox)"; }
	core_config() {
		printf '%s\n' "$(cat "$ZGZ_STATUS")" >> "$RIG/engine-render-states"
		printf '{"engine":"%s"}\n' "$1"
	}
	bounded() { [ "${reject_engine:-0}" = 0 ]; }
	restart() { printf 'restart\n' >> "$RIG/engine-full-restart"; }
	start() {
		printf '%s\n' "$prepared_program" > "$RIG/engine-target"
		printf '%s%s\n' "$reuse_rules" "$reuse_dns" > "$RIG/engine-reuse"
		cp "$prepared_config" "$ZGZ_CONFIG_JSON"
		printf 'path=%s\n' "$prepared_program" > "$ZGZ_RUN/core.info"
	}
	rig_set core_engine xray
	selection_snapshot > "$ZGZ_RUN/settings.applied"
	selection_snapshot core_engine > "$ZGZ_RUN/xray-family.applied"
	: > "$ZGZ_RUN/candidates.tsv"
	for target in singbox singbox-lx xray; do
		rig_set core_engine "$target"
		reload_service || bad "engine-only Apply failed for $target"
		check "$(cat "$RIG/engine-target")" "$RIG/core/$target" "engine-only Apply prepares $target"
		check "$(cat "$RIG/engine-reuse")" 11 "$target retains equivalent firewall and DNS"
	done
	check "$(cat "$RIG/engine-render-states")" "$(printf 'ready\nready\nready')" 'renders once per switch while the old core stays ready'
	[ ! -e "$RIG/engine-full-restart" ] && ok 'plain engine changes skip full restart' || bad 'a plain engine change restarted the entire service'
	[ ! -s "$ZGZ_RUN/candidates.tsv" ] && ok 'plain engine changes skip rebuilding candidates' || bad 'engine changes rebuilt the source list'
	previous_json="$(cat "$ZGZ_CONFIG_JSON")"
	rig_set core_engine singbox
	if reject_engine=1 reload_service; then bad 'rejected sing-box validation replaced the core'; fi
	check "$(cat "$ZGZ_CONFIG_JSON")" "$previous_json" 'failed engine validation keeps the previous config running'
	check "$(cat "$RIG/engine-target")" "$RIG/core/xray" 'failed engine validation leaves the previous executable running'
	printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
	[ "$FAIL" -eq 0 ]
); then ok 'Core-only switching checks passed'; else bad 'Core-only switching checks failed'; fi
rig_set core_engine xray
rig_set core_xray ''
rig_set node fixed-node
rig_set loglevel ''

printf '#!/bin/sh\nexit 1\n' > "$RIG/lib/zgz-probe"
say_status ready
if reload_service; then bad 'an unreadable node was applied'; else ok 'an unreadable node is rejected before restarting'; fi
check "$(cat "$ZGZ_STATUS")" ready 'an unreadable node keeps the old tunnel ready'
check "$(wc -l < "$RIG/core-swaps" | tr -d ' ')" 2 'an unreadable node leaves the old core running'

rpc="$RIG_SRC/package/zirgozar/files/luci.zirgozar"
for fn in method_action apply_selected_node node_selection_in_effect; do
	eval "$(sed -n "/^$fn() {/,/^}/p" "$rpc")"
done
rig_set manual.link 'vless://11111111-2222-3333-4444-555555555555@manual.example:443?security=tls'
NODES="$RIG/bin/rpc-nodes"
PROBE="$RIG/bin/rpc-probe"
cat > "$NODES" <<'NODES'
#!/bin/sh
case "$1:$2" in
	origin:tracked) printf '%s\n' 'sub:s1:vless|example.com|443|Tracked' ;;
	record:tracked|record:measured)
		printf '%s\n' 'vless://11111111-2222-3333-4444-555555555555@example.com:443?security=tls#Tracked' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" ;;
	record:legacy)
		printf '%s\n' 'pptp://test:fixture@192.0.2.1' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" ;;
esac
NODES
printf '#!/bin/sh\n[ "$1:$2" = pick:measured ]\n' > "$PROBE"
chmod +x "$NODES" "$PROBE"
json_load() { :; }
json_get_var() { case "$2" in name) name="$rpc_action" ;; arg) arg="$rpc_arg" ;; esac; }
json_init() { :; }
json_add_boolean() { :; }
json_dump() { :; }
fail() { bad "unexpected RPC error: $*"; }
detach() { printf '%s\n' "$*" >> "$RIG/detached"; }
uci() {
	case "$*" in
		'-q get zirgozar.manual') echo node ;;
		'-q get zirgozar.config.'*) "$RIG/bin/uci" "$@" ;;
		'-q set zirgozar.config.node='*) rig_set node "${3#*=}" ;;
		'-q set zirgozar.config.enabled='*) rig_set enabled "${3#*=}" ;;
		'-q delete zirgozar.config.node') rig_set node '' ;;
		'-q commit zirgozar') return 0 ;;
		*) "$RIG/bin/uci" "$@" ;;
	esac
}
: > "$RIG/detached"
rpc_action=use_node rpc_arg=manual method_action </dev/null
check "$(cat "$RIG/detached")" 'env ZGZ_SELECTED_NODE_ONLY=1 /etc/init.d/zirgozar reload' 'Use asks for reload on a running tunnel'
check "$(cat "$ZGZ_STATUS")" ready 'Use keeps the current tunnel ready during validation'
printf '%s\n' 'section=manual' 'protocol=vless' > "$ZGZ_RUN/active.meta"
rpc_action=use_node rpc_arg=manual method_action </dev/null
check "$(wc -l < "$RIG/detached" | tr -d ' ')" 1 'using the same active node does not queue another reload'
say_message 'last apply failed'
rpc_action=use_node rpc_arg=manual method_action </dev/null
check "$(wc -l < "$RIG/detached" | tr -d ' ')" 2 'the same selection can be retried after a validation error'
rpc_action=pick rpc_arg=tracked method_action </dev/null
check "$(cfg node '')" 'sub:s1:vless|example.com|443|Tracked' 'picking a subscription node saves the original node'
check "$(tail -1 "$RIG/detached")" 'env ZGZ_SELECTED_NODE_ONLY=1 /etc/init.d/zirgozar reload' 'picking a subscription node also asks for reload'
rpc_action=pick rpc_arg=measured method_action </dev/null
check "$(cfg node '')" '' 'an untracked result keeps the configured selection on Auto'
check "$(wc -l < "$RIG/detached" | tr -d ' ')" 4 'each manual pick queues one reload'
check "$(tail -1 "$RIG/detached")" 'env ZGZ_SELECTED_NODE_ONLY=1 /etc/init.d/zirgozar reload' 'applying an untracked result keeps that result selected'
rig_set enabled 0
rpc_action=use_node rpc_arg=manual method_action </dev/null
check "$(cfg node '')" manual 'Use while off saves the node'
check "$(wc -l < "$RIG/detached" | tr -d ' ')" 4 'Use still leaves a disabled tunnel off'
# Selection must refuse an unapproved legacy record before changing UCI or
# queuing a reload. Keep the actual classifier and approval store in this test.
rig_set crypto_policy review
rpc_error=''
fail() { rpc_error="$*"; }
rpc_action=pick rpc_arg=legacy method_action </dev/null
check "$rpc_error" 'The router rejected this configuration under its cryptography settings.' 'RPC rejects unapproved legacy record'
check "$(cfg node '')" manual 'refused legacy selection preserves the configured node'
check "$(wc -l < "$RIG/detached" | tr -d ' ')" 4 'refused legacy selection queues no reload'
for retired_action in legacy_status legacy_approve legacy_revoke; do
	rpc_error=''
	rpc_action="$retired_action" rpc_arg='' method_action </dev/null
	check "$rpc_error" 'unknown action' "RPC rejects retired $retired_action action"
done
# Missing nested RPC fields must not reuse values from the original request.
rpc_error=''
rpc_action=amnezia_captcha rpc_arg='{}' method_action </dev/null
check "$rpc_error" 'Invalid Amnezia verification request.' 'Amnezia import rejects missing link'
rpc_error=''
rpc_action=aether_scan_start rpc_arg='{}' method_action </dev/null
check "$rpc_error" 'Invalid Aether account identifier.' 'Aether scan rejects missing account identifier'

# A saved selection is not necessarily the running selection.
rig_set enabled 1
rig_set node manual
rig_set crypto_policy compatibility
clear_message
say_status ready

printf '%s\n' 'section=other' 'protocol=ikev2' > "$ZGZ_RUN/active.meta"

if node_selection_in_effect manual; then
        bad 'saved selection incorrectly treated as active'
else
        ok 'saved and active node mismatch detected'
fi

printf '%s\n' 'section=manual' 'protocol=vless' > "$ZGZ_RUN/active.meta"

if node_selection_in_effect manual; then
        ok 'matching active selection recognized'
else
        bad 'matching active selection not recognized'
fi


# Missing runtime identity must not imply successful activation.
rm -f "$ZGZ_RUN/active.meta"

if node_selection_in_effect manual; then
        bad 'missing active identity treated as active'
else
        ok 'missing active identity rejected'
fi

# A saved but inactive node must be eligible for retry.
printf '%s\n' 'section=other' 'protocol=ikev2' > "$ZGZ_RUN/active.meta"
: > "$RIG/detached"

rpc_action=use_node rpc_arg=manual method_action </dev/null

check "$(cat "$RIG/detached")" 'env ZGZ_SELECTED_NODE_ONLY=1 /etc/init.d/zirgozar reload' 'mismatched active selection queues reload'

# A matching active node does not need another reload.
printf '%s\n' 'section=manual' 'protocol=vless' > "$ZGZ_RUN/active.meta"

rpc_action=use_node rpc_arg=manual method_action </dev/null

check "$(wc -l < "$RIG/detached" | tr -d ' ')" 1 'matching active selection avoids duplicate reload'


# A subscription reference must match the active selection.
ref='sub:s1:vless|example.com|443|Tracked'
rig_set enabled 1
rig_set node "$ref"
clear_message
say_status ready

hash="$(printf '%s' "$ref" | sha256sum)"
hash="${hash%% *}"

printf '%s\n' 'section=other' 'protocol=ikev2' > "$ZGZ_RUN/active.meta"

if node_selection_in_effect "$ref"; then
        bad 'inactive subscription treated as active'
else
        ok 'subscription selection mismatch detected'
fi

: > "$RIG/detached"
rpc_error=''
rpc_action=pick rpc_arg=tracked method_action </dev/null

check "$rpc_error" '' 'subscription retry accepted'
check "$(cat "$RIG/detached")" 'env ZGZ_SELECTED_NODE_ONLY=1 /etc/init.d/zirgozar reload' 'inactive subscription queues reload'

printf '%s\n' 'section=' "selection_sha256=$hash" > "$ZGZ_RUN/active.meta"

if node_selection_in_effect "$ref"; then
        ok 'active subscription identity recognized'
else
        bad 'active subscription identity rejected'
fi

rpc_action=pick rpc_arg=tracked method_action </dev/null

check "$(wc -l < "$RIG/detached" | tr -d ' ')" 1 'active subscription avoids duplicate reload'

rig_report
