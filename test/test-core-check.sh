#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
printf 'MemTotal: 372284 kB\n' > "$RIG/meminfo"
check "$(core_memory_limit routing "$RIG/meminfo")" 60MiB 'a 363 MiB router gets a 60 MiB routing runtime target'
check "$(core_memory_limit server "$RIG/meminfo")" 45MiB 'a 363 MiB router gets a separate 45 MiB WireGuard runtime target'
printf 'MemTotal: 524288 kB\n' > "$RIG/meminfo"
check "$(core_memory_limit routing "$RIG/meminfo")" 64MiB 'routing memory budget has an upper bound on small devices'
check "$(core_memory_limit server "$RIG/meminfo")" 48MiB 'WireGuard memory budget has an upper bound on small devices'
printf 'MemTotal: 131072 kB\n' > "$RIG/meminfo"
check "$(core_memory_limit routing "$RIG/meminfo")" 32MiB 'routing memory budget keeps its minimum'
check "$(core_memory_limit server "$RIG/meminfo")" 24MiB 'WireGuard memory budget keeps its minimum'
printf 'MemTotal: 1048576 kB\n' > "$RIG/meminfo"
check "$(core_memory_limit routing "$RIG/meminfo")" '' 'larger routers use the core default'
printf 'MemTotal: unknown kB\n' > "$RIG/meminfo"
check "$(core_memory_limit server "$RIG/meminfo")" '' 'an unavailable RAM total leaves the core default'
(
	core_version_cached() { printf '%s\n' "${1##*/}"; }
	for version in 1.14.12-lx.64 1.14.12 1.14.12-lx.65 1.15.0-lx.1-rc.18 1.15.0-beta.7; do
		touch "$RIG/core/$version"; chmod +x "$RIG/core/$version"
	done
	for version in 1.14.12-lx.65 1.15.0-lx.1-rc.18 1.15.0-beta.7; do
		sb_certpin "$RIG/core/$version" || exit 1
	done
	for version in 1.14.12-lx.64 1.14.12; do
		if sb_certpin "$RIG/core/$version"; then exit 1; fi
	done
	sb_new_masque "$RIG/core/1.15.0-lx.1-rc.18" &&
		! sb_new_masque "$RIG/core/1.14.12-lx.65" &&
		! sb_new_masque "$RIG/core/1.15.0-beta.7"
) && ok 'certificate pinning and the LX MASQUE schema are detected independently' || bad 'sing-box capability detection regressed'
mkdir -p "$RIG/geo"
export EXPECTED_GEO="$RIG/geo"
cat > "$RIG/core/rejected" <<'EOF'
#!/bin/sh
echo 'Failed to build config: unsupported cipher in outbound' >&2
exit 1
EOF
cat > "$RIG/core/accepted" <<'EOF'
#!/bin/sh
[ "$XRAY_LOCATION_ASSET" = "$EXPECTED_GEO" ]
EOF
chmod +x "$RIG/core/rejected" "$RIG/core/accepted"
rig_set core_dir "$RIG/core"
rig_set core_engine xray
rig_set core_xray "$RIG/core/xray-patterniha"
check "$(xray_preferred)" '' 'automatic Xray ignores the old bundled Patterniha path'
rig_set core_engine xray-patterniha
check "$(xray_preferred)" '' 'a saved Patterniha choice is ignored when the executable is missing'
cat > "$RIG/core/xray-patterniha" <<'EOF'
#!/bin/sh
echo 'Xray 26.11.30'
EOF
chmod +x "$RIG/core/xray-patterniha"
rig_set core_xray '/opt/xray-custom'
check "$(xray_preferred)" "$RIG/core/xray-patterniha" 'explicit Patterniha choice overrides the official path'
check "$(find_xray)" "$RIG/core/xray-patterniha" 'explicit selection can run the installed fork'
rig_set core_xray "$RIG/core/accepted"
check "$(xray_executable official)" "$RIG/core/accepted" 'official availability checks the official binary while Patterniha is selected'
rig_set core_engine xray
rig_set core_xray '/opt/xray-custom'
check "$(xray_preferred)" '/opt/xray-custom' 'an unrelated custom Xray path is preserved'
packaged=$(offline_xray_path)
mkdir -p "$(dirname "$packaged")"
cp "$RIG/core/accepted" "$packaged"
rig_set core_xray '/usr/bin/xray'
check "$(xray_preferred)" '' 'the old system path yields to the private offline core'
check "$(xray_executable official)" "$packaged" 'the private offline core is available'
if xray_paths | grep -Eq '^/usr/(local/)?bin/xray$'; then
	bad 'the installed offline core can fall back to a shared binary'
