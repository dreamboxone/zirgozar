#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# The audit round after 46e7b75, one regression test for each thing it fixed or
# added: the JSON reader (escapes that must not collide, nested documents that
# must be checked, limits, the same answer from every awk), the octal port
# bug, run-state files that are cut short, the remediation counter, --json
# output, per-exit health with transient/persistent failures, reverse-carrier
# health, the pre-flight check, and what stopping the service clears.

. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
export ZGZ_AETHER_RESTART_GUARD=0
WORK="$RIG/hard-test"
mkdir -p "$WORK/pt"
cat > "$WORK/aether" <<'CORE'
#!/bin/sh
case "$1" in
 --help) printf '%s\n' "${FAKE_AETHER_HELP:---gool-peer --upstream --h2 --tor --tor-reverse --tor-only --tor-bind --psiphon --psiphon-reverse --psiphon-only --psiphon-bind --masque-sni --tls-ciphers --disable-grease}"; exit 0 ;;
 --version) echo "${FAKE_AETHER_VERSION:-aether 2.4.0}"; exit 0 ;;
esac
printf '%s\n' "$@" > "$ZGZ_RUN/aether-argv"
CORE
chmod +x "$WORK/aether"
printf '#!/bin/sh\nexit 0\n' > "$WORK/pt/psiphon-tunnel-core"; cp "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/lyrebird"
chmod +x "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/lyrebird"
rig_set core_aether "$WORK/aether"
rig_set node a1
export ZGZ_AETHER_PORT_WAIT=0
SRC="$RIG_SRC/package/zirgozar/files"
COMBO_LINK='protocol=masque&transport=h2&tor=chain&psiphon=chain'

use_link() {
	rig_set a1.link "aether://?$1#combo"
	"$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1
}
bridge_json() { printf '%s\n' "$1" > "$ZGZ_ETC/bridge.json"; }
jt() { printf '%s' "$2" > "$WORK/j.json"; json_top_value "$WORK/j.json" "$1"; }
aether() { "$ZGZ_LIB/zgz-aether" "$@"; }
start_listener() {
	node -e 'require("net").createServer().on("error",()=>{}).listen(Number(process.argv[1]),"127.0.0.1")' "$1" >/dev/null 2>&1 &
	echo "$!"
}
wait_listener() {
	_t=0
	while [ "$_t" -lt 40 ]; do tcp_port_in_use "$1" && return 0; sleep 0.25; _t=$((_t + 1)); done
	return 1
}
stop_listener() { kill "$1" 2>/dev/null; wait "$1" 2>/dev/null; return 0; }

echo "== json_top_value: two different values never print the same text"
check "$(jt tor '{"tor":"\\u0061"}')" '\u005cu0061' 'a real backslash before u0061 is not an escape'
check "$(jt tor '{"tor":"\u0061"}')" a 'while \u0061 itself is the letter a'
check "$(jt tor '{"tor":"a\\nb"}')" 'a\u005cnb' 'a real backslash before n is not a newline escape'
check "$(jt tor '{"tor":"a\nb"}')" 'a\nb' 'a newline escape stays as escape text'
check "$(jt tor '{"tor":"a\\b"}')" 'a\u005cb' 'a real backslash before b is not a backspace escape'
check "$(jt tor '{"tor":"a\\z"}')" 'a\z' 'a real backslash before an ordinary letter is just that'
check "$(jt tor '{"tor":"x\\"}')" 'x\' 'a real backslash at the end of a string'
check "$(jt tor '{"tor":"c\u0022h"}')" 'c\u0022h' '\u0022 stays escape text'
check "$(jt tor '{"tor":"c\u005Ch"}')" 'c\u005Ch' '\u005C (upper case) stays escape text'
check "$(jt tor '{"tor":"a\u007fb"}')" 'a\u007fb' '\u007f (DEL) stays escape text'
check "$(jt tor "$(printf '{"tor":"a\177b"}')")" 'a\u007fb' 'a raw DEL byte is written as an escape, never passed on'
check "$(jt tor '{"tor":"\ud83d\ude00"}')" '\ud83d\ude00' 'a surrogate pair stays escape text'
check "$(jt tor '{"tor":"\udc00x"}')" '\udc00x' 'a lone low surrogate stays escape text'
check "$(jt tor '{"tor":"a\u0000"}')" 'a\u0000' 'a NUL escape stays six characters of text'
check "$(jt tor '{"tor":"\u001f"}')" '\u001f' 'a unit-separator escape stays text'
check "$(jt tor '{"tor":"a\/b"}')" 'a/b' 'an escaped slash is a slash'
check "$(jt tor '{"to\u0072":"viaescape"}')" viaescape 'an escaped key still matches its plain name'
check "$(jt 't"or' '{"t\"or":1}')" '' 'a key that is not a plain name is never looked up'
check "$(jt 'a.b' '{"a.b":1}')" '' 'a dotted key is not a plain name either'
check "$(jt 't\nor' '{"tor":"x"}')" '' 'a backslash in the requested key is not interpreted by awk -v'
for _c in 1 8 9 10 11 12 13 31; do
	awk -v c="$_c" 'BEGIN { printf "{\"tor\":\"a%sb\",\"psiphon\":\"chain\"}", sprintf("%c", c + 0) }' > "$WORK/j.json"
	check "$(json_top_value "$WORK/j.json" psiphon)" '' "raw control byte $_c inside a string refuses the document"
done

