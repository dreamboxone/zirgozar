#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export ZGZ_RUN="$tmp" ZGZ_ETC="$tmp"
. ./package/zirgozar/files/zgz-common.sh
echo '{"type":"ssrust"}' > "$tmp/bridge.json"
echo '{"protocol":"socks","settings":{"address":"127.0.0.1","port":10808}}' > "$ZGZ_BEST"
uci() { return 0; }
cfg() {
	if [ "$1" = "$fixture_key" ]; then echo "$value"; return; fi
	case "$1" in
		dns_mode) echo off ;;
		dns_hijack|stats_enabled) echo 0 ;;
		tcp_proxy_way) echo tproxy ;;
		encrypted_dns_policy) echo proxy ;;
		*) echo "$2" ;;
	esac
}
cfg_bool() { cfg "$@"; }
client() { echo --tcp-redir; }
firewall_backend() { echo nft; }
nft_probe() { return 1; }
fixture_key=''
[ "$(prepare_forwarder xray client)" = sslocal ]
if prepare_forwarder singbox client; then exit 1; fi
for pair in stats_enabled:1 dns_mode:dnsmasq dns_hijack:1 ipv6:proxy route_ir:1 route_cn:1 route_ru:1 acl_enable:1 block_ads:1 preproxy_enabled:1 tcp_proxy_way:redirect node_socks_port:1082 bridge_port:65536 tproxy_port:0 node_socks_bind_local:0 node_http_port:8080 direct_domain:example.org; do
	fixture_key="$(echo "$pair" | cut -d: -f1)"
	value="$(echo "$pair" | cut -d: -f2)"
	if prepare_forwarder xray client; then echo "Unexpected selection: $pair"; exit 1; fi
done
echo 'Forwarder selection and fallback passed'
fixture_key=stats_enabled
value=1
nft_probe() { [ "$1" = socket ]; }
[ "$(prepare_forwarder xray client)" = sslocal ]
echo 'Native forwarding with kernel counters passed'
export ZGZ_OWN_DIR="$tmp"
printf '%s\n' '#!/bin/sh' 'test "$1" = dns-forward && test "$2" = check' > "$tmp/zgz-amnezia"
chmod +x "$tmp/zgz-amnezia"
cfg() {
	case "$1" in
		remote_dns_protocol) echo "$transport" ;;
		remote_dns) echo "$resolver" ;;
		*) echo "$2" ;;
	esac
}
transport=tcp
resolver='192.0.2.1#5353'
[ "$(simple_dns_target)" = 192.0.2.1:5353 ]
for resolver in 127.0.0.1 192.0.2.300 example.org 192.0.2.1:65536 192.0.2.1:0; do
	if simple_dns_target; then exit 1; fi
done
resolver=192.0.2.1
for transport in tls https quic udp; do
	if simple_dns_target; then exit 1; fi
done
echo 'Tunnel DNS selection passed'
