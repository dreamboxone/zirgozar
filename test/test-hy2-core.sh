#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"

pin=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
link="hysteria2://fixture@192.0.2.1:34098?insecure=1&pinSHA256=$pin&obfs=salamander&obfs-password=fixture%40%23%25%24%40pw#fixture"
row="$(printf '%s\n' "$link" | LC_ALL=C awk -f "$ZGZ_LIB/zgz-parse")"
[ "$(printf '%s\n' "$row" | cut -f3)" = hysteria2 ] && ok 'pinned Salamander link parses' || bad 'Hysteria2 link did not parse'
payload="$(printf '%s\n' "$row" | cut -f6-)"
printf '%s\n' "$payload" | grep -q '"pin":"'"$pin"'"' && ok 'certificate pin is retained' || bad 'certificate pin was lost'
printf '%s\n' "$payload" | grep -q '"obfs_password":"fixture@#%\$@pw"' && ok 'obfuscation password is decoded' || bad 'obfuscation password was changed'

printf '#!/bin/sh\necho "sing-box version 1.14.0"\n' > "$RIG/core/sing-box"
chmod +x "$RIG/core/sing-box"
for native in 0 1; do
	rig_set wireguard_native "$native"
	missing="$(printf 'hysteria2\t%s\n' "$payload" | missing_record_cores)"
	check "$missing" sing-box "old sing-box is refreshed with kernel WireGuard $native"
done
printf '#!/bin/sh\necho "sing-box version 1.15.0"\n' > "$RIG/core/sing-box"
rm -f "$ZGZ_RUN/core.versions"
check "$(printf 'hysteria2\t%s\n' "$payload" | missing_record_cores)" '' 'pin capable sing-box needs no update'

rig_report
