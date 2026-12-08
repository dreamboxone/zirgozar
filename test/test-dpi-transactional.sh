#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Regression test for the partial-application defect in `zgz-dpi cmd_apply`.
#
# Before the repair, cmd_apply committed `fragment=1` with its own
# `uci commit` and then applied the aggressive fragmentation profile with a
# second commit. If the second step failed, `fragment=1` was already permanent:
# the router was left half-configured and the caller had no way back.
#
# These tests drive a real UCI stand-in that persists `set`/`commit` into an
# actual configuration file, and inject a failure at every individual step. In
# every case the configuration that existed before the first write must still
# be there afterwards, and success must never be reported for a partial apply.

. "$(dirname "$0")/rig.sh"
rig_setup
DPI="$RIG/lib/zgz-dpi"

# Reuse the resolver, HTTP and ucode stand-ins from test-dpi.sh so that
# `diagnose` produces a real measurement and `dpi_json_query` can validate it.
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

# Reuse the resolver and HTTP stand-ins from test-dpi.sh so `diagnose` can
# produce a real, valid measurement instead of an empty file.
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

CONF="$RIG/conf"
mkdir -p "$CONF"

# The configuration the owner had before any apply ran. `owner_note` is an
# unrelated option: it proves a rollback does not lose other people's work.
seed_config() {
	cat > "$CONF/zirgozar" <<'SEED'
config global 'config'
	option fragment '0'
	option fragment_lengths '3-5,6-8,10-20'
	option fragment_delays '10-20'
	option fragment_maxSplit '3-6'
	option owner_note 'keep-me'
SEED
	chmod 644 "$CONF/zirgozar"
}

config_value() {
	sed -n "s/^[[:space:]]*option[[:space:]]*$1[[:space:]]*'\{0,1\}\([^']*\)'\{0,1\}[[:space:]]*$/\1/p" \
		"$CONF/zirgozar" 2>/dev/null | tail -n 1
}

# A UCI stand-in that behaves like the real thing for the operations cmd_apply
# uses: `set` stages into a delta file, `commit` writes the delta into the
# configuration file, `get` reads the committed state, `revert` drops the delta.
#
# ZGZ_TEST_FAIL_AT selects the injected failure:
#   set            the first `set` fails
#   set:KEY        the `set` for KEY fails
#   commit         the commit fails
#   get            read-back contradicts the intent (simulates a racing writer)
install_uci_stub() {
	cat > "$RIG/bin/uci" <<'STUB'
#!/bin/sh
_delta="$ZGZ_RUN/uci.delta"
_conf="${ZGZ_UCI_CONFIG_DIR:?}/zirgozar"
_fail="${ZGZ_TEST_FAIL_AT:-}"
_op=""; _key=""; _val=""; _arg=""
for _arg in "$@"; do
	case "$_arg" in
		-q) : ;;
		set|get|commit|revert|show) _op="$_arg" ;;
		zirgozar.config.*=*) _key="${_arg#zirgozar.config.}"; _val="${_key#*=}"; _key="${_key%%=*}" ;;
		zirgozar.config.*) _key="${_arg#zirgozar.config.}" ;;
		zirgozar) : ;;
	esac
done

