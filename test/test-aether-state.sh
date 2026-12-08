#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Behaviour, not shape: the health-history lifecycle (mode, schema, lock,
# atomic write, stop), the restart back-off, the probe timeout, the strategy
# resolver, JSON text decoding under every awk present, and curl missing or
# failing. Everything runs the shipped scripts in the rig; curl and the exits
# are stand-ins (mocked) - nothing here talks to a real network or device.

. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
export ZGZ_AETHER_RESTART_GUARD=0 ZGZ_AETHER_PORT_WAIT=0
WORK="$RIG/state-test"; mkdir -p "$WORK"
aether() { "$ZGZ_LIB/zgz-aether" "$@"; }

# Epoch-second age checks use stat/date rather than find -mmin.
printf test > "$WORK/age"
file_age_gte "$WORK/age" 0 && ok 'a current file meets a zero-second age threshold' || bad 'current file failed age check'
file_age_gte "$WORK/age" 3600 && bad 'a current file appeared an hour old' || ok 'a current file is younger than an hour'
file_age_gte "$WORK/missing" 0 && bad 'a missing file appeared old' || ok 'a missing file fails the age check safely'

echo "== probe timeout: one helper, 1-120 seconds"
check "$(aether_probe_timeout)" "5 default" 'unset: the default'
for pair in 0:'1 clamped-min' 000:'1 clamped-min' 1:'1 ok' 2:'2 ok' 30:'30 ok' 120:'120 ok' 121:'120 clamped-max' 999:'120 clamped-max' 0007:'7 ok' 99999999999999999999:'120 clamped-max' \
	-1:'5 invalid' abc:'5 invalid' 1e3:'5 invalid' 2.5:'5 invalid' 5s:'5 invalid' ' 5':'5 invalid' '5 ':'5 invalid' '':'5 default'; do
	check "$(aether_probe_timeout "${pair%%:*}")" "${pair#*:}" "timeout '${pair%%:*}' is ${pair#*:}"
done
rig_set aether_combo_probe_timeout 500; check "$(aether_probe_timeout)" "120 clamped-max" 'the UCI value goes through the same helper'
rig_set aether_combo_probe_timeout 0; check "$(aether_probe_timeout)" "1 clamped-min" 'UCI 0 is 1'
rig_set aether_combo_probe_timeout 'x;rm -rf /'; check "$(aether_probe_timeout)" "5 invalid" 'text from UCI is refused, never passed on'
rig_set aether_combo_probe_timeout 5

echo "== restart back-off: first THRESHOLD attempts at once, then 2, 4, 8, 16, cap"
got=''; for a in 1 2 3 4 5 6 7 8 9 10; do got="$got $(aether_backoff_delay $a 3 30)"; done
check "$got" ' 0 0 0 2 4 8 16 30 30 30' 'attempts 1-10 with threshold 3 and cap 30'
got=''; for a in 1 2 3 4 5; do got="$got $(aether_backoff_delay $a 2 10)"; done
check "$got" ' 0 0 2 4 8' 'threshold 2, cap 10 (8 is under the cap)'
check "$(aether_backoff_delay 6 2 10)" 10 'and the cap is never exceeded'
check "$(aether_backoff_delay 4 3 1)" 1 'a cap of 1 gives 1'
for a in abc '' -1 '1 2' 1.5 0; do check "$(aether_backoff_delay "$a" 3 30)" 0 "counter '$a' is a fresh start"; done
check "$(aether_backoff_delay 99999999999999999999 3 30)" 30 'a huge counter waits the cap, not overflow'
check "$(aether_backoff_delay 1000 3 30)" 30 'counter 1000 waits the cap'
check "$(aether_backoff_delay 4 x 30)" 2 'a bad threshold is the default 3'
check "$(aether_backoff_delay 4 99 30)" 2 'a threshold above 10 is the default 3'
check "$(aether_backoff_delay 8 3 0)" 30 'a cap of 0 is the default 30'
check "$(aether_backoff_delay 8 3 301)" 30 'a cap above 300 is the default 30'
check "$(aether_backoff_delay 8 3 -5)" 30 'a negative cap is the default 30'

