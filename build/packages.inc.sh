#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# packages.inc.sh - what goes into a package, shared by the .apk and .ipk
# builders so the two formats can never drift apart.

# VERSION follows the Solar Hijri date: 1405/08/26 becomes 5.8.26.
# RELEASE starts at 1 each day and increases for further releases that day.
# The main zirgozar package always includes the complete LuCI interface.
VERSION=5.10.5
RELEASE=2
PKGVER="$VERSION-r$RELEASE"
LICENSE="AGPL-3.0-or-later"
URL="https://github.com/dreamboxone/zirgozar"
MAINTAINER="routekernel <https://t.me/routekernel1>"

# ca-bundle is not decoration. Every address this program fetches from is
# HTTPS, and on a router without certificates curl refuses all of them with an
# error most people read as "the site is blocked".
#
# ip-full likewise: busybox provides a cut-down `ip` under the same name that
# cannot add the local route transparent proxying needs, and the failure looks
# like a tunnel that loads every rule perfectly and carries nothing.
#
# kmod-nft-socket is optional to the ruleset but wanted: without it every
# packet of every connection goes through the transparent-proxy lookup again
# instead of being handed straight to the socket that already owns it.
#
# Deliberately absent: xray-core. A router that has one already - because
# another program pulled it in - needs nothing, and this finds it. Depending on it
# would drag a second copy onto routers that do not need one, and refusing to
# install alongside it would be worse still.
# Native protocol prerequisites are resolved in the same transaction as the
# application, not when a user first selects a tunnel.
ZGZ_DEPS="dnsmasq-full jshn libubox curl ca-bundle nftables kmod-nft-tproxy kmod-nft-socket kmod-nft-fib ip-full unzip ucode ucode-mod-fs luci-base rpcd-mod-iwinfo conntrack coreutils-stat ppp xl2tpd ppp-mod-pppol2tp kmod-l2tp kmod-pppol2tp ppp-mod-pptp kmod-mppe libopenssl-legacy strongswan-default strongswan-swanctl strongswan-mod-openssl strongswan-mod-eap-identity strongswan-mod-eap-mschapv2 strongswan-mod-md4 strongswan-mod-eap-md5 kmod-xfrm-interface kmod-crypto-gcm kmod-crypto-seqiv ucode-mod-socket wireguard-tools kmod-wireguard kmod-tun xz"
export ZGZ_DEPS

# The universal application is independent of CPU architecture. Its native
# helpers and the authenticated SSTP build are mandatory dependencies.
ZGZ_SPLIT_DEPS="$ZGZ_DEPS zirgozar-native=$PKGVER sstp-client=1.0.22-r3 iptables-mod-tproxy iptables-mod-conntrack-extra"
export ZGZ_SPLIT_DEPS

# Use native version syntax rather than assuming that APK and OPKG share it.
zgz_ipk_deps() {
	sep=''
	for dep in $1; do
		case "$dep" in
			# OPKG can choose the conflicting nojson provider of nftables.
			# The JSON provider also satisfies dnsmasq-full's dependency.
			nftables) printf '%s%s' "$sep" nftables-json ;;
			*=*) printf '%s%s (= %s)' "$sep" "${dep%%=*}" "${dep#*=}" ;;
			*) printf '%s%s' "$sep" "$dep" ;;
		esac
		sep=', '
	done
	printf '\n'
}

# Keep the old public executable paths in the main package as relative
# symlinks. The dependency owns distinct paths, so an upgrade does not hand
# ownership of files from the old application to another package.
stage_native_helpers() {
	mkdir -p "$1/zirgozar-native/usr/libexec/zirgozar/native"
	install -m 0755 "$2" "$1/zirgozar-native/usr/libexec/zirgozar/native/zgz-amnezia"
	install -m 0755 "$3" "$1/zirgozar-native/usr/libexec/zirgozar/native/hev-socks5-tproxy"
}

