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
# Extract the definitions for direct boundary tests without triggering CLI dispatch.
sed '/^case "${1:-}"/,$d' "$DPI" > "$RIG/dpi-functions.sh"
dpi_function() { sh -c '. "$1"; shift; "$@"' sh "$RIG/dpi-functions.sh" "$@"; }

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
		case "$url" in
			*/resolve\?*) # dns.google pretty-prints: a space after every colon
				printf '{\n  "Status": 0,\n  "Answer": [ {"name": "%s.", "type": 5, "TTL": 60, "data": "edge.%s."}, {"name": "edge.%s.", "type": 1, "TTL": 60, "data": "%s"} ]\n}\n' "$name" "$name" "$name" "$d" ;;
			*) printf '{"Status":0,"Answer":[{"name":"%s","type":1,"TTL":60,"data":"%s"}]}' "$name" "$d" ;;
		esac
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

# Default host tests use a small stand-in. CI sets ZGZ_TEST_REAL_UCODE=1 and
# runs the exact same cases using the real OpenWrt ucode interpreter.
if [ "${ZGZ_TEST_REAL_UCODE:-0}" != 1 ]; then
	cat > "$RIG/bin/ucode" <<'UCODE'
#!/bin/sh
[ "$1" = -e ] || exit 2
mode="$3"; file="$4"
exec python3 - "$mode" "$file" <<'PY'
import json, sys
mode, path = sys.argv[1:]
try:
    with open(path, encoding='utf-8') as stream:
        doc = json.load(stream)
    if not isinstance(doc, dict):
        raise ValueError('root is not an object')
    if mode == 'validate':
        value = doc['recommend']['fragment']
        profile = doc['profile']
        if (type(value) not in (int, bool) or value not in (0, 1, False, True)
                or type(profile) is not str or profile not in ('none', 'balanced', 'aggressive')):
            raise ValueError('invalid measurement schema')
    elif mode == 'fragment':
        value = doc['recommend']['fragment']
        if type(value) not in (int, bool) or value not in (0, 1, False, True):
            raise ValueError('fragment is not boolean-like')
        print('1' if value else '0')
    elif mode == 'profile':
        value = doc['profile']
        if type(doc.get('profile')) is not str or value not in ('none', 'balanced', 'aggressive'):
            raise ValueError('invalid profile')
        print(value)
    elif mode == 'restart':
        if doc.get('ok') is not True or not isinstance(doc.get('changed'), list):
            raise ValueError('invalid apply result')
        sys.exit(0 if any(v in ('fragment', 'fragment_profile') for v in doc['changed']) else 1)
    else:
        raise ValueError('unknown query')
except Exception:
    sys.exit(2)
PY
UCODE
	chmod +x "$RIG/bin/ucode"
fi
chmod +x "$RIG/bin/nslookup" "$RIG/bin/curl"

# Exercise Ucode's actual string escapes and strict field handling. In the CI
# real-Ucode lane, command substitution must receive these exact strings (not
# a literal backslash-n suffix).
JSON_CASE="$RIG/parser.json"
printf '{"recommend":{"fragment":true},"profile":"none"}\n' > "$JSON_CASE"
check "$(dpi_function dpi_json_query fragment "$JSON_CASE")" 1 'Ucode emits exact fragment boolean output'
printf '{"recommend":{"fragment":false},"profile":"balanced"}\n' > "$JSON_CASE"
check "$(dpi_function dpi_json_query fragment "$JSON_CASE")" 0 'Ucode emits exact false fragment output'
printf '{"recommend":{"fragment":1},"profile":"aggressive"}\n' > "$JSON_CASE"
for profile in none balanced aggressive; do
	printf '{"profile":"%s"}\n' "$profile" > "$JSON_CASE"
	check "$(dpi_function dpi_json_query profile "$JSON_CASE")" "$profile" "Ucode emits exact '$profile' profile output"
done
printf '{"recommend":{"fragment":1},"profile":"aggressive"}\n' > "$JSON_CASE"
check "$(dpi_function dpi_json_query fragment "$JSON_CASE")" 1 'Ucode accepts the exact integer fragment value'
dpi_function dpi_json_query validate "$JSON_CASE" && ok 'Ucode validates the complete measurement schema' || bad 'Ucode rejected a complete measurement schema'
for bad_json in '{"recommend":{"fragment":"1"},"profile":"none"}' '{"recommend":{"fragment":2},"profile":"balanced"}' '{not-json'; do
	printf '%s\n' "$bad_json" > "$JSON_CASE"
	dpi_function dpi_json_query fragment "$JSON_CASE" >/dev/null 2>&1 && bad 'Ucode accepted malformed or incorrectly typed fragment data' || ok 'Ucode rejects malformed or incorrectly typed fragment data'