else
	ok 'the installed offline core excludes shared binaries from Auto'
fi
rig_set core_xray '/opt/xray-custom'
check "$(xray_preferred)" '/opt/xray-custom' 'the offline core preserves a custom path'
rm -f "$packaged"
rig_set core_xray ''
xray_preferred() { :; }
xray_by_version() { printf '%s\n' "$CHECK_CORES"; }
geo_dir() { echo "$EXPECTED_GEO"; }
echo '{}' > "$ZGZ_RUN/config.json"
CHECK_CORES="$RIG/core/rejected"
result=$(ZGZ_XRAY_CHECK_LOG="$ZGZ_RUN/config-check.err" find_xray "$ZGZ_RUN/config.json") && bad 'rejected configuration accepted' || ok 'rejected configuration fails'
check "$result" '' 'diagnostic does not corrupt the selected binary output'
grep -q 'unsupported cipher' "$ZGZ_RUN/config-check.err" && ok 'underlying core rejection is preserved' || bad 'core rejection lost'
check "$(stat -c %a "$ZGZ_RUN/config-check.err")" 600 'configuration diagnostics are private'
printf '%s\n' '{"outbounds":[{"protocol":"vless","settings":{"address":"example.com"},"streamSettings":{"security":"reality"}}]}' > "$ZGZ_RUN/routing.json"
if find_xray "$ZGZ_RUN/routing.json" >/dev/null; then bad 'ordinary routing selected the fork'; else ok 'ordinary routing does not fall back to the fork'; fi
printf '%s\n' '{"outbounds":[{"protocol":"trojan","settings":{"address":"example.com"},"streamSettings":{"security":"none"}}]}' > "$ZGZ_RUN/plain.json"
check "$(find_xray "$ZGZ_RUN/plain.json")" "$RIG/core/xray-patterniha" 'a plaintext Trojan config can use the fork after official Xray refuses it'
CHECK_CORES="$RIG/core/accepted"
check "$(find_xray "$ZGZ_RUN/plain.json")" "$RIG/core/accepted" 'a compatible official core still takes precedence in Auto'
rm -f "$RIG/core/xray-patterniha"
CHECK_CORES="$RIG/core/rejected $RIG/core/accepted"
result=$(ZGZ_XRAY_CHECK_LOG="$ZGZ_RUN/config-check.err" find_xray "$ZGZ_RUN/config.json")
check "$result" "$RIG/core/accepted" 'another compatible core is still tried'
printf '%s\n' '{"outbounds":[{"protocol":"trojan","sbNative":{"tls":{"certificate_public_key_sha256":["fixture"]}}}]}' > "$ZGZ_RUN/pinned.json"
if find_xray "$ZGZ_RUN/pinned.json" >/dev/null; then bad 'Xray dropped a native sing-box pin'; else ok 'Xray refuses a native sing-box pin'; fi
if [ -e "$ZGZ_RUN/config-check.err" ]; then bad 'successful validation leaves a stale error'; else ok 'successful validation clears stale rejection'; fi
cat > "$ZGZ_RUN/legacy.json" <<'EOF'
{"outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"example.com","port":443,"users":[{"id":"11111111-2222-3333-4444-555555555555","encryption":"none"}]}]},"mux":{"enabled":true,"concurrency":8,"xudpConcurrency":16}},{"protocol":"socks","settings":{"servers":[{"address":"example.com","port":1080,"users":[{"user":"name","pass":"secret"}]}]}}]}
EOF
if xray_flatten_config "$ZGZ_RUN/legacy.json" &&
	ucode -e 'import { readfile } from "fs"; let x = json(readfile(ARGV[0])).outbounds;
		exit(!(x[0].settings.vnext == null && x[0].settings.address == "example.com" &&
			x[0].settings.id && x[0].settings.multiplex?.xudpConcurrency == 16 &&
			x[0].mux?.enabled && x[1].settings.servers == null && x[1].settings.user == "name"));' "$ZGZ_RUN/legacy.json"; then
	ok 'cached legacy endpoints and Mux are mapped for both Xray generations'
else
	bad 'legacy Xray configuration was not normalized'
fi
valid_dial_mode 'oob.9,8;ttl4.1,10;ttl6._,12' && ok 'TTL and OOB dial modes can be combined' || bad 'valid TTL mode refused'
if valid_dial_mode 'ttl.0,12' || valid_dial_mode 'ttl.1;ttl4.2'; then bad 'invalid TTL accepted'; else ok 'invalid TTL is rejected'; fi
eval "$(sed -n '/^try_compatible_singbox() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zirgozar.init")"
log() { :; }; log_step() { :; }; warn() { :; }; geoview_for_singbox() { :; }
core_config() { echo '{"native":true}'; }
find_engine_singbox() { [ "$NATIVE_ACCEPT" = 1 ] && echo "$RIG/core/sing-box-lx"; }
ENGINE=xray; PROG=''; NATIVE_ACCEPT=1
ZGZ_CONFIG_JSON="$ZGZ_RUN/tunnel.json"
echo original > "$ZGZ_CONFIG_JSON"
try_compatible_singbox
check "$ENGINE" singbox 'rejected Xray configuration can use an accepted native alternative'
check "$PROG" "$RIG/core/sing-box-lx" 'fallback records the executable actually accepted'
grep -q native "$ZGZ_CONFIG_JSON" && ok 'accepted native configuration replaces the rejected one' || bad 'native configuration not installed'
ENGINE=xray; PROG=''; NATIVE_ACCEPT=0
echo original > "$ZGZ_CONFIG_JSON"
if try_compatible_singbox; then bad 'unaccepted fallback used'; else ok 'unaccepted fallback is refused'; fi
check "$(cat "$ZGZ_CONFIG_JSON")" original 'failed fallback preserves original configuration'
engine_singbox_path() { echo "$RIG/core/sing-box"; }
check "$(core_label singbox "$RIG/core/sing-box-lx")" sing-box-lx 'core label follows actual executable, not configured preference'
check "$(core_label singbox "$RIG/core/sing-box")" sing-box 'official native core is labeled accurately'