ZGZ_DESC="Transparent proxy client for OpenWrt built on Xray, for Iran. Reads its server list every quarter of an hour, sifts a hundred servers with one handshake each and then measures only the ones that answered, ten at a time, until it finds one fast enough. Optional Iran routing split, per-day traffic accounting, and both nftables and iptables."

# Every quarter of an hour for the list, every five minutes for the counters.
#
# They are separate because they cost different things. Reading the list is
# one small request that only reaches flash on the days it changed. Reading
# the counters is a local call, and doing it often is what makes the traffic
# figures useful - but it is added up in RAM and only written to storage once
# an hour, so five-minute resolution costs no extra flash wear at all.
CRON_LIST='*/15 * * * * /usr/libexec/zgz-refresh >/dev/null 2>&1'
CRON_STATS='*/5 * * * * /usr/libexec/zgz-stats sample >/dev/null 2>&1'

ZGZ_SCRIPTS="zgz-nodes zgz-probe zgz-connect zgz-refresh zgz-parse zgz-crypto-policy zgz-mkconfig zgz-rules zgz-dns zgz-dns-local zgz-stats zgz-led zgz-test zgz-geo zgz-cores zgz-complete-install zgz-delta zgz-delta-plan zgz-deps zgz-bridge zgz-xray-profile zgz-xray-hysteria2 zgz-xray-outbound zgz-xray-switch zgz-xray-cache zgz-openvpn zgz-wireguard zgz-router zgz-sbconfig zgz-sbstats zgz-server zgz-warp zgz-aether zgz-aether-scan zgz-aether-scan-result zgz-l2tp zgz-l2tpconfig zgz-pppvpn zgz-ikev2 zgz-ikev2config zgz-finalmask-check zgz-doh-bootstrap zgz-doh-wire zgz-dns-stream zgz-lb zgz-balancing zgz-acl-tunnel zgz-rpc zgz-clients-firewall"

# Fetch the expected Xray build for live tests.
ensure_xray() {
	local root="$1" arch="$2" expected have
	expected="$(sh "$root/build/xray-version.sh")" || return 1
	have="$(cat "$root/prebuilt/$arch/xray-version.txt" 2>/dev/null)" || have=''
	if [ ! -s "$root/prebuilt/$arch/xray" ] || [ "$have" != "$expected" ]; then
		XRAY_VERSION="$expected" sh "$root/build/build-core.sh" "$arch" || return 1
	fi
}

