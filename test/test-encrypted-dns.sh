#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
. "$(dirname "$0")/rig.sh"
rig_setup
mkdir -p "$RIG/work"
printf '%s\n' 'vless://11111111-2222-3333-4444-555555555555@127.0.0.1:443?security=none&type=tcp#DNS' |
 LC_ALL=C awk -f "$RIG/lib/zgz-parse" | head -1 | cut -f6 > "$RIG/etc/best.json"
printf 'tag=dns-test\nprotocol=vless\nhost=127.0.0.1\nport=443\n' > "$RIG/etc/best.meta"
cat >> "$RIG/lib/zgz-common.sh" <<'STUB'
resolve_direct() { echo unexpected >> "$ZGZ_RUN/direct.calls"; echo 9.9.9.9; }
STUB
make_config() { sh "$RIG/lib/zgz-mkconfig" > "$RIG/work/config.json" 2> "$RIG/work/error"; }
# Exercise the shipped DNS tuple reader, including glob characters that
# would match real files if the tuple were expanded as unquoted arguments.
(
 . "$RIG/lib/zgz-common.sh"
 direct_dns() { printf '%s\n' "$fixture"; }
 cd "$RIG/work" || exit 1
 touch 192.0.2.53
 for fixture in 'udp 192.0.2.53 53' 'tcp 2001:db8::53 5353' 'udp dns.example 53'; do
  [ "$(direct_dns_record)" = "$fixture" ] || exit 1
 done
 fixture='tcp [2001:db8::53] 00053'
 [ "$(direct_dns_record)" = 'tcp 2001:db8::53 53' ] || exit 1
 for fixture in 'udp 192.0.2.* 53' 'udp 192.0.2.53 53 extra' 'udp a"b 53' \
     'udp 192.0.2.53 0' 'udp 192.0.2.53 65536' 'udp 192.0.2.53 9999999999999999999' \
     'tls dns.example 853' 'udp 192.0.2.53 53
extra'; do
  if direct_dns_record >/dev/null 2>&1; then exit 1; fi
 done
) && ok 'Direct DNS tuple treats input literally and validates ports' ||
 bad 'Direct DNS tuple accepted malformed data'
(
 . "$RIG/lib/zgz-common.sh"
 [ "$(direct_dns_xray_fields 'doh 1.1.1.1 443')" = '"address":"https://cloudflare-dns.com/dns-query"' ] || exit 1
 [ "$(direct_dns_xray_fields 'udp 192.0.2.53 53')" = '"address":"192.0.2.53","port":53' ] || exit 1
 [ "$(direct_dns_xray_fields 'tcp 2001:db8::53 53')" = '"address":"tcp://[2001:db8::53]:53"' ] || exit 1
 [ "$(direct_dns_xray_fields 'udp 192.0.2.53 53' 1)" = '"address":"udp+local://192.0.2.53:53"' ] || exit 1

 for fixture in 'doh 1.1.1.1 53' 'doh 192.0.2.53 443' 'http 1.1.1.1 80'; do
  if direct_dns_xray_fields "$fixture" >/dev/null 2>&1; then
   exit 1
  fi
 done
) && ok 'Shared DNS transport fields preserve legacy and encrypted transports' ||
 bad 'Shared DNS transport fields are incorrect'

(
 . "$RIG/lib/zgz-common.sh"

 [ "$(direct_doh_providers | wc -l | tr -d ' ')" = 10 ] || exit 1

 [ "$(direct_doh_provider 1.1.1.1)" = '1.1.1.1 cloudflare-dns.com /dns-query' ] || exit 1

 [ "$(direct_doh_provider 8.8.8.8)" = '8.8.8.8 dns.google /dns-query' ] || exit 1

 if direct_doh_provider 192.0.2.1 >/dev/null; then
  exit 1
 fi
) && ok 'DoH provider registry validates known endpoints' ||
 bad 'DoH provider registry is invalid'