eval "$(sed -n '/^asset_for() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zgz-cores")"
CPUINFO="$RIG/cpuinfo"
arch_assets() { printf '%s\n' "$TEST_ARCH_ASSETS"; }
eval "$(sed -n '/^arm_vfp_level() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zgz-cores" | sed '1s/arm_vfp_level/fixture_vfp_level/')"
arm_vfp_level() { fixture_vfp_level "$CPUINFO"; }
TEST_ARCH_ASSETS='arm32-v7a armv7 arm'
printf 'Features : half thumb fastmult edsp tls\n' > "$CPUINFO"
check "$(asset_for warp-plus)" arm-softfloat 'ARMv7 without VFP gets soft-float warp-plus'
check "$(asset_for vwarp)" arm-softfloat 'ARMv7 without VFP gets soft-float Vwarp'
check "$(asset_for aether)" arm-softfloat 'ARMv7 without VFP gets soft-float Aether'
check "$(asset_for sing-box-lx)" arm-softfloat 'ARMv7 without VFP gets soft-float sing-box-lx'
check "$(asset_for sing-box)" armv5 'ARMv7 without VFP keeps the existing sing-box fallback'
printf 'Features : vfp\n' > "$CPUINFO"
check "$(asset_for warp-plus)" arm-softfloat 'VFP alone is insufficient for warp-plus arm7'
check "$(asset_for xray)" arm32-v6 'ARMv7 with only VFP uses the lower Xray baseline'
printf 'Features : vfp vfpv3d16\nFeatures : vfp vfpv4\n' > "$CPUINFO"
check "$(asset_for warp-plus)" arm7 'VFPv3-D16 and VFPv4 allow the upstream warp-plus arm7 build'
check "$(asset_for vwarp)" arm7 'ARMv7 with VFPv3 uses the upstream Vwarp build'
check "$(asset_for aether)" armv7-musl 'ARMv7 with VFPv3 uses the Aether musl release'
check "$(asset_for sing-box-lx)" armv7 'ARMv7 with VFPv3 uses the upstream sing-box-lx release'
printf 'Features : thumb tls\n' >> "$CPUINFO"
check "$(asset_for warp-plus)" arm-softfloat 'the core must be compatible with every reported CPU'
TEST_ARCH_ASSETS='arm64-v8a arm64 arm64'
check "$(asset_for warp-plus)" arm64 'ARM64 still uses the upstream artifact'
check "$(asset_for vwarp)" arm64 'ARM64 still uses the upstream Vwarp artifact'
check "$(asset_for aether)" aarch64-musl 'ARM64 still uses the upstream Aether artifact'

eval "$(sed -n '/^softfloat_release_url() {/,/^}/p; /^install_warpplus() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zgz-cores")"
SELF_REPO=dreamboxone/zirgozar
VWARP_REPO=voidr3aper-anon/Vwarp
zgz_version() { echo 1.2.3-r4; }
remote_size() { echo 100; }
need_room() { :; }
download_checked() { printf '%s\n' "$1"; return 1; }
TEST_ARCH_ASSETS='arm32-v7a armv7 arm'
printf 'Features : thumb tls\n' > "$CPUINFO"
check "$(install_warpplus vwarp || :)" \
	'https://github.com/dreamboxone/zirgozar/releases/download/v5.10.4-r1/vwarp_linux-arm-softfloat.zip' \
	'Vwarp downloads its own soft-float archive from the pinned Zirgozar core release'

