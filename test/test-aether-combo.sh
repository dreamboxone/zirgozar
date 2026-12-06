#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Tor and Psiphon in one Aether config: one process, one port each, and a
# balancer in the router's core in front of the exits.

. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
WORK="$RIG/combo-test"
mkdir -p "$WORK"
cat > "$WORK/aether" <<'CORE'
#!/bin/sh
case "$1" in
 --help) printf '%s\n' '--gool-peer --upstream --h2 --tor-only --psiphon-only --masque-sni --tls-ciphers --disable-grease'; exit 0 ;;
 --version) echo 'aether 2.4.0'; exit 0 ;;
esac
printf '%s\n' "$@" > "$ZGZ_RUN/aether-argv"
CORE
chmod +x "$WORK/aether"
rig_set core_aether "$WORK/aether"
rig_set node a1

use_link() {
	rig_set a1.link "aether://?$1#combo"
	"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
}
has() { grep -qx -- "$1" "$ZGZ_RUN/aether-argv"; }
last_of() { awk -v k="$1" '$0 == k { getline v; last = v } END { print last }' "$ZGZ_RUN/aether-argv"; }

echo "== Tor chain + Psiphon chain"
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=chain'
check "$(aether_combo && echo yes || echo no)" yes 'both modes on is a combined tunnel'
check "$(bridge_ready_port)" 10810 'the combined tunnel waits for Aether itself, not for the balancer door'
rm -f "$ZGZ_RUN/aether-argv"
"$ZGZ_LIB/zgz-aether" run 2>/dev/null
has --tor && has --psiphon && ok 'both transports are started in one process' || bad 'a transport is missing from the command'
check "$(last_of --bind)" 127.0.0.1:10810 'WARP keeps the auxiliary port'
check "$(last_of --tor-bind)" 127.0.0.1:10811 'Tor has a port of its own'
check "$(last_of --psiphon-bind)" 127.0.0.1:10812 'Psiphon has a port of its own'
has --tor-only || has --psiphon-only && bad 'only-mode leaked into the combination' || ok 'no only-mode in the combination'

"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/combo.json" 2>"$WORK/combo.err" || { bad 'combined configuration did not build'; cat "$WORK/combo.err"; }
if node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/combo.json" tor psiphon; then ok 'core balances WARP, Tor and Psiphon behind the bridge port'; else bad 'balancer configuration is wrong'; fi

echo "== Tor reverse + Psiphon chain (every transport coerced to what reverse can carry)"
use_link 'protocol=wg&transport=h3&tor=reverse&psiphon=chain'
rm -f "$ZGZ_RUN/aether-argv"
"$ZGZ_LIB/zgz-aether" run 2>/dev/null
has --tor-reverse && has --psiphon && ok 'Tor carries the tunnel, Psiphon runs inside it' || bad 'reverse + chain command is wrong'
check "$(last_of --protocol)" masque 'WireGuard is moved to MASQUE by itself'
has --h2 && ok 'HTTP/3 is moved to HTTP/2 by itself' || bad 'transport was not moved to h2'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/rev.json" 2>/dev/null || bad 'reverse + chain configuration did not build'
if node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/rev.json" psiphon; then ok 'a reverse carrier is not an exit: only WARP and Psiphon are balanced'; else bad 'carrier leaked into the balancer'; fi

echo "== Tor chain + Psiphon reverse"
use_link 'protocol=gool&transport=h2&tor=chain&psiphon=reverse'
rm -f "$ZGZ_RUN/aether-argv"
"$ZGZ_LIB/zgz-aether" run 2>/dev/null
has --tor && has --psiphon-reverse && ok 'Psiphon carries the tunnel, Tor runs inside it' || bad 'chain + reverse command is wrong'
check "$(last_of --protocol)" gool 'classic Gool becomes WireGuard over MASQUE (core name gool)'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/rev2.json" 2>/dev/null || bad 'chain + reverse configuration did not build'
if node "$RIG_SRC/test/test-aether-combo.js" config "$WORK/rev2.json" tor; then ok 'balancer holds WARP and Tor'; else bad 'balancer is wrong for chain + reverse'; fi

echo "== refusals"
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=reverse'
if "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1; then bad 'two reverse carriers were accepted'; else ok 'two reverse carriers are refused'; fi
use_link 'protocol=masque&transport=h2&tor=only&psiphon=chain'
if "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1; then bad 'an only-mode was combined'; else ok 'only-mode cannot be combined'; fi
rig_set aether_tor_port 10808
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=chain'
if "$ZGZ_LIB/zgz-aether" check >/dev/null 2>&1; then bad 'overlapping Tor and bridge ports accepted'; else ok 'overlapping ports are refused'; fi
rig_set aether_tor_port 10811

echo "== a single transport is unchanged"
use_link 'protocol=masque&transport=h2&tor=chain'
check "$(aether_combo && echo yes || echo no)" no 'one transport is not a combination'
check "$(bridge_ready_port)" 10808 'a single transport waits on the bridge port as before'
rm -f "$ZGZ_RUN/aether-argv"
"$ZGZ_LIB/zgz-aether" run 2>/dev/null
check "$(last_of --tor-bind)" 127.0.0.1:10808 'Tor chain alone still serves the bridge port'
"$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/single.json" 2>/dev/null
if node -e 'const c=require(process.argv[1]); if((c.routing.balancers||[]).some(b=>b.tag==="aether-combo-bal")||c.inbounds.some(i=>i.tag==="aether-combo")) process.exit(1)' "$WORK/single.json"; then ok 'no balancer for a single transport'; else bad 'balancer appeared without a combination'; fi
rig_report