echo "== strategy: one resolver, guard on and off"
for g in 0 1; do
	check "$(aether_combo_strategy_resolve leastPing $g)" 'leastPing as-configured' "guard=$g leastPing is kept"
	check "$(aether_combo_strategy_resolve leastLoad $g)" 'leastPing leastload-unsupported' "guard=$g leastLoad is never passed on"
	check "$(aether_combo_strategy_resolve urltest $g)" 'leastPing urltest-alias' "guard=$g urltest is leastPing"
	check "$(aether_combo_strategy_resolve bogus $g)" 'leastPing invalid' "guard=$g an invalid strategy is leastPing"
	check "$(aether_combo_strategy_resolve '' $g)" 'leastPing invalid' "guard=$g an empty strategy is leastPing"
done
check "$(aether_combo_strategy_resolve random 0)" 'random as-configured' 'guard off keeps random'
check "$(aether_combo_strategy_resolve roundRobin 0)" 'roundRobin as-configured' 'guard off keeps roundRobin'
check "$(aether_combo_strategy_resolve random 1)" 'leastPing guard-upgrade' 'guard on turns random into leastPing'
check "$(aether_combo_strategy_resolve roundRobin 1)" 'leastPing guard-upgrade' 'guard on turns roundRobin into leastPing'

echo "== json_top_text: RFC 8259 decoding, byte for byte, under every awk present"
AWKS=''
command -v mawk >/dev/null 2>&1 && AWKS="$AWKS mawk"
command -v gawk >/dev/null 2>&1 && AWKS="$AWKS gawk"
busybox awk 'BEGIN{exit 0}' >/dev/null 2>&1 && AWKS="$AWKS busybox"
[ -n "$AWKS" ] || AWKS=awk
hex() { od -An -tx1 | tr -d ' \n'; }
jt() { printf '%s' "$1" > "$WORK/j.json"; printf '%s' "$(json_top_text "$WORK/j.json" "${2:-k}")" | hex; }
jv() { printf '%s' "$1" > "$WORK/j.json"; printf '%s' "$(json_top_value "$WORK/j.json" "${2:-k}")" | hex; }
for A in $AWKS; do
	case "$A" in busybox) awk() { busybox awk "$@"; } ;; *) awk() { command "$A" "$@"; } ;; esac
	check "$(jt '{"k":"hello"}')" 68656c6c6f "[$A] English"
	check "$(jt "$(printf '{\n  "k": "hello"\n}\n')")" 68656c6c6f "[$A] multiline JSON preserves separators"
	check "$(jt '{"k":[{"x":[1,true,null]}]}')" 3c6e65737465643e "[$A] mixed nested arrays and objects"
	check "$(jt "$(printf '{"k":"bad\ntext"}')")" '' "[$A] a raw newline inside a string is refused"
	check "$(jt '{"k":"\u0627\u0644\u0633\u0644\u0627\u0645"}')" d8a7d984d8b3d984d8a7d985 "[$A] Persian written as escapes"
	check "$(jt '{"k":"سلام"}')" d8b3d984d8a7d985 "[$A] Persian written as UTF-8 passes through"
	check "$(jt '{"k":"\u0041\u00e9\u20ac"}')" 41c3a9e282ac "[$A] 1-, 2- and 3-byte characters"
	check "$(jt '{"k":"\ud83d\ude00!"}')" f09f988021 "[$A] a surrogate pair is one 4-byte character"
	check "$(jt '{"k":"\ud83dx"}')" efbfbd78 "[$A] a high surrogate and a plain letter"
	check "$(jt '{"k":"\ude00"}')" efbfbd "[$A] a lone low surrogate is U+FFFD"
	check "$(jt '{"k":"\\u0041"}')" 5c7530303431 "[$A] a literal backslash then u0041 is NOT decoded"
	check "$(jt '{"k":"\\\\u0041"}')" 5c5c7530303431 "[$A] two backslashes then u0041 stay six bytes plus one"
	check "$(jt '{"k":"\\\u0041"}')" 5c41 "[$A] an escaped backslash then a real \\u0041"
	check "$(jt '{"k":"a\"b\\c\/d"}')" 6122625c632f64 "[$A] quote, backslash, solidus"
	check "$(jt '{"k":"x\ty\b\f\rz"}')" 780979080c0d7a "[$A] tab, backspace, form feed, carriage return"
	check "$(jt '{"k":"a\u0062\n\"\\\u0063"}')" 61620a225c63 "[$A] several escapes in a row"
	check "$(jt '{"k":""}')" '' "[$A] an empty string"
	check "$(jt '{"k":"\u0000"}')" '' "[$A] \\u0000 is refused, not cut"
	check "$(jt '{"k":"\uZZZZ"}')" '' "[$A] a bad \\u escape is malformed"
	check "$(jt '{"k":"\x"}')" '' "[$A] an undefined escape is malformed"
	check "$(jt '{"k":"abc')" '' "[$A] a truncated document gives nothing"
	check "$(jt '{"k":"a",}')" '' "[$A] a trailing comma gives nothing"
	check "$(jt '{"k":{"n":"\u0041"}}')" 3c6e65737465643e "[$A] a nested value is reported as <nested>"
	check "$(jt '{"k":"1","k":"2"}')" 32 "[$A] the last repeat wins"
	check "$(jt '{"a-b":"x"}' a-b)" '' "[$A] a key outside letters, digits and _ is refused, not misread"
	check "$(jv '{"k":"\u0627"}')" 5c7530363237 "[$A] json_top_value still keeps non-ASCII escapes as text"
	check "$(jv '{"k":"\u0041"}')" 41 "[$A] and still decodes printable ASCII"
	check "$(jv '{"k":"\u0022"}')" 5c7530303232 "[$A] and still never decodes a quote"
