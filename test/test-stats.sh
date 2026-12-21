#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# The traffic accounting, checked against arithmetic that can be done by hand.
#
#   sh test/test-stats.sh
#
# Nothing here needs a core or a network: the history is written directly and
# the totals are read back. What is being checked is the part that is easy to
# get wrong and impossible to notice - whether "this week" and "this month"
# mean what they say when the week crosses the end of a month.

. "$(dirname "$0")/rig.sh"

rig_setup

STATS="$RIG/lib/zgz-stats"
DB="$RIG/etc/usage.db"

# A port nothing is listening on, so that "there is no core to ask" means it.
# The rig's core is the real binary when one is available, and on a machine
# that is also running the real thing it would otherwise reach the live
# tunnel's statistics interface on the default port and read a real router's
# traffic into a test - which is how the check below came to pass for years
# while the counter parser was reading every value as zero.
rig_set api_port 45999

# A fixed date so the answer does not depend on the day this is run. The day
# numbering is done in awk from the date string, so any date will do as long
# as the test and the code agree on it - and they only agree if the code is
# right.
day_before() {
	# <days-ago> -> YYYY-MM-DD, using the same civil-date arithmetic the code
	# uses, so that a bug in it would have to be present in two places written
	# at different times to go unnoticed.
	awk -v base="$1" -v back="$2" 'BEGIN {
		y = substr(base, 1, 4) + 0; m = substr(base, 6, 2) + 0; d = substr(base, 9, 2) + 0
		if (m <= 2) y -= 1
		era = int((y >= 0 ? y : y - 399) / 400)
		yoe = y - era * 400
		doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
		doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
		z = era * 146097 + doe - 719468 - back

		z += 719468
		era = int((z >= 0 ? z : z - 146096) / 146097)
		doe = z - era * 146097
		yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
		y = yoe + era * 400
		doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
		mp = int((5 * doy + 2) / 153)
		d = doy - int((153 * mp + 2) / 5) + 1
		m = mp + (mp < 10 ? 3 : -9)
		if (m <= 2) y += 1
		printf "%04d-%02d-%02d", y, m, d
	}'
}

TODAY="$(date +%Y-%m-%d)"
MONTH="$(date +%Y-%m)"

# One megabyte down and a hundred kilobytes up, every day for forty days.
: > "$DB"
i=40
while [ "$i" -ge 1 ]; do
	d="$(day_before "$TODAY" "$i")"
	printf '%s\t102400\t1048576\t1024\t2048\n' "$d" >> "$DB"
	i=$((i - 1))
done

# ...and something in memory for today that has not reached the file yet.
printf 'day=%s\nday_proxy_up=5000\nday_proxy_down=6000\nday_direct_up=70\nday_direct_down=80\nlast_flush=0\n' \
	"$TODAY" > "$RIG/run/stats.state"

J="$(sh "$STATS" json)"

check "$(printf '%s' "$J" | sed -n 's/.*"today":{"up":\([0-9]*\).*/\1/p')" "5000" \
	"today counts what is still only in memory"

# The last seven days are today plus the six before it. Six stored days at
# 102400 up, plus today's 5000 held in memory.
check "$(printf '%s' "$J" | sed -n 's/.*"week":{"up":\([0-9]*\).*/\1/p')" \
	"$((6 * 102400 + 5000))" \
	"the last seven days cross the end of a month correctly"

# This calendar month: however many stored days fall in it, plus today.
# grep -c prints its 0 and fails as well when nothing matches - on the first
# of a month - so the failure is swallowed rather than answered with a
# second 0.
DAYS_IN_MONTH=$(cut -f1 "$DB" | grep -c "^$MONTH" || true)
check "$(printf '%s' "$J" | sed -n 's/.*"month":{"up":\([0-9]*\).*/\1/p')" \
	"$((DAYS_IN_MONTH * 102400 + 5000))" \
	"this month counts exactly the days in this calendar month"

SERIES=$(printf '%s' "$J" | grep -o '{"d":"' | wc -l | tr -d ' ')
check "$SERIES" "30" "the daily series is the last thirty days"

# A day the router was switched off must not appear, and must not shift the
# others along.
if printf '%s' "$J" | grep -q "\"d\":\"$TODAY\""; then
	ok "today is in the series"
else
	bad "today is in the series"
fi

# The counters reset whenever the core restarts, so a reading lower than the
# one before it means everything now reported is new. Getting this wrong
# either loses a session or, worse, counts a huge negative.
echo "== counter resets"
rm -f "$RIG/run/stats.state" "$DB"
printf 'day=%s\nlast_proxy_up=1000000\nlast_proxy_down=2000000\nlast_direct_up=0\nlast_direct_down=0\nday_proxy_up=1000000\nday_proxy_down=2000000\nday_direct_up=0\nday_direct_down=0\nlast_flush=%s\n' \
	"$TODAY" "$(date +%s)" > "$RIG/run/stats.state"

