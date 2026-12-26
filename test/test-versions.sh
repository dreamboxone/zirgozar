#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
. "$(dirname "$0")/rig.sh"
rig_setup
sed -n '/^ver_key() {/,/^}/p; /^ver_newer() {/,/^}/p' "$RIG/lib/zgz-cores" > "$RIG/run/version-functions.sh"
. "$RIG/run/version-functions.sh"
ver_newer v5.7.19-r2 5.7.19-r1
check "$?" 0 'revision two updates revision one'
ver_newer v5.7.19-r1 5.7.19-r2
check "$?" 1 'revision one cannot downgrade revision two'
ver_newer v5.7.19-r2 5.7.19-r2
check "$?" 1 'an installed revision is not an update'
ver_newer v5.7.20-r1 5.7.19-r2
check "$?" 0 'the next date takes precedence over the revision'
ver_newer v5.7.18-r9 5.7.19-r1
check "$?" 1 'a higher revision of an older date is not an update'
ver_newer v26.9.9 26.3.27
check "$?" 0 'ordinary core version ordering is preserved'

for pair in 'v1.14.3-lx.23 1.14.3-lx.24-rc.1 1' 'v1.14.3-lx.24 1.14.3-lx.24-rc.1 0' 'v1.14.3-lx.24-rc.2 1.14.3-lx.24-rc.1 0' 'v1.14.3-lx.24-rc.1 1.14.3-lx.24 1' 'v1.14.3-lx.24-rc.1 1.14.3-lx.24-rc.1 1' 'v1.14.3-lx.23 1.14.3-lx.9 0' 'v1.14.4-lx.1 1.14.3-lx.24 0'; do
 set -- $pair
 ver_newer "$1" "$2"
 check "$?" "$3" "LX ordering: $1 versus $2"
done

echo '== stable application release selection'
eval "$(sed -n '/^stable_app_tag() (/,/^)/p; /^app_release_tag() (/,/^)/p' "$RIG/lib/zgz-cores")"
latest_tag() { printf '%s\n' "$FIXTURE_TAG"; }
public_release_curl() {
    case "$*" in *'releases?per_page=10'*) ;; *) return 1;; esac
    while [ "$#" -gt 1 ]; do
        if [ "$1" = -o ]; then printf '%s\n' 'fixture' > "$2"; return 0; fi
        shift
    done
    return 1
}
jsonfilter() {
    [ "$1" = -i ] && [ -s "$2" ] && [ "$3" = -e ] || return 1
    case "$4" in
        '@[0].tag_name') echo v-sstp-1.0.22-r3-matrix3;;
        '@[1].tag_name') echo v5.10.4-r1;;
        '@[2].tag_name') echo v5.10.2-r4;;
        '@[0].draft'|'@[1].draft'|'@[2].draft'|'@[0].prerelease'|'@[2].prerelease') echo false;;
        '@[1].prerelease') echo true;;
        *) return 1;;
    esac
}
FIXTURE_TAG=v5.10.5-r1
check "$(app_release_tag dreamboxone/zirgozar)" v5.10.5-r1 'numeric application latest tag is accepted'
FIXTURE_TAG=v-sstp-1.0.22-r3-matrix3
check "$(app_release_tag dreamboxone/zirgozar)" v5.10.2-r4 'component release and application prerelease are skipped'
public_release_curl() { return 1; }
check "$(app_release_tag dreamboxone/zirgozar || true)" '' 'component tag is not accepted when fallback fails'
unset -f jsonfilter public_release_curl latest_tag
sed -n '/^stable_app_tag() (/,/^)/p' "$RIG/lib/zgz-cores" > "$RIG/run/app-selector"
sed -n '/^stable_app_tag() (/,/^)/p' "$RIG_SRC/install.sh" > "$RIG/run/install-selector"
cmp -s "$RIG/run/app-selector" "$RIG/run/install-selector" && ok 'installer and updater share stable release selection' || bad 'application release selectors differ'

