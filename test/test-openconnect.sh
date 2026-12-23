#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
. "$(dirname "$0")/rig.sh"
REAL_UCODE="$(command -v ucode 2>/dev/null || true)"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
DIR="$ZGZ_RUN/tests"
mkdir -p "$DIR"
sed -n '/^endpoint_url_ms() (/,/^do_url() {/p' "$ZGZ_LIB/zgz-test" | sed '$d' > "$RIG/oc-functions"
. "$RIG/oc-functions"
cat > "$RIG/bin/ucode" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$ZGZ_RUN/ucode.args"
if [ "${REQUIRE_PIN:-0}" = 1 ]; then
	grep -qx 'certpin=1' "$ZGZ_RUN/ucode.args" || exit 1
fi
echo '{}'
EOF
cat > "$RIG/core/sing-box" <<'EOF'
#!/bin/sh
case "$1" in
 version) [ "$OC_MODE" = unsupported ] || printf '%s\n' 'sing-box version 1.15.0' 'Tags: with_openconnect,with_quic' ;;
 check) exit 0 ;;
 run) echo $$ > "$ZGZ_RUN/oc.pid"; trap 'exit 0' TERM INT; while :; do sleep 1; done ;;
esac
EOF
cat > "$RIG/bin/curl" <<'EOF'
#!/bin/sh
n=$(cat "$ZGZ_RUN/curl.count" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" > "$ZGZ_RUN/curl.count"
for arg in "$@"; do url="$arg"; done
case "$OC_MODE" in
 ready) if [ "$n" -le 2 ]; then for f in "$ZGZ_RUN"/tests/oc-test.*/run.log; do echo 'endpoint is not ready yet' >> "$f"; done; exit 1; fi ;;
 certificate) for f in "$ZGZ_RUN"/tests/oc-test.*/run.log; do echo 'client terminated: certificate mismatch' >> "$f"; done; exit 1 ;;
 fallback) [ "$url" = https://www.google.com/generate_204 ] || exit 1 ;;
 default) [ "$url" = https://www.gstatic.com/generate_204 ] || exit 1 ;;
 custom) exit 1 ;;
esac
echo 0.123
EOF
chmod +x "$RIG/bin/ucode" "$RIG/bin/curl" "$RIG/core/sing-box"
singbox_path() { echo "$RIG/core/sing-box"; }
singbox_lx_path() { echo "$RIG/core/missing"; }
export OC_MODE
for OC_MODE in ready fallback certificate custom unsupported default; do
 rm -f "$ZGZ_RUN/curl.count" "$ZGZ_RUN/oc.pid"
 case "$OC_MODE" in
  default) sed -i '/^test_url=/d' "$ZGZ_TEST_UCI" ;;
  custom) rig_set test_url https://custom.example/check ;;
  *) rig_set test_url http://www.gstatic.com/generate_204 ;;
 esac
 result=$(endpoint_url_ms '{"type":"openconnect","server":"test.example","port":443}' 2>/dev/null) || true
 case "$OC_MODE" in
  ready) check "$result" 123 'waits for endpoint authentication before reporting latency'; check "$(cat "$ZGZ_RUN/curl.count")" 3 'readiness errors are retried' ;;
  fallback) check "$result" 123 'stock HTTP probe has an HTTPS control' ;;
  certificate) check "$result" 0 'certificate failure is a failed connection, not unsupported' ;;
  custom) check "$result" 0 'explicit test URL remains authoritative'; check "$(cat "$ZGZ_RUN/curl.count")" 1 'custom probe does not silently try another site' ;;
  default) check "$result" 123 'unset probe uses HTTPS Gstatic'; check "$(cat "$ZGZ_RUN/curl.count")" 1 'HTTPS default succeeds without fallback' ;;
  unsupported) check "$result" -2 'missing OpenConnect core is reported as unsupported' ;;
 esac
 if [ -e "$ZGZ_RUN/oc.pid" ] && kill -0 "$(cat "$ZGZ_RUN/oc.pid")" 2>/dev/null; then bad "$OC_MODE leaves a test process"; else ok "$OC_MODE reaps the test process"; fi
 if [ -d "$DIR/.oc-lock" ] || find "$DIR" -name 'oc-test.*' | grep -q .; then bad "$OC_MODE leaves credentials or a lock"; else ok "$OC_MODE removes temporary credentials and lock"; fi
