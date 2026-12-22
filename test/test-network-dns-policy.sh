#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Exercise the shared transfer and importer policy without public traffic.
RIG_ROOT="${RIG_ROOT:-$(mktemp -d /tmp/zgz-network-policy.XXXXXX)}"
. "$(dirname "$0")/rig.sh"
rig_setup
. "$RIG/lib/zgz-common.sh"
cat > "$RIG/bin/curl" <<'SH'
#!/bin/sh
printf '%s\n' "$@" > "$ZGZ_RUN/curl.args"
SH
chmod +x "$RIG/bin/curl"
direct_doh_choose() { echo scan >> "$ZGZ_RUN/scans"; echo 1.1.1.1; }
rig_set direct_dns_protocol auto_secure
curl -q -fsSL https://download.example/core || bad 'secure transfer failed'
grep -Fxq -- https://cloudflare-dns.com/dns-query "$ZGZ_RUN/curl.args" &&
 grep -Fxq -- cloudflare-dns.com:443:1.1.1.1 "$ZGZ_RUN/curl.args" &&
 grep -Fxq -- --no-doh-insecure "$ZGZ_RUN/curl.args" &&
 ok 'pre-tunnel transfers use a pinned, certificate-validated DoH endpoint' || bad 'transfer DNS was not protected'
before="$(wc -l < "$ZGZ_RUN/scans")"
for url in https://192.0.2.1/ http://127.0.0.1:1070/status; do
 curl -q -fsS "$url" || bad 'literal/loopback transfer failed'
 if grep -Fxq -- --doh-url "$ZGZ_RUN/curl.args"; then bad 'literal address unexpectedly needed DNS'; fi
done
curl -q -fsS --socks5-hostname 127.0.0.1:1070 https://tunneled.example/ || bad 'proxy transfer failed'
check "$(wc -l < "$ZGZ_RUN/scans")" "$before" 'literal endpoints and explicit proxy DNS do not start provider selection'
(
 direct_doh_choose() { return 1; }
 rm -f "$ZGZ_RUN/curl.args"
 if curl -q -fsS https://blocked.example/; then exit 1; fi
 [ ! -e "$ZGZ_RUN/curl.args" ]
) && ok 'DoH unavailability never invokes system DNS' || bad 'unavailable DoH allowed a transfer'
rig_set direct_dns_protocol doh
rig_set direct_dns 2606:4700:4700::1111
curl -q -fsS https://ipv6.example/
grep -Fxq -- 'cloudflare-dns.com:443:[2606:4700:4700::1111]' "$ZGZ_RUN/curl.args" &&
 ok 'IPv6 DoH bootstrap remains literal and bracketed' || bad 'IPv6 bootstrap lost its literal address'
rig_set direct_dns_protocol unsupported
rm -f "$ZGZ_RUN/curl.args"
if curl -q -fsS https://invalid-mode.example/; then bad 'unknown protocol allowed a transfer';
elif [ ! -e "$ZGZ_RUN/curl.args" ]; then ok 'unknown DNS protocol fails closed';
else bad 'unknown DNS protocol reached system DNS'; fi

rig_set direct_dns_protocol auto_secure
rig_set route_ir 1
rig_set ir_dns 192.0.2.53
printf 'aparat.com\nexample.ir\n' > "$ZGZ_ETC/ir-domains.list"
direct_name_is_ir sub.aparat.com && ok 'domestic subdomains keep their dedicated resolver' || bad 'domestic suffix was lost'
if direct_name_is_ir foreign.example; then bad 'foreign domain entered domestic scope'; else ok 'domestic scope excludes unrelated names'; fi
cat > "$RIG/bin/nslookup" <<'SH'
#!/bin/sh
printf '%s\n' "$2" > "$ZGZ_RUN/nslookup.server"
printf 'Name: %s\nAddress: 192.0.2.10\n' "$1"
SH
chmod +x "$RIG/bin/nslookup"
check "$(resolve_direct_all sub.aparat.com)" 192.0.2.10 'domestic bootstrap uses its explicit endpoint'
check "$(cat "$ZGZ_RUN/nslookup.server")" 192.0.2.53 'domestic bootstrap never asks a foreign provider'
check "$(wc -l < "$ZGZ_RUN/scans")" "$before" 'Iran bootstrap never starts public resolver selection'

rig_set route_ir 0
rig_set direct_dns_protocol doh
rig_set direct_dns 1.1.1.1
cat > "$RIG/bin/importer" <<'SH'
#!/bin/sh
case " $* " in
 *' -offline '*)
  [ "${IMPORTER_TEST_CACHE:-0}" = 1 ] || exit 1
  cat; exit 0 ;;
