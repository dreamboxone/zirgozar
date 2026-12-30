#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
RIG_ROOT="${RIG_ROOT:-$(mktemp -d /tmp/zgz-ikev2-test.XXXXXX)}"
. "$(dirname "$0")/rig.sh"
rig_setup
node "$RIG_SRC/test/test-ikev2-form.js" || bad 'IKEv2 certificate import or authentication form failed'
if command -v ucode >/dev/null 2>&1; then
	python3 "$RIG_SRC/test/test-ikev2-ca.py" || bad 'IKEv2 CA chain loading failed'
fi
if command -v openssl >/dev/null 2>&1; then
	python3 "$RIG_SRC/test/test-ikev2-intermediates.py" || bad 'IKEv2 offline issuer verification failed'
fi

# Exercise the production helpers without starting IPsec or altering routes.
sed '/^case "$MODE" in/,$d; s/^check() {/ikev2_check() {/' "$RIG/lib/zgz-ikev2" > "$RIG/ikev2-functions"
. "$RIG/ikev2-functions"
resolve_direct() {
 printf '%s:%s\n' "$2" "$ZGZ_DNS_STREAM_FAMILY" > "$ZGZ_RUN/direct.mode"
 [ ! -f "$ZGZ_RUN/direct.answer" ] || cat "$ZGZ_RUN/direct.answer"
}
bounded() { shift; "$@"; }
(
	observations=0
	ip() { printf 'inet 192.0.2.20/32\n'; }
	established() {
		observations=$((observations + 1))
		[ "$observations" = 3 ]
	}
	sleep() { :; }
	wait_session_loss
	[ "$observations" -eq 6 ]
) && ok 'a live CHILD_SA resets the consecutive IKEv2 failure counter' ||
	bad 'a transient IKEv2 status failure restarted the tunnel'
cat > "$RIG/bin/nslookup" <<'SH'
#!/bin/sh
echo "$2" >> "$ZGZ_RUN/dns.calls"
printf 'Server: 127.0.0.1\nAddress: 127.0.0.1:53\nName: test.example\nAddress: 192.0.2.20\n'
SH
cat > "$RIG/bin/sleep" <<'SH'
#!/bin/sh
echo sleep >> "$ZGZ_RUN/wait.calls"
SH
cat > "$RIG/bin/swanctl" <<'SH'
#!/bin/sh
count=$(cat "$ZGZ_RUN/stats.count" 2>/dev/null || echo 0)
count=$((count+1))
echo "$count" > "$ZGZ_RUN/stats.count"
[ ! -f "$ZGZ_RUN/always-fail" ] && [ "$count" -ge 3 ]
SH
chmod +x "$RIG/bin/nslookup" "$RIG/bin/sleep" "$RIG/bin/swanctl"

rig_set direct_dns_protocol udp
rig_set direct_dns 192.0.2.53

(
 export ZGZ_DDNS='doh 1.1.1.1 443'
 : > "$ZGZ_RUN/dns.calls"
 if resolve_ikev2 test.example >/dev/null; then
  exit 1
 fi
 [ ! -s "$ZGZ_RUN/dns.calls" ]
) && ok 'Encrypted IKEv2 lookup never falls back to plaintext DNS' ||
 bad 'Encrypted IKEv2 lookup leaked to the router resolver'

check "$(resolve_ikev2 test.example)" 192.0.2.20 'unresponsive WAN DNS falls back to the existing router resolver'
check "$(cat "$ZGZ_RUN/dns.calls")" 127.0.0.1 'fallback uses the configured router resolver, not a new public provider'
printf '192.0.2.10\n' > "$ZGZ_RUN/direct.answer"
: > "$ZGZ_RUN/dns.calls"
check "$(resolve_ikev2 test.example)" 192.0.2.10 'working direct DNS remains preferred'
check "$(cat "$ZGZ_RUN/direct.mode")" bootstrap:UseIPv4 'IKEv2 requests the marked IPv4 bootstrap resolver'
check "$(wc -l < "$ZGZ_RUN/dns.calls" | tr -d ' ')" 0 'working direct DNS does not trigger another lookup'