(
	. "$RIG/lib/zgz-common.sh"
	ZGZ_OWN_DIR="$RIG/work/doh-helper"
	mkdir -p "$ZGZ_OWN_DIR"
	cat > "$ZGZ_OWN_DIR/zgz-amnezia" <<'SH'
#!/bin/sh
[ "$*" = 'doh-query 9.9.9.10 dns10.quad9.net' ] || exit 1
[ "$(cat)" = query ] || exit 1
[ ! -e "$ZGZ_RUN/marked-doh-failed" ] || exit 1
printf 'answer'
printf '0.125000\n' >&2
SH
	chmod +x "$ZGZ_OWN_DIR/zgz-amnezia"
	ucode() {
		case "$2" in
			query) printf 'query' ;;
			parse)
				[ "$(cat "$5")" = answer ] || return 1
				printf '192.0.2.10\n' ;;
			*) return 1 ;;
		esac
	}
	[ "$(direct_doh_query 9.9.9.10 example.com A "$ZGZ_RUN/marked-doh.time")" = 192.0.2.10 ] || exit 1
	[ "$(cat "$ZGZ_RUN/marked-doh.time")" = 0.125000 ] || exit 1
	touch "$ZGZ_RUN/marked-doh-failed"
	if direct_doh_query 9.9.9.10 example.com A; then exit 1; fi
) && ok 'DoH uses the marked transport and rejects transport failure' ||
 bad 'DoH marked transport integration failed'

(
	. "$RIG/lib/zgz-common.sh"

	export ZGZ_RUN="$RIG/run/doh-cache-test"
	mkdir -p "$ZGZ_RUN" || exit 1

	direct_doh_query() (
		_ip="$1"
		_host="$2"
		_family="$3"
		_timing="${4:-}"

		printf '%s %s %s\n' \
			"$_ip" "$_host" "$_family" \
			>> "$ZGZ_RUN/query.calls"

		[ ! -e "$ZGZ_RUN/all-blocked" ] ||
			return 1

		case "$_ip" in
			1.1.1.1)
				[ ! -e "$ZGZ_RUN/cloudflare-blocked" ] ||
					return 1
				_time=0.100
				;;
			8.8.8.8)
				_time=0.200
				;;
			*)
				return 1
				;;
		esac

		[ -z "$_timing" ] ||
			printf '%s\n' "$_time" > "$_timing"

		[ "$_host" != negative.example ] || return 0

		case "$_family" in
			A) echo 192.0.2.10 ;;
			AAAA) echo 2001:db8::10 ;;
			*) return 1 ;;
		esac
	)

	nslookup() {
		touch "$ZGZ_RUN/plain-dns-leak"
		return 1
	}

	[ "$(direct_doh_choose)" = 1.1.1.1 ] || exit 1

	[ "$(direct_doh_cached)" = 1.1.1.1 ] || exit 1

	_before="$(wc -l < "$ZGZ_RUN/query.calls")"

	[ "$(direct_doh_choose)" = 1.1.1.1 ] || exit 1

	[ "$(wc -l < "$ZGZ_RUN/query.calls")" = "$_before" ] ||
		exit 1

	_answer="$(direct_doh_auto_all bootstrap.example)" ||
		exit 1

	printf '%s\n' "$_answer" |
		grep -Fxq 192.0.2.10 || exit 1

	printf '%s\n' "$_answer" |
		grep -Fxq 2001:db8::10 || exit 1

	touch "$ZGZ_RUN/cloudflare-blocked"

	_answer="$(direct_doh_auto_all bootstrap.example)" ||
		exit 1

	[ -n "$_answer" ] || exit 1

	[ "$(direct_doh_cached)" = 8.8.8.8 ] || exit 1

	_answer="$(direct_doh_auto_all negative.example)" ||
		exit 1

	[ -z "$_answer" ] || exit 1

	[ "$(direct_doh_cached)" = 8.8.8.8 ] || exit 1

	touch "$ZGZ_RUN/all-blocked"

	if direct_doh_auto_all bootstrap.example; then
		exit 1
	fi

	[ ! -e "$ZGZ_RUN/direct-doh.selected" ] || exit 1
	[ ! -e "$ZGZ_RUN/plain-dns-leak" ] || exit 1

	printf '%s\n' 192.0.2.99 > "$ZGZ_RUN/direct-doh.selected"

	if direct_doh_cached >/dev/null; then
		exit 1
	fi

) && ok 'Encrypted DNS cache and failover' ||
 bad 'Encrypted DNS cache or failover failed'

