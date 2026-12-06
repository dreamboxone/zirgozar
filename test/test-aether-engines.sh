#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# The combination's generated configuration against the engines that read it.
#   RIG_XRAY=/path/to/xray RIG_SINGBOX=/path/to/sing-box sh test/test-aether-engines.sh
# Without an engine the structure is still checked (by node) and the engine
# steps say "skip". With RIG_SINGBOX and ucode, a real sing-box also RUNS the
# translated balancer against a local HTTP server - those are the only steps
# here that exercise an engine's runtime behaviour; all else is generation,
# translation and `check`. curl and the exits in the state suite are mocks.

. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
export ZGZ_AETHER_RESTART_GUARD=0 ZGZ_AETHER_PORT_WAIT=0
WORK="$RIG/engines-test"; mkdir -p "$WORK"
HAVE_XRAY=''; [ -n "$RIG_XRAY" ] && [ -x "$RIG_XRAY" ] && HAVE_XRAY=1
HAVE_SB=''; [ -n "$RIG_SINGBOX" ] && [ -x "$RIG_SINGBOX" ] && command -v ucode >/dev/null 2>&1 && HAVE_SB=1
cat > "$WORK/aether" <<'CORE'
#!/bin/sh
case "$1" in
 --help) printf '%s\n' '--gool-peer --upstream --h2 --tor --tor-reverse --tor-only --tor-bind --psiphon --psiphon-reverse --psiphon-only --psiphon-bind --masque-sni --tls-ciphers --disable-grease'; exit 0 ;;
 --version) echo 'aether 2.4.0'; exit 0 ;;
esac
printf '%s\n' "$@" > "$ZGZ_RUN/aether-argv"
CORE
chmod +x "$WORK/aether"
mkdir -p "$WORK/pt"; printf '#!/bin/sh\nexit 0\n' > "$WORK/pt/psiphon-tunnel-core"; cp "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/lyrebird"; chmod +x "$WORK/pt/"*
rig_set core_aether "$WORK/aether"
rig_set node a1
rig_set a1.link 'aether://?protocol=masque&transport=h2&tor=chain&psiphon=chain#engines'
"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
unset_opt() { grep -v "$1" "$RIG/uci.conf" > "$RIG/uci.tmp"; mv "$RIG/uci.tmp" "$RIG/uci.conf"; }
build() { "$ZGZ_LIB/zgz-mkconfig" nogeo > "$WORK/$1.json" 2> "$WORK/$1.err"; }
xray_ok() { [ -z "$HAVE_XRAY" ] || "$RIG_XRAY" run -test -config "$1" >"$WORK/xray.out" 2>&1; }
to_sb() { ucode "$ZGZ_LIB/zgz-sbconfig" level=warn mark=0 < "$WORK/$1.json" > "$WORK/$2.json" 2> "$WORK/$2.err"; }
sb_ok() { [ -z "$HAVE_SB" ] || "$RIG_SINGBOX" check -c "$1" >"$WORK/sb.out" 2>&1; }
NODE_SB='
const fs=require("fs");const c=JSON.parse(fs.readFileSync(process.argv[1]));const a=process.argv.slice(2);
const tag=a[0], first=a[1], url=a[2];
const ut=c.outbounds.find(o=>o.tag===tag&&o.type==="urltest");
const fail=(m)=>{console.error(m);process.exit(1)};
if(!ut)fail("no urltest "+tag);
const allowed=["type","tag","outbounds","url","interval","tolerance","idle_timeout","interrupt_exist_connections"];
for(const k of Object.keys(ut))if(!allowed.includes(k))fail("unsupported field "+k);
const tags=c.outbounds.map(o=>o.tag);
if(new Set(tags).size!==tags.length)fail("duplicate tags");
for(const m of ut.outbounds){if(!tags.includes(m))fail("missing member "+m);if(m===tag)fail("self member");
  const mo=c.outbounds.find(o=>o.tag===m);if(mo.type==="urltest")fail("nested urltest")}
