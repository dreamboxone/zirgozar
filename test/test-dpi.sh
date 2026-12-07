#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
#
# zgz-dpi: what the network is doing to a connection is told apart by a
# measured contrast, and a failure that does not show one recommends nothing.
# curl, nslookup and uci are stand-ins, so the verdict logic runs on its own.

. "$(dirname "$0")/rig.sh"
rig_setup
DPI="$RIG/lib/zgz-dpi"

# nslookup: the resolver the router's own uplink gives out.
cat > "$RIG/bin/nslookup" <<'NS'
#!/bin/sh
case "$1" in
	ok.example)      ip=93.184.216.34 ;;
	sni.example)     ip=104.16.0.1 ;;
	poison.example)  ip=10.10.34.35 ;;
	ipblock.example) ip=203.0.113.9 ;;
	quiet.example)   ip=203.0.113.10 ;;
	nosni.example)   ip=203.0.113.11 ;;
	cgnat.example)   ip=100.64.1.1 ;;
	*) exit 0 ;;
esac
printf 'Server:\t%s\nAddress:\t%s#53\n\nName:\t%s\nAddress: %s\n' "$2" "$2" "$1" "$ip"
NS

# curl: an independent DoH resolver, and the real and nameless connections.
cat > "$RIG/bin/curl" <<'CURL'
#!/bin/sh
url=""; res=""; k=0
while [ $# -gt 0 ]; do
	case "$1" in
		--resolve) res="$2"; shift ;;
		-k) k=1 ;;
		-H|--connect-timeout|-m|-o) shift ;;
		-*) : ;;
		*) url="$1" ;;
	esac
	shift
done
echo "$k $res $url" >> "$ZGZ_RUN/curl.calls"
case "$url" in
	*dns-query*|*/resolve\?*)
		name="${url#*name=}"; name="${name%%&*}"
		case "$name" in
			ok.example)      d=93.184.216.34 ;;
			sni.example)     d=104.16.0.1 ;;
			poison.example)  d=151.101.1.1 ;;
			empty.example)   d=151.101.2.2 ;;
			ipblock.example) d=203.0.113.9 ;;
			quiet.example)   d=203.0.113.10 ;;
			nosni.example)   d=203.0.113.11 ;;
			cgnat.example)   d=151.101.3.3 ;;
			*) exit 0 ;;
		esac
		printf '{"Status":0,"Answer":[{"name":"%s","type":1,"TTL":60,"data":"%s"}]}' "$name" "$d"
		exit 0 ;;
esac
if [ "$k" = 1 ]; then
	# A hello that names nothing.
	case "$url" in
		*203.0.113.9*|*203.0.113.9/) exit 7 ;;
		*203.0.113.10*) exit 28 ;;
		*203.0.113.11*) exit 35 ;;
	esac
	exit 0
fi
case "$res" in
	sni.example:*)     exit 35 ;;
	ipblock.example:*) exit 7 ;;
	quiet.example:*)   exit 28 ;;
	nosni.example:*)   exit 35 ;;
esac
exit 0
CURL
chmod +x "$RIG/bin/nslookup" "$RIG/bin/curl"

ZGZ_DDNS="udp 192.0.2.53 53"
ZGZ_DPI_TIMEOUT=1
export ZGZ_DDNS ZGZ_DPI_TIMEOUT

verdict() { sed 's/},{/}\n{/g' "$ZGZ_RUN/dpi.json" | sed -n "s/.*\"domain\":\"$1\",\"verdict\":\"\([a-z_]*\)\".*/\1/p"; }

"$DPI" diagnose ok.example sni.example poison.example empty.example ipblock.example quiet.example nosni.example cgnat.example down.example > "$RIG/out.json"
check "$?" 0 'diagnose completes'
cmp -s "$RIG/out.json" "$ZGZ_RUN/dpi.json" && ok 'what is printed is what is saved' || bad 'printed and saved differ'
check "$(verdict ok.example)" ok 'a reachable site is fine'
check "$(verdict sni.example)" sni_filtered 'a hello cut by name while a nameless one answers is SNI filtering'
check "$(verdict poison.example)" dns_poisoned 'a block-page address is DNS poisoning'
check "$(verdict empty.example)" dns_poisoned 'no answer while an independent resolver has one is DNS blocking'
check "$(verdict cgnat.example)" dns_poisoned 'shared address space is not a site'
check "$(verdict ipblock.example)" ip_blocked 'no connection with or without a name is an IP block'
check "$(verdict quiet.example)" unclear 'both silent is not told apart'
check "$(verdict nosni.example)" unclear 'a server that refuses a nameless hello is not a censor'
check "$(verdict down.example)" unclear 'no address anywhere is unclear'
check "$(sed -n 's/.*"sni_filtered":\([0-9]*\).*/\1/p' "$ZGZ_RUN/dpi.json")" 1 'exactly one SNI-filtered site is counted'
check "$(sed -n 's/.*"checked":\([0-9]*\).*/\1/p' "$ZGZ_RUN/dpi.json")" 9 'every site is accounted for'
case "$(cat "$ZGZ_RUN/dpi.json")" in *'"recommend":{"fragment":1}'*) ok 'fragment is recommended on a measured contrast' ;; *) bad 'fragment not recommended' ;; esac
case "$(cat "$ZGZ_RUN/dpi.json")" in *enable_fragment*use_encrypted_dns*route_through_tunnel*) ok 'advice names each cure' ;; *) bad "advice incomplete: $(cat "$ZGZ_RUN/dpi.json")" ;; esac
# The real hello is made against the independent resolver's address, not the poisoned one.
grep -q '^0 poison.example:443:151.101.1.1 ' "$ZGZ_RUN/curl.calls" && ok 'a poisoned answer is not what gets tested' || bad 'tested the poisoned address'
if grep -q '10.10.34.35' "$ZGZ_RUN/curl.calls"; then bad 'a block-page address was dialled'; else ok 'a block-page address is never dialled'; fi
python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$ZGZ_RUN/dpi.json" 2>/dev/null && ok 'the result is valid JSON' || bad 'the result is not valid JSON'

