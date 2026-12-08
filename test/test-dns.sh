#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
. "$(dirname "$0")/rig.sh"
rig_setup
mkdir -p "$RIG/dropins" "$RIG/system-dns"
sed '/^case "${1:-}" in/,$d' "$RIG/lib/zgz-dns" > "$RIG/dns-functions"
cat > "$RIG/dns-runner" <<'EOF'
#!/bin/sh
. "$RIG/dns-functions"
firewall_backend() { case "$DNS_TEST" in ipt-*) echo ipt ;; unknown) echo unknown ;; *) echo nft ;; esac; }
iptables() {
 printf '%s\n' "$*" >> "$ZGZ_RUN/iptables.calls"
 case "$DNS_TEST:$*" in ipt-install-fail:*) return 1 ;; ipt-verify-fail:*' -C '*) return 1 ;; esac
 case "$DNS_TEST:$*" in
  'ipt-off:-w 2 -t nat -S PREROUTING') printf '%s\n' '-A PREROUTING -i br-lan -j ZGZ_DNSLAN' '-A PREROUTING -i br-lan -j ZGZ_DNSLAN_N' ;;
  'ipt-off:-w 2 -t filter -S FORWARD') printf '%s\n' '-A FORWARD -i br-lan -j ZGZ_DNSFWD' '-A FORWARD -i br-lan -j ZGZ_DNSFWD_N' ;;
 esac
 return 0
}
ip6tables() { printf 'IPv6 ' >> "$ZGZ_RUN/iptables.calls"; iptables "$@"; }
lan_devices() { echo br-lan; }
nft() {
 case "$*" in
  '-f -') _rules=$(cat); case "$_rules" in *'add table inet zirgozar_ir'*) printf '%s\n' "$_rules" > "$ZGZ_RUN/ir-guard.nft" ;; *) printf '%s\n' "$_rules" > "$ZGZ_RUN/guard.nft" ;; esac; echo guard >> "$ZGZ_RUN/events"; [ "$DNS_TEST" != install-fail ] ;;
  'list chain inet zirgozar_dns dnsmasq_out') [ "$DNS_TEST" != verify-fail ] ;;
  *) return 0 ;;
 esac
}
dnsmasq_confdir() { echo "$RIG/dropins"; }
dnsmasq_running() { return 1; }
dnsmasq_pids() { echo 1234; }
dnsmasq_uids() { [ "$DNS_TEST" != uid-fail ] || return 1; echo "${DNS_UID:-453}"; }
reload_dnsmasq() { echo main-restart >> "$ZGZ_RUN/events"; [ "$DNS_TEST" != migration-fail ]; }
bounded() { echo "$*" >> "$ZGZ_RUN/events"; }
private_up() { echo private-start >> "$ZGZ_RUN/events"; [ "$DNS_TEST" != private-fail ]; }
private_stop() { echo private-stop >> "$ZGZ_RUN/events"; }
sleep() { :; }
if [ "$DNS_TEST" = down ]; then cmd_down; else cmd_up; fi
EOF
chmod +x "$RIG/dns-runner"
export RIG DNS_TEST
run_dns() { DNS_TEST="$1" sh "$RIG/dns-runner" >"$RIG/out" 2>&1; }
reset_dns() { rm -f "$RIG/run/"dns* "$RIG/run/events" "$RIG/run/resolver.layout" "$RIG/dropins/zirgozar.conf"; }
for failure in install-fail verify-fail ipt-install-fail ipt-verify-fail unknown; do
 reset_dns
 if run_dns "$failure"; then bad "$failure must propagate"; else ok "$failure propagates"; fi
 check "$(cat "$RIG/run/status")" failed "$failure is visible"
 grep -q '/etc/init.d/dnsmasq stop' "$RIG/run/events" && ok "$failure stops an unguarded original resolver" || bad 'unguarded resolver left running'
 if grep -q private-start "$RIG/run/events"; then bad 'private resolver started before guard'; else ok 'private resolver is not started before guard'; fi