rig_set direct_dns_protocol udp
for endpoint in '192.0.2.*' 'a"b' '192.0.2.53#65536' '192.0.2.53#0'; do
 rig_set direct_dns "$endpoint"
 if make_config; then bad "malformed Direct DNS accepted: $endpoint"
 elif grep -q 'Invalid Direct DNS address or port' "$RIG/work/error"; then ok 'malformed Direct DNS rejected'
 else bad "unexpected Direct DNS error: $(cat "$RIG/work/error")"; fi
done
rig_set direct_dns '192.0.2.53#00053'
if make_config; then
 python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$RIG/work/config.json" &&
  ok 'Direct DNS leading zero port produces valid JSON' || bad 'Direct DNS generated invalid JSON'
else bad "valid Direct DNS rejected: $(cat "$RIG/work/error")"; fi
rig_set direct_dns_protocol ''
rig_set direct_dns ''
rig_set remote_dns_protocol doh
for endpoint in 'https://dns.example.net/dns-query' 'https://dns.example.net/dns-query,999.1.1.1' 'https://dns.example.net/dns-query,1.1.1.1/24' 'https://dns.example.net/dns-query,1.1.1.1,8.8.8.8' 'http://1.1.1.1/dns-query'; do
 rig_set remote_dns_doh "$endpoint"
 if make_config; then bad "invalid DoH accepted: $endpoint"; else ok "DoH refuses unsafe bootstrap: $endpoint"; fi
done
[ ! -e "$ZGZ_RUN/direct.calls" ] && ok 'DoH never invokes direct bootstrap' || bad 'DoH invoked direct DNS'
for endpoint in 'https://dns.example.net/dns-query,1.1.1.1' 'https://dns.example.net/dns-query,2606:4700:4700::1111' 'https://[2606:4700:4700::1111]/dns-query' 'https://8.8.8.8/dns-query'; do
 rig_set remote_dns_doh "$endpoint"
 if make_config; then ok "literal DoH bootstrap works: $endpoint"; else bad "DoH rejected: $(cat "$RIG/work/error")"; fi
done
rig_set remote_dns_protocol tls
if make_config; then
 ok 'DoT config is generated'
 python3 - "$RIG/work/config.json" <<'PY'
import json, sys
c=json.load(open(sys.argv[1]))
o=next(o for o in c['outbounds'] if o['tag']=='dns-tls')
assert o['streamSettings']['security']=='tls'
assert o['streamSettings']['tlsSettings']['allowInsecure'] is False
assert o['streamSettings']['sockopt']['dialerProxy']=='proxy'
r=next(r for r in c['routing']['rules'] if r.get('inboundTag')==['dns-remote'])
assert r['outboundTag']=='dns-tls'
assert any(s.get('address')=='tcp://1.1.1.1:853' for s in c['dns']['servers'] if isinstance(s,dict))
PY
 [ "$?" = 0 ] && ok 'DoT uses authenticated TLS over the selected tunnel' || bad 'DoT wiring is incorrect'
 if [ -n "$RIG_XRAY" ]; then
  if "$RIG_XRAY" run -test -config "$RIG/work/config.json" > "$RIG/work/core-test" 2>&1; then ok 'real core accepts DoT'; else bad "core rejected DoT: $(tail -2 "$RIG/work/core-test")"; fi
  cp "$RIG/work/config.json" "$RIG/work/tunnel-dot.json"
  rig_set remote_dns_protocol udp
  rig_set remote_dns 1.1.1.2
  rig_set remote_dns_detour direct
  if make_config; then
   ( export RIG; python3 "$RIG_SRC/test/test-encrypted-dns-live.py" "$RIG_XRAY" "$RIG/work/tunnel-dot.json" xray "$RIG/work/config.json" ) &&
    ok 'live DNS poisoning and TLS checks' || bad 'live DNS poisoning or TLS checks failed'
  else bad 'explicit direct UDP DNS config generation failed'; fi
  rig_set remote_dns_protocol tls
 else echo '  skip - live TLS DNS checks require RIG_XRAY'; fi
