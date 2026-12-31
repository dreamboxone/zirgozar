#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"

for entry in 'pptp://u:p@192.0.2.1' 'sstp://u:p@192.0.2.1' \
	'l2tp://u:p@192.0.2.1?ipsec=0' 'ikev2://u:p@192.0.2.1'; do
	payload="$(printf '%s\n' "$entry" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
	[ -n "$payload" ] || { bad "$entry did not parse"; continue; }
	legacy_allowed "$payload" && ok "$entry accepted without stored consent" || bad "$entry blocked"
done

payload="$(printf 'l2tp://u:p@192.0.2.1?ipsec=0\n' | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse" | cut -f6-)"
printf '%s\n' "$payload" > "$ZGZ_ETC/bridge.json"
if "$ZGZ_LIB/zgz-l2tp" check > "$RIG/l2tp.log" 2>&1; then
	ok 'L2TP without IPsec passed all available checks'
elif grep -q 'cryptography settings' "$RIG/l2tp.log"; then
	bad 'L2TP without IPsec was rejected by the former cryptography gate'
else
	ok 'L2TP without IPsec reached dependency or account checks'
fi

rig_report
