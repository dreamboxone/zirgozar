#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Everything, in the order of how much it needs to run.
#
#   sh test/run.sh
#   RIG_XRAY=/path/to/xray sh test/run.sh
#
# test-package and test-stats need nothing at all. test-rules needs an nft on
# the machine and skips itself without one. test-config checks what it can
# without a core and a great deal more with one, which is why the release
# build sets RIG_XRAY.

cd "$(dirname "$0")/.."

rc=0
sh test/test-start-cancel.sh || rc=1
sh test/test-acl-l2tp.sh || rc=1
sh test/test-country-routing.sh || rc=1
sh test/test-routing-settings.sh || rc=1
sh test/test-transport.sh || rc=1
node test/test-direct-rules-ui.js || rc=1
sh test/test-direct-rules.sh || rc=1
python3 test/test-build-xray-version.py || rc=1
python3 test/test-lx-releases.py || rc=1
if command -v ucode >/dev/null 2>&1; then
	python3 test/test-lx-config.py || rc=1
fi
python3 test/test-unified-update.py || rc=1
python3 test/test-rpcd-reload.py || rc=1
sh test/test-nodes-reload.sh || rc=1
sh test/test-inuse.sh || rc=1
sh test/test-openconnect.sh || rc=1
sh test/test-native-bootstrap.sh || rc=1
sh test/test-tunnel-endpoints.sh || rc=1
sh test/test-tunnel-connect.sh || rc=1
sh test/test-openvpn-test.sh || rc=1
sh test/test-dnsmasq-install.sh || rc=1
sh test/test-core-check.sh || rc=1
sh test/test-legacy-consent.sh || rc=1
python3 test/test-crypto-hardening.py || rc=1
python3 test/test-ikev2-ca.py || rc=1
python3 test/test-server-wireguard.py || rc=1
sh test/test-finalmask-check.sh || rc=1
sh test/test-patterniha.sh || rc=1
sh test/test-lx-options.sh || rc=1
sh test/test-dns-bootstrap.sh || rc=1
sh test/test-balancing.sh || rc=1
sh test/test-balancing-worker.sh || rc=1
for t in test/test-package.sh test/test-led.sh test/test-package-install.sh test/test-sources.sh test/test-profile-nodes.sh test/test-schedule.sh test/test-backup.sh test/test-connectivity.sh test/test-health.sh test/test-dns.sh test/test-versions.sh test/test-stats.sh test/test-rules.sh test/test-acl.sh test/test-config.sh test/test-encrypted-dns.sh test/test-config-modes.sh test/test-aether.sh test/test-l2tp.sh test/test-ikev2.sh test/test-exit-cache.sh test/test-wan-isp.sh test/test-probe.sh; do
	echo
	echo "######## $t"
	sh "$t" || rc=1
done

echo

# Run standalone JavaScript regression tests.
for t in test/test-*.js; do
    case "$t" in
        test/test-aether.js|test/test-aether-v240.js|test/test-config-modes.js)
            continue
            ;;
    esac
    echo
    echo "######## $t"
    node "$t" || rc=1
done

if [ "$rc" = "0" ]; then
	echo "######## all suites passed"
else
	echo "######## something failed"
fi
exit "$rc"