if wait_ipsec; then ok 'a restarting daemon is retried until VICI actually replies'; else bad 'daemon readiness retry'; fi
check "$(cat "$ZGZ_RUN/stats.count")" 3 'readiness requires a successful reply rather than a stale socket'
: > "$ZGZ_RUN/always-fail"
: > "$ZGZ_RUN/wait.calls"
if wait_ipsec; then bad 'unavailable VICI service was accepted'; else ok 'unavailable VICI service fails'; fi
check "$(wc -l < "$ZGZ_RUN/wait.calls" | tr -d ' ')" 10 'service wait is bounded'

(
	ucode() { printf '%s\n' "$*" >> "$RIG/vici-stops"; }
	swanctl() {
		printf '%s\n' "$*" >> "$RIG/list-sas"
		[ ! -f "$RIG/charon-offline" ] || return 1
		count=$(wc -l < "$RIG/list-sas")
		if [ -f "$RIG/stale-sa" ] || [ "$count" = 1 ]; then
			echo 'state=ESTABLISHED'
		fi
	}
	if stop_session; then ok 'cleanup waits for the old IKEv2 session to disappear'; else bad 'cleanup did not verify session removal'; fi
	check "$(wc -l < "$RIG/list-sas" | tr -d ' ')" 2 'cleanup rechecks the named session'
	: > "$RIG/stale-sa"
	if stop_session; then bad 'a stale IKEv2 session was accepted'; else ok 'cleanup rejects a session that still exists'; fi
	: > "$RIG/charon-offline"
	if stop_session; then bad 'an unreachable charon was accepted as an empty session list'; else ok 'cleanup requires a successful control reply'; fi
	rig_report
) || bad 'IKEv2 session cleanup'

(
	reconnect() { echo reconnect >> "$RIG/reconnects"; [ ! -f "$RIG/reconnect-failed" ]; }
	received_packets() { wc -l < "$ZGZ_RUN/ikev2-received"; }
	: > "$ZGZ_RUN/ikev2-received"
	cat > "$ZGZ_LIB/zgz-test" <<'SH'
#!/bin/sh
[ "$1" = live ] || exit 1
echo probe >> "$ZGZ_RUN/ikev2-probes"
[ ! -f "$ZGZ_RUN/no-internet" ] || exit 1
[ "$(wc -l < "$ZGZ_RUN/ikev2-probes")" -gt 1 ] || exit 1
[ -f "$ZGZ_RUN/direct-response" ] || echo packet >> "$ZGZ_RUN/ikev2-received"
SH
	chmod +x "$ZGZ_LIB/zgz-test"
	if verify_traffic; then ok 'a silent first session reconnects and passes a real traffic probe'; else bad 'healthy replacement session rejected'; fi
	check "$(cat "$ZGZ_STATUS")" ready 'successful traffic is required for ready'
	check "$(wc -l < "$RIG/reconnects" | tr -d ' ')" 1 'only the IPsec session is renewed once'
	: > "$ZGZ_RUN/direct-response"
	if probe_traffic; then bad 'a direct response was accepted as an IKEv2 response'; else ok 'a successful HTTP probe needs incoming packets on the IKEv2 device'; fi
	: > "$ZGZ_RUN/no-internet"
	if verify_traffic; then bad 'a second silent session was accepted'; else ok 'a silent replacement session stays failed'; fi
	check "$(cat "$ZGZ_STATUS")" failed 'established but silent never reports ready'
	check "$(cat "$ZGZ_MESSAGE")" 'IKEv2 is connected, but the server is not responding.' 'the status explains the lack of a reply'
	check "$(wc -l < "$RIG/reconnects" | tr -d ' ')" 2 'each check performs at most one renewal'
	rig_report
) || bad 'IKEv2 traffic recovery'