esac
[ "$ZGZ_AMNEZIA_PROXY" = socks5h://127.0.0.1:24953 ] || exit 1
[ "$ZGZ_AMNEZIA_SYSTEM_DNS" = 0 ] || exit 1
cat
SH
cat > "$RIG/lib/zgz-dns-stream" <<'SH'
#!/bin/sh
[ "$1" = --exec ] && [ "$2" = 'doh 1.1.1.1 443' ] || exit 1
echo relay >> "$ZGZ_RUN/importer.relays"
shift 2
"$@"
SH
chmod +x "$RIG/bin/importer" "$RIG/lib/zgz-dns-stream"
export ZGZ_AMNEZIA_BIN="$RIG/bin/importer" IMPORTER_TEST_CACHE=1
check "$(printf cached-fixture | amnezia_resolve)" cached-fixture 'offline cached imports preserve their complete input'
[ ! -e "$ZGZ_RUN/importer.relays" ] && ok 'cached imports start no extra engine' || bad 'cached import allocated a resolver engine'
IMPORTER_TEST_CACHE=0; export IMPORTER_TEST_CACHE
check "$(printf online-fixture | amnezia_resolve)" online-fixture 'online provisioning preserves input through a secure proxy'
check "$(wc -l < "$ZGZ_RUN/importer.relays")" 1 'online provisioning uses exactly one resolver relay'
[ -z "$(find "$ZGZ_RUN" -maxdepth 1 -type d -name 'amnezia-dns.*' -print)" ] &&
 ok 'private importer scratch data is removed' || bad 'importer left private input behind'

(
    rig_set direct_dns_protocol auto_secure
    direct_doh_choose() { return 1; }

    rm -f "$ZGZ_RUN/curl.args"

    public_release_curl -q -fsSL \
        https://github.com/XTLS/Xray-core/releases/latest \
        || exit 1

    grep -Fxq -- --no-insecure "$ZGZ_RUN/curl.args" &&
    grep -Fxq -- --tlsv1.2 "$ZGZ_RUN/curl.args" &&
    ! grep -Fxq -- --doh-url "$ZGZ_RUN/curl.args"
) && ok 'Public releases remain downloadable without DoH' ||
    bad 'Public release recovery failed'

(
    rig_set direct_dns_protocol auto_secure
    direct_doh_choose() { return 1; }
    rm -f "$ZGZ_RUN/curl.args"

    if public_release_curl -q -fsSL \
        https://subscription.example/private; then
        exit 1
    fi

    [ ! -e "$ZGZ_RUN/curl.args" ]
) && ok 'Private downloads cannot use release DNS recovery' ||
    bad 'Private transfer DNS policy bypassed'

(
    rig_set direct_dns_protocol auto_secure
    direct_doh_choose() { return 1; }
    rm -f "$ZGZ_RUN/curl.args"

    if curl -q -fsSL https://github.com/example/project; then
        exit 1
    fi

    [ ! -e "$ZGZ_RUN/curl.args" ]
) && ok 'Operational DNS policy remains fail-closed' ||
    bad 'Operational DNS was downgraded'

(
    rig_set direct_dns_protocol auto_secure
    direct_doh_choose() { echo 1.1.1.1; }

    public_release_curl -q -fsSL \
        https://github.com/XTLS/Xray-core/releases/latest || exit 1

    grep -Fxq -- --doh-url "$ZGZ_RUN/curl.args"
) && ok 'Available encrypted DNS remains preferred' ||
    bad 'Public releases bypass available DoH'

(
    rig_set direct_dns_protocol doh
    rig_set direct_dns 1.1.1.1

    public_release_curl -q -fsSL \
        https://github.com/XTLS/Xray-core/releases/latest || exit 1

    grep -Fxq -- --doh-url "$ZGZ_RUN/curl.args"
) && ok 'Explicit encrypted DNS choices are preserved' ||
    bad 'Explicit DNS selection was bypassed'


(
    rig_set direct_dns_protocol auto_secure
    direct_doh_choose() { return 1; }
    rm -f "$ZGZ_RUN/curl.args"

    if public_release_curl -q -fsSL \
        https://github.com/example/private/releases/latest; then
        exit 1
    fi

    [ ! -e "$ZGZ_RUN/curl.args" ]
) && ok 'Unknown repositories cannot use release DNS recovery' ||
    bad 'Unknown repository bypassed DNS policy'

(
    rig_set direct_dns_protocol auto_secure
    direct_doh_choose() { return 1; }
    rm -f "$ZGZ_RUN/curl.args"

    if public_release_curl -q -fsSL \
        https://api.github.com/repos/XTLS/Xray-core/contents; then
        exit 1
    fi

    [ ! -e "$ZGZ_RUN/curl.args" ]
) && ok 'Non-release GitHub paths remain fail-closed' ||
    bad 'Non-release path bypassed DNS policy'

rig_report