echo "== json_top_value: nested values are walked, not skipped"
check "$(jt tor '{"x":[1,{"a":[true,null,"s",{"b":{}}]}],"tor":"chain"}')" chain 'a valid nested value is skipped correctly'
check "$(jt tor '{"x":[1,,2],"tor":"chain"}')" '' 'a double comma in an array refuses the document'
check "$(jt tor '{"x":[1,],"tor":"chain"}')" '' 'a trailing comma in an array refuses the document'
check "$(jt tor '{"x":{"a":1,},"tor":"chain"}')" '' 'a trailing comma in an object refuses the document'
check "$(jt tor '{"x":{"a":1],"tor":"chain"}')" '' 'mismatched brackets refuse the document'
check "$(jt tor '{"x":[1 2],"tor":"chain"}')" '' 'a missing comma in an array refuses the document'
check "$(jt tor '{"x":{"a" 1},"tor":"chain"}')" '' 'a missing colon in a nested object refuses the document'
check "$(jt tor '{"x":{1:2},"tor":"chain"}')" '' 'a nested key that is not a string refuses the document'
check "$(jt tor '{"x":[tru],"tor":"chain"}')" '' 'a broken literal inside an array refuses the document'
check "$(jt tor '{"x":[01],"tor":"chain"}')" '' 'a number with a leading zero inside an array refuses the document'
check "$(jt tor '{"x":[1,2,3],"y":{},"z":[],"tor":"chain"}')" chain 'empty containers are fine'
check "$(jt x '{"x":[1,2],"tor":"chain"}')" '<nested>' 'a nested value is reported as <nested>'
_deep="$(awk 'BEGIN { for (i = 0; i < 64; i++) printf "["; for (i = 0; i < 64; i++) printf "]" }')"
check "$(jt tor "{\"x\":$_deep,\"tor\":\"chain\"}")" chain 'nesting of 64 levels is read'
_deep="$(awk 'BEGIN { for (i = 0; i < 65; i++) printf "["; for (i = 0; i < 65; i++) printf "]" }')"
check "$(jt tor "{\"x\":$_deep,\"tor\":\"chain\"}")" '' 'nesting of 65 levels is refused'
check "$(jt tor "$(printf '{"x":"a","tor":"chain"}\n')")" chain 'a final newline is fine'
check "$(jt tor "$(printf '{\r\n"tor":"chain"\r\n}\r\n')")" chain 'CRLF line ends are fine'
check "$(jt tor '{}')" '' 'an empty object has no key'
check "$(jt tor '')" '' 'an empty file has no key'
check "$(jt tor '[1,2]')" '' 'an array is not an object'

echo "== json_top_value: memory limit"
awk 'BEGIN { printf "{\"pad\":\""; for (i = 0; i < 300000; i++) printf "a"; printf "\",\"tor\":\"chain\"}" }' > "$WORK/big.json"
check "$(json_top_value "$WORK/big.json" tor)" '' 'a document over 256 KiB is not read at all'
awk 'BEGIN { printf "{\"pad\":\""; for (i = 0; i < 100000; i++) printf "a"; printf "\",\"tor\":\"chain\"}" }' > "$WORK/mid.json"
check "$(json_top_value "$WORK/mid.json" tor)" chain 'a large document under the limit is read'
check "$(json_top_value "$WORK" tor)" '' 'a directory gives nothing'
check "$(json_top_value "$WORK/missing.json" tor)" '' 'a missing file gives nothing'

echo "== json_top_value: the same answer from every awk"
if command -v busybox >/dev/null 2>&1 && busybox awk 'BEGIN { print 1 }' >/dev/null 2>&1; then
	mkdir -p "$WORK/bbawk"; ln -sf "$(command -v busybox)" "$WORK/bbawk/awk"
	CASES="$WORK/cases.txt"
	cat > "$CASES" <<'CASES'
{"tor":"chain"}
{"tor":"ch\u0061in"}
{"tor":"ch\u0022ain"}
{"tor":"ch\\u0061in"}
{"tor":"a\\nb"}
{"tor":"a\"b\\"}
{"x":[1,{"a":[true,null,"s"]}],"tor":"chain"}
{"x":[1,,2],"tor":"chain"}
{"x":{"a":1],"tor":"chain"}
{"tor":"x\ud800"}
{"tor":-0.5e+3}
{"tor":01}
{"tor":"tab	inside"}
{"tor":"chain","tor":"reverse"}
{"tor":null}
CASES
	_same=1
	while IFS= read -r _line; do
		printf '%s' "$_line" > "$WORK/j.json"
		_a="$(json_top_value "$WORK/j.json" tor)"
		_b="$(PATH="$WORK/bbawk:$PATH" json_top_value "$WORK/j.json" tor)"
		[ "$_a" = "$_b" ] || { _same=0; bad "awks disagree on $_line: [$_a] vs [$_b]"; }
	done < "$CASES"
	[ "$_same" = 1 ] && ok 'mawk/system awk and BusyBox awk read every case the same way'
else
	ok 'BusyBox awk is not available here; the cross-awk comparison is skipped'
fi

echo "== ports: a leading zero is decimal, never octal"
check "$(port_num 017777)" 17777 'port_num strips leading zeros'
check "$(port_num 10810)" 10810 'port_num leaves a plain port alone'
check "$(port_num 0)" 0 'port_num keeps a lone zero'
check "$(port_num 0000)" 0 'port_num of all zeros is zero'
LPO="$(start_listener 17777)"
wait_listener 17777 && ok 'test listener is up' || bad 'test listener did not start'
tcp_port_in_use 017777 && ok '017777 finds the listener on 17777, not on octal 8191' || bad 'a leading-zero port was read as octal'
tcp_port_in_use 8191 && bad 'port 8191 reported as in use' || ok 'octal 8191 is not reported as in use'
stop_listener "$LPO"