# There is no core to ask, so sample must fail cleanly rather than writing
# nonsense over a good running total.
# Prefer the fixture explicitly so an installed core cannot win discovery.
cat > "$RIG/core/xray" <<'FAKE'
#!/bin/sh
case "$1" in version) echo "Xray 26.0.0 (fixture)"; exit 0 ;; esac
exit 1
FAKE
chmod +x "$RIG/core/xray"
rig_set core_xray "$RIG/core/xray"
sh "$STATS" sample >/dev/null 2>&1 || true
check "$(sed -n 's/^day_proxy_up=//p' "$RIG/run/stats.state")" "1000000" \
	"a sample with no core to ask leaves the running total alone"

# Reading the core's answer, in both shapes it has been known to take. Xray
# wrote "value": "12345" and now writes "value": 12345, and a parser that knew
# only the first read every counter as zero - which is a legitimate number for
# a tunnel that has just started, so nothing anywhere said anything was wrong
# while the traffic page showed 0 B for ever.
#
# This replaces the rig's core with one that answers a fixture, so it is last:
# nothing after it can ask a real core anything.
echo "== reading the counters out of the core's answer"

RIG_ANSWER="$RIG/work/answer.json"
export RIG_ANSWER
mkdir -p "$RIG/work"

cat > "$RIG/core/xray" <<'FAKE'
#!/bin/sh
case "$1" in
	version) echo "Xray 26.0.0 (fixture)" ;;
	api)     cat "$RIG_ANSWER" ;;
esac
exit 0
FAKE
chmod +x "$RIG/core/xray"

for shape in quoted bare; do
	if [ "$shape" = "quoted" ]; then up='"4000"'; down='"5000"'; else up=4000; down=5000; fi
	cat > "$RIG_ANSWER" <<JSON
{ "stat": [
    { "name": "outbound>>>block>>>traffic>>>uplink" },
    { "name": "outbound>>>proxy>>>traffic>>>uplink", "value": $up },
    { "name": "outbound>>>proxy>>>traffic>>>downlink", "value": $down }
] }
JSON
	rm -f "$RIG/run/stats.state" "$DB"
	sh "$STATS" sample >/dev/null 2>&1 || true
	check "$(sed -n 's/^day_proxy_up=//p' "$RIG/run/stats.state")" "4000" \
		"a $shape counter value is read"
	check "$(sed -n 's/^day_proxy_down=//p' "$RIG/run/stats.state")" "5000" \
		"and so is the one beside it"
done

# A live switch keeps the previous handler's counters in the same Xray
# process. Count both exits and ignore the proxy loopback's own counters.
printf 'path=%s\nlive_outbound=1\n' "$RIG/core/xray" > "$RIG/run/core.info"
cat > "$RIG_ANSWER" <<'JSON'
{ "stat": [
    { "name": "outbound>>>proxy>>>traffic>>>uplink", "value": 1000 },
    { "name": "outbound>>>zirgozar-exit-aa>>>traffic>>>uplink", "value": 30 },
    { "name": "outbound>>>zirgozar-exit-bb>>>traffic>>>uplink", "value": 70 },
    { "name": "outbound>>>zirgozar-exit-bb>>>traffic>>>downlink", "value": 200 }
] }
JSON
rm -f "$RIG/run/stats.state" "$DB"
sh "$STATS" sample >/dev/null 2>&1 || true
check "$(sed -n 's/^day_proxy_up=//p' "$RIG/run/stats.state")" "100" "active and previous Xray exits are counted once"
check "$(sed -n 's/^day_proxy_down=//p' "$RIG/run/stats.state")" "200" "live exits also count downloads"
rm -f "$RIG/run/core.info"

# A counter the core left out entirely means nothing has gone that way yet,
# and must not pick up the number from the record after it.
cat > "$RIG_ANSWER" <<'JSON'
{ "stat": [
    { "name": "outbound>>>direct>>>traffic>>>uplink" },
    { "name": "outbound>>>proxy>>>traffic>>>uplink", "value": 7000 }
] }
JSON
rm -f "$RIG/run/stats.state" "$DB"
sh "$STATS" sample >/dev/null 2>&1 || true
check "$(sed -n 's/^day_direct_up=//p' "$RIG/run/stats.state")" "0" \
	"an omitted counter is nothing, not the value of the next one"

# The one thing the running total has to survive, and for a long time did not.
#
# The total for today lives in RAM. A router that is switched off at the wall
# loses it, and on the next boot the first sample used to start today from
# zero and then write that zero over the row already on disk - so a reboot at
# five in the afternoon threw away the whole day, and the page then showed a
# day that had apparently begun at the moment of the reboot.
#
# Driven exactly as a reboot drives it: a row on disk, no state file, and a
# core reporting what a core reports when it has just started.
echo "== the day's traffic survives the router losing power"

