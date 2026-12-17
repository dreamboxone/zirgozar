#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export ZGZ_LIB="$PWD/package/zirgozar/files" ZGZ_RUN="$tmp" ZGZ_CONFIG_JSON="$tmp/config.json" PATH="$tmp:$PATH"
cat > "$tmp/ip" <<'STUB'
#!/bin/sh
echo "$*" >> "$ZGZ_RUN/ip.log"
STUB
cat > "$tmp/wg" <<'STUB'
#!/bin/sh
grep -q '^AllowedIPs = 0.0.0.0/0, ::/0' "$3" && [ -z "${FAIL:-}" ]
STUB
chmod +x "$tmp/ip" "$tmp/wg"
key=AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=
public=AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=
cat > "$tmp/input" <<JSON
{"dns":{"servers":["1.1.1.1"]},"routing":{"rules":[{"ip":["geoip:ir"],"outboundTag":"direct"}]},"outbounds":[{"protocol":"wireguard","tag":"proxy","settings":{"secretKey":"$key","address":["10.1.0.2/24","fd00::2/64"],"peers":[{"publicKey":"$public","endpoint":"192.0.2.1:1234"}]}},{"tag":"direct","protocol":"freedom"}]}
JSON
cp "$tmp/input" "$ZGZ_CONFIG_JSON"
run() { sh "$ZGZ_LIB/zgz-wireguard" "$@" /bin/true; }
run up
python3 - "$tmp/input" "$ZGZ_CONFIG_JSON" <<'PY'
import json,sys
a,b=[json.load(open(f)) for f in sys.argv[1:]]
o=b['outbounds'][0]
assert o['streamSettings']['sockopt']['interface']=='zgzwg'
assert o['protocol']=='freedom' and 'secretKey' not in str(o)
a['outbounds'][0]=o
assert a==b
PY
grep -q 'rule add pref 99 oif zgzwg lookup 19189' "$tmp/ip.log"
! grep 'route add default' "$tmp/ip.log" | grep -v 'table 19189'
run down
cp "$tmp/input" "$ZGZ_CONFIG_JSON"
if FAIL=yes run up; then exit 1; fi
cmp "$tmp/input" "$ZGZ_CONFIG_JSON"
[ ! -e "$tmp/native-wg" ]
sed 's/"secretKey"/"reserved":[1,2,3],"secretKey"/' "$tmp/input" > "$ZGZ_CONFIG_JSON"
if run up; then exit 1; fi
for invalid in AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQF=; do
	sed "s/$key/$invalid/" "$tmp/input" > "$ZGZ_CONFIG_JSON"
	if run up; then exit 1; fi
	[ ! -e "$tmp/native-wg" ]
done
for port in 0 65536; do
	sed "s/:1234/:$port/" "$tmp/input" > "$ZGZ_CONFIG_JSON"
	if run up; then exit 1; fi
	[ ! -e "$tmp/native-wg" ]
done
echo OK