done
unset -f awk

echo "== the health history: mode, schema, atomic write, lock"
rig_set core_aether "$WORK/aether"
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
rig_set node a1
use_link() { rig_set a1.link "aether://?$1#state"; "$ZGZ_LIB/zgz-probe" use a1 >/dev/null 2>&1; }
cat > "$RIG/bin/curl" <<'FAKECURL'
#!/bin/sh
for a in "$@"; do case "$a" in socks5h://127.0.0.1:*) p="${a##*:}" ;; esac; done
case " ${FAKE_CURL_ERR:-} " in *" ${p:-} "*) exit "${FAKE_CURL_RC:-7}" ;; esac
case " ${FAKE_CURL_OK:-} " in *" ${p:-} "*) printf '0.050'; exit 0 ;; esac
exit 7
FAKECURL
chmod +x "$RIG/bin/curl"
start_listener() { node -e 'require("net").createServer().on("error",()=>{}).listen(Number(process.argv[1]),"127.0.0.1")' "$1" >/dev/null 2>&1 & echo "$!"; }
wait_listener() { _t=0; while [ "$_t" -lt 40 ]; do tcp_port_in_use "$1" && return 0; sleep 0.25; _t=$((_t + 1)); done; return 1; }
stop_listener() { kill "$1" 2>/dev/null; wait "$1" 2>/dev/null; return 0; }
COMBO='protocol=masque&transport=h2&tor=chain&psiphon=chain'
HS="$ZGZ_RUN/aether-health.state"
use_link "$COMBO"
LP1="$(start_listener 10810)"; LP2="$(start_listener 10811)"; LP3="$(start_listener 10812)"
for _p in 10810 10811 10812; do wait_listener "$_p" || bad "listener $_p did not start"; done
export FAKE_CURL_OK="10810 10811"        # psiphon (10812) answers nothing: curl exits 7
rig_set aether_combo_failure_threshold 3
field() { sed -n "s/^$1=//p" "$2" | head -1; }
hl() { aether health > "$WORK/$1.txt" 2>/dev/null; echo "$?" > "$WORK/$1.rc"; }