done
printf '%s\n' '{"recommend":{"fragment":true},"profile":1}' > "$JSON_CASE"
dpi_function dpi_json_query profile "$JSON_CASE" >/dev/null 2>&1 && bad 'Ucode accepted an incorrectly typed profile' || ok 'Ucode rejects an incorrectly typed profile'
printf '{"ok":true,"changed":["fragment_profile"]}\n' > "$JSON_CASE"
dpi_function dpi_json_query restart "$JSON_CASE" && ok 'Ucode recognizes an exact allowed restart identifier' || bad 'Ucode missed an allowed restart identifier'
printf '{"ok":true,"changed":["fragment_profile_extra"]}\n' > "$JSON_CASE"
dpi_function dpi_json_query restart "$JSON_CASE" && bad 'Ucode accepted a lookalike restart identifier' || ok 'Ucode rejects a lookalike restart identifier'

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

# Caller-controlled durations and counters are normalized before arithmetic.
for pair in ':4' '0:1' '0008:8' '11:10' '999999999999999:10' '-1:4' 'abc:4'; do
	input=${pair%%:*}; expected=${pair#*:}
	check "$(dpi_function dpi_timeout_normalize "$input")" "$expected" "DPI timeout '$input' is bounded"
done
for pair in ':2' '0:2' '08:8' '10:10' '11:10' '999999999999999:10' '-1:2'; do
	input=${pair%%:*}; expected=${pair#*:}
	check "$(dpi_function dpi_confirm_normalize "$input")" "$expected" "confirmation count '$input' is safe"
done
printf '08\n' > "$ZGZ_RUN/dpi.strikes"
check "$(dpi_function dpi_strikes_read)" 8 'strike records with leading zeroes are decimal'
printf '99999999999999999999\n' > "$ZGZ_RUN/dpi.strikes"
check "$(dpi_function dpi_strikes_read)" 0 'oversized strike records reset without arithmetic overflow'
printf 'protected\n' > "$RIG/strike-target"
rm -f "$ZGZ_RUN/dpi.strikes"
ln -s "$RIG/strike-target" "$ZGZ_RUN/dpi.strikes"
check "$(dpi_function dpi_strikes_read)" 0 'symlinked strike state is not followed'
dpi_function dpi_strikes_write 1
check "$(cat "$RIG/strike-target")" protected 'atomic strike write does not modify a symlink target'
[ ! -L "$ZGZ_RUN/dpi.strikes" ] && check "$(cat "$ZGZ_RUN/dpi.strikes")" 1 'atomic write replaces the symlink itself' || bad 'strike symlink was retained'

# A malformed status symlink is not read or applied.
cp "$ZGZ_RUN/dpi.json" "$RIG/dpi-known.json"
rm -f "$ZGZ_RUN/dpi.json"; ln -s "$RIG/dpi-known.json" "$ZGZ_RUN/dpi.json"
out="$("$DPI" status)"
case "$out" in *'"checked":0'*) ok 'status fails closed on a symlinked measurement' ;; *) bad 'status read a symlinked measurement' ;; esac
"$DPI" apply >/dev/null 2>&1; check "$?" 1 'apply refuses a symlinked measurement'
rm -f "$ZGZ_RUN/dpi.json"; mv "$RIG/dpi-known.json" "$ZGZ_RUN/dpi.json"

# Nothing wrong with the network: nothing is recommended.
"$DPI" diagnose ok.example >/dev/null
case "$(cat "$ZGZ_RUN/dpi.json")" in *'"recommend":{"fragment":0}'*'"advice":[]'*) ok 'a healthy network recommends nothing' ;; *) bad 'recommended something for a healthy network' ;; esac
# Unclear alone must not turn anything on.
"$DPI" diagnose quiet.example nosni.example >/dev/null
case "$(cat "$ZGZ_RUN/dpi.json")" in *'"recommend":{"fragment":0}'*) ok 'unclear results recommend nothing' ;; *) bad 'recommended on unclear results' ;; esac

# A resolver that writes its JSON with spaces (dns.google) is read too, and a
# CNAME in front of the address is not mistaken for one.
ZGZ_DPI_DOH="https://8.8.8.8/resolve" "$DPI" diagnose sni.example >/dev/null
check "$(verdict sni.example)" sni_filtered 'a spaced DoH answer is read'
grep -q '^0 sni.example:443:104.16.0.1 ' "$ZGZ_RUN/curl.calls" && ok 'and its address is the one tested' || bad 'spaced DoH answer not used'
ZGZ_DPI_DOH="https://8.8.8.8/resolve" "$DPI" diagnose poison.example >/dev/null
check "$(verdict poison.example)" dns_poisoned 'poisoning is found with a spaced DoH answer too'