echo '== repository-managed core version checks'
. "$RIG/lib/zgz-common.sh"
sed -n '/^apk_progress_percent() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/luci.zirgozar" > "$RIG/run/package-progress-functions.sh"
. "$RIG/run/package-progress-functions.sh"
printf '%s\n' '160/400 download' '1/3 install' 'invalid download' > "$RIG/run/apk-progress"
check "$(apk_progress_percent "$RIG/run/apk-progress")" 40 'apk reports downloaded bytes when available'
printf '%s\n' '400/400 download' '20/100 install' >> "$RIG/run/apk-progress"
check "$(apk_progress_percent "$RIG/run/apk-progress")" 100 'apk retains the completed download through installation'
printf '%s\n' '10/100 install' > "$RIG/run/apk-progress"
check "$(apk_progress_percent "$RIG/run/apk-progress")" 10 'a cached apk package reports installation progress'
sed -n '/^pkg_latest() {/,/^}/p; /^ovpn_latest() {/,/^}/p; /^cmd_latest() (/,/^)/p' "$RIG/lib/zgz-cores" > "$RIG/run/package-version-functions.sh"
. "$RIG/run/package-version-functions.sh"
LATEST_CACHE="$RIG/run/latest"
CORE_RESULT="$RIG/run/core-result"
APP_CHECKED="$RIG/run/app-checked"
APP_MAX_AGE=3600
LATEST_MAX_AGE=43200
manager=apk
ovpn_pkg_manager() { echo "$manager"; }
ovpn_pkg() { echo openvpn-openssl; }
latest_of() { awk -F '\t' -v name="$1" '$1 == name { print $2; exit }' "$LATEST_CACHE"; }
app_latest() { :; }
for package_manager in apk opkg; do
	cat > "$RIG/bin/$package_manager" <<'PKG'
#!/bin/sh
echo "$*" >> "$ZGZ_RUN/package-calls"
case "$1" in
	update)
		[ "${ZGZ_TEST_REFRESH_FAIL:-0}" = 0 ] || { echo 'TLS error' >&2; exit 1; }
		echo 2.7.7 > "$ZGZ_RUN/feed-version" ;;
	search) echo "$3-$(cat "$ZGZ_RUN/feed-version")-r1" ;;
	list) echo "$2 - $(cat "$ZGZ_RUN/feed-version")-1" ;;
esac
PKG
	chmod +x "$RIG/bin/$package_manager"
done
for manager in apk opkg; do
	echo 2.7.6 > "$RIG/run/feed-version"
	printf 'openvpn\t2.7.6\nxray\t26.10.22\n' > "$LATEST_CACHE"
	: > "$RIG/run/package-calls"
	cmd_latest force openvpn
	check "$(latest_of openvpn)" 2.7.7 "$manager check reads the refreshed feed version"
	check "$(head -1 "$RIG/run/package-calls")" update "$manager refresh precedes version lookup"
	check "$(latest_of xray)" 26.10.22 "$manager targeted check preserves other core versions"
	: > "$RIG/run/package-calls"
	cmd_latest '' ''
	check "$(wc -l < "$RIG/run/package-calls" | tr -d ' ')" 0 "$manager background poll does not refresh repositories"
	export ZGZ_TEST_REFRESH_FAIL=1
	printf 'An unrelated tunnel warning\n' > "$ZGZ_MESSAGE"
	cmd_latest force openvpn >/dev/null 2>&1
	check "$?" 1 "$manager refresh failure is reported"
	check "$(latest_of openvpn)" '' "$manager failed refresh clears stale latest version"
	check "$(cat "$ZGZ_MESSAGE")" 'An unrelated tunnel warning' "$manager check failure does not overwrite tunnel status"
	[ -s "$RIG/run/package-check.error" ] && ok "$manager check error is scoped to the update page" || bad 'missing scoped package error'
	case "$(cat "$CORE_RESULT")" in openvpn\ check-error\ *) ok "$manager failure is available to the interface" ;; *) bad "$manager missing check error" ;; esac
	unset ZGZ_TEST_REFRESH_FAIL
	cmd_latest force openvpn
	check "$(latest_of openvpn)" 2.7.7 "$manager retry recovers the version"
	if [ ! -e "$CORE_RESULT" ]; then ok "$manager retry clears the previous error"; else bad "$manager retry leaves a stale error"; fi
	printf 'Legacy package error\n' > "$ZGZ_MESSAGE"
	printf 'openvpn error Legacy package error\n' > "$CORE_RESULT"
	cmd_latest force openvpn
	if [ ! -e "$CORE_RESULT" ] && [ ! -s "$ZGZ_MESSAGE" ]; then ok "$manager successful check clears only the matching legacy warning"; else bad 'legacy package warning survived'; fi
done
# The version check must not leak its scratch variables to a batch caller.
_only=caller-only
_manager=caller-manager
cmd_latest force openvpn
check "$_only" caller-only 'version check preserves caller selection'
check "$_manager" caller-manager 'version check preserves caller package manager'
# An unexpected package-manager discovery failure must not launch a refresh.
ovpn_pkg_manager() { return 1; }
: > "$RIG/run/package-calls"
cmd_latest force openvpn >/dev/null 2>&1
check "$?" 1 'failed package manager discovery is reported'
check "$(cat "$RIG/run/package-calls")" '' 'failed discovery does not refresh repositories'
ovpn_pkg_manager() { echo "$manager"; }
manager=opkg
: > "$RIG/run/package-calls"
pkg_lock
cmd_latest force openvpn >/dev/null 2>&1
check "$?" 1 'a manual package check fails while another transaction holds the lock'
check "$(cat "$RIG/run/package-calls")" '' 'a busy package check does not invoke opkg'
grep -q 'Another package operation is still running' "$CORE_RESULT" &&
	ok 'the update page reports a busy package manager' || bad 'missing busy package message'