done
OC_MODE=fallback
rig_set test_url https://www.gstatic.com/generate_204
rm -f "$ZGZ_RUN/curl.count"
result=$(endpoint_url_ms '{"type":"hysteria2","server":"test.example","port":443}' hysteria2 2>/dev/null) || true
check "$result" 123 'Hysteria2 URL testing uses a QUIC-capable helper'
grep -qx 'certpin=1' "$ZGZ_RUN/ucode.args" && ok 'URL testing passes the selected core pinning capability' || bad 'URL testing lost certificate pinning support'
sed 's/1\.15\.0/1.14.6/' "$RIG/core/sing-box" > "$RIG/core/sing-box-old"
chmod +x "$RIG/core/sing-box-old"
singbox_path() { echo "$RIG/core/sing-box-old"; }
singbox_lx_path() { echo "$RIG/core/sing-box"; }
node='{"type":"hysteria2","server":"test.example","port":443,"pin":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"}'
printf '%s\n' "$node" > "$ZGZ_ETC/bridge.json"
check "$(engine_singbox_path)" "$RIG/core/sing-box" 'Automatic engine selection uses the installed core with pinning support'
rm -f "$ZGZ_ETC/bridge.json"
result=$(REQUIRE_PIN=1 endpoint_url_ms "$node" hysteria2 2>/dev/null) || true
check "$result" 123 'Pinned Hysteria2 URL testing tries the installed core with pinning support'
sed -n '/^cmd_live() {/,/^}/p' "$ZGZ_LIB/zgz-test" > "$RIG/oc-live"
. "$RIG/oc-live"
sed -n '/^subscription_test_engine() {/,/^}/p' "$ZGZ_LIB/zgz-test" > "$RIG/sub-test-engine"
. "$RIG/sub-test-engine"
rig_set provider.vless_type singbox
rig_set provider.ss_type xray
check "$(subscription_test_engine 'sub:provider:vless|test.example|443|label' vless)" singbox 'VLESS test uses the subscription core choice'
check "$(subscription_test_engine 'sub:provider:shadowsocks|test.example|443|label' shadowsocks)" xray 'Shadowsocks test uses the subscription core choice'
bridge_type() { echo "$OC_ACTIVE"; }
OC_MODE=fallback; OC_ACTIVE=openconnect
rig_set test_url http://www.gstatic.com/generate_204
rm -f "$ZGZ_RUN/curl.count"
result=$(cmd_live) || true
check "$result" 123 'live OpenConnect health uses the same HTTPS control'
rig_set test_url https://custom.example/check
result=$(cmd_live) || true
check "$result" 0 'live health respects an explicit probe URL'
rig_set test_url http://www.gstatic.com/generate_204
OC_ACTIVE=wireguard
result=$(cmd_live) || true
check "$result" 0 'OpenConnect fallback does not change other protocols'
# The built-in server trust applies to every translator call, including
# candidate probes and the native engine, without weakening other servers.
if [ -n "$REAL_UCODE" ]; then
	pin='pin-sha256:Oy/sb1sK7ypwJrJMDDhHMumz4HX+8qYJQC6oZlCPGHA='
	for scenario in known explicit other port insecure nested; do
		case "$scenario" in
			known) node='{"type":"openconnect","server":"ir.farhany.net","port":2050}' ;;
			explicit) node='{"type":"openconnect","server":"ir.farhany.net","port":2050,"fingerprint":"pin-sha256:custom"}' ;;
			other) node='{"type":"openconnect","server":"example.org","port":2050}' ;;
			port) node='{"type":"openconnect","server":"ir.farhany.net","port":443}' ;;
			nested) node='{"type":"openconnect","server":"example.org","port":443,"tls_options":{"insecure":true}}' ;;
			insecure) node='{"type":"openconnect","server":"ir.farhany.net","port":2050,"insecure":true}' ;;
		esac
		printf '%s\n' "$node" > "$RIG/run/trust-node.json"
		if "$REAL_UCODE" "$RIG_SRC/package/zirgozar/files/zgz-sbconfig" mode=bridge bridge="$RIG/run/trust-node.json" > "$RIG/run/trust-config.json"; then
			case "$scenario" in
				insecure|nested) bad 'OpenConnect accepted a TLS bypass' ;;
				known) grep -q "$pin" "$RIG/run/trust-config.json" && ok 'known OpenConnect server gets its verified pin automatically' || bad 'known server has no pin' ;;
				explicit) grep -q 'pin-sha256:custom' "$RIG/run/trust-config.json" && ok 'explicit server pin takes priority' || bad 'explicit pin replaced' ;;
				*) if grep -q "$pin" "$RIG/run/trust-config.json"; then bad "built-in pin incorrectly applied: $scenario"; else ok "built-in pin does not override $scenario"; fi ;;
			esac
		elif [ "$scenario" = insecure ] || [ "$scenario" = nested ]; then
			ok 'OpenConnect refuses unverified authentication'
		else bad "OpenConnect trust translation: $scenario"; fi
	done
	for node in '{"type":"hysteria2","server":"example.org","port":443,"insecure":true}' \
		'{"type":"trusttunnel","native":{"type":"trusttunnel","tls":{"insecure":true}}}' \
		'{"type":"hysteria2","realm":"realm+http://fixture@example.org/test"}'; do
		printf '%s\n' "$node" > "$RIG/run/trust-node.json"
		if "$REAL_UCODE" "$RIG_SRC/package/zirgozar/files/zgz-sbconfig" mode=bridge lxcore=1 bridge="$RIG/run/trust-node.json" > "$RIG/run/trust-config.json" 2>/dev/null; then
			bad "unsafe HTTP authentication rendered"
		else
			ok "unsafe HTTP authentication rejected"
		fi
	done
fi

rig_report