# stage_zgz <staging-root> <source-root> <amnezia-binary> <hev-binary>
stage_zgz() {
	work="$1"; root="$2"; amnezia="$3"; hev="$4"
	f="$root/package/zirgozar/files"
	i="$work/zirgozar"

	install -d "$i/usr/libexec/zirgozar" "$i/etc/config" "$i/etc/init.d" \
	           "$i/usr/libexec/rpcd" "$i/etc/zirgozar" "$i/etc/zirgozar/geo"
	if [ "${ZGZ_SPLIT_PACKAGES:-0}" = 1 ]; then
		ln -s native/hev-socks5-tproxy "$i/usr/libexec/zirgozar/hev-socks5-tproxy"
		ln -s native/zgz-amnezia "$i/usr/libexec/zirgozar/zgz-amnezia"
		install -m 0755 "$root/install.sh" "$i/usr/libexec/zgz-install-online"
	else
		install -m 0755 "$hev" "$i/usr/libexec/zirgozar/hev-socks5-tproxy"
		install -m 0755 "$amnezia" "$i/usr/libexec/zirgozar/zgz-amnezia"
	fi
	install -m 0600 "$f/zirgozar.config"   "$i/etc/config/zirgozar"
	install -m 0600 "$f/zirgozar_clients.config" "$i/etc/config/zirgozar_clients"
	install -m 0600 "$f/zirgozar_server.config" "$i/etc/config/zirgozar_server"
	# An untouched copy, for Restore defaults in Basic Settings: the one in
	# /etc/config is the reader's from the first save on.
	install -d "$i/usr/share/zirgozar"
	install -m 0644 "$f/zirgozar.config"   "$i/usr/share/zirgozar/zirgozar.config"
	install -m 0644 "$f/hev.LICENSE" "$i/usr/share/zirgozar/hev.LICENSE"
	install -m 0644 "$f/rebind-domains"    "$i/usr/share/zirgozar/rebind-domains"
	if [ -s "$f/psiphon-server-entries" ]; then
		install -m 0644 "$f/psiphon-server-entries" "$i/usr/share/zirgozar/psiphon-server-entries"
	fi
	install -d "$i/usr/share/zirgozar/ikev2-intermediates"
	install -m 0644 "$f"/ikev2-intermediates/*.pem "$i/usr/share/zirgozar/ikev2-intermediates/"
	install -m 0755 "$f/zirgozar.init"     "$i/etc/init.d/zirgozar"
	install -m 0755 "$f/zirgozar-clients.init" "$i/etc/init.d/zirgozar-clients"
	install -m 0755 "$f/zirgozar-led.init" "$i/etc/init.d/zirgozar-led"
	install -m 0755 "$f/zirgozar-dns.init" "$i/etc/init.d/zirgozar-dns"
	install -m 0755 "$f/zirgozar-server.init" "$i/etc/init.d/zirgozar-server"
	install -m 0755 "$f/zirgozar-killswitch.init" "$i/etc/init.d/zirgozar-killswitch"
	install -d "$i/etc/hotplug.d/firewall"
	install -m 0755 "$f/zirgozar-killswitch.hotplug" "$i/etc/hotplug.d/firewall/90-zirgozar-killswitch"
	install -m 0644 "$f/zgz-common.sh" "$i/usr/libexec/zgz-common.sh"
	install -m 0755 "$f/luci.zirgozar"     "$i/usr/libexec/rpcd/luci.zirgozar"
	install -m 0755 "$f/luci.zirgozar_clients" "$i/usr/libexec/rpcd/luci.zirgozar_clients"
	install -d "$i/usr/share/zirgozar/client-manager"
	install -m 0644 "$f/client-manager/LICENSE" "$f/client-manager/NOTICE" "$i/usr/share/zirgozar/client-manager/"

	for s in $ZGZ_SCRIPTS; do
		install -m 0755 "$f/$s" "$i/usr/libexec/$s"
	done

	# One place the version is written down, read back by the web interface.
	# Two places would eventually disagree, and the one people look at would
	# be the wrong one.
	printf '%s\n' "$PKGVER" > "$i/etc/zirgozar/version"
	chmod 0644 "$i/etc/zirgozar/version"

	printf '%s\n' /etc/config/zirgozar /etc/config/zirgozar_server /etc/config/zirgozar_clients > "$work/zirgozar.conffiles"

	cat > "$work/zirgozar.postinst" <<EOF
# 'timeout' is not on every OpenWrt image - a stock 25.12 does not have it,
# and some have the name without the applet behind it, so it is tried
# rather than looked for. 'timeout N cmd || true' on a router where it does
# not run is not a bounded command, it is no command at all - which is how
# this package came to install itself without telling rpcd it was there.
bounded() {
	if timeout 5 true >/dev/null 2>&1; then timeout "\$@"; else shift; "\$@"; fi
}
postinst_step() {
	local seconds="\$1" output status=0
	shift
	output="\$(bounded "\$seconds" "\$@" 2>&1)" || status=\$?
	[ "\$status" -ne 0 ] || return 0
	printf 'zirgozar post-install: %s failed (exit %s)\n' "\$*" "\$status" >&2
	if [ -n "\$output" ]; then
		printf '%s\n' "\$output" | sed 's/^/zirgozar post-install: /' >&2
	fi
	return 0
}
mkdir -p /etc/zirgozar /etc/zirgozar/geo /var/run/zirgozar
upgrade_configs=/etc/zirgozar/.config-before-upgrade.tar
existing_config=0
if [ -f "\$upgrade_configs" ]; then
	config_stage="\$(mktemp -d /etc/config/.zirgozar-upgrade.XXXXXX)" || exit 1
	tar -xf "\$upgrade_configs" -C "\$config_stage" || exit 1
	for config in zirgozar zirgozar_server zirgozar_clients; do
		[ -f "\$config_stage/\$config" ] || continue
		chmod 0600 "\$config_stage/\$config" || exit 1
		mv -f "\$config_stage/\$config" "/etc/config/\$config" || exit 1
		[ "\$config" != zirgozar ] || existing_config=1
	done
	rmdir "\$config_stage" || exit 1
fi
# The version file is not a setting, but it lives in /etc, and a package
# manager keeps a changed file there and puts the new one beside it.
for v in /etc/zirgozar/version.apk-new /etc/zirgozar/version-opkg; do
	[ -f "\$v" ] && mv -f "\$v" /etc/zirgozar/version
done
# Coming from Passwall+, this program's earlier name: its settings and its
# data come across once, and the old service is stopped and taken out of the
# boot sequence, so the two never hold the network at the same time. The old
# package itself is left for the reader to remove - a package cannot remove
# another while the package manager is busy installing it.
if [ "\$existing_config" = 0 ] && [ -f /etc/config/passwall-plus ] && [ ! -f /etc/zirgozar/.from-passwall-plus ]; then
	postinst_step 30 /etc/init.d/passwall-plus stop
	postinst_step 15 /etc/init.d/passwall-plus disable
	sed -e 's/^config passwall-plus /config zirgozar /' \
	    -e 's#/etc/passwall-plus#/etc/zirgozar#g' \
	    -e 's#/usr/libexec/passwall-plus#/usr/libexec/zirgozar#g' \
	    /etc/config/passwall-plus > /etc/config/zirgozar
	# The node lists, the measurements, the traffic history and the routing
	# data. Moved, not copied: the routing data alone is twenty-five
	# megabytes, and a router's flash may not hold it twice.
	for f in /etc/passwall-plus/* /etc/passwall-plus/.[!.]*; do
		[ -e "\$f" ] || continue
		n="\${f##*/}"
		case "\$n" in version|xray-version|version.apk-new|version-opkg) continue ;; esac
		[ ! -e "/etc/zirgozar/\$n" ] || continue
		mv "\$f" /etc/zirgozar/
	done
	# Cores this program downloaded, rather than the one its package ships.
	for c in sing-box hysteria geoview; do
		if [ -x "/usr/libexec/passwall-plus/\$c" ] && [ ! -e "/usr/libexec/zirgozar/\$c" ]; then
			mkdir -p /usr/libexec/zirgozar
			mv "/usr/libexec/passwall-plus/\$c" /usr/libexec/zirgozar/
		fi
	done
	touch /etc/zirgozar/.from-passwall-plus