done
reset_dns
if run_dns success; then ok 'guarded isolated startup succeeds'; else bad "startup failed: $(cat "$RIG/out")"; fi
check "$(head -1 "$RIG/run/events")" guard 'guard precedes private startup'
if grep -q main-restart "$RIG/run/events"; then bad 'normal startup must not restart DHCP'; else ok 'normal startup leaves DHCP running'; fi
grep -q 'redirect to :1054' "$RIG/run/guard.nft" && ok 'LAN DNS targets isolated port' || bad 'isolated port missing'
grep -qF 'type nat hook output priority -100' "$RIG/run/guard.nft" && ok 'router DNS gets output NAT at numeric destination-NAT priority' || bad 'router redirect missing or has an incompatible priority'
grep -q 'oifname "lo" meta l4proto { tcp, udp } th dport 53' "$RIG/run/guard.nft" && ok 'router redirect is confined to local DNS services' || bad 'local-output condition missing'
grep -q 'meta skuid != { 453 } return' "$RIG/run/guard.nft" && ok 'second guard uses real daemon UID' || bad 'runtime guard missing'
DNS_UID=0 run_dns success
grep -q 'meta skuid != { 0 } return' "$RIG/run/guard.nft" && ok 'root UID remains protected' || bad 'root guard missing'
if command -v nft >/dev/null 2>&1; then
 if nft --check -f "$RIG/run/guard.nft" >"$RIG/nft.err" 2>&1; then ok 'real nft accepts both output hooks'; else bad "nft: $(head -2 "$RIG/nft.err")"; fi
else echo '  skip - real nft check requires nftables'; fi
for failure in uid-fail private-fail; do
 reset_dns
 if run_dns "$failure"; then bad "$failure must fail"; else ok "$failure fails"; fi
 if grep -q '/etc/init.d/dnsmasq stop' "$RIG/run/events"; then bad 'guarded failure unnecessarily stopped DHCP'; else ok 'installed guard preserves DHCP during resolver failure'; fi
 grep -q private-stop "$RIG/run/events" && ok 'failed private resolver is stopped' || bad 'private resolver not stopped'
done
reset_dns
printf '# Written by Zirgozar while the tunnel is up.\nno-resolv\nserver=127.0.0.1#1053\n' > "$RIG/dropins/zirgozar.conf"
if run_dns success; then ok 'legacy migration succeeds'; else bad 'legacy migration failed'; fi
[ ! -f "$RIG/dropins/zirgozar.conf" ] && ok 'old shared-resolver drop-in is removed' || bad 'old drop-in retained'
check "$(grep -c main-restart "$RIG/run/events")" 1 'migration restarts original resolver once'
run_dns success
check "$(grep -c main-restart "$RIG/run/events")" 1 'subsequent starts do not restart DHCP'
reset_dns
if run_dns ipt-success; then ok 'iptables startup succeeds'; else bad 'iptables startup failed'; fi
grep -q -- '-t nat -A ZGZ_DNSROUTER_N -o lo -p tcp --dport 53 -j REDIRECT --to-ports 1054' "$RIG/run/iptables.calls" && ok 'iptables captures local router TCP DNS' || bad 'iptables router capture missing'
if grep -q . /proc/net/if_inet6 2>/dev/null; then
 grep -q '^IPv6 .* -A ZGZ_DNSLAN_N -p udp --dport 53 -j REDIRECT --to-ports 1054$' "$RIG/run/iptables.calls" && ok 'legacy IPv6 redirects plain LAN DNS' || bad 'legacy IPv6 LAN redirect missing'
 grep -q '^IPv6 .* -A ZGZ_DNSOUT_N .* -p tcp --dport 53 -j DROP$' "$RIG/run/iptables.calls" && ok 'legacy IPv6 protects plain router DNS' || bad 'legacy IPv6 router filter missing'
fi
DNS_UID='453 65534' run_dns ipt-success
if grep -q -- '--uid-owner 65534' "$RIG/run/iptables.calls"; then ok 'iptables protects multiple daemon UIDs'; else bad 'second daemon UID missing'; fi
rig_set dns_hijack 0
sed -n '/^dns_signature() {$/,/^}$/p' "$RIG_SRC/package/zirgozar/files/zirgozar.init" > "$RIG/dns-signature"
signature_off=$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; . "$RIG/dns-signature"; dns_signature')
rm -f "$RIG/run/iptables.calls"
run_dns ipt-off || bad 'disabling legacy LAN DNS intercept failed'
for chain in ZGZ_DNSLAN ZGZ_DNSLAN_N ZGZ_DNSFWD ZGZ_DNSFWD_N; do
 grep -q -- " -D .* -j $chain$" "$RIG/run/iptables.calls" &&
 grep -q -- " -X $chain$" "$RIG/run/iptables.calls" && ok "iptables removes $chain" || bad "legacy chain $chain remains"