# Benchmarking space is not a site.
printf '%s\n' 198.18.0.5 198.19.255.1 192.0.0.8 | while read -r ip; do
	( . "$RIG/lib/zgz-common.sh"; sed -n '/^dpi_bogon()/,/^}/p' "$DPI" > "$RIG/bogon.sh"; . "$RIG/bogon.sh"; dpi_bogon "$ip" ) && echo "bogon $ip"
done > "$RIG/bogons.txt"
check "$(wc -l < "$RIG/bogons.txt" | tr -d ' ')" 3 'benchmarking and protocol-assignment space is not a site'
( . "$RIG/bogon.sh"; dpi_bogon 198.20.0.1 ) && bad '198.20.0.1 taken for a bogon' || ok 'the address next to benchmarking space is a site'

# Input is validated, and the list is bounded.
"$DPI" diagnose 'a.example;rm -rf /' >/dev/null 2>&1; check "$?" 1 'a domain with shell syntax in it is refused'
"$DPI" diagnose nodots >/dev/null 2>&1; check "$?" 1 'a single label is refused'
"$DPI" diagnose '-x.example' >/dev/null 2>&1; check "$?" 1 'a name starting with a dash is refused'
longlabel="$(i=0; while [ $i -lt 64 ]; do printf a; i=$((i+1)); done)"
"$DPI" diagnose "$longlabel.example" >/dev/null 2>&1; check "$?" 1 'a label longer than 63 characters is refused'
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
rig_stateful_uci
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

# auto: off by default, and the fragment only on repeated evidence.
cat > "$RIG/bin/pgrep" <<'PG'
#!/bin/sh
exit 0
PG
cat > "$RIG/initd" <<'INIT'
#!/bin/sh
echo "$*" >> "$ZGZ_RUN/initd.calls"
INIT
chmod +x "$RIG/bin/pgrep" "$RIG/initd"
ZGZ_INITD="$RIG/initd"; export ZGZ_INITD
rm -f "$ZGZ_RUN/uci.calls" "$ZGZ_RUN/initd.calls" "$ZGZ_RUN/dpi.strikes"
rig_set fragment 0
rig_set enabled 1
rig_set dpi_domains 'ok.example sni.example'
out="$("$DPI" auto)"
case "$out" in *'"auto":"off"'*) ok 'auto does nothing while it is off' ;; *) bad "auto while off: $out" ;; esac
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'and measures nothing' || bad 'auto off wrote settings'
rig_set dpi_auto 1
mkdir "$ZGZ_RUN/dpi-operation.lock"
printf '%s\n' "$$" > "$ZGZ_RUN/dpi-operation.lock/pid"
rm -f "$ZGZ_RUN/curl.calls"
out="$("$DPI" auto)"
case "$out" in *'"auto":"busy"'*) ok 'an overlapping auto run is serialized' ;; *) bad "busy auto: $out" ;; esac
[ ! -e "$ZGZ_RUN/curl.calls" ] && ok 'the busy run performs no probes' || bad 'busy auto launched probes'
[ -d "$ZGZ_RUN/dpi-operation.lock" ] && ok 'the current owner lock is preserved' || bad 'busy run removed another owner lock'
rm -rf "$ZGZ_RUN/dpi-operation.lock"
printf '99999999999999999999\n' > "$ZGZ_RUN/dpi.strikes"
out="$("$DPI" auto)"
case "$out" in *'"auto":"waiting","seen":1,"need":2'*) ok 'corrupt strike state restarts at one' ;; *) bad "corrupt strike recovery: $out" ;; esac
check "$(cat "$ZGZ_RUN/dpi.strikes")" 1 'the recovered strike counter stays bounded'
rm -f "$ZGZ_RUN/dpi.strikes"
out="$("$DPI" auto)"
case "$out" in *'"auto":"waiting","seen":1,"need":2'*) ok 'the first sighting only waits' ;; *) bad "first auto: $out" ;; esac
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'and changes nothing' || bad 'applied on a single sighting'
rig_set dpi_domains 'ok.example'
out="$("$DPI" auto)"
case "$out" in *'"auto":"idle"'*) ok 'a clean measurement is idle' ;; *) bad "clean auto: $out" ;; esac
[ ! -e "$ZGZ_RUN/dpi.strikes" ] && ok 'and clears the count, so sightings must be consecutive' || bad 'count survived a clean measurement'
rig_set dpi_domains 'ok.example sni.example'
"$DPI" auto >/dev/null
out="$("$DPI" auto)"
case "$out" in *'"changed":["fragment"]'*) ok 'the second consecutive sighting turns the fragment on' ;; *) bad "second auto: $out" ;; esac
grep -q 'set zirgozar.config.fragment=1' "$ZGZ_RUN/uci.calls" && ok 'auto saves the setting' || bad 'auto did not save'
check "$(cat "$ZGZ_RUN/initd.calls" 2>/dev/null)" restart 'and restarts the tunnel so that it is read'
rm -f "$ZGZ_RUN/uci.calls" "$ZGZ_RUN/initd.calls"
rig_set fragment 1
out="$("$DPI" auto)"
case "$out" in *'"auto":"idle"'*) ok 'nothing more is done once the fragment is on' ;; *) bad "auto after fragment: $out" ;; esac
[ ! -e "$ZGZ_RUN/initd.calls" ] && ok 'and the tunnel is left alone' || bad 'restarted needlessly'
rig_set fragment 0
rig_set dpi_auto_confirm 1
"$DPI" auto >/dev/null
check "$(cat "$ZGZ_RUN/initd.calls" 2>/dev/null)" restart 'a confirm count of one acts at once'
rm -f "$ZGZ_RUN/initd.calls"
rig_set enabled 0
"$DPI" auto >/dev/null
[ ! -e "$ZGZ_RUN/initd.calls" ] && ok 'a switched-off tunnel is not started by auto' || bad 'auto restarted a switched-off tunnel'