fi
# A message left by the version being replaced. /var/run survives an
# upgrade, so a notice written by older code - "hysteria installed." -
# went on sitting on the front page after the release that stopped
# saying it. Nothing here is worth carrying across an install.
rm -f /var/run/zirgozar/message
# The reader's own Xray, set aside before the new files came in, goes back.
if [ -f /usr/libexec/zirgozar/xray.keep ]; then
	mv -f /usr/libexec/zirgozar/xray.keep /usr/libexec/zirgozar/xray
fi
if [ -f /usr/libexec/zirgozar/sing-box.keep ]; then
	mv -f /usr/libexec/zirgozar/sing-box.keep /usr/libexec/zirgozar/sing-box
fi
for config in zirgozar zirgozar_server zirgozar_clients; do
	[ ! -f "/etc/config/\$config" ] || chmod 0600 "/etc/config/\$config" || exit 1
done
postinst_step 15 /usr/libexec/zgz-router migrate-xray-path
if ! bounded 15 /usr/libexec/zgz-server remove-legacy; then
	echo 'zirgozar: could not migrate the server settings' >&2
	[ ! -f "\$upgrade_configs" ] || exit 1
fi
/usr/libexec/zgz-lb retire-console-password || { echo 'zirgozar: could not retire the old HAProxy console password' >&2; exit 1; }
# Keep the private snapshot until configuration migrations succeed.
# BEGIN DIRECT DNS COMPATIBILITY MIGRATION
# Apply the compatibility default once to existing installations.
# Keep subsequent administrator choices across package upgrades.
if ! uci -q get zirgozar.config.direct_dns_compatible_migrated | grep -Fxq 1; then
        uci set "zirgozar.config.direct_dns_protocol=" || exit 1
        uci set "zirgozar.config.direct_dns_compatible_migrated=1" || exit 1
        uci commit zirgozar || exit 1