else bad "DoT generation failed: $(cat "$RIG/work/error")"; fi
rig_set remote_dns_detour direct
make_config
 grep -q '"dialerProxy":"direct"' "$RIG/work/config.json" && ok 'explicit direct DoT is respected' || bad 'DoT detour ignored'
for address in 'dns.example.net' '1.1.1.999' '1.1.1.1/24' ':::'; do
 rig_set remote_dns_tls "$address"
 if make_config; then bad "invalid DoT IP accepted: $address"; else ok "DoT refuses invalid IP: $address"; fi
done
rig_set remote_dns_tls 2606:4700:4700::1111
make_config && grep -q 'tcp://\[2606:4700:4700::1111\]:853' "$RIG/work/config.json" && ok 'DoT brackets IPv6 endpoint' || bad 'IPv6 DoT endpoint broken'
rig_set remote_dns_tls 1.1.1.1
rig_set encrypted_dns_policy strict
make_config
python3 - "$RIG/work/config.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))['routing']['rules']
i=next(i for i,x in enumerate(r) if x.get('port')=='853,5353' and x.get('outboundTag')=='proxy')
assert 'domain' not in r[i] and 'ip' not in r[i]
assert r[i]['network']=='tcp,udp'
assert not any(x.get('port')=='443' and 'domain' not in x and 'ip' not in x for x in r)
assert i<next((i for i,x in enumerate(r) if 'geosite:ir' in x.get('domain',[])),len(r))
PY
[ "$?" = 0 ] && ok 'strict DNS precedes splits without overriding website HTTPS' || bad 'strict routing is incomplete'
mkdir -p "$RIG/etc/geo"
echo fixture > "$RIG/etc/geo/geoip.dat"
echo fixture > "$RIG/etc/geo/geosite.dat"
for split in 0 1; do
 rig_set route_ir "$split"
 make_config
 python3 - "$RIG/work/config.json" "$split" <<'PY'
import json,sys
rules=json.load(open(sys.argv[1]))['routing']['rules']
iran=[r for r in rules if 'geosite:ir' in r.get('domain',[]) and r.get('outboundTag')=='direct']
assert bool(iran)==(sys.argv[2]=='1')
assert any(r.get('port')=='853,5353' and r.get('outboundTag')=='proxy' for r in rules)
assert not any(r.get('port')=='443' and 'domain' not in r and 'ip' not in r for r in rules)
PY
 [ "$?" = 0 ] && ok "Iran HTTPS follows route_ir=$split while DNS stays protected" || bad 'Iran switch was overridden'
done
rig_set route_ir 0
rm -f "$RIG/etc/geo/geoip.dat" "$RIG/etc/geo/geosite.dat"
for ports in '1853 8853' '443' '65536' 'bad'; do
 rig_set dns_guard_ports "$ports"
 if make_config; then
  [ "$ports" = '1853 8853' ] && grep -q '853,1853,5353,8853' "$RIG/work/config.json" && ok 'custom DNS ports are routed' || bad 'invalid custom ports accepted'
 else
  [ "$ports" != '1853 8853' ] && ok "invalid custom ports rejected: $ports" || bad 'valid custom ports rejected'
 fi
done
rig_set dns_guard_ports ''
if command -v ucode >/dev/null 2>&1; then
 sb_version=''
 if [ -n "$RIG_SINGBOX" ]; then
  sb_version="$("$RIG_SINGBOX" version | awk '/^sing-box version / { print $3; exit }')"
 fi
 rig_set remote_dns_detour remote
 rig_set remote_dns_client_ip 192.0.2.33
 for protocol in tls doh quic http3; do
  rig_set remote_dns_protocol "$protocol"
  rig_set remote_dns_doh 'https://dns.example.net/dns-query,9.9.9.9'
  if ZGZ_FOR_SINGBOX=1 make_config && ucode "$RIG/lib/zgz-sbconfig" level=none lxversion="$sb_version" < "$RIG/work/config.json" > "$RIG/work/native-$protocol.json"; then
   python3 - "$RIG/work/native-$protocol.json" "$protocol" <<'PYCODE'