# severity: a filter that cuts nearly everything by name asks for the
# aggressive fragment profile; a few cut sites keep the balanced one.
prof() { sed -n 's/.*"profile":"\([a-z]*\)".*/\1/p' "$ZGZ_RUN/dpi.json"; }
check "$(dpi_function dpi_profile_wanted 0 0)" none '0/0 selects none without dividing by zero'
check "$(dpi_function dpi_profile_wanted 0 3)" none '0/3 selects none'
check "$(dpi_function dpi_profile_wanted 1 3)" balanced '1/3 stays balanced below the threshold'
check "$(dpi_function dpi_profile_wanted 2 3)" balanced '2/3 stays balanced below the threshold'
check "$(dpi_function dpi_profile_wanted 3 3)" aggressive '3/3 is aggressive'
check "$(dpi_function dpi_profile_wanted 3 4)" aggressive '3/4 is aggressive at the inclusive boundary'
check "$(dpi_function dpi_profile_wanted 4 5)" aggressive '4/5 is aggressive'
for invalid in '' -1 abc '1 2' 13 99999999999999999999; do
	check "$(dpi_function dpi_profile_wanted "$invalid" 12)" none "invalid or out-of-range SNI count '$invalid' is rejected"
done
check "$(dpi_function dpi_profile_wanted 2 1)" none 'an impossible SNI count greater than checked is rejected'
"$DPI" diagnose ok.example >/dev/null;                                         check "$(prof)" none 'a healthy network asks for no profile'
"$DPI" diagnose ok.example sni.example >/dev/null;                             check "$(prof)" balanced 'one cut site in two keeps the balanced profile'
"$DPI" diagnose sni.example sni.example ok.example ok.example >/dev/null;       check "$(prof)" balanced 'half of the sites cut is still balanced'
"$DPI" diagnose sni.example sni.example >/dev/null;                            check "$(prof)" balanced 'two sites are too few to call it severe'
"$DPI" diagnose sni.example sni.example sni.example ok.example >/dev/null;      check "$(prof)" aggressive 'three in four cut by name is severe'
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["profile"]=="aggressive" and d["recommend"]["fragment"]==1' "$ZGZ_RUN/dpi.json" 2>/dev/null && ok 'and the result is still valid JSON' || bad 'profile broke the JSON'