fi
# END DIRECT DNS COMPATIBILITY MIGRATION
rm -f "\$upgrade_configs" || exit 1
postinst_step 15 /usr/libexec/zgz-nodes retire-patterniha
postinst_step 15 /usr/libexec/zgz-router rebind
# one set of crontab entries, however often this package is reinstalled
touch /etc/crontabs/root
sed -i '\|/usr/libexec/zgz-|d' /etc/crontabs/root
sed -i '\|/usr/libexec/pwplus-|d' /etc/crontabs/root
echo '$CRON_LIST' >> /etc/crontabs/root
echo '$CRON_STATS' >> /etc/crontabs/root
postinst_step 15 /usr/libexec/zgz-router schedule sync
# Every one of these takes a procd lock, and a lock held by something that
# died leaves the call waiting for good - which would strand the install half
# done and make the package impossible to remove afterwards. Bound them: none
# of this is worth failing an installation over.
postinst_step 15 /etc/init.d/cron reload
# Verify a real RPC reply and the installed schema; never use SIGHUP reload.
postinst_step 40 /usr/libexec/zgz-rpc ensure
# Always in the boot sequence; the main switch decides whether it runs.
postinst_step 15 /etc/init.d/zirgozar enable
postinst_step 15 /etc/init.d/zirgozar-clients enable
postinst_step 15 /etc/init.d/zirgozar-clients start
postinst_step 15 /etc/init.d/zirgozar-led enable
postinst_step 15 /etc/init.d/zirgozar-led restart
postinst_step 15 /etc/init.d/zirgozar-server enable
# Ahead of the network, so that the Kill switch - when it is on - is in place
# before the first packet; with the setting off it does nothing.
postinst_step 15 /etc/init.d/zirgozar-killswitch enable
# The package manager's remove step took it down for the upgrade; the setting
# says whether it comes back.
postinst_step 15 /usr/libexec/zgz-rules ks apply
EOF
	if [ "${ZGZ_SPLIT_PACKAGES:-0}" != 1 ]; then
		printf '%s\n' '/usr/libexec/zgz-deps auto </dev/null >/dev/null 2>&1 &' >> "$work/zirgozar.postinst"
	fi
	printf 'exit 0\n' >> "$work/zirgozar.postinst"

	cat > "$work/zirgozar.preinst" <<'EOF'
[ -z "${IPKG_INSTROOT:-}" ] || exit 0
# Preserve saved settings even when they match the previous package defaults.
set --
for config in zirgozar zirgozar_server zirgozar_clients; do
	[ ! -f "/etc/config/$config" ] || set -- "$@" "$config"
done
if [ "$#" -gt 0 ]; then
	(
		umask 077
		mkdir -p /etc/zirgozar || exit 1
		archive="$(mktemp /etc/zirgozar/.config-before-upgrade.XXXXXX)" || exit 1
		if ! tar -cf "$archive" -C /etc/config "$@" ||
		   ! mv -f "$archive" /etc/zirgozar/.config-before-upgrade.tar; then
			rm -f "$archive"
			exit 1
		fi
	) || exit 1