done
grep -q -- '-C OUTPUT -j ZGZ_DNSROUTER$' "$RIG/run/iptables.calls" && ok 'router redirect survives disabling LAN redirect' || bad 'router redirect disappeared'
run_dns success || bad 'disabling nft LAN DNS intercept failed'
if grep -q 'chain dns_lan\|chain dns_fwd' "$RIG/run/guard.nft"; then bad 'nft LAN redirect remains'; else ok 'nft removes the LAN chains'; fi
rig_set dns_hijack 1
signature_on=$(sh -c '. "$ZGZ_LIB/zgz-common.sh"; . "$RIG/dns-signature"; dns_signature')
if [ "$signature_off" != "$signature_on" ]; then ok 'DNS-only reload detects a redirect toggle'; else bad 'redirect toggle did not change the DNS signature'; fi
for invalid in 53 1053 65536; do
 reset_dns
 rig_set dnsmasq_port "$invalid"
 if run_dns success || [ -e "$RIG/run/events" ]; then bad "invalid port $invalid altered DNS or DHCP"; else ok "invalid port $invalid rejected before any DNS or DHCP action"; fi
done
rig_set dnsmasq_port 1054
rig_set dns_port 53
reset_dns
if run_dns success || [ -e "$RIG/run/events" ]; then bad 'invalid core port altered DNS or DHCP'; else ok 'invalid core port rejected before any DNS or DHCP action'; fi
rig_set dns_port 1053
rig_set dns_mode direct
reset_dns
run_dns success
grep -q 'redirect to :1053' "$RIG/run/guard.nft" && ok 'direct mode targets core port' || bad 'direct mode target incorrect'
if grep -q private-start "$RIG/run/events"; then bad 'direct mode started private resolver'; else ok 'direct mode stops private resolver'; fi
rig_set dns_mode dnsmasq
reset_dns
run_dns success
run_dns down
grep -q private-stop "$RIG/run/events" && ok 'explicit stop shuts down private resolver' || bad 'explicit stop missing'
# Exercise the actual runtime identity reader, not a duplicate implementation.
actual_uids=$(sh -c '. "$RIG/dns-functions"; dnsmasq_pids() { echo 1; }; dnsmasq_uids')
check "$(echo $actual_uids)" 0 'proc reader accepts UID zero'
if sh -c '. "$RIG/dns-functions"; dnsmasq_pids() { echo 999999999; }; dnsmasq_uids' >/dev/null 2>&1; then bad 'unreadable identity accepted'; else ok 'unreadable identity fails'; fi

# Generate the shipped isolated configuration from an intentionally dirty source.
export ZGZ_DNS_CONFIG_DIR="$RIG/system-dns"
mkdir -p "$RIG/system-dns/extra"
cat > "$RIG/system-dns/dnsmasq.conf.test" <<EOF
server=8.8.8.8
server=/external.example/9.9.9.9#5353
resolv-file=/tmp/untrusted-resolv
conf-dir=$RIG/system-dns/extra
conf-script=/bin/false
port=53
dhcp-range=192.168.2.100,192.168.2.200,12h
dhcp-leasefile=$RIG/leases
enable-ra
enable-tftp
local=/lan/
domain=lan
expand-hosts
host-record=router.lan,192.168.2.1
EOF
cat > "$RIG/system-dns/extra/local.conf" <<EOF
server=10.202.10.10
server=/another.example/1.1.1.1
host-record=printer.lan,192.168.2.9
EOF
printf '0 aa:bb:cc:dd:ee:ff 192.168.2.30 laptop *\n1 aa:bb:cc:dd:ee:00 192.168.2.31 expired *\n0 aa 192.168.2.32 * *\n' > "$RIG/leases"
rig_set lan_zone lo
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/resolver.conf"
sh "$RIG/lib/zgz-dns-local" hosts
check "$(grep '^server=' "$RIG/run/resolver.conf")" 'server=127.0.0.1#1053' 'isolated resolver has exactly one forwarding upstream'
if grep -Eq '^(conf-|resolv-file|dhcp-range|enable-ra|enable-tftp)' "$RIG/run/resolver.conf"; then bad 'unsafe system directives copied'; else ok 'upstream includes and DHCP/RA/TFTP directives are excluded'; fi
grep -q '^host-record=printer.lan,192.168.2.9' "$RIG/run/resolver.conf" && ok 'local records survive included files' || bad 'included local records lost'
grep -q '^192.168.2.30 laptop laptop.lan$' "$RIG/run/resolver.hosts" && ok 'live DHCP names are imported' || bad 'live DHCP name missing'
if grep -q 'expired\|\*' "$RIG/run/resolver.hosts"; then bad 'expired or invalid hostname imported'; else ok 'expired and invalid DHCP names are excluded'; fi
cat > "$RIG/system-dns/dnsmasq.conf.guest" <<EOF
domain=guest
dhcp-leasefile=$RIG/guest.leases
EOF
printf '0 aa:bb:cc:dd:ee:11 198.51.100.20 tablet *\n' > "$RIG/guest.leases"
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/resolver.conf"
sh "$RIG/lib/zgz-dns-local" hosts
check "$(cat "$RIG/run/resolver.hosts")" '192.168.2.30 laptop laptop.lan
198.51.100.20 tablet tablet.guest' 'DHCP names keep the domain of their own dnsmasq instance'
rm -f "$RIG/system-dns/dnsmasq.conf.guest"
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/resolver.conf"
# Exercise private_up with the real renderer and a controlled service boundary.
mkdir -p "$RIG/private-bin"
cat > "$RIG/private-bin/dnsmasq" <<'EOF'
#!/bin/sh
[ "$DNS_TEST" != syntax-fail ]
EOF
chmod +x "$RIG/private-bin/dnsmasq"
cat > "$RIG/private-runner" <<'EOF'
#!/bin/sh
. "$RIG/dns-functions"
PATH="$RIG/private-bin:$PATH"; export PATH
private_ready() { [ "$DNS_TEST" != listen-fail ] && [ -f "$ZGZ_RUN/private-listening" ]; }
bounded() {
 echo "$3" >> "$ZGZ_RUN/private-events"
 [ "$DNS_TEST" = listen-fail ] || touch "$ZGZ_RUN/private-listening"
}
sleep() { :; }
if [ "$DNS_TEST" = repeat ]; then
 private_up 1054
 private_up 1054