import json,sys
c=json.load(open(sys.argv[1])); p=sys.argv[2]
s=next(s for s in c['dns']['servers'] if s.get('tag')=='dns-remote')
assert s['type']==dict(tls='tls',doh='https',quic='quic',http3='h3')[p]
assert s['detour']=='proxy'
assert s['tls']['insecure'] is False
assert s['server'] in ('1.1.1.1','9.9.9.9')
assert not any(o.get('tag','').startswith('dns-tls') for o in c['outbounds'])
assert any(r.get('server') == 'dns-remote' and r.get('client_subnet') == '192.0.2.33' for r in c['dns']['rules'])
assert any(r.get('ip_cidr') == ['10.10.34.0/24'] for r in c['dns']['rules'])
PYCODE
   [ "$?" = 0 ] && ok "native $protocol preserves encryption, bootstrap IP and tunnel" || bad "native $protocol has incorrect DNS wiring"
   if [ -n "$RIG_SINGBOX" ]; then
    if "$RIG_SINGBOX" check -c "$RIG/work/native-$protocol.json" > "$RIG/work/native-$protocol.err" 2>&1; then ok "sing-box accepts $protocol"; else bad "sing-box rejected $protocol: $(tail -2 "$RIG/work/native-$protocol.err")"; fi
   fi
  else bad "native $protocol generation failed"; fi
 done
 rig_set remote_dns_protocol tcp
 rig_set dns_mode direct
 rig_set direct_dns_query_strategy UseIPv6
 rig_set remote_dns_query_strategy UseIPv4
 sed -i 's/127\.0\.0\.1/node.example/g' "$RIG/etc/best.json" "$RIG/etc/best.meta"
 for endpoint in '2606:4700:4700::1111' '[2606:4700:4700::1111]:5353'; do
  rig_set remote_dns "$endpoint"
  port=53
  case "$endpoint" in \[*\]:*) port="${endpoint##*:}" ;; esac
  if ZGZ_FOR_SINGBOX=1 make_config && ucode "$RIG/lib/zgz-sbconfig" level=none lxversion="$sb_version" < "$RIG/work/config.json" > "$RIG/work/native-tcp-v6.json" &&
     python3 - "$RIG/work/native-tcp-v6.json" "$port" <<'PYCODE'
import json, os, sys
with open(sys.argv[1]) as file:
    config = json.load(file)
dns = config['dns']
remote = next(server for server in dns['servers'] if server['tag'] == 'dns-remote')
assert (remote['type'], remote['server'], remote['server_port']) == ('tcp', '2606:4700:4700::1111', int(sys.argv[2]))
if os.path.exists('/proc/net/if_inet6') and open('/proc/net/if_inet6').read().strip():
    assert next(inbound for inbound in config['inbounds'] if inbound['tag'] == 'dns-in')['listen'] == '::'
if any(rule['action'] == 'evaluate' for rule in dns['rules']):
    assert any(rule.get('domain') == ['node.example'] and rule.get('query_type') == 'A' for rule in dns['rules'])
    assert any(rule.get('query_type') == 'AAAA' and rule['action'] == 'predefined' for rule in dns['rules'])
else:
    assert any(rule.get('server') == 'dns-direct' and rule.get('strategy') == 'ipv6_only' for rule in dns['rules'])
    assert any(rule.get('server') == 'dns-remote' and rule.get('strategy') == 'ipv4_only' for rule in dns['rules'])
assert config['route']['default_domain_resolver']['strategy'] == 'ipv6_only'
PYCODE
  then ok "TCP IPv6 DNS and per-resolver query strategy: $endpoint"
  else bad "TCP IPv6 DNS or query strategy failed: $endpoint"
  fi
 done
 for endpoint in '192.0.2.53:5353' '[2001:db8::53]:5353' 'udp://[2001:db8::53]:5353'; do
  rig_set node_dns "$endpoint"
  case "$endpoint" in *'['*) host='2001:db8::53' ;; *) host='192.0.2.53' ;; esac
  if make_config && python3 - "$RIG/work/config.json" "$host" <<'PYCODE'
import json, sys
with open(sys.argv[1]) as file:
    config = json.load(file)