if(first&&ut.outbounds[0]!==first)fail("first member "+ut.outbounds[0]+" != "+first);
if(url==="url"&&!(ut.url&&ut.interval))fail("no url/interval");
if(url==="nourl"&&(ut.url||ut.interval))fail("url present");
'

echo "== strategy: guard on/off x every strategy, in both engines"
for g in 0 1; do
for st in leastPing leastLoad random roundRobin urltest bogus; do
	case "$st" in random|roundRobin) if [ "$g" = 1 ]; then exp=leastPing; else exp="$st"; fi ;; *) exp=leastPing ;; esac
	rig_set aether_combo_health_guard "$g"; rig_set aether_combo_strategy "$st"
	build "m$g$st"
	node -e '
const c=JSON.parse(require("fs").readFileSync(process.argv[1]));const exp=process.argv[2];
const b=c.routing.balancers.find(x=>x.tag==="aether-combo-bal");const fail=(m)=>{console.error(m);process.exit(1)};
if(b.strategy.type!==exp)fail("strategy "+b.strategy.type+" != "+exp);
if(!c.observatory)fail("no observatory");
if(c.burstObservatory)fail("a second probe object");
if(!c.observatory.probeUrl||!c.observatory.probeInterval)fail("observatory incomplete");
for(const s of b.selector)if(!c.observatory.subjectSelector.some(p=>s.startsWith(p)))fail("member "+s+" is not probed");
for(const s of b.selector)if(!c.outbounds.some(o=>o.tag===s))fail("missing outbound "+s);
if(!c.outbounds.some(o=>o.tag===b.fallbackTag))fail("fallback outbound missing");
' "$WORK/m$g$st.json" "$exp" && ok "guard=$g $st -> $exp: balancer, observatory and members agree" || bad "guard=$g $st: $(node -e 0; head -c 300 "$WORK/m$g$st.err")"
	xray_ok "$WORK/m$g$st.json" && ok "guard=$g $st: Xray accepts it" || bad "guard=$g $st: Xray refused: $(head -c 300 "$WORK/xray.out")"
	"$ZGZ_LIB/zgz-aether" diag > "$WORK/d.txt" 2>/dev/null
	check "$(sed -n 's/^combo.strategy.effective=//p' "$WORK/d.txt")" "$exp" "guard=$g $st: diag reports the effective strategy"
	check "$(sed -n 's/^combo_strategy.effective=//p' "$ZGZ_RUN/aether-probe.state")" "$exp" "guard=$g $st: the state file records it"
	check "$(sed -n 's/^combo.strategy.requested=//p' "$WORK/d.txt")" "$st" "guard=$g $st: and keeps what was asked for"
	if [ -n "$HAVE_SB" ]; then
		to_sb "m$g$st" "s$g$st" && node -e "$NODE_SB" "$WORK/s$g$st.json" aether-combo-bal combo-warp url && ok "guard=$g $st: sing-box urltest has url and interval, supported fields only" || bad "guard=$g $st: sing-box output wrong"
		sb_ok "$WORK/s$g$st.json" && ok "guard=$g $st: sing-box check passes" || bad "guard=$g $st: sing-box check: $(head -c 300 "$WORK/sb.out")"
	fi
done
done
rig_set aether_combo_health_guard 0; unset_opt aether_combo_strategy
build mdef; check "$(sed -n 's/^combo_strategy.effective=//p' "$ZGZ_RUN/aether-probe.state")" leastPing 'no strategy configured: leastPing'
[ -z "$HAVE_SB" ] && echo "  skip - sing-box translation needs RIG_SINGBOX and ucode"