# apply: the profile is a step up from the shipped default, and only from it.
rig_set dpi_auto 0; rig_set enabled 1; rig_set fragment 0; rig_set dpi_profile auto
rig_set fragment_lengths '3-5,6-8,10-20'; rig_set fragment_delays '10-20'; rig_set fragment_maxSplit '3-6'
rm -f "$ZGZ_RUN/uci.calls" "$ZGZ_RUN/initd.calls"
out="$("$DPI" apply)"
case "$out" in *'"changed":["fragment","fragment_profile"]'*) ok 'severe filtering turns on the fragment and raises the profile' ;; *) bad "severe apply: $out" ;; esac
grep -q 'set zirgozar.config.fragment_lengths=1-2,2-4,4-8' "$ZGZ_RUN/uci.calls" && grep -q 'set zirgozar.config.fragment_delays=20-40' "$ZGZ_RUN/uci.calls" && grep -q 'set zirgozar.config.fragment_maxSplit=6-10' "$ZGZ_RUN/uci.calls" && ok 'all three profile options are written' || bad 'profile options not written'
rm -f "$ZGZ_RUN/uci.calls"; rig_set fragment 1
# The stateful uci stand-in keeps what the previous apply committed, so put the shipped profile back first.
rig_set fragment_lengths '3-5,6-8,10-20'; rig_set fragment_delays '10-20'; rig_set fragment_maxSplit '3-6'
out="$("$DPI" apply)"
case "$out" in *'"changed":["fragment_profile"]'*) ok 'with the fragment already on, only the profile moves' ;; *) bad "profile-only apply: $out" ;; esac
rm -f "$ZGZ_RUN/uci.calls"
rig_set fragment_lengths '7-9'
out="$("$DPI" apply)"
case "$out" in *'"changed":[]'*) ok 'a value the owner typed is never overwritten' ;; *) bad "custom apply: $out" ;; esac
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'and nothing is written' || bad 'wrote over a custom value'
rig_set fragment_lengths '1-2,2-4,4-8'; rig_set fragment_delays '20-40'; rig_set fragment_maxSplit '6-10'
out="$("$DPI" apply)"
case "$out" in *'"changed":[]'*) ok 'the profile is never lowered or repeated' ;; *) bad "repeat apply: $out" ;; esac
rig_set fragment_lengths '3-5,6-8,10-20'; rig_set fragment_delays '10-20'; rig_set fragment_maxSplit '3-6'
rig_set dpi_profile off
out="$("$DPI" apply)"
case "$out" in *'"changed":[]'*) ok 'dpi_profile off keeps the profile where it is' ;; *) bad "profile off: $out" ;; esac
rig_set dpi_profile auto

# auto: a raised profile is applied on repeated evidence too, with a restart.
rig_set dpi_auto 1; rig_set dpi_auto_confirm 1; rig_set fragment 1; rig_set enabled 1
rm -f "$ZGZ_RUN/uci.calls" "$ZGZ_RUN/initd.calls" "$ZGZ_RUN/dpi.strikes"
rig_set dpi_domains 'sni.example sni.example sni.example ok.example'
out="$("$DPI" auto)"
case "$out" in *'"changed":["fragment_profile"]'*) ok 'auto raises the profile although the fragment is already on' ;; *) bad "auto profile: $out" ;; esac
check "$(cat "$ZGZ_RUN/initd.calls" 2>/dev/null)" restart 'and restarts the tunnel so that it is read'
rm -f "$ZGZ_RUN/uci.calls" "$ZGZ_RUN/initd.calls"
rig_set dpi_domains 'sni.example ok.example'
out="$("$DPI" auto)"
case "$out" in *'"auto":"idle"'*) ok 'a mild filter with the fragment on stays idle' ;; *) bad "mild auto: $out" ;; esac
rig_set dpi_auto 0; rig_set fragment 0; rig_set dpi_auto_confirm 2

# Decisions use parsed JSON fields, not substring lookalikes or partial JSON.
printf '{"ok":true,"changed":["fragment_profile_extra"]}\n' > "$RIG/apply-lookalike.json"
dpi_function dpi_json_query restart "$RIG/apply-lookalike.json" && bad 'a similarly named change triggered a restart' || ok 'similar JSON property names do not trigger a restart'
printf '{"ok":true,"changed":["fragment_profile"]}\n' > "$RIG/apply-profile.json"
dpi_function dpi_json_query restart "$RIG/apply-profile.json" && ok 'an exact profile change is recognized for restart' || bad 'profile change was not recognized'
printf '{"recommend":{"fragment_profile":1},"profile":"aggressive"}\n' > "$ZGZ_RUN/dpi.json"
rm -f "$ZGZ_RUN/uci.calls"
out="$("$DPI" apply 2>/dev/null)"; rc=$?
check "$rc" 1 'a lookalike recommendation without the exact key is rejected'
case "$out" in *'not valid JSON'*) ok 'a malformed decision produces a clean error result' ;; *) bad "invalid measurement response: $out" ;; esac
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'invalid measurements never mutate configuration' || bad 'invalid measurement changed UCI'
printf '{"recommend":{"fragment":"1"},"profile":"balanced"}\n' > "$ZGZ_RUN/dpi.json"
out="$("$DPI" apply 2>/dev/null)"; rc=$?
check "$rc" 1 'an incorrectly typed fragment recommendation is rejected'
case "$out" in *'not valid JSON'*) ok 'a wrong JSON type produces a safe error' ;; *) bad "wrong-type response: $out" ;; esac
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'wrong-type decisions never mutate UCI' || bad 'wrong-type decision changed UCI'
printf '{"recommend":{"fragment":1},"profile":1}\n' > "$ZGZ_RUN/dpi.json"
out="$("$DPI" apply 2>/dev/null)"; rc=$?
check "$rc" 1 'an incorrectly typed profile invalidates the full decision'
[ ! -e "$ZGZ_RUN/uci.calls" ] && ok 'invalid profile types never mutate UCI' || bad 'invalid profile type changed UCI'
"$DPI" diagnose sni.example >/dev/null