case "$_op" in
	set)
		if [ "$_fail" = set ] || [ "$_fail" = "set:$_key" ]; then exit 1; fi
		sed -i "/^$_key=/d" "$_delta" 2>/dev/null
		printf '%s=%s\n' "$_key" "$_val" >> "$_delta"
		exit 0 ;;
	commit)
		[ "$_fail" = commit ] && exit 1
		[ -f "$_delta" ] || exit 0
		while IFS='=' read -r _k _v; do
			[ -n "$_k" ] || continue
			if [ "$_fail" = get ] && [ "$_k" = fragment_lengths ]; then
				# A racing writer changed the value under us between the commit
				# and the read-back. The engine must detect this.
				_v="raced"
			fi
			if grep -q "^[[:space:]]*option[[:space:]]*$_k[[:space:]]" "$_conf" 2>/dev/null; then
				sed -i "s|^\([[:space:]]*option[[:space:]]*$_k[[:space:]]*\).*$|\1'$_v'|" "$_conf"
			else
				printf "\toption %s '%s'\n" "$_k" "$_v" >> "$_conf"
			fi
		done < "$_delta"
		case "$_fail" in
			missing) sed -i '/option[[:space:]]*fragment_lengths[[:space:]]/d' "$_conf" ;;
			empty) sed -i "s/option[[:space:]]*fragment_lengths.*/option fragment_lengths ''/" "$_conf" ;;
		esac
		: > "$_delta"
		exit 0 ;;
	get)
		[ -f "$_conf" ] || exit 1
		_v="$(sed -n "s/^[[:space:]]*option[[:space:]]*$_key[[:space:]]*'\{0,1\}\([^']*\)'\{0,1\}[[:space:]]*$/\1/p" "$_conf" | tail -n 1)"
		[ -n "$_v" ] || exit 1
		printf '%s\n' "$_v"
		exit 0 ;;
	revert)
		[ "${ZGZ_TEST_FAIL_REVERT:-0}" = 1 ] && exit 1
		: > "$_delta" 2>/dev/null
		exit 0 ;;
esac
exit 0
STUB
	chmod +x "$RIG/bin/uci"
}

# The rig normally points cfg at its own key=value store. These tests need the
# real file-backed behaviour, so the UCI stub above is the only source of truth
# and ZGZ_UCI_CONFIG_DIR is exported for cmd_apply's backup and verification.
export ZGZ_UCI_CONFIG_DIR="$CONF"

# $4 selects the measurement: "mild" cuts one site (fragment only), "severe"
# cuts three of four (fragment AND the aggressive profile), which is the case
# that exercised the original two-commit defect.
run_case() {
	_label="$1"; _fail_at="$2"; _expect_ok="$3"; _kind="${4:-mild}"
	seed_config
	rm -f "$ZGZ_RUN/uci.delta" "$ZGZ_RUN/dpi.json"
	rm -rf "$ZGZ_RUN/dpi-apply"
	if [ "$_kind" = severe ]; then
		# shellcheck disable=SC2086
		ZGZ_TEST_FAIL_AT="$_fail_at" "$DPI" diagnose sni.example sni.example sni.example ok.example >/dev/null 2>&1
	else
		ZGZ_TEST_FAIL_AT="$_fail_at" "$DPI" diagnose sni.example >/dev/null 2>&1
	fi
	_out="$(ZGZ_TEST_FAIL_AT="$_fail_at" "$DPI" apply 2>/dev/null)"
	_rc=$?

	if [ "$_expect_ok" = ok ]; then
		case "$_out" in
			*'"ok":true'*) ok "$_label: reported success" ;;
			*) bad "$_label: expected success, got $_out" ;;
		esac
		[ "$_rc" = 0 ] && ok "$_label: exit status 0" || bad "$_label: exit status $_rc"
		[ "$(config_value fragment)" = 1 ] &&
			ok "$_label: the fragment was switched on" ||
			bad "$_label: fragment is $(config_value fragment), expected 1"
		if [ "$_kind" = severe ]; then
			[ "$(config_value fragment_lengths)" = '1-2,2-4,4-8' ] &&
				ok "$_label: the aggressive profile was applied" ||
				bad "$_label: fragment_lengths is $(config_value fragment_lengths)"
		fi
		[ ! -d "$ZGZ_RUN/dpi-apply" ] &&
			ok "$_label: no transaction directory left behind" ||
			bad "$_label: a transaction directory was left behind"
		return 0
	fi

	case "$_out" in
		*'"ok":false'*) ok "$_label: reported failure" ;;
		*) bad "$_label: a partial apply was reported as success: $_out" ;;
	esac
	[ "$_rc" = 1 ] && ok "$_label: exit status 1" || bad "$_label: exit status $_rc"

	# The heart of the regression test: the pre-apply configuration must be
	# intact, including values this apply never intended to touch.
	[ "$(config_value fragment)" = 0 ] &&
		ok "$_label: fragment was rolled back to 0" ||
		bad "$_label: fragment left at $(config_value fragment) after a failed apply"
	[ "$(config_value fragment_lengths)" = '3-5,6-8,10-20' ] &&
		ok "$_label: the fragment profile was rolled back" ||
		bad "$_label: fragment profile left at $(config_value fragment_lengths)"
	[ "$(config_value owner_note)" = keep-me ] &&
		ok "$_label: an unrelated option survived" ||
		bad "$_label: an unrelated option was lost"
	[ ! -d "$ZGZ_RUN/dpi-apply" ] &&
		ok "$_label: no transaction directory left behind" ||
		bad "$_label: a transaction directory was left behind"
}