echo "== run-state files: whole, cut short or garbage"
PS="$WORK/probe.state"
good_state() { printf 'version=1\nowner=combo\nkind=observatory\nurl=https://x.test/a?b=c\ninterval=30s\ncombo=1\nend=1\n' > "$PS"; }
good_state; aether_probe_state_valid "$PS" && ok 'a whole probe state is valid' || bad 'a whole probe state was refused'
good_state; sed -i '$d' "$PS"; aether_probe_state_valid "$PS" && bad 'a state without end=1 was accepted' || ok 'a state cut short (no end=1) is refused'
good_state; sed -i 's/^owner=.*/owner=weird/' "$PS"; aether_probe_state_valid "$PS" && bad 'an unknown owner was accepted' || ok 'an unknown owner is refused'
good_state; sed -i 's/^kind=.*/kind=zzz/' "$PS"; aether_probe_state_valid "$PS" && bad 'an unknown kind was accepted' || ok 'an unknown kind is refused'
good_state; sed -i 's/^combo=.*/combo=7/' "$PS"; aether_probe_state_valid "$PS" && bad 'combo=7 was accepted' || ok 'a combo flag that is not 0/1 is refused'
good_state; sed -i 's/^end=1$/owner=auto\nend=1/' "$PS"; aether_probe_state_valid "$PS" && bad 'a repeated key was accepted' || ok 'a repeated key is refused'
good_state; sed -i "s/^url=.*/url=a$(printf '\t')b/" "$PS"; aether_probe_state_valid "$PS" && bad 'a control byte was accepted' || ok 'a control byte in a value is refused'
good_state; sed -i '1s/.*/version=2/' "$PS"; aether_probe_state_valid "$PS" && bad 'an unknown version was accepted' || ok 'an unknown version is refused'
good_state; sed -i 's/^end=1$/garbage line\nend=1/' "$PS"; aether_probe_state_valid "$PS" && bad 'a line without = was accepted' || ok 'a line without = is refused'
good_state; sed -i '$d' "$PS"; awk 'BEGIN { for (i = 0; i < 50; i++) printf "k%d=v\n", i }' | tr '0-9' 'a-j' >> "$PS"; printf 'end=1\n' >> "$PS"; aether_probe_state_valid "$PS" && bad 'a state over 40 lines was accepted' || ok 'a state with too many lines is refused'
good_state; ln -sf "$PS" "$PS.link"; aether_probe_state_valid "$PS.link" && bad 'a symlink was accepted' || ok 'a symlink is never followed'
: > "$PS"; aether_probe_state_valid "$PS" && bad 'an empty state was accepted' || ok 'an empty state is refused'
aether_probe_state_valid "$WORK/nope.state" && bad 'a missing state was accepted' || ok 'a missing state is refused'
RS="$WORK/restart.state"
printf '1700000000 4\n' > "$RS"; check "$(aether_restart_state_read "$RS")" '1700000000 4' 'a whole restart state is read'
aether_restart_state_read "$RS" >/dev/null && ok 'status 0 for a whole restart state' || bad 'a whole restart state did not return 0'
rm -f "$RS"; check "$(aether_restart_state_read "$RS")" '0 0' 'a missing restart state is 0 0'
aether_restart_state_read "$RS" >/dev/null; check "$?" 2 'status 2 for a missing restart state'
: > "$RS"; aether_restart_state_read "$RS" >/dev/null; check "$?" 2 'status 2 for an empty restart state'
for _bad in 'abc def' '1700000000' '1700000000 4 9' '17000000000 4' '1700000000 1234567' '-1 3' '1700000000 x' '1.5 2'; do
	printf '%s\n' "$_bad" > "$RS"
	check "$(aether_restart_state_read "$RS")" '0 0' "restart state '$_bad' reads as a fresh count"
	aether_restart_state_read "$RS" >/dev/null; check "$?" 1 "status 1 for restart state '$_bad'"
done
printf '1700000000 4\n1700000001 5\n' > "$RS"; check "$(aether_restart_state_read "$RS")" '0 0' 'two lines in the restart state are refused'
awk 'BEGIN { for (i = 0; i < 20; i++) printf "99999999999999999999 "; print "" }' > "$RS"; check "$(aether_restart_state_read "$RS")" '0 0' 'an over-long restart state is refused'
printf '1700000000 4' > "$RS"; check "$(aether_restart_state_read "$RS")" '1700000000 4' 'a restart state without a final newline is read'
printf '1700000000 4\n' > "$RS"; ln -sf "$RS" "$WORK/restart.link"; check "$(aether_restart_state_read "$WORK/restart.link")" '0 0' 'a symlinked restart state is not followed'
rm -f "$RS" "$WORK/restart.link"

echo "== combination: probe subjects, written state, port warning"
MK="$SRC/zgz-mkconfig"
probe_subjects=''
eval "$(sed -n '/^probe_add_subject()/,/^}/p' "$MK")"
eval "$(sed -n '/^probe_merge_quoted()/,/^}/p' "$MK")"
: > "$ZGZ_LOG"
probe_merge_quoted '"socks1-sw-", "socks2-sw-" ,socks*-sw-,a b,"x\"y",,[ab]'
check "$probe_subjects" '"socks1-sw-","socks2-sw-"' 'comma-separated, quoted and spaced subjects are parsed; the rest are dropped'
grep -Fq "'socks*-sw-' is not a plain tag prefix" "$ZGZ_LOG" && ok 'a glob-like subject is named in the log' || bad 'a dropped subject was silent'
probe_subjects=''; probe_merge_quoted 'combo-,combo-, "combo-"'
check "$probe_subjects" '"combo-"' 'three spellings of one subject are one subject'
probe_subjects=''; probe_merge_quoted '"b-","a-"'; _one="$probe_subjects"
probe_subjects=''; probe_merge_quoted ' a- , b- '; _two="$probe_subjects"
check "$_one" '"b-","a-"' 'subjects keep the order they were given in'
check "$_two" '"a-","b-"' 'whitespace around a subject does not matter'
_d="$(mktemp -d)"; touch "$_d/socks1-sw-" "$_d/socks2-sw-"
( cd "$_d" && probe_subjects='' && probe_merge_quoted 'socks*-sw-' && [ -z "$probe_subjects" ] ) && ok 'pathname expansion never turns a pattern into file names' || bad 'a glob matched files'
rm -rf "$_d"
probe_subjects=''; probe_merge_quoted "$(awk 'BEGIN { for (i = 0; i < 200; i++) printf "a" }')"
check "$probe_subjects" '' 'an absurdly long token is dropped'
use_link "$COMBO_LINK"
rig_set aether_combo_strategy leastPing
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
PSF="$ZGZ_RUN/aether-probe.state"
aether_probe_state_valid "$PSF" && ok 'the generator writes a state its own validator accepts' || bad 'the written probe state is not valid'
check "$(sed -n '1p' "$PSF")" 'version=1' 'the state starts with its version'
check "$(tail -1 "$PSF")" 'end=1' 'the state ends with end=1'
grep -qx 'fallback=combo-warp' "$PSF" && ok 'the state records the fallback' || bad 'the state omits the fallback'
grep -qx 'subjects=combo-' "$PSF" && ok 'the state records the probe subjects' || bad 'the state omits the subjects'
[ ! -e "$PSF.new" ] && ok 'no temporary state file is left' || bad 'a .new file was left behind'
: > "$ZGZ_LOG"
rig_set aether_tor_port 10810
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
grep -Fq 'are not all different' "$ZGZ_LOG" && ok 'the generator names a port shared by two exits' || bad 'a shared port was silent in the generator'
rig_set aether_tor_port 10811