echo "== probe timeout: the generated state and diag agree, whatever the setting"
for v in 0 1 30 120 121 999 -1 abc 1x; do
	rig_set aether_combo_probe_timeout "$v"; build "t$v"
	exp="$(aether_probe_timeout "$v")"
	check "$(sed -n 's/^timeout=//p' "$ZGZ_RUN/aether-probe.state")" "${exp% *}" "timeout '$v': the generator used ${exp% *}"
	check "$(sed -n 's/^timeout.status=//p' "$ZGZ_RUN/aether-probe.state")" "${exp#* }" "timeout '$v': status ${exp#* }"
	"$ZGZ_LIB/zgz-aether" diag > "$WORK/d.txt" 2>/dev/null
	check "$(sed -n 's/^probe.timeout=//p' "$WORK/d.txt")" "${exp% *}" "timeout '$v': diag reports ${exp% *}"
	check "$(sed -n 's/^probe.timeout.generated=//p' "$WORK/d.txt")" "${exp% *}" "timeout '$v': diag reports what the generator used"
	node -e 'JSON.parse(require("fs").readFileSync(process.argv[1]))' "$WORK/t$v.json" 2>/dev/null && ok "timeout '$v': the document is valid JSON" || bad "timeout '$v': invalid JSON"
	xray_ok "$WORK/t$v.json" && ok "timeout '$v': Xray accepts it" || bad "timeout '$v': Xray refused it"
done
: > "$ZGZ_LOG"; rig_set aether_combo_probe_timeout 999; build t999
grep -Fq 'above 120 seconds - 120 is used' "$ZGZ_LOG" && ok 'an oversized timeout is warned about' || bad 'no warning for 999'
: > "$ZGZ_LOG"; rig_set aether_combo_probe_timeout abc; build tabc
grep -Fq "'abc' is not a whole number of seconds - 5 is used" "$ZGZ_LOG" && ok 'an invalid timeout is named' || bad 'no warning for abc'
: > "$ZGZ_LOG"; rig_set aether_combo_probe_timeout 0; build tzero
grep -Fq 'below 1 second - 1 is used' "$ZGZ_LOG" && ok 'a zero timeout is warned about' || bad 'no warning for 0'
rig_set aether_combo_probe_timeout 5

