#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# Locks as the router log showed them going wrong: a status poll that arrived
# while another was still waiting on a dead tunnel logged "lock: acquisition
# timed out" - neither lock nor holder named - once per poll; the choosing
# lock trusted a bare pid; and a lock whose ownership could not be read was
# either removed blindly or left to wedge the router.

. "$(dirname "$0")/rig.sh"
rig_setup
export ZGZ_LOG="$RIG/run/zirgozar.log"
. "$ZGZ_LIB/zgz-common.sh"
WORK="$RIG/lock-test"
mkdir -p "$WORK"
LOCK="$ZGZ_RUN/connectivity.lock"
SVC="$ZGZ_RUN/lock"

echo "== a free lock"
: > "$ZGZ_LOG"
aether_lock_try "$LOCK"; check "$?" 0 'try takes a free lock'
[ -d "$LOCK" ] && [ -f "$LOCK/pid" ] && ok 'and writes its owner' || bad 'the owner was not recorded'
check "$(awk '{print $1}' "$LOCK/pid")" "$$" 'the owner is this process'
aether_lock_release "$LOCK"
[ ! -d "$LOCK" ] && ok 'the owner releases it' || bad 'the owner could not release its lock'
aether_lock_acquire "$SVC" 1; check "$?" 0 'acquire takes a free lock'
aether_lock_release "$SVC"
zgz_lock; check "$?" 0 'the choosing lock takes a free lock'
zgz_unlock
[ ! -d "$SVC" ] && ok 'and releases it' || bad 'the choosing lock was not released'

echo "== held by a live process: busy, and not a timeout"
sleep 60 & HOLD=$!
# The record the old choosing lock used to write: a pid and nothing else.
mkdir "$LOCK"; echo "$HOLD" > "$LOCK/pid"
: > "$ZGZ_LOG"
aether_lock_try "$LOCK"; check "$?" 2 'try reports busy for a live holder'
grep -Eq 'timed out|not acquired within' "$ZGZ_LOG" && bad 'a live holder was logged as a timeout' || ok 'a live holder is not logged as a timeout'
grep -Fq "connectivity.lock is held by process $HOLD (sleep) - a later caller stepped aside" "$ZGZ_LOG" && ok 'the first caller turned away names the lock and its holder' || bad "the busy line does not name the lock and holder: $(cat "$ZGZ_LOG")"
aether_lock_try "$LOCK"; check "$?" 2 'still busy'
check "$(wc -l < "$ZGZ_LOG")" 1 'a second caller within five minutes adds nothing to the log'
[ "$(cat "$LOCK/pid")" = "$HOLD" ] && [ -d "$LOCK" ] && ok 'the live holder lock is untouched' || bad 'a live holder lock was disturbed'
: > "$ZGZ_LOG"
aether_lock_acquire "$LOCK" 1; check "$?" 1 'acquire waits out its patience and gives up'
grep -Fq "lock: connectivity.lock is held by process $HOLD (sleep) - not acquired within 1s" "$ZGZ_LOG" && ok 'a real wait that runs out says which lock, who holds it and how long it waited' || bad "the timeout line is not named: $(cat "$ZGZ_LOG")"
check "$(wc -l < "$ZGZ_LOG")" 1 'and says it once'
mkdir "$SVC"; echo "$HOLD" > "$SVC/pid"
zgz_lock; check "$?" 1 'the choosing lock respects a live holder'
zgz_unlock
[ -d "$LOCK" ] && [ -f "$SVC/pid" ] && ok 'unlock by a caller that holds nothing removes nothing' || bad 'a lock was removed by a caller that did not hold it'
rm -rf "$SVC"
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null
rm -rf "$LOCK"