# Nothing wrong with the network: nothing is recommended.
"$DPI" diagnose ok.example >/dev/null
case "$(cat "$ZGZ_RUN/dpi.json")" in *'"recommend":{"fragment":0}'*'"advice":[]'*) ok 'a healthy network recommends nothing' ;; *) bad 'recommended something for a healthy network' ;; esac
# Unclear alone must not turn anything on.
"$DPI" diagnose quiet.example nosni.example >/dev/null
case "$(cat "$ZGZ_RUN/dpi.json")" in *'"recommend":{"fragment":0}'*) ok 'unclear results recommend nothing' ;; *) bad 'recommended on unclear results' ;; esac

# Input is validated, and the list is bounded.
"$DPI" diagnose 'a.example;rm -rf /' >/dev/null 2>&1; check "$?" 1 'a domain with shell syntax in it is refused'
"$DPI" diagnose nodots >/dev/null 2>&1; check "$?" 1 'a single label is refused'
"$DPI" diagnose '-x.example' >/dev/null 2>&1; check "$?" 1 'a name starting with a dash is refused'
"$DPI" diagnose >/dev/null 2>&1; check "$?" 0 'the built-in list runs without arguments'
check "$(sed -n 's/.*"checked":\([0-9]*\).*/\1/p' "$ZGZ_RUN/dpi.json")" 7 'the built-in list has seven sites'
rig_set dpi_domains 'ok.example sni.example'
"$DPI" diagnose >/dev/null
check "$(sed -n 's/.*"checked":\([0-9]*\).*/\1/p' "$ZGZ_RUN/dpi.json")" 2 'the configured list replaces the built-in one'
many="$(i=0; while [ $i -lt 20 ]; do printf 'ok.example '; i=$((i+1)); done)"
# shellcheck disable=SC2086
"$DPI" diagnose $many >/dev/null
check "$(sed -n 's/.*"checked":\([0-9]*\).*/\1/p' "$ZGZ_RUN/dpi.json")" 12 'at most twelve sites are measured'
if ls "$ZGZ_RUN" | grep -q '^dpi\.[A-Za-z0-9]\{6\}$'; then bad 'scratch directory left behind'; else ok 'no scratch files left behind'; fi

# apply: a recorded recommendation turns the fragment on, once.
mv "$RIG/bin/uci" "$RIG/bin/uci.real"
cat > "$RIG/bin/uci" <<'UCI'
#!/bin/sh
case " $* " in *" set "*|*" commit "*) echo "$*" >> "$ZGZ_RUN/uci.calls"; exit 0 ;; esac
exec uci.real "$@"
UCI
chmod +x "$RIG/bin/uci"
rm -f "$ZGZ_RUN/dpi.json"
"$DPI" apply >/dev/null; check "$?" 1 'apply without a measurement is refused'
"$DPI" diagnose sni.example >/dev/null
out="$("$DPI" apply)"
check "$?" 0 'apply succeeds'
case "$out" in *'"changed":["fragment"]'*) ok 'apply reports the fragment' ;; *) bad "apply output: $out" ;; esac
grep -q 'set zirgozar.config.fragment=1' "$ZGZ_RUN/uci.calls" && ok 'the fragment is switched on' || bad 'fragment not set'
grep -q 'commit zirgozar' "$ZGZ_RUN/uci.calls" && ok 'and saved' || bad 'not committed'
rm -f "$ZGZ_RUN/uci.calls"
rig_set fragment 1
out="$("$DPI" apply)"
case "$out" in *'"changed":[]'*) ok 'apply changes nothing that is already on' ;; *) bad "apply output: $out" ;; esac
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'and writes nothing' || bad 'wrote settings needlessly'
"$DPI" diagnose ok.example >/dev/null
rig_set fragment 0
rm -f "$ZGZ_RUN/uci.calls"
"$DPI" apply >/dev/null
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'a healthy result turns nothing on' || bad 'applied without a recommendation'

check "$("$DPI" bogus 2>&1 | head -c 6)" "usage:" 'an unknown command prints usage'
rig_report