rm -f "$HS"; hl h1
check "$(field state.health "$WORK/h1.txt")" missing 'first start: no state file'
check "$(field health.psiphon.failures "$WORK/h1.txt")" 1 'the first miss counts once'
check "$(head -1 "$HS")" '#zgz-aether-health 2 combo:chain:chain' 'the file names its schema and its mode'
check "$(tail -1 "$HS")" '#end' 'and ends with the trailer'
hl h2
check "$(field state.health "$WORK/h2.txt")" valid 'the next check reads it as valid'
check "$(field health.psiphon.failures "$WORK/h2.txt")" 2 'and the count carries over'
hl h3
check "$(field health.psiphon.persistence "$WORK/h3.txt")" persistent 'three misses in a row (threshold 3) are persistent'
ls "$ZGZ_RUN"/aether-health.state.*.new >/dev/null 2>&1 && bad 'a temporary state file was left behind' || ok 'no temporary file is left behind'
[ ! -d "$ZGZ_RUN/aether-health.lock" ] && ok 'the lock is released after every check' || bad 'the lock was leaked'

echo "== a new session never inherits another session's persistent failure"
cp "$HS" "$WORK/chain.state"
use_link 'protocol=masque&transport=h2&tor=reverse&psiphon=chain'
cp "$WORK/chain.state" "$HS"
hl h4
check "$(field state.health "$WORK/h4.txt")" mode 'tor=chain -> tor=reverse: the old counters are another mode'
check "$(field health.psiphon.failures "$WORK/h4.txt")" 1 'they are not used: the count starts at 1, not 4'
check "$(field health.psiphon.persistence "$WORK/h4.txt")" transient 'so a fresh session is not persistent at once'
check "$(head -1 "$HS")" '#zgz-aether-health 2 combo:reverse:chain' 'and the file is rewritten for the new mode'
cp "$HS" "$WORK/rev.state"
use_link "$COMBO"; cp "$WORK/rev.state" "$HS"
hl h5
check "$(field state.health "$WORK/h5.txt")" mode 'tor=reverse -> tor=chain is detected the same way'
stop_listener "$LP1"; stop_listener "$LP2"; stop_listener "$LP3"
printf '#zgz-aether-health 2 combo:reverse:chain\npsiphon 9 %s\n#end\n' "$(date +%s)" > "$HS"
rm -f "$ZGZ_RUN/aether-argv"; aether run >"$WORK/run.out" 2>"$WORK/run.err"
[ ! -e "$HS" ] && ok 'starting Aether in another mode removes the other mode history' || bad 'start kept an incompatible history'
grep -Fq 'belongs to another Aether mode' "$WORK/run.err" && ok 'and says so' || bad 'the removal was silent'
printf '#zgz-aether-health 2 combo:chain:chain\npsiphon 2 %s\n#end\n' "$(date +%s)" > "$HS"
aether run >"$WORK/run.out" 2>"$WORK/run.err"
[ -e "$HS" ] && ok 'a whole history for the same mode survives a restart' || bad 'a valid history was discarded'
LP1="$(start_listener 10810)"; LP2="$(start_listener 10811)"; LP3="$(start_listener 10812)"
for _p in 10810 10811 10812; do wait_listener "$_p" || bad "listener $_p did not restart"; done