echo "== the caller: a status poll steps aside without a timeout"
rm -f "$ZGZ_RUN"/connectivity.lock.busy "$ZGZ_RUN"/exit.lock.busy
sleep 60 & HOLD=$!
mkdir "$LOCK" "$ZGZ_RUN/exit.lock"; echo "$HOLD" > "$LOCK/pid"; echo "$HOLD" > "$ZGZ_RUN/exit.lock/pid"
cat >> "$RIG/lib/zgz-common.sh" <<'EOF'
connectivity_identity() { cat "$ZGZ_RUN/identity"; }
exit_identity() { cat "$ZGZ_RUN/identity"; }
EOF
echo old > "$ZGZ_RUN/identity"
printf '#!/bin/sh\nprintf "busy-probe\\n" >> "%s/probed"\n' "$WORK" > "$RIG/bin/curl"
chmod +x "$RIG/bin/curl"
: > "$ZGZ_LOG"; : > "$WORK/probed"
sh "$RIG/lib/zgz-test" connectivity; check "$?" 0 'the poll returns cleanly'
sh "$RIG/lib/zgz-test" exit; check "$?" 0 'the exit lookup returns cleanly'
[ ! -s "$WORK/probed" ] && ok 'and neither probes behind a check already running' || bad 'a later caller probed while an earlier one held the lock'
grep -Eq 'timed out|not acquired within' "$ZGZ_LOG" && bad 'a status poll still logs a timeout' || ok 'no timeout is logged for a poll that stepped aside'
grep -Fq "connectivity.lock is held by process $HOLD" "$ZGZ_LOG" && ok 'the lock and holder are named once' || bad 'the lock is not named'
grep -Fq "exit.lock is held by process $HOLD" "$ZGZ_LOG" && ok 'each lock by its own name' || bad 'the exit lock is not named'
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null
sh "$RIG/lib/zgz-test" connectivity; check "$?" 0 'a poll after the holder died runs'
[ "$(cat "$WORK/probed")" = busy-probe ] && ok 'and probes' || bad 'the poll did not probe after the lock was recovered'
sh "$RIG/lib/zgz-test" exit; check "$?" 0 'the exit lookup runs too'
[ "$(cat "$WORK/probed")" = "busy-probe
busy-probe" ] && ok 'once each, behind their own locks' || bad 'the lookups ran the wrong number of times'
[ ! -d "$LOCK" ] && [ ! -d "$ZGZ_RUN/exit.lock" ] && ok 'both locks are free again' || bad 'a lock was leaked by a poll'
rm -f "$ZGZ_RUN"/connectivity.lock.busy "$ZGZ_RUN"/exit.lock.busy

echo "== a dead owner"
mkdir "$LOCK"; echo 999999 > "$LOCK/pid"
aether_lock_try "$LOCK"; check "$?" 0 'try recovers a lock whose holder died'
aether_lock_release "$LOCK"
mkdir "$SVC"; echo 999999 > "$SVC/pid"
zgz_lock; check "$?" 0 'the choosing lock recovers a dead owner'
[ ! -d "$SVC.reap" ] && ok 'and leaves no recovery marker behind' || bad 'a recovery marker was left behind'
zgz_unlock
[ ! -d "$SVC" ] && ok 'and releases it afterwards' || bad 'not released after a recovery'

echo "== a reused pid"
# This process exists, but it did not take the lock: the start tick differs.
mkdir "$LOCK"; echo "$$ 1" > "$LOCK/pid"
aether_lock_try "$LOCK"; check "$?" 0 'a reused pid is not mistaken for a live holder'
aether_lock_release "$LOCK"
mkdir "$SVC"; echo "$$ 1" > "$SVC/pid"
zgz_lock; check "$?" 0 'the choosing lock no longer trusts a bare pid'
zgz_unlock

echo "== a lock with no usable identity"
mkdir "$SVC"; echo not-a-pid > "$SVC/pid"
: > "$ZGZ_LOG"
zgz_lock; check "$?" 0 'the choosing lock recovers a lock with no usable owner'
grep -Fq 'lock: recovered - lock has no usable owner identity' "$ZGZ_LOG" && ok 'and the log says what was recovered' || bad "the recovery is not logged: $(cat "$ZGZ_LOG")"
[ ! -d "$SVC.reap" ] && ok 'no recovery marker is left' || bad 'a recovery marker was left behind'
zgz_unlock
[ ! -d "$SVC" ] && ok 'and it is released' || bad 'not released'
mkdir "$LOCK"; echo not-a-pid > "$LOCK/pid"
: > "$ZGZ_LOG"
aether_lock_try "$LOCK"; check "$?" 1 'a poll still refuses a lock whose ownership cannot be read'
grep -Fq 'connectivity.lock has no usable owner identity - the operation did not run' "$ZGZ_LOG" && ok 'and names it and the reason' || bad "not named: $(cat "$ZGZ_LOG")"
aether_lock_try "$LOCK"; check "$?" 1 'still refused'
check "$(wc -l < "$ZGZ_LOG")" 1 'and the refusal is not repeated within five minutes'
rm -rf "$LOCK" "$LOCK.busy"

echo "== wedged: a dead owner under an abandoned recovery marker"
mkdir "$SVC" "$SVC.reap"; echo 999999 > "$SVC/pid"; echo 999999 > "$SVC.reap/pid"
check "$(aether_lock_state "$SVC")" wedged 'reported as wedged'
: > "$ZGZ_LOG"
zgz_lock; check "$?" 0 'the choosing lock recovers a wedged lock'
grep -Fq 'lock: recovered - lock is wedged' "$ZGZ_LOG" && ok 'the recovery names the wedged state' || bad "not named: $(cat "$ZGZ_LOG")"
[ ! -d "$SVC.reap" ] && ok 'the abandoned marker is gone' || bad 'the abandoned marker is still there'
ls -d "$SVC".reap.stale.* >/dev/null 2>&1 && bad 'a quarantined marker was left behind' || ok 'the marker was not only moved aside and forgotten'
zgz_unlock
[ ! -d "$SVC" ] && ok 'and the lock is released' || bad 'not released'
# A recovery marker held by a live process is never moved, whatever lies under it.
mkdir "$SVC" "$SVC.reap"; echo 999999 > "$SVC/pid"; aether_lock_identity > "$SVC.reap/pid"
check "$(aether_lock_state "$SVC")" held 'a dead owner under a live marker reads as held'
zgz_lock; check "$?" 1 'a live recovery marker is respected'
[ -d "$SVC" ] && [ -d "$SVC.reap" ] && ok 'nothing was removed' || bad 'a live marker was removed'
aether_lock_release "$SVC.reap"; rm -rf "$SVC"
# The shared acquisition keeps its fail-closed contract; only the choosing lock recovers.
mkdir "$SVC" "$SVC.reap"; echo 999999 > "$SVC/pid"; echo 999999 > "$SVC.reap/pid"
: > "$ZGZ_LOG"
aether_lock_acquire "$SVC" 1; check "$?" 1 'the shared acquisition still fails closed on a wedged lock'
check "$(grep -c 'refusing unsafe age-based removal' "$ZGZ_LOG")" 1 'and says so once per attempt, not once per poll'
check "$(wc -l < "$ZGZ_LOG")" 2 'one refusal and one line for the wait that ran out'
grep -Fq 'lock is wedged: a dead owner under an abandoned recovery marker - refusing unsafe age-based removal' "$ZGZ_LOG" && ok 'with the state in the line' || bad "the line does not describe the state: $(cat "$ZGZ_LOG")"
rm -rf "$SVC" "$SVC.reap"

echo "== many callers at once"
rm -rf "$WORK/inside" "$WORK/wins"
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
	sh -c '. "$1/zgz-common.sh"; shift
		zgz_lock || exit 0
		echo "$$" >> "$1/wins"
		if ! mkdir "$1/inside" 2>/dev/null; then echo "$$" >> "$1/together"; fi
		sleep 0.1
		rmdir "$1/inside" 2>/dev/null
		zgz_unlock' sh "$ZGZ_LIB" "$WORK" &
done
wait
[ -s "$WORK/wins" ] && ok 'a contender reached the lock' || bad 'no contender reached the lock'
[ -e "$WORK/together" ] && bad 'two callers held the choosing lock at once' || ok 'never two callers inside at once'
[ ! -d "$SVC" ] && [ ! -d "$SVC.reap" ] && ok 'and the lock is free when they are done' || bad 'a lock or marker was left behind'
# The same, against a lock whose owner died - every contender tries to recover it.
mkdir "$SVC"; echo 999999 > "$SVC/pid"
rm -f "$WORK/wins" "$WORK/together"
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
	sh -c '. "$1/zgz-common.sh"; shift
		zgz_lock || exit 0
		echo "$$" >> "$1/wins"
		if ! mkdir "$1/inside" 2>/dev/null; then echo "$$" >> "$1/together"; fi
		sleep 0.1
		rmdir "$1/inside" 2>/dev/null
		zgz_unlock' sh "$ZGZ_LIB" "$WORK" &
done
wait
[ -e "$WORK/together" ] && bad 'two callers recovered the same dead lock at once' || ok 'a dead lock is recovered by one caller at a time'
[ ! -d "$SVC" ] && [ ! -d "$SVC.reap" ] && ok 'and it is free afterwards' || bad 'a recovered lock was left behind'

echo "== stopped on the way out"
cat > "$WORK/holder.sh" <<'EOF'
#!/bin/sh
. "${ZGZ_LIB:-/usr/libexec}/zgz-common.sh"
zgz_lock || { echo refused; exit 1; }
trap 'echo stopped; exit 1' INT TERM
trap 'zgz_unlock' EXIT
echo locked
sleep 20
EOF
sh "$WORK/holder.sh" > "$WORK/holder.out" 2>/dev/null &
HP=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do grep -q locked "$WORK/holder.out" 2>/dev/null && break; sleep 0.2; done
grep -q locked "$WORK/holder.out" && ok 'the holder took the lock' || bad 'the holder did not take the lock'
zgz_lock; check "$?" 1 'and another caller waits for it'
kill -TERM "$HP" 2>/dev/null
wait "$HP" 2>/dev/null
grep -q stopped "$WORK/holder.out" && ok 'the holder stopped on SIGTERM' || bad 'the holder did not stop on SIGTERM'
[ ! -d "$SVC" ] && ok 'and its lock went with it' || bad 'the lock outlived the process that held it'
zgz_lock; check "$?" 0 'so the next caller is not locked out'
zgz_unlock
# SIGKILL leaves nothing behind that a later caller can run; the lock stays until its owner is seen to be dead.
sh "$WORK/holder.sh" > "$WORK/holder.out" 2>/dev/null &
HP=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do grep -q locked "$WORK/holder.out" 2>/dev/null && break; sleep 0.2; done
kill -KILL "$HP" 2>/dev/null; wait "$HP" 2>/dev/null
[ -d "$SVC" ] && ok 'a killed holder leaves its lock behind' || bad 'the lock vanished on its own'
zgz_lock; check "$?" 0 'and the next caller recovers it'
zgz_unlock

echo "== the busy message names the holder"
sleep 60 & HOLD=$!
mkdir "$SVC"; aether_lock_identity > /dev/null; echo "$HOLD" > "$SVC/pid"
: > "$ZGZ_LOG"
sh "$RIG/lib/zgz-connect" >/dev/null 2>&1; check "$?" 0 'a second connect exits cleanly'
grep -Fq "already busy - leaving it to the run in progress (lock is held by process $HOLD (sleep))" "$ZGZ_LOG" && ok 'the log says who is doing the connecting' || bad "the busy line does not name the holder: $(tail -n 3 "$ZGZ_LOG")"
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null; rm -rf "$SVC"
check "$(aether_lock_describe "$ZGZ_RUN/nothing-here.lock")" 'nothing-here.lock is free' 'a lock that does not exist is described as free'
check "$(aether_lock_describe "relative")" 'lock is free' 'a name with no directory is not echoed into the log'
check "$(aether_lock_describe "$ZGZ_RUN/not a lock")" 'lock is free' 'a name with a space in it is not echoed into the log'

rig_report