echo "== diag: remediation counter, owner, state honesty"
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
aether diag > "$WORK/d1.out" 2>/dev/null
check "$(grep -c '^remediation\.none=' "$WORK/d1.out")" 1 'a clean combination prints remediation.none'
grep -qx 'remediation.count=0' "$WORK/d1.out" && ok 'and counts zero hints' || bad 'the hint count is wrong for a clean combination'
rig_set aether_combo_probe_interval 1s
aether diag > "$WORK/d2.out" 2>/dev/null
grep -q '^remediation\.probe=' "$WORK/d2.out" && ok 'an invalid probe interval produces remediation.probe' || bad 'remediation.probe is missing'
grep -q '^remediation\.none=' "$WORK/d2.out" && bad 'remediation.none sits beside remediation.probe' || ok 'remediation.none is not printed beside remediation.probe'
grep -qx 'remediation.count=1' "$WORK/d2.out" && ok 'remediation.probe is counted' || bad 'remediation.probe was not counted'
grep -qx 'probe.config.valid=0' "$WORK/d2.out" && ok 'the configured probe is reported invalid' || bad 'probe.config.valid is wrong'
rig_set aether_combo_probe_interval 30s
mv "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/psiphon-tunnel-core.off"
rig_set aether_combo_probe_url 'ftp://nope'
aether diag > "$WORK/d3.out" 2>/dev/null
_listed="$(grep '^remediation\.' "$WORK/d3.out" | grep -vc '^remediation\.count=')"
grep -qx "remediation.count=$_listed" "$WORK/d3.out" && ok "remediation.count ($_listed) equals the remediation lines printed" || bad "remediation.count disagrees with the lines ($_listed)"
grep -q '^remediation\.psiphon=' "$WORK/d3.out" && grep -q '^remediation\.probe=' "$WORK/d3.out" && ok 'a missing helper and an invalid probe are both listed' || bad 'one of the two hints is missing'
grep -qx 'probe.url=https://www.google.com/generate_204' "$WORK/d3.out" && ok 'probe.url never shows an invalid configured value' || bad 'probe.url is misleading'
grep -qx 'probe.configured_url=https://www.google.com/generate_204' "$WORK/d3.out" && ok 'the configured address is shown separately' || bad 'configured_url missing'
mv "$WORK/pt/psiphon-tunnel-core.off" "$WORK/pt/psiphon-tunnel-core"
rig_set aether_combo_probe_url 'https://www.google.com/generate_204'
aether diag > "$WORK/d4.out" 2>/dev/null
[ -z "$(cut -d= -f1 "$WORK/d4.out" | sort | uniq -d)" ] && ok 'no key is printed twice in diag' || bad "duplicate keys: $(cut -d= -f1 "$WORK/d4.out" | sort | uniq -d | tr '\n' ' ')"
grep -qx 'ports.distinct=1' "$WORK/d4.out" && ok 'distinct default ports are reported' || bad 'ports.distinct missing'
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
good_copy="$(cat "$PSF")"
sed -i '$d' "$PSF"
aether diag > "$WORK/d5.out" 2>/dev/null
grep -qx 'probe.state=corrupt' "$WORK/d5.out" && grep -qx 'probe.owner=unknown' "$WORK/d5.out" && ok 'a cut-short state is reported corrupt and never trusted for the owner' || bad 'a corrupt state was used'
grep -q '^remediation\.state=' "$WORK/d5.out" && ok 'a corrupt state has a remediation line' || bad 'a corrupt state has no hint'
printf '%s\n' "$good_copy" | sed 's/^combo=1/combo=0/' > "$PSF"
aether diag > "$WORK/d6.out" 2>/dev/null
grep -qx 'probe.state=stale' "$WORK/d6.out" && grep -qx 'probe.owner=unknown' "$WORK/d6.out" && ok 'a state written for another mode pair is stale, not believed' || bad 'a stale state was used'
rm -f "$PSF"
aether diag > "$WORK/d7.out" 2>/dev/null
grep -qx 'probe.state=missing' "$WORK/d7.out" && grep -qx 'probe.strategy.effective=leastPing' "$WORK/d7.out" && ok 'with no state the effective strategy is predicted by the generator rules' || bad 'missing-state prediction is wrong'
rig_set aether_combo_strategy urltest
aether diag > "$WORK/d8.out" 2>/dev/null
grep -qx 'probe.strategy.requested=urltest' "$WORK/d8.out" && grep -qx 'probe.strategy.effective=leastPing' "$WORK/d8.out" && ok 'urltest is predicted as leastPing before any generation' || bad 'urltest prediction is wrong'
rig_set aether_combo_strategy random; rig_set aether_combo_health_guard 1
aether diag > "$WORK/d9.out" 2>/dev/null
grep -qx 'probe.strategy.effective=leastPing' "$WORK/d9.out" && grep -qx 'probe.health_guard_effective=leastPing-guard' "$WORK/d9.out" && ok 'the guard override is predicted and named' || bad 'guard prediction is wrong'
rig_set aether_combo_health_guard 0
aether diag > "$WORK/d10.out" 2>/dev/null
grep -qx 'probe.health_guard_effective=as-configured' "$WORK/d10.out" && ok 'without the guard nothing is overridden' || bad 'health_guard_effective is wrong'
rig_set aether_combo_strategy leastPing
printf 'junk\n' > "$ZGZ_RUN/aether-restart.state"
aether diag > "$WORK/d11.out" 2>/dev/null
grep -qx 'guard.state=corrupt' "$WORK/d11.out" && grep -q '^remediation\.state\.restart=' "$WORK/d11.out" && ok 'a corrupt restart state is reported, with a hint' || bad 'corrupt restart state is invisible'
printf '1700000000 2\n' > "$ZGZ_RUN/aether-restart.state"
aether diag > "$WORK/d12.out" 2>/dev/null
grep -qx 'guard.state=1700000000 2' "$WORK/d12.out" && ok 'a whole restart state is shown as it is' || bad 'restart state not shown'
rm -f "$ZGZ_RUN/aether-restart.state"
LB="$(start_listener 10810)"; wait_listener 10810 || bad 'listener 10810 did not start'
aether diag > "$WORK/d13.out" 2>/dev/null
grep -qx 'tcp.10810=in-use' "$WORK/d13.out" && grep -q '^remediation\.port\.10810=' "$WORK/d13.out" && ok 'a stranger on a port is a remediation when the tunnel is not running' || bad 'port remediation missing for a stranger'
grep -qx 'tunnel.running=0' "$WORK/d13.out" && ok 'tunnel.running says the tunnel is not the holder' || bad 'tunnel.running missing'
cat > "$RIG/bin/pgrep" <<'FAKEPGREP'
#!/bin/sh
exit 0
FAKEPGREP
chmod +x "$RIG/bin/pgrep"
aether diag > "$WORK/d14.out" 2>/dev/null
grep -qx 'tunnel.running=1' "$WORK/d14.out" && ok 'a running core is detected' || bad 'running core not detected'
grep -q '^remediation\.port\.' "$WORK/d14.out" && bad 'the tunnel is told to free its own port' || ok 'with the tunnel running, its own ports are not remediations'
grep -qx 'tcp.10810=in-use' "$WORK/d14.out" && ok 'the port is still shown as in use' || bad 'tcp state lost'
rm -f "$RIG/bin/pgrep"
stop_listener "$LB"
rig_set aether_tor_port 10810
aether diag > "$WORK/d15.out" 2>/dev/null
grep -qx 'ports.distinct=0' "$WORK/d15.out" && grep -q '^remediation\.ports=' "$WORK/d15.out" && ok 'a shared Aether port is reported with a hint' || bad 'shared port not reported'
rig_set aether_tor_port 10811
rig_set aether_psiphon_port 99999
aether diag > "$WORK/d16.out" 2>/dev/null
grep -qx 'ports.distinct=0' "$WORK/d16.out" && grep -q '^remediation\.ports=not a TCP port' "$WORK/d16.out" && ok 'an invalid Aether port is reported' || bad 'invalid port not reported'
rig_set aether_psiphon_port 10812

