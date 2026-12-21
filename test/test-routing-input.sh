#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu

SOURCE="$(dirname "$0")/../package/zirgozar/files/luci.zirgozar"
WORK="$(mktemp -d /tmp/zgz-routing-input.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
sed -n '/^save_routing_setting() {/,/^method_action() {/p' "$SOURCE" | sed '$d' > "$WORK/function.sh"
. "$WORK/function.sh"

fail() { printf '%s\n' "$1"; }
uci() { echo 'unexpected UCI invocation' >&2; exit 1; }

if [ -n "${ZGZ_JSHN_SH:-}" ]; then
	# shellcheck source=/dev/null
	. "$ZGZ_JSHN_SH"
	# OpenWrt jshn uses optional environment variables without nounset guards.
	set +u
	sed -n '/^method_action() {/,/^}/p' "$SOURCE" > "$WORK/action.sh"
	. "$WORK/action.sh"
	printf '%s\n' '{"name":"use_node","arg":"manual"' > "$WORK/bad-request"
	method_action < "$WORK/bad-request" > "$WORK/result"
	[ "$(cat "$WORK/result")" = 'Invalid action request.' ]
	for fixture in '{"name":true,"arg":""}' '{"name":["clear_log"],"arg":""}' '{"name":"led_outage","arg":1}' '{"name":"led_outage","arg":true}' '{"name":"led_outage","arg":{}}'; do
		printf '%s\n' "$fixture" > "$WORK/typed-request"
		method_action < "$WORK/typed-request" > "$WORK/result"
		[ "$(cat "$WORK/result")" = 'Invalid action request.' ]
	done
	for fixture in '{"name":"set_lang"}' '{"name":"set_lang","arg":null}'; do
		printf '%s\n' "$fixture" > "$WORK/typed-request"
		method_action < "$WORK/typed-request" > "$WORK/result"
		[ "$(cat "$WORK/result")" = 'unknown language' ]
	done
	for fn in method_nodeorigins method_nodeconfig method_warp method_geoview method_check; do
		sed -n "/^$fn() {/,/^}/p" "$SOURCE" > "$WORK/rpc.sh"
		. "$WORK/rpc.sh"
	done
	for item in 'method_nodeorigins|Invalid node origins request.' 'method_nodeconfig|Invalid node configuration request.' 'method_warp|Invalid WARP request.' 'method_geoview|Invalid geoview request.'; do
		fn=${item%%|*}
		expected=${item#*|}
		"$fn" < "$WORK/bad-request" > "$WORK/result"
		[ "$(cat "$WORK/result")" = "$expected" ]
	done
	method_check < "$WORK/bad-request" > "$WORK/result"
	[ "$(cat "$WORK/result")" = '{ "ms": 0 }' ] || [ "$(cat "$WORK/result")" = '{"ms":0}' ]
	for item in 'method_nodeorigins|tags|Invalid node origins request.' 'method_nodeconfig|sid|Invalid node configuration request.' 'method_warp|sid|Invalid WARP request.' 'method_geoview|action|Invalid geoview request.' 'method_geoview|value|Invalid geoview request.'; do
		fn=${item%%|*}; item=${item#*|}; field=${item%%|*}; expected=${item#*|}
		for value in 1 true null '[]' '{}'; do
			if [ "$field" = action ]; then
				printf '{"action":%s,"value":"example.com"}\n' "$value" > "$WORK/typed-request"
			else
				printf '{"action":"lookup","%s":%s}\n' "$field" "$value" > "$WORK/typed-request"
			fi
			"$fn" < "$WORK/typed-request" > "$WORK/result"
			[ "$(cat "$WORK/result")" = "$expected" ]
		done
	done
	for value in 1 true null '[]' '{}'; do
		printf '{"url":%s}\n' "$value" > "$WORK/typed-request"
		method_check < "$WORK/typed-request" > "$WORK/result"
		[ "$(cat "$WORK/result")" = '{ "ms": 0 }' ] || [ "$(cat "$WORK/result")" = '{"ms":0}' ]
	done
	printf '%s\n' '{"name":"check_site_custom","arg":"{\"title\":\"ok\",\"url\":\"https://example.com\""}' > "$WORK/bad-request"
	method_action < "$WORK/bad-request" > "$WORK/result"
	[ "$(cat "$WORK/result")" = 'Could not save settings.' ]
	printf '%s\n' '{"name":"amnezia_captcha","arg":"{\"solution\":\"AB12\",\"link\":\"fixture\""}' > "$WORK/bad-request"
	method_action < "$WORK/bad-request" > "$WORK/result"
	[ "$(cat "$WORK/result")" = 'Invalid Amnezia verification request.' ]
	printf '%s\n' '{"name":"aether_scan_start","arg":"{\"sid\":\"fixture\""}' > "$WORK/bad-request"
	method_action < "$WORK/bad-request" > "$WORK/result"
	[ "$(cat "$WORK/result")" = 'Invalid Aether draft.' ]
	if save_routing_setting '{"key":"block_quic","value":"auto"' > "$WORK/result"; then
		echo 'malformed routing JSON accepted' >&2
		exit 1
	fi
	[ "$(cat "$WORK/result")" = 'Invalid routing setting.' ]
	for fixture in '{"key":"block_quic","value":1}' '{"key":"block_quic","value":false}' '{"key":"block_quic","value":[]}' '{"key":"block_quic","value":{}}'; do
		if save_routing_setting "$fixture" > "$WORK/result"; then
			echo "invalid block_quic value accepted: $fixture" >&2
			exit 1
		fi
		[ "$(cat "$WORK/result")" = 'Invalid routing setting.' ]
	done
	echo 'RPC input: actual jshn rejected malformed JSON and invalid field types before backend calls'
	exit 0
fi

json_load() { return 0; }
jshn() { return 0; }
# These fixture variables are consumed by dynamically loaded production functions.
# shellcheck disable=SC2034
json_get_var() { case "$2" in key) key=block_quic ;; value) value=1 ;; esac; }
# These fixture variables are consumed by dynamically loaded production functions.
# shellcheck disable=SC2034
json_get_type() { kind="$fixture_type"; }
for fixture_type in int boolean array object; do
	if save_routing_setting fixture > "$WORK/result"; then
		echo "invalid block_quic type accepted: $fixture_type" >&2
		exit 1
	fi
	[ "$(cat "$WORK/result")" = 'Invalid routing setting.' ]
done
echo 'Routing input: invalid block_quic types rejected before UCI'