elif [ "$DNS_TEST" = local-change ]; then
 cmd_refresh_local
else
 private_up 1054
fi
EOF
if DNS_TEST=repeat sh "$RIG/private-runner"; then ok 'private startup and repeat succeed'; else bad 'private startup failed'; fi
check "$(wc -l < "$RIG/run/private-events" | tr -d ' ')" 1 'healthy unchanged private resolver is not restarted'
if DNS_TEST=syntax-fail sh "$RIG/private-runner"; then bad 'syntax failure accepted'; else ok 'invalid private config prevents service launch'; fi
if DNS_TEST=listen-fail sh "$RIG/private-runner"; then bad 'missing listener accepted'; else ok 'missing listener prevents ready status'; fi
printf 'cname=copy.lan,printer.lan\n' >> "$RIG/system-dns/extra/local.conf"
rig_set dnsmasq_port 19999
DNS_TEST=local-change sh "$RIG/private-runner" || bad 'local record refresh failed'
check "$(tail -1 "$RIG/run/private-events")" start 'local change updates the resolver instance without stopping its watcher'
grep -q '^cname=copy.lan,printer.lan$' "$RIG/run/resolver.conf" && ok 'local CNAME change applies' || bad 'local CNAME change was missed'
check "$(sed -n 's/^port=//p' "$RIG/run/resolver.conf")" 1054 'local refresh preserves the applied listener port'
rig_set dnsmasq_port 1054
if [ -n "${RIG_DNSMASQ:-}" ] || command -v dnsmasq >/dev/null 2>&1; then
 binary="${RIG_DNSMASQ:-$(command -v dnsmasq)}"
 if "$binary" --test --conf-file="$RIG/run/resolver.conf" >"$RIG/dnsmasq.err" 2>&1; then ok 'real dnsmasq accepts isolated configuration'; else bad "dnsmasq: $(cat "$RIG/dnsmasq.err")"; fi
 if command -v python3 >/dev/null 2>&1; then
  python3 "$RIG_SRC/test/test-dns-live.py" "$binary"
  case "$?" in 0) ok 'live isolated resolver checks' ;; 77) echo '  skip - live sockets are unavailable in this runtime' ;; *) bad 'live isolated resolver checks failed' ;; esac
 fi