echo "== diag: a single transport and non-combo modes say nothing about combo-warp"
use_link 'protocol=masque&transport=h2&tor=chain'
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
aether diag > "$WORK/s1.out" 2>/dev/null
grep -qx 'fallback.applies=0' "$WORK/s1.out" && ok 'a single transport has no fallback contract' || bad 'fallback.applies wrong for a single transport'
grep -q '^fallback.impact=.*combo-warp' "$WORK/s1.out" && bad 'a single transport claims combo-warp' || ok 'the single-transport impact does not mention combo-warp'
grep -qx 'probe.owner=none' "$WORK/s1.out" && ok 'no probe owner without a combination' || bad "owner is: $(grep '^probe.owner=' "$WORK/s1.out")"
grep -qx 'exit.psiphon=none' "$WORK/s1.out" && ok 'a carrier that is off has no exit' || bad 'exit.psiphon is not none'
use_link 'protocol=masque&transport=h2'
aether diag > "$WORK/s2.out" 2>/dev/null
grep -qx 'combo.kind=none' "$WORK/s2.out" && grep -qx 'fallback.impact=none: no tunnel is configured' "$WORK/s2.out" && ok 'no carrier: nothing to protect' || bad 'no-carrier diag wrong'

echo "== --json: one object, the same keys"
use_link "$COMBO_LINK"
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
aether diag --json > "$WORK/dj.out" 2>/dev/null; check "$?" 0 'diag --json exits 0'
node "$RIG_SRC/test/test-aether-diag.js" diag "$WORK/dj.out" --owner=combo --state=valid --kind=combo --exit=0 --status=ok && ok 'diag --json is one valid object with the owner, state and kind' || bad 'diag --json is wrong'
aether diag json > "$WORK/dj2.out" 2>/dev/null; cmp -s "$WORK/dj.out" "$WORK/dj2.out" && ok 'json and --json are the same' || bad 'json differs from --json'
aether diag --text > "$WORK/dt.out" 2>/dev/null; aether diag > "$WORK/dt2.out" 2>/dev/null; cmp -s "$WORK/dt.out" "$WORK/dt2.out" && ok '--text is the default' || bad '--text differs from the default'
aether diag --bogus >/dev/null 2>"$WORK/dx.err"; check "$?" 1 'an unknown flag is refused with exit 1'
grep -q 'Usage: zgz-aether diag' "$WORK/dx.err" && ok 'and the usage is printed' || bad 'no usage text'
rig_set aether_combo_probe_url 'https://x.test/a?b="c"\d'
aether diag --json > "$WORK/dj3.out" 2>/dev/null
node -e 'JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))' "$WORK/dj3.out" && ok 'quotes and backslashes in a value stay valid JSON' || bad 'JSON broke on a hostile value'
rig_set aether_combo_probe_url 'https://www.google.com/generate_204'
aether diag --json | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const j=JSON.parse(s);if(j.fields.listener.warp!=="127.0.0.1:10810"||j.fields.tcp["10810"]===undefined)process.exit(1)})' && ok 'ports and listeners are in their own sections' || bad 'sections are wrong'

echo "== health: exits, latency, reasons, transient and persistent failures"
cat > "$RIG/bin/curl" <<'FAKECURL'
#!/bin/sh
for a in "$@"; do
	case "$a" in socks5h://127.0.0.1:*) p="${a##*:}" ;; esac