# An unsaved account must install its own requirements, independent of UCI.
sed '/^case "${1:-check}" in/,$d' "$RIG/lib/zgz-deps" > "$RIG/deps-functions"
. "$RIG/deps-functions"
DEPS_PROTOCOL=ikev2
required="$(wanted)"
case " $required " in *strongswan-mod-eap-mschapv2*) ok 'unsaved IKEv2 account requests EAP-MSCHAPv2' ;; *) bad 'missing EAP prerequisite' ;; esac
case " $required " in *kmod-xfrm-interface*) ok 'unsaved IKEv2 account requests the XFRM device' ;; *) bad 'missing XFRM prerequisite' ;; esac
case " $required " in *ucode-mod-socket*) ok 'unsaved IKEv2 account requests VICI socket support' ;; *) bad 'missing socket prerequisite' ;; esac
case " $required " in *xl2tpd*|*sstp-client*|*openvpn*) bad 'unrelated protocol dependencies were added' ;; *) ok 'targeted dependency installation excludes unrelated protocols' ;; esac
cat > "$RIG/lib/zgz-deps" <<'SH'
#!/bin/sh
printf '%s\n' "$*" > "$ZGZ_RUN/protocol-install.calls"
SH
cat > "$RIG/bin/modprobe" <<'SH'
#!/bin/sh
exit 1
SH
chmod +x "$RIG/lib/zgz-deps" "$RIG/bin/modprobe"
ensure_dependencies
check "$(cat "$ZGZ_RUN/protocol-install.calls")" 'require ikev2' 'connection bootstrap checks prerequisites without installing packages'

# The active connection path must bypass localhost interception as well.
rig_set localhost_proxy 1
printf '{"type":"ikev2"}\n' > "$ZGZ_ETC/bridge.json"
cat > "$RIG/bin/ip" <<'SH'
#!/bin/sh
echo '    inet 192.0.2.1/32 scope global zgzikev2'
SH
cat > "$RIG/lib/zgz-rules" <<'SH'
#!/bin/sh
echo "$*" >> "$ZGZ_RUN/local.calls"
case "$2" in
    pause) touch "$ZGZ_RUN/local.paused" ;;
    resume) rm -f "$ZGZ_RUN/local.paused" ;;
esac
SH
cat > "$RIG/bin/curl" <<'SH'
#!/bin/sh
[ -f "$ZGZ_RUN/local.paused" ] || exit 1
echo 0.125
SH
chmod +x "$RIG/bin/ip" "$RIG/bin/curl" "$RIG/lib/zgz-rules"
check "$(sh "$RIG/lib/zgz-ikev2" test url < "$ZGZ_ETC/bridge.json")" 125 'active IKEv2 URL test bypasses localhost interception'
check "$(cat "$ZGZ_RUN/local.calls")" "$(printf 'local pause\nlocal resume')" 'active connection test restores localhost interception'
[ ! -e "$ZGZ_RUN/.l2tp-test-lock" ] && ok 'active connection test releases its lock' || bad 'active test left its lock'

mkdir "$ZGZ_RUN/.l2tp-test-lock"
result="$(sh "$RIG/lib/zgz-ikev2" test url < "$ZGZ_ETC/bridge.json")" && bad 'background test waited for a busy lock'
check "$result" -2 'background test reports a busy lock immediately'
cat > "$RIG/bin/sleep" <<'SH'
#!/bin/sh
rmdir "$ZGZ_RUN/.l2tp-test-lock"
SH
check "$(ZGZ_IKEV2_WAIT_FOR_TEST=1 sh "$RIG/lib/zgz-ikev2" test url < "$ZGZ_ETC/bridge.json")" 125 'manual URL test waits for the other tunnel test to finish'
[ ! -e "$ZGZ_RUN/.l2tp-test-lock" ] && ok 'queued test releases its lock' || bad 'queued test left its lock'
rig_report