install_uci_stub

# A successful, fully verified transaction.
run_case 'apply succeeds' '' ok

# Failure at every individual step. Each must leave the original configuration.
run_case 'first set fails'          'set'                    fail mild
run_case 'profile set fails'        'set:fragment_lengths'   fail severe
run_case 'second profile set fails' 'set:fragment_delays'    fail severe
run_case 'third profile set fails'  'set:fragment_maxSplit'  fail severe
run_case 'commit fails'             'commit'                 fail severe
run_case 'verification contradicts' 'get'                    fail severe
run_case 'verification missing key' 'missing'                fail severe
run_case 'verification empty key'   'empty'                  fail severe
run_case 'severe apply succeeds'    ''                       ok   severe

# A failed restore must leave its backup available; the next apply must not
# proceed until recovery works. Inject copy and UCI-revert failures separately.
REAL_CP="$(command -v cp)"; export REAL_CP
cat > "$RIG/bin/cp" <<'COPY'
#!/bin/sh
if [ "${ZGZ_TEST_FAIL_RESTORE:-0}" = 1 ]; then
	for arg do
		case "$arg" in
			-*) continue ;;
			*/dpi-apply/zirgozar.backup) exit 1 ;;
			*) break ;;
		esac
	done
fi
exec "$REAL_CP" "$@"
COPY
chmod +x "$RIG/bin/cp"
REAL_MV="$(command -v mv)"; export REAL_MV
cat > "$RIG/bin/mv" <<'MOVE'
#!/bin/sh
if [ "${ZGZ_TEST_FAIL_REPLACE:-0}" = 1 ]; then
	for arg do
		case "$arg" in */.zirgozar-restore.*) exit 1 ;; esac
	done
fi
exec "$REAL_MV" "$@"
MOVE
chmod +x "$RIG/bin/mv"
for fault in copy replace revert; do
	seed_config
	rm -rf "$ZGZ_RUN/dpi-apply"
	rm -f "$ZGZ_RUN/uci.delta"
	"$DPI" diagnose sni.example sni.example sni.example ok.example >/dev/null 2>&1
	ZGZ_TEST_FAIL_RESTORE=0; ZGZ_TEST_FAIL_REPLACE=0; ZGZ_TEST_FAIL_REVERT=0
	case "$fault" in
		copy) ZGZ_TEST_FAIL_RESTORE=1 ;;
		replace) ZGZ_TEST_FAIL_REPLACE=1 ;;
		revert) ZGZ_TEST_FAIL_REVERT=1 ;;
	esac
	export ZGZ_TEST_FAIL_RESTORE ZGZ_TEST_FAIL_REPLACE ZGZ_TEST_FAIL_REVERT
	ZGZ_TEST_FAIL_AT='get' "$DPI" apply >/dev/null 2>&1
	[ "$?" = 1 ] && ok "$fault rollback failure is reported" || bad "$fault rollback reported success"
	[ -s "$ZGZ_RUN/dpi-apply/zirgozar.backup" ] &&
		ok "$fault rollback failure retains backup" || bad "$fault rollback lost backup"
	"$DPI" apply >/dev/null 2>&1
	[ "$?" = 1 ] && ok "$fault failed recovery blocks new apply" || bad "$fault failed recovery was ignored"
	[ -s "$ZGZ_RUN/dpi-apply/zirgozar.backup" ] || bad "$fault recovery lost backup"
	unset ZGZ_TEST_FAIL_RESTORE ZGZ_TEST_FAIL_REPLACE ZGZ_TEST_FAIL_REVERT
	# A healthy measurement means recovery cannot be disguised by another apply.
	"$DPI" diagnose ok.example >/dev/null 2>&1
	"$DPI" apply >/dev/null 2>&1
	[ "$?" = 0 ] && [ "$(config_value fragment)" = 0 ] &&
		[ ! -d "$ZGZ_RUN/dpi-apply" ] && ok "$fault recovery succeeds on retry" || bad "$fault recovery retry failed"