done
case " ${FAKE_CURL_OK:-} " in *" ${p:-} "*) printf '0.050'; exit 0 ;; esac
case " ${FAKE_CURL_TIMEOUT:-} " in *" ${p:-} "*) exit 28 ;; esac
case " ${FAKE_CURL_SOCKS:-} " in *" ${p:-} "*) exit 97 ;; esac
exit 7
FAKECURL
chmod +x "$RIG/bin/curl"
rig_set aether_combo_failure_threshold 2
rm -f "$ZGZ_RUN/aether-health.state"
LP1="$(start_listener 10810)"; LP2="$(start_listener 10811)"; LP3="$(start_listener 10812)"
for _p in 10810 10811 10812; do wait_listener "$_p" || bad "listener $_p did not start"; done
export FAKE_CURL_OK="10810 10811 10812"
aether health --json > "$WORK/h0.out" 2>/dev/null; check "$?" 0 'a healthy combination exits 0'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/h0.out" --exit=0 --status=healthy --exits=warp:ok:none,tor:ok:none,psiphon:ok:none --failures=warp:0,tor:0,psiphon:0 && ok 'health --json lists every exit with status, latency and no failures' || bad 'healthy health --json is wrong'
aether health > "$WORK/h0.txt" 2>/dev/null
grep -qx 'health.warp.latency_ms=50' "$WORK/h0.txt" && grep -qx 'health.warp.role=primary' "$WORK/h0.txt" && ok 'text health carries latency and role per exit' || bad 'per-exit keys are missing'
grep -qx 'health.persistence=none' "$WORK/h0.txt" && grep -qx 'health.failed=none' "$WORK/h0.txt" && ok 'a healthy run has no persistence and no failed exit' || bad 'health summary is wrong'
[ "$(grep -c '^fallback.impact=' "$WORK/h0.txt")" = 1 ] && [ "$(grep -c '^fallback.mode=' "$WORK/h0.txt")" = 1 ] && ok 'fallback.impact and fallback.mode are each printed once in health' || bad 'health repeats a fallback key'
[ -z "$(cut -d= -f1 "$WORK/h0.txt" | sort | uniq -d)" ] && ok 'no key is printed twice in health' || bad 'duplicate keys in health'
stop_listener "$LP3"
export FAKE_CURL_OK="10810 10811"
rm -f "$ZGZ_RUN/aether-health.state"
aether health --json > "$WORK/h1.out" 2>/dev/null; check "$?" 3 'a failed chain exit with the WARP fallback exits 3'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/h1.out" --exit=3 --status=degraded --exits=warp:ok:none,tor:ok:none,psiphon:absent:transient --failures=psiphon:1 && ok 'the first miss is transient and counted once' || bad 'first-miss health is wrong'
aether health --json > "$WORK/h2.out" 2>/dev/null; check "$?" 3 'a second miss still exits 3'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/h2.out" --exit=3 --status=degraded --exits=warp:ok,tor:ok,psiphon:absent:persistent --failures=psiphon:2 && ok 'two misses in a row (threshold 2) are persistent' || bad 'persistence was not reached'
aether health > "$WORK/h2.txt" 2>/dev/null
grep -q '^health.advice=persistent:' "$WORK/h2.txt" && ok 'a persistent failure carries advice' || bad 'persistent advice missing'
check "$(grep -vc '^#' "$ZGZ_RUN/aether-health.state" | tr -d ' ')" 3 'the history keeps one line per exit (and a header and trailer around them)'
export FAKE_CURL_OK="10810 10811 10812"
LP3="$(start_listener 10812)"; wait_listener 10812 || bad 'listener 10812 did not restart'
aether health --json > "$WORK/h3.out" 2>/dev/null; check "$?" 0 'once the exit answers, health is 0 again'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/h3.out" --exit=0 --status=healthy --failures=psiphon:0 && ok 'recovery resets the failure count' || bad 'the count was not reset'
printf '#zgz-aether-health 2 %s\npsiphon 9 1\nzz!! 1 1\n#end\n' "$(aether_health_mode_key)" > "$ZGZ_RUN/aether-health.state"
aether health > "$WORK/h4.txt" 2>/dev/null
grep -qx 'state.health=corrupt' "$WORK/h4.txt" && ok 'a corrupt health history is reported' || bad 'corrupt health history was believed'
grep -qx 'health.psiphon.failures=0' "$WORK/h4.txt" && ok 'and ancient or malformed lines are not used' || bad 'a stale history line was used'
export FAKE_CURL_OK="10810 10811"; export FAKE_CURL_TIMEOUT="10812"
aether health > "$WORK/r1.txt" 2>/dev/null
grep -qx 'health.psiphon=down timeout' "$WORK/r1.txt" && ok 'curl exit 28 is named a timeout' || bad "timeout reason: $(grep '^health.psiphon=' "$WORK/r1.txt")"
grep -q '^health.psiphon.reason=timeout:' "$WORK/r1.txt" && ok 'the reason names the port and the timeout' || bad 'reason text missing'
unset FAKE_CURL_TIMEOUT; export FAKE_CURL_SOCKS="10812"
aether health > "$WORK/r2.txt" 2>/dev/null
grep -qx 'health.psiphon=down socks-failure' "$WORK/r2.txt" && ok 'curl exit 97 is named a SOCKS failure' || bad 'socks reason missing'
unset FAKE_CURL_SOCKS
aether health > "$WORK/r3.txt" 2>/dev/null
grep -qx 'health.psiphon=down connection-refused' "$WORK/r3.txt" && ok 'curl exit 7 is named a refused connection' || bad 'refused reason missing'
export FAKE_CURL_OK="10810 10811 10812"
rm -f "$ZGZ_RUN/aether-health.state"