fi
# Preserve cores from older packages and from manual installs across upgrades.
D=/usr/libexec/zirgozar
for core in xray sing-box; do
	if [ -x "$D/$core" ]; then
		mv -f "$D/$core" "$D/$core.keep" || exit 1
	fi
done
exit 0
EOF

	cat > "$work/zirgozar.prerm" <<'EOF'
# 'timeout' is not on every OpenWrt image - a stock 25.12 does not have it,
# and some have the name without the applet behind it, so it is tried
# rather than looked for. 'timeout N cmd || true' on a router where it does
# not run is not a bounded command, it is no command at all - which is how
# this package came to install itself without telling rpcd it was there.
bounded() {
	if timeout 5 true >/dev/null 2>&1; then timeout "$@"; else shift; "$@"; fi
}
# A Kill switch left behind would shut the network with nothing left to
# open it again.
bounded 15 /usr/libexec/zgz-rules ks down >/dev/null 2>&1 || true
bounded 15 /etc/init.d/zirgozar-killswitch disable >/dev/null 2>&1 || true
bounded 15 /etc/init.d/zirgozar-clients stop >/dev/null 2>&1 || true
bounded 15 /etc/init.d/zirgozar-clients disable >/dev/null 2>&1 || true
bounded 20 /etc/init.d/zirgozar-led stop >/dev/null 2>&1 || true
bounded 15 /etc/init.d/zirgozar-led disable >/dev/null 2>&1 || true
bounded 20 /etc/init.d/zirgozar-server stop >/dev/null 2>&1 || true
bounded 15 /etc/init.d/zirgozar-server disable >/dev/null 2>&1 || true
bounded 20 /etc/init.d/zirgozar stop >/dev/null 2>&1 || true
bounded 20 /etc/init.d/zirgozar-dns stop >/dev/null 2>&1 || true
bounded 15 /etc/init.d/zirgozar disable >/dev/null 2>&1 || true
sed -i '\|/usr/libexec/zgz-|d' /etc/crontabs/root 2>/dev/null
bounded 15 /etc/init.d/cron reload >/dev/null 2>&1 || true
exit 0
EOF
}