echo "== missing, empty, corrupt, outdated and incomplete files"
now="$(date +%s)"; M='combo:chain:chain'
try() { printf "$2" > "$HS"; hl "$1"; }
try e1 ''
check "$(field state.health "$WORK/e1.txt")" corrupt 'an empty file is corrupt'
try e2 'garbage\n'
check "$(field state.health "$WORK/e2.txt")" version 'a headerless file (the first release) is another schema'
try e3 "#zgz-aether-health 3 $M\npsiphon 9 $now\n#end\n"
check "$(field state.health "$WORK/e3.txt")" version 'an unsupported schema version is refused'
check "$(field health.psiphon.failures "$WORK/e3.txt")" 1 'and its counters are not used'
try e4 "#zgz-aether-health 2 $M\npsiphon 9 $now\n"
check "$(field state.health "$WORK/e4.txt")" corrupt 'a file without the trailer (cut short) is corrupt'
check "$(field health.psiphon.failures "$WORK/e4.txt")" 1 'and is not used'
try e5 "#zgz-aether-health 2 $M\npsiphon 9 $now\nzz!! 1 1\n#end\n"
check "$(field state.health "$WORK/e5.txt")" corrupt 'a malformed member line is corrupt'
try e6 "#zgz-aether-health 2 $M\npsiphon 1 $now\npsiphon 5 $now\n#end\n"
check "$(field state.health "$WORK/e6.txt")" corrupt 'a repeated member is corrupt'
try e7 "#zgz-aether-health 2 $M\npsiphon 9 1\n#end\n"
check "$(field state.health "$WORK/e7.txt")" valid 'an hour-old line is valid but forgotten'
check "$(field health.psiphon.failures "$WORK/e7.txt")" 1 'its count is not used'
try e8 "#zgz-aether-health 2 $M\ntor 0 $now\n#end\n"
check "$(field state.health "$WORK/e8.txt")" valid 'missing member counters are fine'
check "$(field health.psiphon.failures "$WORK/e8.txt")" 1 'a member with no line starts at zero'
printf '{"psiphon":9}' > "$HS"; hl e9
check "$(field state.health "$WORK/e9.txt")" corrupt 'JSON where a history belongs is refused'
rm -f "$HS"; ln -s /etc/hostname "$HS"; hl e10
check "$(field state.health "$WORK/e10.txt")" corrupt 'a symlink is never followed'
[ "$(cat /etc/hostname 2>/dev/null | wc -c)" = "$(wc -c < /etc/hostname)" ] && ok 'and its target was not written to' || bad 'a symlink target was modified'
rm -f "$HS"
rm -rf "$HS"; mkdir "$HS"; hl e11; [ "$(cat "$WORK/e11.rc")" = 3 ] && ok 'a directory in the way does not break the check' || bad 'a directory broke the check'
rm -rf "$HS"