# history: one entry per measurement, valid JSON, bounded, oldest first.
rm -f "$ZGZ_RUN/dpi.history"
check "$("$DPI" history)" '[]' 'history is an empty array before any measurement'
"$DPI" diagnose ok.example >/dev/null
"$DPI" diagnose sni.example >/dev/null
"$DPI" history > "$RIG/hist.json"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert len(d)==2 and d[0]["ok"]==1 and d[1]["sni_filtered"]==1 and d[0]["time"]<=d[1]["time"]' "$RIG/hist.json" 2>/dev/null && ok 'history holds each measurement, oldest first, as valid JSON' || bad "history wrong: $(cat "$RIG/hist.json")"
i=0; while [ "$i" -lt 30 ]; do "$DPI" diagnose ok.example >/dev/null; i=$((i + 1)); done
check "$("$DPI" history | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')" 24 'history keeps only the newest 24'
printf 'untrusted\n' >> "$ZGZ_RUN/dpi.history"
check "$("$DPI" history | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')" 24 'history filters malformed records'
cp "$ZGZ_RUN/dpi.history" "$RIG/history-target"
cp "$RIG/history-target" "$RIG/history-backup"
rm -f "$ZGZ_RUN/dpi.history"; ln -s "$RIG/history-target" "$ZGZ_RUN/dpi.history"
check "$("$DPI" history)" '[]' 'history refuses a symlink'
dpi_function dpi_history_add '{"time":1,"checked":1,"ok":1,"dns_poisoned":0,"sni_filtered":0,"ip_blocked":0,"unclear":0}'
cmp -s "$RIG/history-target" "$RIG/history-backup" && ok 'history update leaves symlink target untouched' || bad 'history update followed symlink'
rm -f "$ZGZ_RUN/dpi.history"; mv "$RIG/history-backup" "$ZGZ_RUN/dpi.history"
ls "$ZGZ_RUN"/dpi.history.* >/dev/null 2>&1 && bad 'history left a scratch file' || ok 'and leaves no scratch file behind'
# The extra resolver answers on its own too.
ZGZ_DPI_DOH="https://8.8.4.4/resolve" "$DPI" diagnose sni.example >/dev/null
check "$(verdict sni.example)" sni_filtered 'the second Google address answers too'

# ---------------------------------------------------------------------------
# apply is a transaction: a failure at ANY single UCI operation, a failed
# commit, a failed rollback, a failed restart, or an interrupt leaves the
# original configuration in place (or recoverable), and never reports success.
# ---------------------------------------------------------------------------
txn_reset() {
	rm -f "$RIG"/txn.fail.* "$RIG"/txn.sig.set "$RIG/txn.ops" "$ZGZ_RUN/uci.calls" "$ZGZ_RUN/initd.calls" \
		"$ZGZ_RUN/dpi.apply.journal" "$ZGZ_RUN/dpi.apply.journal.new"
	: > "$RIG/txn.staged"
	rig_set fragment 0; rig_set dpi_profile auto; rig_set enabled 1
	rig_set fragment_lengths '3-5,6-8,10-20'; rig_set fragment_delays '10-20'; rig_set fragment_maxSplit '3-6'
	printf '{"recommend":{"fragment":1},"profile":"aggressive"}\n' > "$ZGZ_RUN/dpi.json"
	rmdir "$ZGZ_RUN/dpi-operation.lock" 2>/dev/null || true
	rm -rf "$ZGZ_RUN/dpi-operation.lock" 2>/dev/null || true
}
txn_conf_is_original() {
	[ "$(uci -q get zirgozar.config.fragment)" = 0 ] &&
	[ "$(uci -q get zirgozar.config.fragment_lengths)" = '3-5,6-8,10-20' ] &&
	[ "$(uci -q get zirgozar.config.fragment_delays)" = '10-20' ] &&
	[ "$(uci -q get zirgozar.config.fragment_maxSplit)" = '3-6' ] &&
	[ ! -s "$RIG/txn.staged" ]
}