else echo '  skip - live resolver checks require dnsmasq'; fi
# Regenerate the strict guard, then exercise its real output and forward hooks.
rig_set encrypted_dns_policy strict
reset_dns
run_dns success || bad 'strict guard failed to install'
grep -q 'th dport { 853, 5353 }' "$RIG/run/guard.nft" && ok 'strict guard covers TLS DNS and alternative DNS' || bad 'strict ports missing'
if command -v nft >/dev/null 2>&1 && command -v unshare >/dev/null 2>&1; then
 python3 "$RIG_SRC/test/test-dns-firewall.py" "$RIG/run/guard.nft"
 case "$?" in 0) ok 'live encrypted DNS firewall checks' ;; 77) echo '  skip - network namespace unavailable here' ;; *) bad 'live encrypted DNS firewall checks failed' ;; esac
fi
reset_dns
if run_dns ipt-success; then
 grep -q 'IPv6 .*ZGZ_EDNSOUT_N .*--dport 5353 -j DROP' "$RIG/run/iptables.calls" && ok 'legacy IPv6 output is protected' || bad 'IPv6 output guard missing'
 grep -q 'IPv6 .*ZGZ_EDNSFWD_N .*--dport 853 -j DROP' "$RIG/run/iptables.calls" && ok 'legacy IPv6 forwarding is protected' || bad 'IPv6 forwarding guard missing'
else bad 'legacy strict guard failed'; fi
rig_set kill_switch 1
reset_dns
run_dns down || bad 'protected stop failed'
grep -q 'th dport { 853, 5353 }' "$RIG/run/guard.nft" && ok 'strict guard survives stop with Kill switch' || bad 'strict guard disappeared on stop'
grep -q 'redirect to :1053' "$RIG/run/guard.nft" && ok 'stopped resolver cannot fall back to the system DNS' || bad 'stopped resolver fallback is possible'
rig_set kill_switch 0
rig_set dns_guard_ports '1853 8853'
reset_dns
run_dns success || bad 'additional DNS ports failed'
grep -q 'th dport { 853, 1853, 5353, 8853 }' "$RIG/run/guard.nft" && ok 'additional DNS ports reach the firewall' || bad 'additional ports missing'
rig_set dns_guard_ports '443'
if run_dns success; then bad 'HTTPS accepted as a protected DNS port'; else ok 'HTTPS cannot override Iran website routing'; fi
rig_set dns_guard_ports ''
rig_set encrypted_dns_policy rules
reset_dns
run_dns success || bad 'traffic-rule policy failed'
if grep -q 'chain encrypted_' "$RIG/run/guard.nft"; then bad 'disabled encrypted guard persisted'; else ok 'traffic-rule policy removes encrypted guard'; fi
echo '== independent Iranian DNS and domain bypass'
rig_clear
rig_set route_ir 1
rig_set route_ir_pre 1
rig_set dns_mode dnsmasq
rig_set direct_dns_protocol udp
rig_set direct_dns 192.0.2.53
rig_set encrypted_dns_policy proxy
export ZGZ_PASSWD="$RIG/passwd"
printf 'zirgozar-dns:x:32769:32769:Split DNS:/var/empty:/bin/false\n' > "$ZGZ_PASSWD"
printf 'aparat.com\nexample.ir\n' > "$RIG/etc/ir-domains.list"
# A prepared list is sufficient: no account or geo extraction is needed here.
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/split.conf"
grep -q '^user=zirgozar-dns$' "$RIG/run/split.conf" && ok 'split resolver uses its own account' || bad 'split resolver shares a UID'
splitfile=$(sed -n 's/^conf-file=//p' "$RIG/run/split.conf")
grep -q '/aparat.com/example.ir/ir/192.0.2.53#53' "$splitfile" && ok 'only Iranian zones have the direct upstream' || bad 'Iranian upstream missing'
check "$(grep '^server=127' "$RIG/run/split.conf")" 'server=127.0.0.1#1053' 'foreign upstream remains core-only'
if grep -q 'cloudflare.com' "$splitfile"; then bad 'foreign zone entered direct list'; else ok 'foreign names have no direct fallback'; fi
printf 'meedc.net\n' >> "$RIG/etc/ir-domains.list"
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/split.conf"
splitfile=$(sed -n 's/^conf-file=//p' "$RIG/run/split.conf")
if grep -q '^server=.*/\*\.meedc\.net/' "$splitfile" && ! grep -q '^server=.*/meedc\.net/' "$splitfile"; then
	ok 'split DNS leaves meedc.net to the core and retains its subdomains'
else
	bad 'split DNS overrides the core record or loses the subdomains'