echo "== health: a reverse carrier is an ingress, not an exit"
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=chain'
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
aether health --json > "$WORK/v0.out" 2>/dev/null; check "$?" 0 'reverse + chain with every listener up is healthy'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/v0.out" --exit=0 --status=healthy --exits=warp:ok,tor:listening,psiphon:ok && ok 'the carrier is "listening", never measured as an exit' || bad 'reverse health output is wrong'
aether health > "$WORK/v0.txt" 2>/dev/null
grep -qx 'health.tor.role=carrier' "$WORK/v0.txt" && ok 'the carrier is labelled as such' || bad 'carrier role missing'
grep -q '^fallback.reverse=none: a failed reverse carrier breaks ingress' "$WORK/v0.txt" && ok 'the reverse limit is stated' || bad 'reverse limit not stated'
stop_listener "$LP2"
aether health --json > "$WORK/v1.out" 2>/dev/null; check "$?" 3 'a vanished carrier listener exits 3'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/v1.out" --exit=3 --status=degraded --exits=warp:ok,tor:absent,psiphon:ok && ok 'the carrier is absent and says why' || bad 'absent carrier output is wrong'
aether health > "$WORK/v1.txt" 2>/dev/null
grep -q '^fallback.impact=degraded: a reverse carrier listener is gone.*cannot replace' "$WORK/v1.txt" && ok 'the impact says combo-warp cannot replace a carrier' || bad 'the impact claims a rescue that does not exist'
grep -q 'shed to combo-warp' "$WORK/v1.txt" && bad 'a carrier failure claims traffic is shed to combo-warp' || ok 'a carrier failure never claims combo-warp rescues it'
stop_listener "$LP1"
aether health > "$WORK/v2.txt" 2>/dev/null; check "$?" 2 'a dead primary beside a reverse carrier exits 2'
grep -q '^fallback.impact=ingress-down:' "$WORK/v2.txt" && ok 'the impact names the dead ingress' || bad 'ingress-down impact missing'
use_link 'protocol=masque&transport=h2&tor=reverse'
LP4="$(start_listener 10808)"; LP2="$(start_listener 10810)"
wait_listener 10808 || bad 'listener 10808 did not start'; wait_listener 10810 || bad 'listener 10810 did not start'
export FAKE_CURL_OK="10808"
aether health --json > "$WORK/sr.out" 2>/dev/null; check "$?" 0 'a single reverse carrier is healthy when its proxy answers'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/sr.out" --exit=0 --status=healthy --exits=tunnel:ok,tor:listening && ok 'the proxy is probed on the bridge port and the carrier only checked' || bad 'single reverse health is wrong'
grep -q '"name":"warp"' "$WORK/sr.out" && bad 'a single reverse carrier probed the carrier as WARP' || ok 'the carrier port is never probed as if it were a proxy'
stop_listener "$LP4"; unset FAKE_CURL_OK
aether health >/dev/null 2>&1; check "$?" 2 'a single reverse carrier with a dead proxy exits 2'
stop_listener "$LP2"; stop_listener "$LP3"
rm -f "$RIG/bin/curl" "$ZGZ_RUN/aether-health.state"

echo "== health: the contract for every other state"
use_link 'protocol=masque&transport=h2&tor=only&psiphon=only'
aether health --json > "$WORK/x1.out" 2>/dev/null; check "$?" 2 'two "only" modes are refused with exit 2'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/x1.out" --exit=2 --status=refused && ok 'the refusal is machine-readable' || bad 'refusal JSON wrong'
use_link 'protocol=masque&transport=h2&tor=only'
aether health --json > "$WORK/x2.out" 2>/dev/null; check "$?" 0 'only is not a dead tunnel'
node "$RIG_SRC/test/test-aether-diag.js" health "$WORK/x2.out" --exit=0 --status=n/a && ok 'only reports n/a' || bad 'only JSON wrong'
use_link "$COMBO_LINK"

echo "== preflight"
aether preflight > "$WORK/p1.out" 2>/dev/null; check "$?" 0 'a consistent combination passes'
grep -qx 'preflight.result=ok' "$WORK/p1.out" && ok 'and says so' || bad 'result is not ok'
aether preflight --json > "$WORK/p1.json" 2>/dev/null
node "$RIG_SRC/test/test-aether-diag.js" preflight "$WORK/p1.json" --exit=0 --status=ok && ok 'preflight --json is one valid object' || bad 'preflight JSON wrong'
rig_set aether_tor_port 10810
aether preflight > "$WORK/p2.out" 2>/dev/null; check "$?" 1 'two listeners on one port fail the pre-flight'
grep -q '^preflight.ports=fail: two listeners share a port' "$WORK/p2.out" && ok 'and the line says which ports' || bad 'port clash not named'
rig_set aether_tor_port 10811
rig_set aether_psiphon_port 0
aether preflight > "$WORK/p3.out" 2>/dev/null; check "$?" 1 'a port that is not a port fails the pre-flight'
rig_set aether_psiphon_port 10812
rig_set dns_port 10812
aether preflight > "$WORK/p4.out" 2>/dev/null; check "$?" 1 "a clash with the router's own port fails the pre-flight"
grep -q "already the router's" "$WORK/p4.out" && ok "and names the router's setting" || bad "router clash not named"
rig_set dns_port 1053
mv "$WORK/pt/psiphon-tunnel-core" "$WORK/pt/psiphon-tunnel-core.off"
aether preflight > "$WORK/p5.out" 2>/dev/null; check "$?" 1 'a combination without the Psiphon helper fails the pre-flight'
grep -q '^preflight.helper.psiphon=fail' "$WORK/p5.out" && ok 'and the line names the helper' || bad 'helper not named'
use_link 'protocol=masque&transport=h2&psiphon=chain'
aether preflight > "$WORK/p6.out" 2>/dev/null
grep -q '^preflight.helper.psiphon=warn' "$WORK/p6.out" && ok 'for a single transport the missing helper is a warning' || bad 'single-transport helper severity is wrong'
mv "$WORK/pt/psiphon-tunnel-core.off" "$WORK/pt/psiphon-tunnel-core"
use_link 'protocol=masque&transport=h2&tor=chain&psiphon=reverse'
aether preflight > "$WORK/p7.out" 2>/dev/null; check "$?" 0 'chain + reverse passes'
use_link 'protocol=wg&transport=h3&tor=reverse&psiphon=chain'
aether preflight > "$WORK/p8.out" 2>/dev/null
grep -q '^preflight.protocol.coerced=warn' "$WORK/p8.out" && grep -q '^preflight.transport.coerced=warn' "$WORK/p8.out" && ok 'what a reverse carrier will rewrite is announced beforehand' || bad 'coercion not announced'
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=reverse'
aether preflight > "$WORK/p9.out" 2>/dev/null; check "$?" 1 'two reverse carriers fail the pre-flight'
use_link 'protocol=masque&transport=h2&tor=bogus&psiphon=chain'
aether preflight > "$WORK/p10.out" 2>/dev/null; check "$?" 1 'an unknown mode fails the pre-flight'
bridge_json '{"type":"warp"}'
aether preflight > "$WORK/p11.out" 2>/dev/null; check "$?" 0 'a config that is not Aether is not applicable'
grep -qx 'preflight.applicable=0' "$WORK/p11.out" && ok 'and says so' || bad 'applicability missing'
use_link "$COMBO_LINK"
"$ZGZ_LIB/zgz-mkconfig" nogeo > /dev/null 2>&1
printf 'x\n' > "$ZGZ_RUN/aether-probe.state"
aether preflight > "$WORK/p12.out" 2>/dev/null; check "$?" 0 'a corrupt probe state does not block a start'
grep -q '^preflight.state.probe=warn' "$WORK/p12.out" && ok 'but it is warned about' || bad 'corrupt state not warned'
[ -e "$ZGZ_RUN/aether-probe.state" ] && ok 'preflight only looks: it removes nothing' || bad 'preflight removed a file'