pkg_unlock
XRAY_REPO=XTLS/Xray-core
LX_REPO=Leadaxe/sing-box-lx
XRAY_VERSIONS="$RIG/run/xray-versions"
LX_VERSIONS="$RIG/run/lx-versions"
xray_releases() { printf 'v26.10.29 stable\n'; }
latest_tag() { echo v26.10.29; }
tag_version() { echo "${1#v}"; }
repo_of() { echo "test/$1"; }
manager=apk
printf 'openvpn\t2.7.6\nhaproxy\t3.0\nxray\t26.10.21\n' > "$LATEST_CACHE"
export ZGZ_TEST_REFRESH_FAIL=1
cmd_latest force all-cores >/dev/null 2>&1
check "$?" 1 'all-core check preserves the package repository failure'
check "$(latest_of xray)" 26.10.29 'failed package feed does not stop independent Xray release check'
check "$(latest_of sing-box)" 26.10.29 'failed package feed does not stop independent sing-box release check'
check "$(latest_of openvpn)" '' 'all-core check does not reuse stale OpenVPN version'
check "$(latest_of haproxy)" '' 'all-core check does not reuse stale HAProxy version'
case "$(cat "$CORE_RESULT")" in openvpn\ check-error\ *) ok 'package failure remains visible after independent checks';; *) bad 'package error lost';; esac
unset ZGZ_TEST_REFRESH_FAIL
printf 'wgetFailed to send request: Operation not permitted\n' > "$RIG/run/blocked.log"
ZGZ_PACKAGE_ERROR_FILE="$RIG/run/blocked.error" pkg_failure "$RIG/run/blocked.log"
grep -q 'repository access was blocked' "$RIG/run/blocked.error" && ok 'blocked download has a precise network error' || bad 'generic blocked download error'

echo '== bulk core queue'
{
	printf '#!/bin/sh\nset -e\n'
	sed -n '/^cmd_batch() (/,/^)/p; /^tag_version() {/,/^}/p; /^ver_key() {/,/^}/p; /^ver_newer() {/,/^}/p' "$RIG/lib/zgz-cores"
	cat <<'BULK'
CORE_NAMES='xray xray-patterniha sing-box-lx geoview mihomo warp-plus aether'
CORE_RESULT="$ZGZ_RUN/core-result"
asset_for() { case "$1" in aether) echo - ;; *) echo armv7 ;; esac; }
installed_core_path() {
	case "$1" in xray|sing-box-lx|mihomo|warp-plus) printf '%s\n' "$1" ;; esac
}
core_version_cached() { echo 1.0; }
cmd_latest() {
	echo 'checked' >> "$ZGZ_RUN/batch.calls"
	printf '%s\n' 'xray v2.0' 'sing-box-lx v2.0' 'xray-patterniha v2.0' 'geoview v2.0' 'warp-plus v1.0' > "$3"
	return 1
}
case "$1" in
	batch) cmd_batch "$2" ;;
	install)
		printf 'install %s %s\n' "$2" "${ZGZ_CORE_RELEASE:-none}" >> "$ZGZ_RUN/batch.calls"
		case "$2" in xray|xray-patterniha) exit 124 ;; esac
		;;
esac
BULK
} > "$RIG/bin/batch-fixture"
chmod +x "$RIG/bin/batch-fixture"
"$RIG/bin/batch-fixture" batch install
check "$(cat "$ZGZ_RUN/batch.calls")" "$(printf 'install xray-patterniha none\ninstall geoview none')" 'install skips existing and unsupported cores and advances after timeout'
check "$(tail -1 "$ZGZ_RUN/core-batch-result")" 'install 1 1' 'install accumulates success and failure'
: > "$ZGZ_RUN/batch.calls"
"$RIG/bin/batch-fixture" batch update
check "$(cat "$ZGZ_RUN/batch.calls")" "$(printf 'checked\ninstall xray v2.0\ninstall sing-box-lx v2.0')" 'update checks first and queues only confirmed newer installed releases'
check "$(tail -1 "$ZGZ_RUN/core-batch-result")" 'update 1 2' 'update reports download and metadata failures'
[ ! -e "$ZGZ_RUN/core-batch-active" ] && ok 'completed queue releases progress state' || bad 'completed queue leaves stale progress'
rig_report