for fn in softfloat_release_url install_singbox; do
	eval "$(sed -n "/^$fn() {/,/^}/p" "$RIG_SRC/package/zirgozar/files/zgz-cores")"
done
eval "$(sed -n '/^install_aether() (/,/^)/p' "$RIG_SRC/package/zirgozar/files/zgz-cores")"
eval "$(sed -n '/^LX_REPO=/p; /^AETHER_REPO=/p; /^LX_SOFTFLOAT_TAG=/p; /^AETHER_SOFTFLOAT_TAG=/p' "$RIG_SRC/package/zirgozar/files/zgz-cores")"
DIR="$RIG/core"
aether_path() { printf '%s\n' "$DIR/aether/aether"; }
remote_size() { printf '%s\n' "$1" >&2; echo 100; }
need_room() { return 1; }
latest_tag() { echo v9.9.9; }
check "$(install_aether 2>&1 || :)" \
	'https://github.com/dreamboxone/zirgozar/releases/download/v5.10.4-r1/aether-linux-arm-softfloat.tar.gz' \
	'Aether downloads the soft-float archive from Zirgozar'
check "$(install_singbox sing-box-lx 2>&1 || :)" \
	"https://github.com/dreamboxone/zirgozar/releases/download/v5.10.4-r1/sing-box-${LX_SOFTFLOAT_TAG#v}-linux-arm-softfloat.tar.gz" \
	'sing-box-lx downloads the pinned soft-float archive from Zirgozar'
printf 'Features : vfp vfpv3d16\n' > "$CPUINFO"
check "$(install_aether 2>&1 || :)" \
	"https://github.com/$AETHER_REPO/releases/download/v9.9.9/aether-linux-armv7-musl.tar.gz" \
	'Aether keeps the upstream download on ARMv7 with VFPv3'
check "$(install_singbox sing-box-lx 2>&1 || :)" \
	"https://github.com/$LX_REPO/releases/download/v9.9.9/sing-box-9.9.9-linux-armv7.tar.gz" \
	'sing-box-lx keeps the upstream download on ARMv7 with VFPv3'
(
	# Start only the configuration check path with a rejecting fixture engine.
	eval "$(sed -n '/^clear_server_files() {/,/^}/p; /^server_failure() {/,/^}/p; /^start_service() {/,/^}/p' "$RIG_SRC/package/zirgozar/files/zirgozar-server.init" |
		sed -e 's|/etc/config/zirgozar_server|$RIG/server.uci|g' -e 's|/var/etc|$RIG/var|g')"
	SERVER="$RIG/server-generator"
	SCONF="$RIG/var/singbox.json"
	uci() { [ "$*" = '-q get zirgozar_server.global.enable' ] && echo 1; }
	find_singbox() { printf '%s\n' "$RIG/core/rejected-server"; }
	cat > "$SERVER" <<'EOF'
#!/bin/sh
echo '{}'
EOF
	cat > "$RIG/core/rejected-server" <<'EOF'
#!/bin/sh
echo 'error: rejected test-credential-marker' >&2
exit 1
EOF
	chmod +x "$SERVER" "$RIG/core/rejected-server"
	start_service || exit 1
	grep -qx 'singbox_error=Server configuration rejected.' "$ZGZ_RUN/server.info" &&
		! grep -q 'test-credential-marker' "$ZGZ_RUN/server.info" &&
		[ "$(stat -c %a "$ZGZ_RUN/server-check.err")" = 600 ] &&
		grep -q 'test-credential-marker' "$ZGZ_RUN/server-check.err" || exit 1
) && ok 'server validation keeps diagnostics private and displays generic status' ||
	bad 'server validation diagnostics are missing or exposed'
# The runtime and procd use a single flag and a separately quoted path.
# Spaces and shell glob characters in a path must remain literal.
check "$(core_config_flag singbox)" '-c' 'sing-box configuration flag'
check "$(core_config_flag xray)" '-config' 'Xray configuration flag'
(
    path="$RIG/config with spaces [1].json"
    set -- run "$(core_config_flag singbox)" "$path"
    [ "$#" = 3 ] && [ "$2" = '-c' ] && [ "$3" = "$path" ]
) && ok 'configuration path remains one argument' || bad 'configuration arguments are split'
rig_report