server = next(server for server in config['dns']['servers'] if server['tag'] == 'dns-nodes')
assert (server['address'], server['port']) == (sys.argv[2], 5353)
PYCODE
  then ok "node DNS separates the IP address and port: $endpoint"
  else bad "node DNS endpoint parsing failed: $endpoint"
  fi
 done
 if [ -n "$RIG_SINGBOX" ]; then
  ( export RIG; python3 "$RIG_SRC/test/test-encrypted-dns-live.py" "$RIG_SINGBOX" "$RIG/work/native-tls.json" singbox )
  case "$?" in 0) ok 'native TLS DNS checks' ;; 77) echo '  skip - native TLS sockets unavailable in this runtime' ;; *) bad 'native TLS DNS checks failed' ;; esac
 fi
else echo '  skip - native DNS translation needs ucode'; fi

echo "== Automatic secure Direct DNS"

rig_clear
rig_set direct_dns_protocol auto_secure
rig_set direct_domain example.com
rig_set remote_dns_protocol tcp
rig_set route_ir 0

for ip in \
    1.1.1.1 1.0.0.1 \
    8.8.8.8 8.8.4.4 \
    9.9.9.10 149.112.112.10 \
    94.140.14.140 94.140.14.141
do
    printf '%s\n' "$ip" > "$ZGZ_RUN/direct-doh.selected"

    if make_config &&
        python3 - "$RIG/work/config.json" "$ip" <<'PYCODE'
import json
import sys

c = json.load(open(sys.argv[1]))
ip = sys.argv[2]

s = next(
    x for x in c["dns"]["servers"]
    if x.get("tag") == "dns-direct"
)

names = {'1.1.1.1':'cloudflare-dns.com','1.0.0.1':'cloudflare-dns.com',
         '8.8.8.8':'dns.google','8.8.4.4':'dns.google',
         '9.9.9.10':'dns10.quad9.net','149.112.112.10':'dns10.quad9.net',
         '94.140.14.140':'unfiltered.adguard-dns.com','94.140.14.141':'unfiltered.adguard-dns.com'}
assert s["address"] == f"https://{names[ip]}/dns-query"
assert c['dns']['hosts'][names[ip]] == ip
assert s["skipFallback"] is True
assert s["finalQuery"] is True

r = next(
    r for r in c["routing"]["rules"]
    if r.get("inboundTag") == ["dns-direct"]
)

assert r["outboundTag"] == "direct"
PYCODE
    then
        ok "Auto Secure: Xray configuration uses $ip"
    else
        bad "Auto Secure: incorrect Xray configuration for $ip"
    fi

    if ZGZ_FOR_SINGBOX=1 make_config &&
        ucode "$RIG/lib/zgz-sbconfig" level=none \
            < "$RIG/work/config.json" \
            > "$RIG/work/auto-secure-native.json" &&
        python3 - "$RIG/work/auto-secure-native.json" "$ip" <<'PYCODE'
import json
import sys

c = json.load(open(sys.argv[1]))
ip = sys.argv[2]

s = next(
    x for x in c["dns"]["servers"]
    if x.get("tag") == "dns-direct"
)

assert s["type"] == "https"
assert s["server"] == ip
assert s["path"] == "/dns-query"
assert s["tls"]["enabled"] is True
assert s['tls']['server_name'] in ('cloudflare-dns.com','dns.google','dns10.quad9.net','unfiltered.adguard-dns.com')
assert s["tls"]["insecure"] is False
assert s["tls"]["min_version"] == "1.2"
assert s.get("detour", "direct") == "direct"
PYCODE
    then
        ok "Auto Secure: sing-box configuration uses $ip"
    else
        bad "Auto Secure: incorrect sing-box configuration for $ip"
    fi
done

(
    . "$RIG/lib/zgz-common.sh"

    rm -f "$ZGZ_RUN/direct-doh.selected"

    direct_doh_select() {
        return 1
    }

    nslookup() {
        touch "$ZGZ_RUN/auto-secure-leak"
        return 1
    }

    if direct_dns_record >/dev/null; then
        exit 1
    fi

    if direct_dns_plain_allowed; then
        exit 1
    fi

    if resolve_direct_all bootstrap.example; then
        exit 1
    fi

    [ ! -e "$ZGZ_RUN/auto-secure-leak" ]

) && ok 'Auto Secure fails closed when all providers are unavailable' ||
 bad 'Auto Secure allowed an unsafe resolver fallback'

rig_set direct_dns_protocol ''
rig_set direct_dns ''


