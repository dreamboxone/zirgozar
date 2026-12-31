#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"

for policy in review strict compatibility invalid; do
	rig_set crypto_policy "$policy"
	check "$(crypto_policy)" compatibility 'stored policy does not restrict new selections'
	for proto in vmess vless trojan shadowsocks socks http aether; do
		payload="{\"protocol\":\"$proto\",\"settings\":{}}"
		legacy_allowed "$payload" && ok "$proto accepted under $policy" || bad "$proto rejected under $policy"
	done
done

rig_set bridge_port 24923
printf '%s\n' '{"type":"aether","protocol":"masque","endpoint":"192.0.2.1:443"}' > "$ZGZ_ETC/bridge.json"
printf '%s\n' '{"protocol":"socks","settings":{"address":"127.0.0.1","port":24923},"streamSettings":{"network":"tcp"}}' > "$ZGZ_BEST"
crypto_selected_allowed && ok 'Aether bridge accepts a generated adapter' || bad 'Aether bridge rejected'
printf '%s\n' '{"protocol":"socks","settings":{"address":"127.0.0.1","port":24924},"streamSettings":{"network":"tcp"}}' > "$ZGZ_BEST"
if crypto_selected_allowed 2>/dev/null; then bad 'wrong bridge adapter accepted'; else ok 'wrong bridge adapter rejected'; fi
rm -f "$ZGZ_ETC/bridge.json"
printf '%s\n' '{"protocol":"vless","settings":{}}' > "$ZGZ_BEST"
crypto_selected_allowed && ok 'native VLESS selected without consent' || bad 'native VLESS blocked'

rig_report