# stage_luci_assets <staging-root> <source-root>
stage_luci_assets() {
	work="$1"; root="$2"
	l="$root/package/luci-app-zirgozar/root"
	i="$work/zirgozar"

	install -d "$i/www/luci-static/resources/view/zirgozar" \
	           "$i/www/luci-static/resources/zirgozar" \
	           "$i/usr/share/luci/menu.d" "$i/usr/share/rpcd/acl.d"
	for v in settings nodes node shunt_rule subscribe other appearance server update traffic geoview acl log; do
		install -m 0644 "$l/www/luci-static/resources/view/zirgozar/$v.js" \
			"$i/www/luci-static/resources/view/zirgozar/$v.js"
	done
	# The Persian strings. Every view requires it, so a package without it is
	# three blank pages - it ships beside them, not as an extra.
	install -m 0644 "$l/www/luci-static/resources/zirgozar/i18n.js" \
		"$i/www/luci-static/resources/zirgozar/i18n.js"
	install -d "$i/www/luci-static/resources/view/zirgozar/users"
	install -m 0644 "$l/www/luci-static/resources/view/zirgozar/users/"*.js \
		"$i/www/luci-static/resources/view/zirgozar/users/"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/clients.js" \
		"$i/www/luci-static/resources/zirgozar/clients.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/lang_zh.js" \
		"$i/www/luci-static/resources/zirgozar/lang_zh.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/lang_ru.js" \
		"$i/www/luci-static/resources/zirgozar/lang_ru.js"
	# The runtime log said again in Persian, for the Log page.
	install -m 0644 "$l/www/luci-static/resources/zirgozar/logfa.js" \
		"$i/www/luci-static/resources/zirgozar/logfa.js"
	# The frame every page is drawn in, its stylesheet, and the Persian
	# typeface it uses. Required by every view, like the strings above.
	install -m 0644 "$l/www/luci-static/resources/zirgozar/ui.js" \
		"$i/www/luci-static/resources/zirgozar/ui.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/status.js" \
		"$i/www/luci-static/resources/zirgozar/status.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/connectionchecks.js" \
		"$i/www/luci-static/resources/zirgozar/connectionchecks.js"
	mkdir -p "$i/www/luci-static/resources/zirgozar/site-icons"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/site-icons/"* \
		"$i/www/luci-static/resources/zirgozar/site-icons/"
	# The QR code of a node's link, drawn in the browser - no CDN to reach.
	install -m 0644 "$l/www/luci-static/resources/zirgozar/qr.js" \
		"$i/www/luci-static/resources/zirgozar/qr.js"
	# The link-or-file input, shared by Node List and the Node Config page.
	install -m 0644 "$l/www/luci-static/resources/zirgozar/navigation.js" \
		"$i/www/luci-static/resources/zirgozar/navigation.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/nodelink.js" \
		"$i/www/luci-static/resources/zirgozar/nodelink.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/toml.js" \
		"$i/www/luci-static/resources/zirgozar/toml.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/presets.js" \
		"$i/www/luci-static/resources/zirgozar/presets.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/transport.js" \
		"$i/www/luci-static/resources/zirgozar/transport.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/aetherscan.js" \
		"$i/www/luci-static/resources/zirgozar/aetherscan.js"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/theme.css" \
		"$i/www/luci-static/resources/zirgozar/theme.css"
	# The logo drawn light, for the dark banner every page opens with.
	install -m 0644 "$l/www/luci-static/resources/zirgozar/logo-light.png" \
		"$i/www/luci-static/resources/zirgozar/logo-light.png"
	install -d "$i/www/luci-static/resources/zirgozar/fonts"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/fonts/Vazirmatn.woff2" \
		"$i/www/luci-static/resources/zirgozar/fonts/Vazirmatn.woff2"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/fonts/OFL.txt" \
		"$i/www/luci-static/resources/zirgozar/fonts/OFL.txt"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags.woff2" \
		"$i/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags.woff2"
	install -m 0644 "$l/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags-LICENSE.md" \
		"$i/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags-LICENSE.md"
	# The artwork on the status page. Optional on purpose - it is the one file
	# in this package that is not code, the page falls back to the name
	# without it, and a build should not fail for want of a picture.
	if [ -f "$l/www/luci-static/resources/zirgozar/logo.png" ]; then
		install -m 0644 "$l/www/luci-static/resources/zirgozar/logo.png" \
			"$i/www/luci-static/resources/zirgozar/logo.png"
	fi
	install -m 0644 "$l/usr/share/luci/menu.d/luci-app-zirgozar.json" \
		"$i/usr/share/luci/menu.d/luci-app-zirgozar.json"
	install -m 0644 "$l/usr/share/rpcd/acl.d/luci-app-zirgozar.json" \
		"$i/usr/share/rpcd/acl.d/luci-app-zirgozar.json"

	# Refresh LuCI only after all service post-install steps have run.
	sed -i '$d' "$work/zirgozar.postinst"
	cat >> "$work/zirgozar.postinst" <<'EOF'
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null
# 'timeout' is not on every OpenWrt image - a stock 25.12 does not have it,
# and some have the name without the applet behind it, so it is tried
# rather than looked for. 'timeout N cmd || true' on a router where it does
# not run is not a bounded command, it is no command at all - which is how
# this package came to install itself without telling rpcd it was there.
bounded() {
	if timeout 5 true >/dev/null 2>&1; then timeout "$@"; else shift; "$@"; fi
}
postinst_step 40 /usr/libexec/zgz-rpc ensure
postinst_step 15 /etc/init.d/uhttpd restart
exit 0
EOF
}