echo "== start-up: state is cleaned only after validation; the guard survives garbage"
rig_set aether_combo_restart_guard 1; rig_set aether_combo_restart_threshold 2
rig_set aether_combo_restart_window 600; rig_set aether_combo_restart_max 60
export ZGZ_AETHER_RESTART_SLEEP_MAX=1
unset ZGZ_AETHER_RESTART_GUARD
run_aether() { rm -f "$ZGZ_RUN/aether-argv"; aether run >"$WORK/run.out" 2>"$WORK/run.err"; }
printf 'junk junk junk\n' > "$ZGZ_RUN/aether-restart.state"
printf 'x\n' > "$ZGZ_RUN/aether-probe.state"
run_aether
[ -s "$ZGZ_RUN/aether-argv" ] && ok 'Aether still starts with corrupt state files around' || bad 'corrupt state stopped the start'
check "$(aether_restart_state_read "$ZGZ_RUN/aether-restart.state" | awk '{print $2}')" 1 'a corrupt restart state restarts the count at 1, not at garbage'
grep -Fq 'aether-restart.state was unreadable' "$WORK/run.err" && ok 'the unreadable guard state is named' || bad 'the unreadable guard state was silent'
[ ! -e "$ZGZ_RUN/aether-probe.state" ] && ok 'a corrupt probe state is removed at start' || bad 'a corrupt probe state survived the start'
grep -Fq 'aether-probe.state was unreadable' "$WORK/run.err" && ok 'and the removal is said' || bad 'the removal was silent'
printf '1700000000 99999999999\n' > "$ZGZ_RUN/aether-restart.state"
run_aether
check "$(aether_restart_state_read "$ZGZ_RUN/aether-restart.state" | awk '{print $2}')" 1 'an over-long count cannot overflow the guard'
rig_set aether_combo_restart_threshold 99999999999999999999
rm -f "$ZGZ_RUN/aether-restart.state"
run_aether
[ -s "$ZGZ_RUN/aether-argv" ] && ok 'an absurd threshold falls back to the default' || bad 'an absurd threshold stopped the start'
grep -q 'Illegal number' "$WORK/run.err" && bad 'an over-long number reached the shell arithmetic' || ok 'no over-long number reached the shell arithmetic'
rig_set aether_combo_restart_threshold 2
rm -f "$ZGZ_RUN/aether-restart.state"
rig_set aether_tor_port 10810
run_aether; [ ! -e "$ZGZ_RUN/aether-restart.state" ] && ok 'a start refused for a shared port writes no guard state' || bad 'guard state was written before validation finished'
rig_set aether_tor_port 10811
for _v in 1 true yes on; do
	rm -f "$ZGZ_RUN/aether-restart.state"; ZGZ_AETHER_RESTART_GUARD=$_v run_aether
	[ -s "$ZGZ_RUN/aether-restart.state" ] && ok "ZGZ_AETHER_RESTART_GUARD=$_v keeps the guard on" || bad "ZGZ_AETHER_RESTART_GUARD=$_v switched it off"
done
for _v in 0 false no off; do
	rm -f "$ZGZ_RUN/aether-restart.state"; ZGZ_AETHER_RESTART_GUARD=$_v run_aether
	[ ! -e "$ZGZ_RUN/aether-restart.state" ] && ok "ZGZ_AETHER_RESTART_GUARD=$_v switches it off" || bad "ZGZ_AETHER_RESTART_GUARD=$_v wrote state"
done
for _v in maybe 2 TRUE '' '1 '; do
	rm -f "$ZGZ_RUN/aether-restart.state"; ZGZ_AETHER_RESTART_GUARD=$_v run_aether
	[ -s "$ZGZ_RUN/aether-restart.state" ] && ok "ZGZ_AETHER_RESTART_GUARD='$_v' keeps the guard on" || bad "ZGZ_AETHER_RESTART_GUARD='$_v' removed the guard"
done
unset ZGZ_AETHER_RESTART_SLEEP_MAX; export ZGZ_AETHER_RESTART_GUARD=0
rm -f "$ZGZ_RUN/aether-restart.state"

echo "== stopping the service clears every Aether run-state file"
for _f in aether-restart.state aether-probe.state aether-health.state; do
	grep -F "\"\$ZGZ_RUN/$_f\"" "$SRC/zirgozar.init" | grep -q 'rm -f' && ok "stop_service removes $_f" || bad "stop_service leaves $_f"
done
grep -q 'zgz-aether" preflight' "$SRC/zgz-bridge" && ok 'the pre-flight is run before the service starts Aether' || bad 'the pre-flight is not wired into the start'
_pf_line="$(grep -n 'zgz-aether" preflight' "$SRC/zgz-bridge" | head -1 | cut -d: -f1)"
_ck_line="$(grep -n 'zgz-aether" check || return 1' "$SRC/zgz-bridge" | tail -1 | cut -d: -f1)"
[ -n "$_pf_line" ] && [ -n "$_ck_line" ] && [ "$_pf_line" -lt "$_ck_line" ] && ok 'and it runs before check' || bad 'preflight does not come before check'

echo "== configuration and LuCI stay in step"
grep -Eq "^[[:space:]]*option aether_combo_failure_threshold '3'" "$SRC/zirgozar.config" && ok 'aether_combo_failure_threshold has a safe default' || bad 'aether_combo_failure_threshold is not declared'
OTHER="$RIG_SRC/package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/other.js"
for _k in aether_combo_failure_threshold bridge_port aether_upstream_port aether_aux_port aether_tor_port aether_psiphon_port; do
	grep -Fq "'$_k'" "$OTHER" && ok "LuCI has $_k" || bad "LuCI lacks $_k"
done
node "$RIG_SRC/test/test-i18n.js" >/dev/null 2>&1 && ok 'every string in the three catalogs is present and well-formed' || bad 'the catalogs are out of step'
rig_report