txn_reset
out="$("$DPI" apply)"; rc=$?
check "$rc" 0 'transaction: the happy path succeeds'
case "$out" in *'"changed":["fragment","fragment_profile"]'*) ok 'transaction: success reports every change' ;; *) bad "txn happy: $out" ;; esac
[ "$(grep -c 'commit zirgozar' "$ZGZ_RUN/uci.calls")" = 1 ] && ok 'transaction: all settings go through exactly one commit' || bad 'more or fewer than one commit'
[ "$(uci -q get zirgozar.config.fragment_maxSplit)" = '6-10' ] && [ "$(uci -q get zirgozar.config.fragment)" = 1 ] && ok 'transaction: the effective configuration is the planned one' || bad 'effective config differs from the plan'
[ ! -e "$ZGZ_RUN/dpi.apply.journal" ] && ok 'transaction: no journal is left after success' || bad 'journal left after success'

for n in 1 2 3 4; do
	txn_reset
	echo "$n" > "$RIG/txn.fail.set"
	out="$("$DPI" apply)"; rc=$?
	check "$rc" 1 "transaction: failure of uci set #$n is an error"
	case "$out" in *'"ok":false'*'"rolled_back":true'*) ok "transaction: set #$n failure reports a verified rollback" ;; *) bad "set #$n output: $out" ;; esac
	txn_conf_is_original && ok "transaction: set #$n failure leaves the original configuration" || bad "set #$n failure changed the configuration"
	grep -q 'commit zirgozar' "$ZGZ_RUN/uci.calls" 2>/dev/null && bad "set #$n failure still committed something" || ok "set #$n failure commits nothing (rollback needed no write)"
done

txn_reset
echo once > "$RIG/txn.fail.commit"
out="$("$DPI" apply)"; rc=$?
check "$rc" 1 'transaction: a failed commit is an error'
case "$out" in *'"rolled_back":true'*) ok 'transaction: a failed commit is rolled back' ;; *) bad "commit failure: $out" ;; esac
txn_conf_is_original && ok 'transaction: a failed commit leaves the original configuration' || bad 'failed commit changed the configuration'

# Replacement (restore) failure: the rollback itself cannot be written. It
# must be reported as such, keep the journal, and recover on the next run.
txn_reset
echo partial > "$RIG/txn.fail.commit"
out="$("$DPI" apply)"; rc=$?
check "$rc" 1 'transaction: a commit that wrote and then failed is an error'
case "$out" in *'"rolled_back":true'*) ok 'transaction: a half-written commit is rolled back and verified' ;; *) bad "partial commit: $out" ;; esac
txn_conf_is_original && ok 'transaction: a half-written commit leaves the original configuration' || bad 'half-written commit survived'

txn_reset
echo partialfail > "$RIG/txn.fail.commit"
out="$("$DPI" apply)"; rc=$?
check "$rc" 1 'transaction: failing commit and failing rollback is an error'
case "$out" in *'"rollback_failed":true'*) ok 'transaction: a failed rollback is reported truthfully' ;; *) bad "rollback failure: $out" ;; esac
[ -f "$ZGZ_RUN/dpi.apply.journal" ] && ok 'transaction: the journal is kept when rollback fails' || bad 'journal lost after failed rollback'
rm -f "$RIG/txn.fail.commit"; rm -rf "$ZGZ_RUN/dpi-operation.lock"
out="$("$DPI" apply)"; rc=$?
[ ! -e "$ZGZ_RUN/dpi.apply.journal" ] && ok 'transaction: the next run recovers from the journal' || bad 'journal not consumed by recovery'
check "$rc" 0 'transaction: and then applies normally'

# Rollback replacement fails midway: the first restore set fails.
txn_reset
echo always > "$RIG/txn.fail.commit"; echo 2 > "$RIG/txn.fail.set"
out="$("$DPI" apply)"
txn_conf_is_original && ok 'transaction: nothing was committed while commit and staging both failed' || bad 'configuration changed with all writes failing'

# Process interrupted during application.
for sig in TERM HUP INT; do
	txn_reset
	echo "3 $sig" > "$RIG/txn.sig.set"
	out="$("$DPI" apply 2>/dev/null)"; rc=$?
	[ "$rc" != 0 ] && ok "transaction: $sig during apply does not succeed" || bad "$sig during apply reported success"
	txn_conf_is_original && ok "transaction: $sig during apply restores the original configuration" || bad "$sig during apply changed the configuration"
	[ ! -e "$ZGZ_RUN/dpi.apply.journal" ] && ok "transaction: $sig leaves no journal after a verified rollback" || bad "$sig left a journal"
	[ ! -d "$ZGZ_RUN/dpi-operation.lock" ] && ok "transaction: $sig releases the operation lock" || bad "$sig kept the lock"