(
	. "$RIG/lib/zgz-common.sh"

	export ZGZ_RUN="$RIG/run/doh-concurrent"
	mkdir -p "$ZGZ_RUN" || exit 1

	direct_doh_select() {
		echo scan >> "$ZGZ_RUN/scans"
		sleep 1
		echo 8.8.8.8
	}

	pids=""

	for n in 1 2 3 4 5 6; do
		direct_doh_choose > "$ZGZ_RUN/result.$n" &
		pids="$pids $!"
	done

	for pid in $pids; do
		wait "$pid" || exit 1
	done

	for n in 1 2 3 4 5 6; do
		[ "$(cat "$ZGZ_RUN/result.$n")" = 8.8.8.8 ] ||
			exit 1
	done

	[ "$(wc -l < "$ZGZ_RUN/scans")" -eq 1 ] ||
		exit 1

) && ok 'Concurrent DoH selection is serialized' ||
 bad 'Concurrent DoH callers launched redundant scans'

(
	. "$RIG/lib/zgz-common.sh"

	export ZGZ_RUN="$RIG/run/doh-cooldown"
	mkdir -p "$ZGZ_RUN" || exit 1

	direct_doh_uptime() {
		cat "$ZGZ_RUN/clock"
	}

	direct_doh_select() {
		echo scan >> "$ZGZ_RUN/scans"
		[ -e "$ZGZ_RUN/recovered" ] || return 1
		echo 9.9.9.10
	}

	echo 100 > "$ZGZ_RUN/clock"

	if direct_doh_choose; then exit 1; fi
	if direct_doh_choose; then exit 1; fi

	echo 109 > "$ZGZ_RUN/clock"

	if direct_doh_choose; then exit 1; fi

	[ "$(wc -l < "$ZGZ_RUN/scans")" -eq 1 ] ||
		exit 1

	echo 110 > "$ZGZ_RUN/clock"
	touch "$ZGZ_RUN/recovered"

	[ "$(direct_doh_choose)" = 9.9.9.10 ] ||
		exit 1

	[ "$(wc -l < "$ZGZ_RUN/scans")" -eq 2 ] ||
		exit 1

	[ ! -e "$ZGZ_RUN/direct-doh.failed" ]

) && ok 'DoH outage cooldown prevents repeated scans and permits recovery' ||
 bad 'DoH outage cooldown or recovery failed'


(
	. "$RIG/lib/zgz-common.sh"

	sed -n '/^sub_private() {/,/^)/p' \
		"$RIG/lib/zgz-nodes" > "$RIG/work/sub-curl.sh"

	. "$RIG/work/sub-curl.sh"

	export SUB_UA=""
	export SUB_HWID=0
	export SUB_COOKIE=""
	export SUB_HDR="$RIG/work/subscription.headers"

	curl() {
		printf '%s\n' "$@" > "$RIG/work/curl.args"
	}

	resolve_direct() {
		touch "$RIG/work/unexpected-resolver"
		return 1
	}

	direct_dns_record() {
		[ ! -e "$RIG/work/doh-blocked" ] ||
			return 1

		echo 'doh 8.8.8.8 443'
	}

	rig_set direct_dns_protocol auto_secure

	for way in direct plain; do
		sub_curl https://subscription.example/list \
			"$RIG/work/body" 8 30 0 "$way" ||
			exit 1

		for arg in \
			--doh-url \
			https://dns.google/dns-query \
			dns.google:443:8.8.8.8 \
			--no-doh-insecure \
			--tlsv1.2 \
			--proto-redir \
			-q
		do
			grep -Fxq -- "$arg" "$RIG/work/curl.args" ||
				exit 1
		done
	done

	[ ! -e "$RIG/work/unexpected-resolver" ] ||
		exit 1

	rig_set node_socks_port 1080

	sub_curl https://subscription.example/list \
		"$RIG/work/body" 8 30 0 proxy ||
		exit 1

	grep -Fxq 'socks5h://127.0.0.1:1080' \
		"$RIG/work/curl.args" || exit 1

	if grep -Fxq -- '--doh-url' "$RIG/work/curl.args"; then
		exit 1
	fi

	touch "$RIG/work/doh-blocked"
	rm -f "$RIG/work/curl.args"

	for way in direct plain; do
		if sub_curl https://subscription.example/list \
			"$RIG/work/body" 8 30 0 "$way"; then
			exit 1
		fi
	done

	[ ! -e "$RIG/work/curl.args" ] || exit 1
	[ ! -e "$RIG/work/unexpected-resolver" ]

) && ok 'Secure subscription downloads use pinned DoH without plaintext fallback' ||
 bad 'Subscription DNS protection failed'