fi
cp "$RIG/run/split.conf" "$RIG/run/split-first.conf"
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/split.conf"
cmp -s "$RIG/run/split-first.conf" "$RIG/run/split.conf" && ok 'unchanged split data does not restart DNS' || bad 'split file path changes without data changes'
# Long valid domain names must not overflow dnsmasq configuration lines.
awk 'BEGIN {
 label=sprintf("%055d", 0); gsub(/0/, "a", label)
 for(i=0;i<180;i++) printf "zone%d.%s.%s.%s.example.ir\n", i,label,label,label
}' >> "$RIG/etc/ir-domains.list"
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/split.conf"
splitfile=$(sed -n 's/^conf-file=//p' "$RIG/run/split.conf")
if awk 'length($0)>900 {exit 1}' "$splitfile"; then ok 'split DNS lines stay below parser limit'; else bad 'split DNS line overflow'; fi
check "$(sed -n 's/^server=//p' "$splitfile" | tr '/' '\n' | grep -c '^zone[0-9]')" 180 'all long domains retain their direct DNS upstream'
if [ -n "${RIG_DNSMASQ:-}" ] || command -v dnsmasq >/dev/null 2>&1; then
 binary="${RIG_DNSMASQ:-$(command -v dnsmasq)}"
 if "$binary" --test --conf-file="$splitfile" >"$RIG/split.err" 2>&1; then ok 'real dnsmasq accepts long split DNS list'; else bad "split DNS: $(cat "$RIG/split.err")"; fi
fi
reset_dns
run_dns success || bad 'split DNS guard failed'
grep -q 'meta skuid 32769 ip daddr 192.0.2.53' "$RIG/run/guard.nft" && ok 'only split resolver UID can use direct DNS' || bad 'direct DNS UID exception missing'
if command -v nft >/dev/null 2>&1; then
 if nft --check -f "$RIG/run/guard.nft" > "$RIG/nft.err" 2>&1; then ok 'split DNS mark and guard parse'; else bad "split guard: $(head -2 "$RIG/nft.err")"; fi
fi
grep -q 'priority -151' "$RIG/run/ir-guard.nft" && ok 'domain addresses bypass interception before mangle' || bad 'domain bypass hook missing'
grep -q 'flags timeout; timeout 10m; size 65536' "$RIG/run/ir-guard.nft" && ok 'learned addresses have a bounded lifetime' || bad 'learned addresses do not expire'
grep -q 'delete table inet zirgozar_ir' "$RIG/run/ir-guard.nft" && ok 'first apply replaces the old permanent set' || bad 'old permanent set was retained'
grep -q '8.8.8.8' "$RIG/run/ir-guard.nft" && ok 'known encrypted DNS endpoints stay outside domain bypass' || bad 'encrypted DNS endpoints can bypass interception'
if command -v nft >/dev/null 2>&1; then
 if nft --check -f "$RIG/run/ir-guard.nft" > "$RIG/nft.err" 2>&1; then ok 'persistent domain set and rules parse'; else bad "domain rules: $(head -2 "$RIG/nft.err")"; fi
fi
run_dns success || bad 'reapplying unchanged split DNS failed'
if grep -q 'flush set\|delete table' "$RIG/run/ir-guard.nft"; then bad 'unchanged settings discard live mappings'; else ok 'unchanged settings retain live mappings'; fi
rig_set direct_domain 'domain:added.example'
run_dns success || bad 'changing direct domains failed'
grep -q 'delete table inet zirgozar_ir' "$RIG/run/ir-guard.nft" && ok 'changed direct domains remove old learned addresses' || bad 'old learned addresses survived a direct domain change'
printf 'other.ir\n' >> "$RIG/etc/ir-domains.list"
run_dns success || bad 'updating Iranian zones failed'
grep -q 'delete table inet zirgozar_ir' "$RIG/run/ir-guard.nft" && ok 'updated zone data removes old learned addresses' || bad 'old learned addresses survived a zone list change'
rig_set encrypted_dns_policy strict
rig_set dns_guard_ports '1853 8853'
run_dns success || bad 'strict split DNS failed'
grep -q 'th dport != { 53,853,1853,5353,8853 }' "$RIG/run/ir-guard.nft" && ok 'domain bypass preserves strict DNS ports' || bad 'domain bypass overrides strict DNS ports'
rig_set route_ir 0
sh "$RIG/lib/zgz-dns-local" config > "$RIG/run/split-off.conf"
if grep -q '^conf-file=' "$RIG/run/split-off.conf"; then bad 'disabled split retains direct zones'; else ok 'disabling Iran split removes direct DNS zones'; fi
unset ZGZ_PASSWD
rig_report
