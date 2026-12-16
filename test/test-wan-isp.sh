#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
. "$(dirname "$0")/rig.sh"
rig_setup

cat > "$RIG/bin/ip" <<'IP'
#!/bin/sh
[ "$*" = '-4 route get 1.1.1.1 mark 255' ] || exit 1
printf '1.1.1.1 via 192.0.2.1 dev wan src 192.0.2.2 mark 0xff\n'
IP
cat > "$RIG/bin/curl" <<'CURL'
#!/bin/sh
case "$*" in '-q -4 -fsS --proto =https --proto-redir =https --tlsv1.2 --noproxy * --interface if!wan '*) ;; *) exit 1 ;; esac
scenario="$(cat "$ZGZ_RUN/scenario")"
case "$*" in
 *api.ipmyp.ir*)
  echo domestic >> "$ZGZ_RUN/calls"
  case "$scenario" in
   iran) printf '%s\n' '{"status":"success","countryCode":"IR","isp":"Iran Network"}' ;;
   abroad) printf '%s\n' '{"status":"success","countryCode":"DE","isp":"Domestic API result"}' ;;
   *) exit 1 ;;
  esac ;;
 *ipwho.is*)
  echo international >> "$ZGZ_RUN/calls"
  [ "$scenario" != unavailable ] || exit 1
  printf '%s\n' '{"success":true,"connection":{"isp":"Global Network"}}' ;;
 *) exit 1 ;;
esac
CURL
chmod +x "$RIG/bin/ip" "$RIG/bin/curl"

echo iran > "$ZGZ_RUN/scenario"
"$ZGZ_LIB/zgz-test" wan-isp
check "$(cat "$ZGZ_RUN/calls")" domestic 'an Iranian uplink only uses the domestic API'
check "$(sed -n '2p' "$ZGZ_RUN/wan-isp")" 'Iran Network' 'the domestic provider name is used'

echo abroad > "$ZGZ_RUN/scenario"
"$ZGZ_LIB/zgz-test" wan-isp
check "$(tail -1 "$ZGZ_RUN/calls")" international 'a foreign uplink uses the international API'
check "$(sed -n '2p' "$ZGZ_RUN/wan-isp")" 'Global Network' 'the international provider name is used'

echo domestic-unavailable > "$ZGZ_RUN/scenario"
"$ZGZ_LIB/zgz-test" wan-isp
check "$(sed -n '2p' "$ZGZ_RUN/wan-isp")" 'Global Network' 'the international API is tried when the domestic API is unavailable'

echo unavailable > "$ZGZ_RUN/scenario"
"$ZGZ_LIB/zgz-test" wan-isp
check "$(sed -n '2p' "$ZGZ_RUN/wan-isp")" '' 'failed lookups leave the name blank'
rig_report