rig_set direct_dns_protocol ''

# Direct TLS uses the same validated transport in service and measurement cores.
rig_clear
rig_set direct_domain example.com
rig_set remote_dns_protocol tcp
rig_set direct_dns_protocol tls
rig_set direct_dns 1.1.1.1
rig_set direct_dns_tls_server_name cloudflare-dns.com
if make_config; then
 python3 - "$RIG/work/config.json" <<'PYCODE'
import json,sys
c=json.load(open(sys.argv[1]))
s=next(s for s in c['dns']['servers'] if s.get('tag')=='dns-direct')
assert s['address']=='tcp://1.1.1.1:853' and s['finalQuery'] and s['skipFallback']
o=next(o for o in c['outbounds'] if o.get('tag')=='dns-tls-direct')
assert o['streamSettings']['tlsSettings']['allowInsecure'] is False
assert o['streamSettings']['tlsSettings']['serverName']=='cloudflare-dns.com'
assert o['streamSettings']['sockopt']['dialerProxy']=='direct'
assert any(r.get('inboundTag')==['dns-direct'] and r.get('outboundTag')=='dns-tls-direct' for r in c['routing']['rules'])
PYCODE
 [ "$?" = 0 ] && ok 'Direct DoT validates certificates and leaves outside the tunnel' || bad 'Direct DoT wiring failed'
 if [ -n "$RIG_XRAY" ]; then
  "$RIG_XRAY" run -test -config "$RIG/work/config.json" >/dev/null 2>&1 && ok 'Xray accepts Direct DoT' || bad 'Xray rejected Direct DoT'
 fi
 if command -v ucode >/dev/null 2>&1; then
  ucode "$RIG/lib/zgz-sbconfig" level=none < "$RIG/work/config.json" > "$RIG/work/direct-tls-native.json"
  python3 - "$RIG/work/direct-tls-native.json" <<'PYCODE'
import json,sys
c=json.load(open(sys.argv[1]))
s=next(s for s in c['dns']['servers'] if s.get('tag')=='dns-direct')
assert s['type']=='tls' and s['tls']['insecure'] is False
assert s['tls']['server_name']=='cloudflare-dns.com'
assert s.get('detour','direct')=='direct'
PYCODE
  [ "$?" = 0 ] && ok 'Native Direct DoT retains authentication and direct route' || bad 'Native Direct DoT failed'
 fi
else bad 'Direct DoT configuration failed'; fi
rig_set direct_dns_protocol doh
rig_set direct_dns 2606:4700:4700::1111
make_config && grep -q '"cloudflare-dns.com":"2606:4700:4700::1111"' "$RIG/work/config.json" && ok 'Direct DoH supports IPv6 bootstrap' || bad 'Direct DoH IPv6 failed'
mkdir -p "$RIG/etc/geo"
printf fixture > "$RIG/etc/geo/geosite.dat"
printf fixture > "$RIG/etc/geo/geoip.dat"
rig_set route_ir 1
rig_set ir_dns 192.0.2.53
if make_config; then
 python3 - "$RIG/work/config.json" <<'PYCODE'
import json,sys
c=json.load(open(sys.argv[1]));servers=c['dns']['servers']
i=next(i for i,s in enumerate(servers) if s.get('tag')=='dns-iran')
s=servers[i]
assert s['address']=='192.0.2.53' and s['domains']==['geosite:ir']
assert s['finalQuery'] and s['skipFallback']
assert i<next(i for i,s in enumerate(servers) if s.get('tag')=='dns-direct')
PYCODE
 [ "$?" = 0 ] && ok 'Iran resolver takes precedence and has no foreign fallback' || bad 'Iran resolver scope failed'
else bad 'Independent Iran DNS configuration failed'; fi

rig_report