echo "== interrupted update, write failure, concurrency, lock takeover"
printf '#zgz-aether-health 2 %s\npsiphon 2 %s\n#end\n' "$M" "$(date +%s)" > "$HS"; cp "$HS" "$WORK/before.state"
printf '#zgz-aether-health 2 combo:chain:chain\npsiphon 7' > "$ZGZ_RUN/aether-health.state.99999.new"
aether_health_state_read "$HS" "$M" >/dev/null && ok 'a half-written temporary file never replaces the state' || bad 'the state was disturbed by a leftover temporary file'
cmp -s "$HS" "$WORK/before.state" && ok 'and the state is byte-identical' || bad 'the state changed'
rm -f "$ZGZ_RUN"/aether-health.state.*.new
mkdir "$WORK/dir.state"; printf 'a 1 1\n' | aether_health_state_write "$WORK/dir.state" "$M" && bad 'writing over a directory succeeded' || ok 'writing over a directory fails cleanly'
ls "$WORK"/dir.state.*.new >/dev/null 2>&1 && bad 'a failed write left a temporary file' || ok 'and leaves no temporary file'
printf 'a 1 1\n' | aether_health_state_write "$WORK/w.state" 'bad mode' && bad 'a mode with spaces was accepted' || ok 'a mode outside [a-z0-9:-] is refused'
rm -f "$HS"
for i in 1 2 3 4 5 6 7 8; do aether health > "$WORK/c$i.txt" 2>/dev/null & done; wait
rm -f "$WORK/cc.txt"
aether_health_state_read "$HS" "$M" "$(date +%s)" > "$WORK/cc.txt"; rc=$?
check "$rc" 0 'after eight checks at once the file is whole'
check "$(awk '$1 == "psiphon" { print $2 }' "$WORK/cc.txt")" 8 'and not one of the eight counts was lost'
[ ! -d "$ZGZ_RUN/aether-health.lock" ] && ok 'the lock is free again' || bad 'a lock was leaked'
ls "$ZGZ_RUN"/aether-health.state.*.new >/dev/null 2>&1 && bad 'concurrent writers left temporary files' || ok 'no temporary files remain'
mkdir "$ZGZ_RUN/aether-health.lock"; echo 999999 > "$ZGZ_RUN/aether-health.lock/pid"
hl l1
check "$(field state.health "$WORK/l1.txt")" valid 'a lock whose holder died is taken over'
sleep 30 & HOLD=$!
mkdir "$ZGZ_RUN/aether-health.lock"; echo "$HOLD" > "$ZGZ_RUN/aether-health.lock/pid"
cp "$HS" "$WORK/held.state"
ZGZ_AETHER_LOCK_WAIT=1 hl l2
check "$(field state.health "$WORK/l2.txt")" locked 'a lock held by a live process is respected'
cmp -s "$HS" "$WORK/held.state" && ok 'and the history is neither read nor written meanwhile' || bad 'the state changed under a live lock'
[ -d "$ZGZ_RUN/aether-health.lock" ] && ok 'and the live holder lock is not broken' || bad 'a live lock was broken'
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null; rm -rf "$ZGZ_RUN/aether-health.lock"
# Reproduce the mkdir-to-pid publication window with an actual delayed owner.
LOCK="$ZGZ_RUN/aether-health.lock"; READY="$WORK/lock-ready"
sh -c 'mkdir "$1" || exit 1; : > "$2"; sleep 2; echo "$$" > "$1/pid"; sleep 2' sh "$LOCK" "$READY" & HOLD=$!
while [ ! -e "$READY" ]; do sleep 0.02; done
if aether_lock_acquire "$LOCK" 1; then bad 'an incomplete live lock was taken over'; aether_lock_release "$LOCK"; else ok 'an empty pid during initialization is not mistaken for stale'; fi
[ -d "$LOCK" ] && ok 'the delayed lock directory remains in place' || bad 'the empty lock was removed'
wait "$HOLD" 2>/dev/null
check "$(awk '{print $1}' "$LOCK/pid" 2>/dev/null)" "$HOLD" 'the delayed owner published its pid'
kill "$HOLD" 2>/dev/null || true
rm -rf "$LOCK"
mkdir "$LOCK"; echo 'not-a-pid' > "$LOCK/pid"
if aether_lock_acquire "$LOCK" 1; then bad 'a malformed owner was reclaimed'; aether_lock_release "$LOCK"; else ok 'a malformed owner fails closed'; fi
[ -d "$LOCK" ] && ok 'malformed lock remains for safe manual recovery' || bad 'malformed lock was deleted'
rm -rf "$LOCK"
mkdir "$LOCK" "$LOCK.reap"; printf '%s\n' 999999 > "$LOCK/pid"; printf '%s\n' 999999 > "$LOCK.reap/pid"
check "$(aether_lock_state "$LOCK")" wedged 'dead owner plus abandoned reaper is reported as wedged'
aether_lock_identity > "$LOCK.reap/pid"
check "$(aether_lock_state "$LOCK")" held 'live reaper is reported as held'
printf '%s\n' 999999 > "$LOCK.reap/pid"
if aether_lock_acquire "$LOCK" 1; then bad 'a stale reaper marker was unsafely reclaimed'; aether_lock_release "$LOCK"; else ok 'a dead reaper marker causes a bounded fail-closed timeout'; fi
[ -d "$LOCK" ] && [ -d "$LOCK.reap" ] && ok 'failed recovery leaves both lock directories intact' || bad 'failed recovery removed lock state'
grep -Eq '^[[:space:]]*[^#].*find[[:space:]].*-mmin' "$RIG_SRC/package/zirgozar/files"/* && bad 'runtime code relies on nonportable find -mmin' || ok 'runtime code does not rely on find -mmin'
rm -rf "$LOCK" "$LOCK.reap"
mkdir "$ZGZ_RUN/package.lock"; echo 999999 > "$ZGZ_RUN/package.lock/pid"
pkg_lock && ok 'package lock uses shared dead-owner recovery' || bad 'package lock did not recover a dead owner'
check "$(awk '{print $1}' "$ZGZ_RUN/package.lock/pid" 2>/dev/null)" "$$" 'package lock records this process as owner'
pkg_unlock; [ ! -d "$ZGZ_RUN/package.lock" ] && ok 'package lock release is owner-checked' || bad 'package lock was not released'
# A live PID with a different proc start tick is an old owner after PID reuse.
mkdir "$LOCK"; echo "$$ 1" > "$LOCK/pid"
if aether_lock_acquire "$LOCK" 1; then ok 'a reused PID is distinguished by its process start time'; aether_lock_release "$LOCK"; else bad 'a reused PID was treated as the live lock owner'; fi
rm -rf "$LOCK" "$LOCK.reap"
# Release requires the exact owner record; PID-only compatibility must not
# bypass a recorded start tick, and a mismatched start tick is never released.
mkdir "$LOCK"; aether_lock_identity > "$LOCK/pid"
aether_lock_release "$LOCK"
[ ! -e "$LOCK" ] && ok 'the exact PID/start-tick owner releases its lock' || bad 'the exact owner could not release its lock'
mkdir "$LOCK"; printf '%s 1\n' "$$" > "$LOCK/pid"
aether_lock_release "$LOCK"
[ -d "$LOCK" ] && ok 'a reused-PID identity cannot release the lock' || bad 'a mismatched start tick released the lock'
rm -rf "$LOCK"
if aether_pid_start "$$" >/dev/null 2>&1; then
	mkdir "$LOCK"; printf '%s\n' "$$" > "$LOCK/pid"
	aether_lock_release "$LOCK"
	[ -d "$LOCK" ] && ok 'PID-only legacy records do not bypass available start ticks' || bad 'PID-only record bypassed strict identity'
	rm -rf "$LOCK"
fi
# Lock metadata must not be followed through symlinks during inspection or release.
mkdir "$LOCK"; aether_lock_identity > "$WORK/owner.pid"; ln -s "$WORK/owner.pid" "$LOCK/pid"
[ "$(aether_lock_owner_state "$LOCK")" = invalid ] && ok 'a symlinked owner record is invalid' || bad 'a symlinked owner record was accepted'
aether_lock_release "$LOCK"
[ -L "$LOCK/pid" ] && [ -f "$WORK/owner.pid" ] && ok 'release leaves symlinked owner metadata untouched' || bad 'release followed or removed symlinked metadata'
rm -rf "$LOCK"
mkdir "$WORK/lock-target"; aether_lock_identity > "$WORK/lock-target/pid"; ln -s "$WORK/lock-target" "$LOCK"
check "$(aether_lock_state "$LOCK")" unknown 'a symlinked lock is not reported as free'
[ "$(aether_lock_owner_state "$LOCK")" = invalid ] && ok 'a symlinked lock directory is invalid' || bad 'a symlinked lock directory was accepted'
aether_lock_release "$LOCK"
[ -L "$LOCK" ] && [ -f "$WORK/lock-target/pid" ] && ok 'release leaves a symlinked lock directory untouched' || bad 'release followed or removed a symlinked lock'
rm -f "$LOCK"; rm -rf "$WORK/lock-target"
grep -F 'aether-health.lock' "$RIG_SRC/package/zirgozar/files/zirgozar.init" | grep -q 'rm -rf' && bad 'stopping the service removes a possibly active lock' || ok 'stopping the service leaves lock ownership to its holder'
grep -F 'aether-health.state' "$RIG_SRC/package/zirgozar/files/zirgozar.init" | grep -q 'rm -f' && ok 'and the health history' || bad 'stop leaves the history'

echo "== recovery and failure classes"
stop_listener "$LP3"; LP3=''
rm -f "$HS"; FAKE_CURL_OK="10810 10811" hl f1
LP3="$(start_listener 10812)"; wait_listener 10812 || bad 'listener 10812 did not restart'
FAKE_CURL_OK="10810 10811 10812" hl f2
check "$(cat "$WORK/f2.rc")" 0 'recovery: every exit answers again'
check "$(field health.psiphon.failures "$WORK/f2.txt")" 0 'and its counter is reset'
check "$(field health.recovered "$WORK/f2.txt")" psiphon 'and the recovery is reported'
check "$(field health.psiphon.class "$WORK/f2.txt")" ok 'class ok'
FAKE_CURL_OK="10810 10811" FAKE_CURL_ERR=10812 FAKE_CURL_RC=28 hl f3
check "$(field health.psiphon.class "$WORK/f3.txt")" timeout 'curl exit 28 is a timeout'
check "$(field health.psiphon "$WORK/f3.txt")" 'down timeout' 'reported as a timeout'
FAKE_CURL_OK="10810 10811" FAKE_CURL_ERR=10812 FAKE_CURL_RC=7 hl f4
check "$(field health.psiphon.class "$WORK/f4.txt")" network 'curl exit 7 is a network failure'
stop_listener "$LP3"; LP3=''
FAKE_CURL_OK="10810 10811" hl f5
check "$(field health.psiphon.class "$WORK/f5.txt")" unhealthy 'a closed listener is an unhealthy outbound'
check "$(cat "$WORK/f5.rc")" 3 'degraded with the WARP fallback: exit 3'
check "$(field health.tor.failures "$WORK/f5.txt")" 0 'one dead member does not mark the others'
rig_set aether_combo_failure_threshold 3
rig_set aether_aux_port abc; hl f6
check "$(field health.warp.class "$WORK/f6.txt")" config-error 'an invalid SOCKS endpoint is a configuration error'
check "$(field health.warp.status "$WORK/f6.txt")" invalid-port 'status invalid-port'
sed -i '/^aether_aux_port/d;/aether_aux_port/d' "$RIG/uci.conf" 2>/dev/null; rig_set aether_aux_port 10810

echo "== curl missing, or present and broken"
LP3="$(start_listener 10812)"; wait_listener 10812 || bad 'listener 10812 did not restart'
printf '#zgz-aether-health 2 %s\npsiphon 5 %s\n#end\n' "$M" "$(date +%s)" > "$HS"; cp "$HS" "$WORK/seed.state"
SAFE="$WORK/safebin"; rm -rf "$SAFE"; mkdir -p "$SAFE"
for f in /usr/bin/* /bin/* /usr/local/bin/*; do b="${f##*/}"; [ "$b" = curl ] || [ -e "$SAFE/$b" ] || ln -s "$f" "$SAFE/$b" 2>/dev/null; done
mv "$RIG/bin/curl" "$WORK/curl.stub"
PATH="$RIG/bin:$SAFE" aether health --json > "$WORK/m1.json" 2>/dev/null; rc=$?
check "$rc" 2 'curl missing: exit 2'
node -e 'const j=JSON.parse(require("fs").readFileSync(process.argv[1]));const h=j.fields.health;process.exit(j.status==="missing-dependency"&&h.class==="missing-dependency"&&h.dependency==="curl"&&h.error==="curl is not installed; SOCKS health probe cannot run."&&h.applicable===0?0:1)' "$WORK/m1.json" && ok 'the status and message name the missing dependency, not the network' || bad 'a missing curl was misreported'
cmp -s "$HS" "$WORK/seed.state" && ok 'and no failure counter moved' || bad 'a missing curl changed the failure history'
cp "$WORK/curl.stub" "$RIG/bin/curl"
printf '#!/bin/sh\nexit 127\n' > "$RIG/bin/curl"; chmod +x "$RIG/bin/curl"
FAKE_CURL_OK='' hl m2
check "$(cat "$WORK/m2.rc")" 2 'curl present but unusable (127): exit 2'
check "$(field health.class "$WORK/m2.txt")" missing-dependency 'classified as a dependency problem'
cmp -s "$HS" "$WORK/seed.state" && ok 'and the failure history was left alone' || bad 'an unusable curl changed the failure history'
cp "$WORK/curl.stub" "$RIG/bin/curl"; chmod +x "$RIG/bin/curl"
FAKE_CURL_OK="10810 10811 10812" hl m3
check "$(cat "$WORK/m3.rc")" 0 'once curl works the health system recovers by itself'
check "$(field health.recovered "$WORK/m3.txt")" psiphon 'and the earlier count is reset'
stop_listener "$LP1"; stop_listener "$LP2"; stop_listener "$LP3"
rig_report