done

# SIGKILL: no handler can run. The journal survives, and the next operation
# restores it before doing anything else.
txn_reset
echo "4 KILL" > "$RIG/txn.sig.set"
"$DPI" apply >/dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && ok 'transaction: SIGKILL during apply does not succeed' || bad 'SIGKILL reported success'
[ -f "$ZGZ_RUN/dpi.apply.journal" ] && ok 'transaction: SIGKILL leaves a recoverable journal' || bad 'no journal after SIGKILL'
rm -f "$RIG/txn.sig.set"; rm -f "$RIG/txn.ops"
out="$("$DPI" apply 2>/dev/null)"; rc=$?
check "$rc" 0 'transaction: the run after SIGKILL succeeds'
[ ! -e "$ZGZ_RUN/dpi.apply.journal" ] && ok 'transaction: and consumes the journal' || bad 'journal still there after recovery'
[ "$(uci -q get zirgozar.config.fragment)" = 1 ] && ok 'transaction: and then applies the plan completely' || bad 'plan not applied after recovery'

# auto: the tunnel restarts only after a verified transaction, and a failed
# restart rolls the settings back (and restarts on the old ones).
txn_reset
rig_set dpi_auto 1; rig_set dpi_auto_confirm 1
rig_set dpi_domains 'sni.example sni.example sni.example ok.example'
rm -f "$ZGZ_RUN/dpi.strikes"
echo 3 > "$RIG/txn.fail.set"
out="$("$DPI" auto)"; rc=$?
check "$rc" 1 'auto: a failed transaction is an error'
[ ! -e "$ZGZ_RUN/initd.calls" ] && ok 'auto: the tunnel is not restarted after a failed transaction' || bad 'restarted after a failed transaction'
txn_conf_is_original && ok 'auto: and the original configuration is intact' || bad 'auto left a partial configuration'

txn_reset
rig_set dpi_auto 1; rig_set dpi_auto_confirm 1
rig_set dpi_domains 'sni.example sni.example sni.example ok.example'
rm -f "$ZGZ_RUN/dpi.strikes"
cat > "$RIG/initd" <<'INIT'
#!/bin/sh
echo "$*" >> "$ZGZ_RUN/initd.calls"
[ -e "$ZGZ_RUN/initd.fail" ] && [ ! -e "$ZGZ_RUN/initd.failed-once" ] && { : > "$ZGZ_RUN/initd.failed-once"; exit 1; }
exit 0
INIT
chmod +x "$RIG/initd"; rm -f "$ZGZ_RUN/initd.failed-once"; : > "$ZGZ_RUN/initd.fail"
out="$("$DPI" auto)"; rc=$?
check "$rc" 1 'auto: a failed tunnel restart is an error'
case "$out" in *'"rolled_back":true'*) ok 'auto: a failed restart is rolled back and says so' ;; *) bad "restart failure: $out" ;; esac
txn_conf_is_original && ok 'auto: a failed restart restores the original configuration' || bad 'failed restart left the new configuration'
check "$(wc -l < "$ZGZ_RUN/initd.calls" | tr -d ' ')" 2 'auto: the tunnel is restarted again on the restored settings'
[ ! -e "$ZGZ_RUN/dpi.apply.journal" ] && ok 'auto: no journal remains after a verified rollback' || bad 'journal left after restart rollback'
rm -f "$ZGZ_RUN/initd.fail" "$ZGZ_RUN/initd.failed-once" "$ZGZ_RUN/initd.calls"

# A journal with an out-of-contract record is never replayed.
txn_reset
printf 'set\tevil_option\t1\n' > "$ZGZ_RUN/dpi.apply.journal"
out="$("$DPI" apply 2>/dev/null)"; rc=$?
check "$rc" 1 'transaction: a corrupt journal is refused'
[ ! -e "$ZGZ_RUN/uci.calls" ] || ! grep -q evil_option "$ZGZ_RUN/uci.calls" && ok 'transaction: a corrupt journal never reaches uci' || bad 'corrupt journal was replayed'
rm -f "$ZGZ_RUN/dpi.apply.journal"; txn_reset

check "$("$DPI" bogus 2>&1 | head -c 6)" "usage:" 'an unknown command prints usage'
rig_report