cat > "$RIG_ANSWER" <<'JSON'
{ "stat": [
    { "name": "outbound>>>proxy>>>traffic>>>uplink", "value": 30 },
    { "name": "outbound>>>proxy>>>traffic>>>downlink", "value": 70 }
] }
JSON

rm -f "$RIG/run/stats.state"
printf '%s\t1000\t2000\t0\t0\n' "$TODAY" > "$DB"
sh "$STATS" sample >/dev/null 2>&1 || true

check "$(sed -n 's/^day_proxy_up=//p' "$RIG/run/stats.state")" "1030" \
	"what was already recorded today is picked up again after a restart"
check "$(sed -n 's/^day_proxy_down=//p' "$RIG/run/stats.state")" "2070" \
	"and so is the other direction"

# And the write that follows must not undo it.
sh "$STATS" flush >/dev/null 2>&1 || true
check "$(awk -F'\t' -v d="$TODAY" '$1 == d { print $2 }' "$DB")" "1030" \
	"and the row on disk keeps it rather than being overwritten with the new bytes"

# Yesterday is a different row and is never touched by any of this.
YESTERDAY="$(day_before "$TODAY" 1)"
rm -f "$RIG/run/stats.state"
printf '%s\t5000\t6000\t0\t0\n' "$YESTERDAY" >> "$DB"
sh "$STATS" sample >/dev/null 2>&1 || true
sh "$STATS" flush >/dev/null 2>&1 || true
check "$(awk -F'\t' -v d="$YESTERDAY" '$1 == d { print $2 }' "$DB")" "5000" \
	"yesterday is still there afterwards"

# How often that write happens is a setting, and it is written down in
# minutes. It used to say seconds and default to an hour, which is how an
# hour of traffic came to be at risk in the first place.
echo "== the flush interval is minutes"
rm -f "$RIG/run/stats.state" "$DB"
rig_set stats_flush_minutes 1
sh "$STATS" sample >/dev/null 2>&1 || true
sh "$STATS" sample >/dev/null 2>&1 || true
if [ -s "$DB" ]; then
	ok "one minute means the first sample already writes to disk"
else
	bad "one minute means the first sample already writes to disk"
fi
rig_set stats_flush_minutes 5

echo "== counters and reports above the 32-bit integer limit"
cat > "$RIG_ANSWER" <<'JSON'
{ "stat": [
    { "name": "outbound>>>proxy>>>traffic>>>uplink", "value": 3000000001 },
    { "name": "outbound>>>proxy>>>traffic>>>downlink", "value": "5000000002" },
    { "name": "outbound>>>direct>>>traffic>>>uplink", "value": 4000000003 },
    { "name": "outbound>>>direct>>>traffic>>>downlink", "value": "6000000004" }
] }
JSON
rm -f "$RIG/run/stats.state" "$DB"
sh "$STATS" sample
for pair in proxy_up:3000000001 proxy_down:5000000002 direct_up:4000000003 direct_down:6000000004; do
	check "$(sed -n "s/^day_${pair%%:*}=//p" "$RIG/run/stats.state")" "${pair#*:}" \
		"${pair%%:*} is sampled without clipping at 2 GiB"
done
printf '%s\t9000000001\t11000000002\t13000000003\t15000000004\n' "$YESTERDAY" >> "$DB"
J="$(sh "$STATS" json)"
TODAY_TOTAL='"up":3000000001,"down":5000000002,"direct_up":4000000003,"direct_down":6000000004'
WEEK_TOTAL='"up":12000000002,"down":16000000004,"direct_up":17000000006,"direct_down":21000000008'
case "$YESTERDAY" in "$MONTH"-*) MONTH_TOTAL="$WEEK_TOTAL" ;; *) MONTH_TOTAL="$TODAY_TOTAL" ;; esac
for scope in today week month; do
	case "$scope" in today) want="$TODAY_TOTAL" ;; week) want="$WEEK_TOTAL" ;; month) want="$MONTH_TOTAL" ;; esac
	if printf '%s' "$J" | grep -Fq "\"$scope\":{$want}"; then
		ok "$scope reports all four large totals exactly"
	else
		bad "$scope reports all four large totals exactly: $J"
	fi
done
if printf '%s' "$J" | grep -Fq "{\"d\":\"$YESTERDAY\",\"up\":9000000001,\"down\":11000000002,\"dup\":13000000003,\"ddown\":15000000004}"; then
	ok "daily history reports large stored totals without clipping"
else
	bad "daily history reports large stored totals without clipping: $J"
fi

rig_report
