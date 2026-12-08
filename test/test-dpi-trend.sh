#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Regression test for `zgz-dpi trend`.
#
# `history` leaves the reader to work out whether the filtering was measured
# once or keeps coming back. `trend` answers that question, and the answer is
# what justifies changing a setting at all: a filter that comes and goes is a
# bad minute on the uplink, a filter that is always there is the network. The
# boundaries between absent, intermittent and persistent are pinned here, along
# with the refusal to read an unsafe or unbounded history file.
. "$(dirname "$0")/rig.sh"
rig_setup

DPI="$RIG/lib/zgz-dpi"
HIST="$ZGZ_RUN/dpi.history"

# measurement <time> <checked> <ok> <dns> <sni> <ip> <unclear>
measurement() {
	printf '{"time":%s,"checked":%s,"ok":%s,"dns_poisoned":%s,"sni_filtered":%s,"ip_blocked":%s,"unclear":%s}\n' \
		"$1" "$2" "$3" "$4" "$5" "$6" "$7"
}

# field <json> <name>: the value, without its quotes, or empty.
field() {
	printf '%s\n' "$1" | grep -o "\"$2\":\"\{0,1\}[^,}\"]*" | sed 's/^[^:]*://; s/^"//'
}

trend() { sh "$DPI" trend 2>/dev/null; }

echo
echo "######## no history at all"
rm -f "$HIST"
out="$(trend)"
check "$(field "$out" verdict)" "unknown" "an empty history is reported as unknown"
check "$(field "$out" window)" "0" "and the window is zero"
case "$out" in
	'{"window":'*) ok "the answer is still a JSON object" ;;
	*) bad "the answer is still a JSON object" ;;
esac
check "$(field "$out" dominant)" "none" "and names no dominant cause"

echo
echo "######## a healthy history"
: > "$HIST"
i=1
while [ "$i" -le 5 ]; do
	measurement "$i" 3 3 0 0 0 0 >> "$HIST"
	i=$((i + 1))
done
out="$(trend)"
check "$(field "$out" verdict)" "absent" "nothing filtered reads as absent"
check "$(field "$out" window)" "5" "all five measurements are counted"
check "$(field "$out" measurements_with_filtering)" "0" "and none of them found filtering"
check "$(field "$out" checked)" "15" "the checked domain count is summed"
check "$(field "$out" ok)" "15" "the healthy count is summed"

echo
echo "######## filtering in every measurement"
: > "$HIST"
i=1
while [ "$i" -le 8 ]; do
	measurement "$i" 3 1 0 2 0 0 >> "$HIST"
	i=$((i + 1))
done
out="$(trend)"
check "$(field "$out" verdict)" "persistent" "a filter in every measurement is persistent"
check "$(field "$out" dominant)" "sni_filtered" "and the dominant cause is the cut hello"
check "$(field "$out" sni_filtered)" "16" "the per-cause counts are summed"
check "$(field "$out" recent_with_filtering)" "6" "the recent window counts the last six"
check "$(field "$out" recent_measurements)" "6" "and reports its own size"

echo
echo "######## filtering in a minority of measurements"
: > "$HIST"
i=1
while [ "$i" -le 5 ]; do
	measurement "$i" 3 3 0 0 0 0 >> "$HIST"
	i=$((i + 1))
done
while [ "$i" -le 8 ]; do
	measurement "$i" 3 2 0 1 0 0 >> "$HIST"
	i=$((i + 1))
done
out="$(trend)"
check "$(field "$out" verdict)" "intermittent" "three of eight is not persistent"
check "$(field "$out" measurements_with_filtering)" "3" "only the filtered measurements count"
check "$(field "$out" recent_with_filtering)" "3" "all three are inside the recent window"

echo
echo "######## three quarters is the persistent boundary"
: > "$HIST"
i=1
while [ "$i" -le 3 ]; do
	measurement "$i" 2 1 1 0 0 0 >> "$HIST"
	i=$((i + 1))
done
measurement 4 2 2 0 0 0 0 >> "$HIST"
out="$(trend)"
check "$(field "$out" verdict)" "persistent" "three of four is persistent"
check "$(field "$out" dominant)" "dns_poisoned" "the poisoned-answer cause is reported by name"

echo
echo "######## the window is bounded"
: > "$HIST"
i=1
while [ "$i" -le 30 ]; do
	measurement "$i" 1 1 0 0 0 0 >> "$HIST"
	i=$((i + 1))
done
out="$(trend)"
check "$(field "$out" window)" "24" "only the retained tail is analysed"

echo
echo "######## unreadable history lines are ignored, not trusted"
: > "$HIST"
printf 'not a measurement\n' >> "$HIST"
printf '{"time":1,"checked":3}\n' >> "$HIST"
measurement 2 3 1 0 2 0 0 >> "$HIST"
out="$(trend)"
check "$(field "$out" window)" "1" "only the well-formed line is counted"
check "$(field "$out" verdict)" "persistent" "and it still decides on real evidence"

echo
echo "######## an unsafe history path"
rm -f "$HIST"
printf '{"time":1,"checked":1,"ok":1,"dns_poisoned":0,"sni_filtered":0,"ip_blocked":0,"unclear":0}\n' > "$RIG/run/history.target"
ln -s "$RIG/run/history.target" "$HIST"
out="$(trend)"
check "$(field "$out" verdict)" "unknown" "a symlinked history is not followed"
rm -f "$HIST"
mkdir "$HIST"
out="$(trend)"
check "$(field "$out" verdict)" "unknown" "a non-regular history is not read"
rmdir "$HIST"

rig_report