done

# An interrupted apply: the transaction directory and its backup are left on
# disk, exactly as they would be after a power loss between backup and cleanup.
seed_config
rm -f "$ZGZ_RUN/uci.delta"
rm -rf "$ZGZ_RUN/dpi-apply"
mkdir -p "$ZGZ_RUN/dpi-apply"
cat > "$ZGZ_RUN/dpi-apply/zirgozar.backup" <<'BACKUP'
config global 'config'
	option fragment '0'
	option fragment_lengths '3-5,6-8,10-20'
	option fragment_delays '10-20'
	option fragment_maxSplit '3-6'
	option owner_note 'keep-me'
BACKUP
# Meanwhile the live configuration was left half-applied by the dead process.
sed -i "s/^\([[:space:]]*option[[:space:]]*fragment[[:space:]]*\).*$/\1'1'/" "$CONF/zirgozar"

ZGZ_TEST_FAIL_AT="" "$DPI" diagnose ok.example >/dev/null 2>&1
ZGZ_TEST_FAIL_AT="" "$DPI" apply >/dev/null 2>&1
[ "$(config_value fragment)" = 0 ] &&
	ok 'an interrupted apply is recovered from its backup' ||
	bad "interrupted apply left fragment at $(config_value fragment)"
[ ! -d "$ZGZ_RUN/dpi-apply" ] &&
	ok 'the recovered transaction directory is cleaned up' ||
	bad 'the recovered transaction directory was left behind'

# A second apply after recovery must still work normally: the recovery path must
# not wedge the command.
run_case 'apply works after a recovery' '' ok

# An apply with nothing to change must not write anything at all.
seed_config
rm -f "$ZGZ_RUN/uci.delta"
rm -rf "$ZGZ_RUN/dpi-apply"
ZGZ_TEST_FAIL_AT="" "$DPI" diagnose ok.example >/dev/null 2>&1
_out="$(ZGZ_TEST_FAIL_AT="" "$DPI" apply 2>/dev/null)"
case "$_out" in
	*'"changed":[]'*) ok 'a healthy measurement changes nothing' ;;
	*) bad "a healthy measurement produced $_out" ;;
esac
[ ! -f "$ZGZ_RUN/uci.delta" ] &&
	ok 'and stages no UCI change' ||
	bad 'a healthy measurement staged a change'
[ ! -d "$ZGZ_RUN/dpi-apply" ] &&
	ok 'and creates no transaction directory' ||
	bad 'a healthy measurement created a transaction directory'

# A setting that is already on must not be rewritten: needless writes wear the
# flash on a 4 GB eMMC.
seed_config
sed -i "s/^\([[:space:]]*option[[:space:]]*fragment[[:space:]]*\).*$/\1'1'/" "$CONF/zirgozar"
rm -f "$ZGZ_RUN/uci.delta"
ZGZ_TEST_FAIL_AT="" "$DPI" diagnose sni.example >/dev/null 2>&1
ZGZ_TEST_FAIL_AT="" "$DPI" apply >/dev/null 2>&1
if [ -f "$ZGZ_RUN/uci.delta" ] && grep -q '^fragment=' "$ZGZ_RUN/uci.delta"; then
	bad 'a setting that was already on was staged again'
else
	ok 'a setting that is already on is not rewritten'
fi

rig_report
