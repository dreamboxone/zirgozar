#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>

. "$(dirname "$0")/rig.sh"
rig_setup
. "$RIG/lib/zgz-common.sh"
export RIG

# A selected node must be usable without a latency request or a sweep of
# other nodes. Fail and record any attempt to access the network.
for command in curl ping; do
	cat > "$RIG/bin/$command" <<'NETWORK'
#!/bin/sh
printf '%s\n' "$0 $*" >> "$RIG/network-attempts"
exit 1
NETWORK
	chmod +x "$RIG/bin/$command"
done
: > "$ZGZ_CANDIDATES"
: > "$ZGZ_RUN/alive.tsv"
rig_set manual.link 'vless://11111111-2222-3333-4444-555555555555@192.0.2.1:443?security=tls#selected'

if "$ZGZ_LIB/zgz-probe" use manual; then
	ok 'manual selection succeeds without a responding server'
else
	bad 'manual selection failed'
fi
check "$(sed -n 's/^section=//p' "$ZGZ_BEST_META")" manual 'the exact manual node is selected'
check "$(sed -n 's/^latency_ms=//p' "$ZGZ_BEST_META")" 0 'untested latency stays unknown'
if [ ! -e "$RIG/network-attempts" ]; then
	ok 'manual selection makes no reachability or latency requests'
else
	bad 'manual selection attempted a network request'
fi

# Exercise Connect's service decision with the real selection path. Keep
# service operations inside this rig rather than touching the host init.
rig_set node manual
cp "$RIG/lib/zgz-common.sh" "$RIG/lib/real-common.sh"
cat > "$RIG/lib/zgz-common.sh" <<'COMMON'
. "$ZGZ_LIB/real-common.sh"
require_client_xray() { return 0; }
tunnel_running() { [ "$TEST_TUNNEL_RUNNING" = 1 ]; }
bounded() {
	case "$3" in
		reload|restart)
			printf '%s\n' "$3" > "$ZGZ_RUN/service-action"
			printf '%s\n' "${ZGZ_SELECTED_NODE_ONLY:-0}" > "$ZGZ_RUN/selection-only"
			say_status ready
			;;
	esac
	return 0
}
COMMON
for running in 0 1; do
	if TEST_TUNNEL_RUNNING="$running" "$ZGZ_LIB/zgz-connect"; then
		ok "manual Connect completes with running=$running"
	else
		bad "manual Connect failed with running=$running"
	fi
	check "$(cat "$ZGZ_RUN/service-action")" reload "manual Connect hands selection to the service with running=$running"
	check "$(cat "$ZGZ_RUN/selection-only")" 1 'Connect requests selection without rebuilding sources'
done

rig_set core_engine singbox
printf '#!/bin/sh\nexit 0\n' > "$RIG/core/sing-box"
chmod +x "$RIG/core/sing-box"
printf '\nrequire_client_xray() { return 1; }\n' >> "$RIG/lib/zgz-common.sh"
if TEST_TUNNEL_RUNNING=0 "$ZGZ_LIB/zgz-connect"; then
	ok 'manual Connect can start with sing-box installed and Xray absent'
else
	bad 'manual Connect required Xray for the installed sing-box engine'
fi

rig_report