echo "== fallbackTag in sing-box: kept by what comes first, never as an unknown field"
rig_set aether_combo_fallback combo-warp; build fw
rig_set aether_combo_fallback none; build fn
rig_set aether_combo_fallback combo-warp
mut() { node -e '
const fs=require("fs");const c=JSON.parse(fs.readFileSync(process.argv[1]));const op=process.argv[3];
const b=c.routing.balancers.find(x=>x.tag==="aether-combo-bal");
if(op==="nokey")delete b.fallbackTag; else if(op==="invalid")b.fallbackTag="nope"; else if(op==="self")b.fallbackTag="aether-combo-bal";
else if(op==="empty")b.selector=["zzz-"]; else if(op==="proxy")b.fallbackTag="proxy";
fs.writeFileSync(process.argv[2],JSON.stringify(c))' "$WORK/$1.json" "$WORK/$2.json" "$3"; }
if [ -n "$HAVE_SB" ]; then
	to_sb fw sfw; node -e "$NODE_SB" "$WORK/sfw.json" aether-combo-bal combo-warp url && ok 'fallback combo-warp: it is the first member (what urltest uses when none answers)' || bad 'combo-warp is not first'
	grep -q '"block"' "$WORK/sfw.json" && bad 'a blackhole appeared without fallback none' || ok 'and no blackhole is added'
	[ ! -s "$WORK/sfw.err" ] && ok 'with no warning' || bad "unexpected warning: $(cat "$WORK/sfw.err")"
	sb_ok "$WORK/sfw.json" && ok 'sing-box check passes' || bad "sing-box check: $(head -c 300 "$WORK/sb.out")"
	to_sb fn sfn; node -e "$NODE_SB" "$WORK/sfn.json" aether-combo-bal aether-combo-bal-blackhole url && ok 'fallback none: a blackhole is first, so nothing leaks when no member answers' || bad 'no blackhole first'
	node -e 'const c=require(process.argv[1]);const o=c.outbounds.find(o=>o.tag==="aether-combo-bal-blackhole");process.exit(o&&o.type==="block"?0:1)' "$WORK/sfn.json" && ok 'and it is a block outbound' || bad 'the blackhole is not a block outbound'
	grep -q '"fallbackTag"\|"fallback"' "$WORK/sfn.json" && bad 'an unsupported fallback field reached sing-box' || ok 'no fallback field is written to sing-box'
	sb_ok "$WORK/sfn.json" && ok 'sing-box check passes for fallback none' || bad "sing-box check: $(head -c 300 "$WORK/sb.out")"
	mut fw f_nokey nokey; to_sb f_nokey s_nokey && node -e "$NODE_SB" "$WORK/s_nokey.json" aether-combo-bal '' url && sb_ok "$WORK/s_nokey.json" && ok 'no fallbackTag at all: a valid urltest' || bad 'no-fallback translation failed'
	mut fw f_inv invalid; to_sb f_inv s_inv; node -e "$NODE_SB" "$WORK/s_inv.json" aether-combo-bal aether-combo-bal-blackhole url && grep -q 'fallback nope is not an outbound' "$WORK/s_inv.err" && sb_ok "$WORK/s_inv.json" && ok 'an invalid fallback tag is named and fails closed' || bad 'invalid fallback handled wrongly'
	mut fw f_self self; to_sb f_self s_self; node -e "$NODE_SB" "$WORK/s_self.json" aether-combo-bal aether-combo-bal-blackhole url && grep -q 'fallback is itself' "$WORK/s_self.err" && sb_ok "$WORK/s_self.json" && ok 'a self-referencing fallback is refused, no loop' || bad 'self fallback handled wrongly'
	mut fw f_emp empty; to_sb f_emp s_emp
	node -e 'const c=require(process.argv[1]);const o=c.outbounds.find(o=>o.tag==="aether-combo-bal");process.exit(o&&o.type==="direct"?1:0)' "$WORK/s_emp.json" && ok 'empty membership: no urltest is invented' || bad 'empty membership produced a urltest'
	grep -q 'has no member' "$WORK/s_emp.err" && sb_ok "$WORK/s_emp.json" && ok 'and it is said, and the file is valid' || bad 'empty membership was silent or invalid'
	mut fw f_prx proxy; to_sb f_prx s_prx; node -e "$NODE_SB" "$WORK/s_prx.json" aether-combo-bal combo-warp url && grep -q 'has no separate fallback' "$WORK/s_prx.err" && sb_ok "$WORK/s_prx.json" && ok 'a fallback that is not a member is not moved in front (it would win on latency); the limit is said' || bad 'non-member fallback handled wrongly'
	rig_set aether_combo_health_guard 1; rig_set aether_combo_strategy leastPing
	ok 'translation steps done'
else
	echo "  skip - needs RIG_SINGBOX and ucode"
fi

echo "== a real sing-box, running the translated balancer (no mocks)"
if [ -n "$HAVE_SB" ] && command -v curl >/dev/null 2>&1; then
	node -e 'require("http").createServer((q,r)=>{r.writeHead(204);r.end()}).listen(28080,"127.0.0.1")' >/dev/null 2>&1 &
	HTTP=$!; sleep 1
	cat > "$WORK/mkrt.js" <<'JS'
const [warp,tor,fb,url]=process.argv.slice(2);
const mk=(tag,kind)=>kind==='direct'?{tag,protocol:'freedom'}:{tag,protocol:'socks',settings:{servers:[{address:'127.0.0.1',port:1}]}};
const bal={tag:'aether-combo-bal',selector:['combo-warp','combo-tor'],strategy:{type:'leastPing'}};
if(fb!=='none')bal.fallbackTag=fb;
console.log(JSON.stringify({inbounds:[{tag:'aether-combo',protocol:'socks',listen:'127.0.0.1',port:29080,settings:{udp:false}}],
 outbounds:[{tag:'proxy',protocol:'freedom'},mk('combo-warp',warp),mk('combo-tor',tor),{tag:'block',protocol:'blackhole'}],
 routing:{rules:[{type:'field',inboundTag:['aether-combo'],balancerTag:'aether-combo-bal'}],balancers:[bal]},
 observatory:{subjectSelector:['combo-'],probeUrl:url,probeInterval:'1m',enableConcurrency:true}}));
JS
	G=http://127.0.0.1:28080/; D=http://127.0.0.1:1/
	real() {
		node "$WORK/mkrt.js" "$1" "$2" "$3" "$4" > "$WORK/rt.xray.json"
		ucode "$ZGZ_LIB/zgz-sbconfig" level=warn mark=0 < "$WORK/rt.xray.json" > "$WORK/rt.json" 2>/dev/null
		"$RIG_SINGBOX" run -c "$WORK/rt.json" > "$WORK/rt.log" 2>&1 &
		_sp=$!; sleep 3
		_code="$(curl -s -m 5 -o /dev/null -w '%{http_code}' -x socks5h://127.0.0.1:29080 http://127.0.0.1:28080/)"
		kill "$_sp" 2>/dev/null; wait "$_sp" 2>/dev/null
		check "$_code" "$5" "$6"
	}
	real direct dead combo-warp "$G" 204 'healthy members: traffic flows (fallback combo-warp)'
	real dead direct block "$G" 204 'one dead member: the healthy one is used, the blackhole is never chosen (fallback none)'
	real direct direct combo-warp "$D" 204 'every probe fails: the fallback combo-warp is used'
	real direct direct block "$D" 000 'every probe fails with fallback none: the request is dropped, not leaked'
	real dead dead combo-warp "$G" 000 'fallback member unavailable too: the request fails, no retry loop'
	kill "$HTTP" 2>/dev/null; wait "$HTTP" 2>/dev/null
else
	echo "  skip - real sing-box behaviour needs RIG_SINGBOX, ucode and curl"
fi

echo "== the restart guard, end to end: 3 rapid attempts, then 2 4 8 16 30"
rig_set aether_combo_health_guard 0
for k in aether_combo_restart_threshold aether_combo_restart_window aether_combo_restart_max aether_combo_restart_guard; do unset_opt "$k"; done
printf '#!/bin/sh\necho "$1" >> "%s/sleeps"\n' "$WORK" > "$RIG/bin/sleep"; chmod +x "$RIG/bin/sleep"
rm -f "$WORK/sleeps" "$ZGZ_RUN/aether-restart.state"
for i in 1 2 3 4 5 6 7 8 9; do ZGZ_AETHER_RESTART_GUARD=1 "$ZGZ_LIB/zgz-aether" run >/dev/null 2>&1; done
check "$(tr '\n' ' ' < "$WORK/sleeps" 2>/dev/null)" '2 4 8 16 30 30 ' 'attempts 1-3 do not wait; 4 to 9 wait 2 4 8 16 30 30'
check "$(awk '{print $2}' "$ZGZ_RUN/aether-restart.state")" 9 'the counter counts starts, including the current one'
rm -f "$WORK/sleeps"; printf '1 8\n' > "$ZGZ_RUN/aether-restart.state"
ZGZ_AETHER_RESTART_GUARD=1 "$ZGZ_LIB/zgz-aether" run >/dev/null 2>&1
check "$(cat "$WORK/sleeps" 2>/dev/null)" '' 'after a quiet period the counter is fresh and nothing waits'
check "$(awk '{print $2}' "$ZGZ_RUN/aether-restart.state")" 1 'and it is back to 1'
rm -f "$RIG/bin/sleep"
rig_report
