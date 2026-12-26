# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar

include $(TOPDIR)/rules.mk

PKG_NAME:=zirgozar
PKG_VERSION:=5.10.5
PKG_RELEASE:=2

PKG_MAINTAINER:=routekernel <https://t.me/routekernel1>
PKG_LICENSE:=AGPL-3.0-or-later

include $(INCLUDE_DIR)/package.mk

# Kept in step with build/packages.inc.sh, which is what the release builds
# use. A helper that reaches one of them and not the other is a helper that
# is missing on exactly half of the installations.
ZGZ_SCRIPTS:=zgz-nodes zgz-probe zgz-connect zgz-refresh zgz-parse zgz-crypto-policy zgz-mkconfig zgz-rules zgz-dns zgz-dns-local zgz-stats zgz-led zgz-test zgz-geo zgz-cores zgz-complete-install zgz-delta zgz-delta-plan zgz-deps zgz-bridge zgz-xray-profile zgz-xray-hysteria2 zgz-xray-outbound zgz-xray-switch zgz-xray-cache zgz-openvpn zgz-wireguard zgz-router zgz-sbconfig zgz-sbstats zgz-server zgz-warp zgz-aether zgz-aether-scan zgz-aether-scan-result zgz-l2tp zgz-l2tpconfig zgz-pppvpn zgz-ikev2 zgz-ikev2config zgz-finalmask-check zgz-doh-bootstrap zgz-doh-wire zgz-dns-stream zgz-lb zgz-balancing zgz-acl-tunnel zgz-rpc zgz-clients-firewall

define Package/zirgozar
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Transparent proxy client built on Xray
  URL:=https://github.com/dreamboxone/zirgozar
  DEPENDS:=+dnsmasq-full +jshn +libubox +curl +ca-bundle +nftables +kmod-nft-tproxy +kmod-nft-socket +kmod-nft-fib +ip-full +unzip +ucode +ucode-mod-fs +luci-base +rpcd-mod-iwinfo +conntrack +coreutils-stat +ppp +xl2tpd +ppp-mod-pppol2tp +kmod-l2tp +kmod-pppol2tp +ppp-mod-pptp +kmod-mppe +libopenssl-legacy +strongswan-default +strongswan-swanctl +strongswan-mod-openssl +strongswan-mod-eap-identity +strongswan-mod-eap-mschapv2 +strongswan-mod-md4 +strongswan-mod-eap-md5 +kmod-xfrm-interface +kmod-crypto-gcm +kmod-crypto-seqiv +ucode-mod-socket +wireguard-tools +kmod-wireguard +kmod-tun +xz
endef

define Package/zirgozar/description
 Sends every LAN device through a tunnel. Reads its server list every quarter
 of an hour, sifts a hundred servers with one handshake each and measures only
 the ones that answered, ten at a time, until it finds one fast enough.
 Optional Iran routing split, per-day traffic accounting, and both nftables
 and iptables.
endef


define Package/zirgozar/conffiles
/etc/config/zirgozar
/etc/config/zirgozar_server
/etc/config/zirgozar_clients
endef

define Build/Compile
	sh ./files/../../../build/fetch-hev.sh "$(ARCH_PACKAGES)" ./files/../../../prebuilt/$(ARCH_PACKAGES)/hev-socks5-tproxy
endef

define Package/zirgozar/install
	$(INSTALL_DIR) $(1)/usr/libexec/zirgozar
	$(INSTALL_BIN) ./files/../../../prebuilt/$(ARCH_PACKAGES)/hev-socks5-tproxy $(1)/usr/libexec/zirgozar/hev-socks5-tproxy
	$(INSTALL_BIN) ./files/../../../prebuilt/$(ARCH_PACKAGES)/zgz-amnezia $(1)/usr/libexec/zirgozar/zgz-amnezia

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_DATA) ./files/zirgozar.config $(1)/etc/config/zirgozar
	$(INSTALL_DATA) ./files/zirgozar_clients.config $(1)/etc/config/zirgozar_clients
	$(INSTALL_DATA) ./files/zirgozar_server.config $(1)/etc/config/zirgozar_server
	chmod 0600 $(1)/etc/config/zirgozar $(1)/etc/config/zirgozar_server $(1)/etc/config/zirgozar_clients
	$(INSTALL_DIR) $(1)/usr/share/zirgozar
	$(INSTALL_DATA) ./files/hev.LICENSE $(1)/usr/share/zirgozar/hev.LICENSE
	$(INSTALL_DATA) ./files/zirgozar.config $(1)/usr/share/zirgozar/zirgozar.config
	$(INSTALL_DATA) ./files/rebind-domains $(1)/usr/share/zirgozar/rebind-domains
	if [ -s ./files/psiphon-server-entries ]; then \
		$(INSTALL_DATA) ./files/psiphon-server-entries $(1)/usr/share/zirgozar/psiphon-server-entries; \
	fi
	$(INSTALL_DIR) $(1)/usr/share/zirgozar/ikev2-intermediates
	$(INSTALL_DATA) ./files/ikev2-intermediates/*.pem $(1)/usr/share/zirgozar/ikev2-intermediates/

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/zirgozar.init $(1)/etc/init.d/zirgozar
	$(INSTALL_BIN) ./files/zirgozar-clients.init $(1)/etc/init.d/zirgozar-clients
	$(INSTALL_BIN) ./files/zirgozar-led.init $(1)/etc/init.d/zirgozar-led
	$(INSTALL_BIN) ./files/zirgozar-dns.init $(1)/etc/init.d/zirgozar-dns
	$(INSTALL_BIN) ./files/zirgozar-server.init $(1)/etc/init.d/zirgozar-server
	$(INSTALL_BIN) ./files/zirgozar-killswitch.init $(1)/etc/init.d/zirgozar-killswitch
	$(INSTALL_DIR) $(1)/etc/hotplug.d/firewall
	$(INSTALL_BIN) ./files/zirgozar-killswitch.hotplug $(1)/etc/hotplug.d/firewall/90-zirgozar-killswitch

	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_DATA) ./files/zgz-common.sh $(1)/usr/libexec/zgz-common.sh
	$(foreach s,$(ZGZ_SCRIPTS),$(INSTALL_BIN) ./files/$(s) $(1)/usr/libexec/$(s);)

	$(INSTALL_DIR) $(1)/usr/libexec/rpcd
	$(INSTALL_BIN) ./files/luci.zirgozar $(1)/usr/libexec/rpcd/luci.zirgozar
	$(INSTALL_BIN) ./files/luci.zirgozar_clients $(1)/usr/libexec/rpcd/luci.zirgozar_clients
	$(INSTALL_DIR) $(1)/usr/share/zirgozar/client-manager
	$(INSTALL_DATA) ./files/client-manager/LICENSE ./files/client-manager/NOTICE $(1)/usr/share/zirgozar/client-manager/

	$(INSTALL_DIR) $(1)/etc/zirgozar/geo
	echo "$(PKG_VERSION)-r$(PKG_RELEASE)" > $(1)/etc/zirgozar/version

	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/zirgozar
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/zirgozar/users
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/users/*.js \
		$(1)/www/luci-static/resources/view/zirgozar/users/
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/subscribe.js \
		$(1)/www/luci-static/resources/view/zirgozar/subscribe.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/geoview.js \
		$(1)/www/luci-static/resources/view/zirgozar/geoview.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/nodes.js \
		$(1)/www/luci-static/resources/view/zirgozar/nodes.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/node.js \
		$(1)/www/luci-static/resources/view/zirgozar/node.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/shunt_rule.js \
		$(1)/www/luci-static/resources/view/zirgozar/shunt_rule.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/traffic.js \
		$(1)/www/luci-static/resources/view/zirgozar/traffic.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/acl.js \
		$(1)/www/luci-static/resources/view/zirgozar/acl.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/settings.js \
		$(1)/www/luci-static/resources/view/zirgozar/settings.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/log.js \
		$(1)/www/luci-static/resources/view/zirgozar/log.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/update.js \
		$(1)/www/luci-static/resources/view/zirgozar/update.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/other.js \
		$(1)/www/luci-static/resources/view/zirgozar/other.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/appearance.js \
		$(1)/www/luci-static/resources/view/zirgozar/appearance.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/server.js \
		$(1)/www/luci-static/resources/view/zirgozar/server.js

	$(INSTALL_DIR) $(1)/www/luci-static/resources/zirgozar
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/clients.js \
		$(1)/www/luci-static/resources/zirgozar/clients.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/i18n.js \
		$(1)/www/luci-static/resources/zirgozar/i18n.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/lang_zh.js \
		$(1)/www/luci-static/resources/zirgozar/lang_zh.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/lang_ru.js \
		$(1)/www/luci-static/resources/zirgozar/lang_ru.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/logfa.js \
		$(1)/www/luci-static/resources/zirgozar/logfa.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/ui.js \
		$(1)/www/luci-static/resources/zirgozar/ui.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/status.js \
		$(1)/www/luci-static/resources/zirgozar/status.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/connectionchecks.js \
		$(1)/www/luci-static/resources/zirgozar/connectionchecks.js
	$(INSTALL_DIR) $(1)/www/luci-static/resources/zirgozar/site-icons
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/site-icons/* \
		$(1)/www/luci-static/resources/zirgozar/site-icons/
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/qr.js \
		$(1)/www/luci-static/resources/zirgozar/qr.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/navigation.js \
		$(1)/www/luci-static/resources/zirgozar/navigation.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/nodelink.js \
		$(1)/www/luci-static/resources/zirgozar/nodelink.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/toml.js \
		$(1)/www/luci-static/resources/zirgozar/toml.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/presets.js \
		$(1)/www/luci-static/resources/zirgozar/presets.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/transport.js \
		$(1)/www/luci-static/resources/zirgozar/transport.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/aetherscan.js \
		$(1)/www/luci-static/resources/zirgozar/aetherscan.js
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/theme.css \
		$(1)/www/luci-static/resources/zirgozar/theme.css
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/logo-light.png \
		$(1)/www/luci-static/resources/zirgozar/logo-light.png
	$(INSTALL_DIR) $(1)/www/luci-static/resources/zirgozar/fonts
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/fonts/Vazirmatn.woff2 \
		$(1)/www/luci-static/resources/zirgozar/fonts/Vazirmatn.woff2
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/fonts/OFL.txt \
		$(1)/www/luci-static/resources/zirgozar/fonts/OFL.txt
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags.woff2 \
		$(1)/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags.woff2
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags-LICENSE.md \
		$(1)/www/luci-static/resources/zirgozar/fonts/TwemojiCountryFlags-LICENSE.md
	$(if $(wildcard ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/logo.png),\
		$(INSTALL_DATA) ./../luci-app-zirgozar/root/www/luci-static/resources/zirgozar/logo.png \
			$(1)/www/luci-static/resources/zirgozar/logo.png)

	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/usr/share/luci/menu.d/luci-app-zirgozar.json \
		$(1)/usr/share/luci/menu.d/luci-app-zirgozar.json

	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./../luci-app-zirgozar/root/usr/share/rpcd/acl.d/luci-app-zirgozar.json \
		$(1)/usr/share/rpcd/acl.d/luci-app-zirgozar.json
endef

define Package/zirgozar/preinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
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
	if [ -x "$$D/$$core" ]; then
		mv -f "$$D/$$core" "$$D/$$core.keep" || exit 1
	fi
done
exit 0
endef

define Package/zirgozar/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
mkdir -p /etc/zirgozar /etc/zirgozar/geo /var/run/zirgozar
upgrade_configs=/etc/zirgozar/.config-before-upgrade.tar
existing_config=0
if [ -f "$upgrade_configs" ]; then
	config_stage="$(mktemp -d /etc/config/.zirgozar-upgrade.XXXXXX)" || exit 1
	tar -xf "$upgrade_configs" -C "$config_stage" || exit 1
	for config in zirgozar zirgozar_server zirgozar_clients; do
		[ -f "$config_stage/$config" ] || continue
		chmod 0600 "$config_stage/$config" || exit 1
		mv -f "$config_stage/$config" "/etc/config/$config" || exit 1
		[ "$config" != zirgozar ] || existing_config=1
	done
	rmdir "$config_stage" || exit 1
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
# The version file is not a setting, but it lives in /etc, and a package
# manager keeps a changed file there and puts the new one beside it.
for v in /etc/zirgozar/version.apk-new /etc/zirgozar/version-opkg; do
	[ -f "$$v" ] && mv -f "$$v" /etc/zirgozar/version
done
# Coming from Passwall+, this program's earlier name: its settings and its
# data come across once, and the old service is stopped and taken out of the
# boot sequence, so the two never hold the network at the same time. The old
# package itself is left for the reader to remove - a package cannot remove
# another while the package manager is busy installing it.
if [ "$existing_config" = 0 ] && [ -f /etc/config/passwall-plus ] && [ ! -f /etc/zirgozar/.from-passwall-plus ]; then
	/etc/init.d/passwall-plus stop >/dev/null 2>&1 || true
	/etc/init.d/passwall-plus disable >/dev/null 2>&1 || true
	sed -e 's/^config passwall-plus /config zirgozar /' 	    -e 's#/etc/passwall-plus#/etc/zirgozar#g' 	    -e 's#/usr/libexec/passwall-plus#/usr/libexec/zirgozar#g' 	    /etc/config/passwall-plus > /etc/config/zirgozar
	# The node lists, the measurements, the traffic history and the routing
	# data. Moved, not copied: the routing data alone is twenty-five
	# megabytes, and a router's flash may not hold it twice.
	for f in /etc/passwall-plus/* /etc/passwall-plus/.[!.]*; do
		[ -e "$$f" ] || continue
		n="$${f##*/}"
		case "$$n" in version|xray-version|version.apk-new|version-opkg) continue ;; esac
		[ ! -e "/etc/zirgozar/$$n" ] || continue
		mv "$$f" /etc/zirgozar/
	done
	# Cores this program downloaded, rather than the one its package ships.
	for c in sing-box hysteria geoview; do
		if [ -x "/usr/libexec/passwall-plus/$$c" ] && [ ! -e "/usr/libexec/zirgozar/$$c" ]; then
			mkdir -p /usr/libexec/zirgozar
			mv "/usr/libexec/passwall-plus/$$c" /usr/libexec/zirgozar/
		fi
	done
	touch /etc/zirgozar/.from-passwall-plus
fi
for config in zirgozar zirgozar_server zirgozar_clients; do
	[ ! -f "/etc/config/$config" ] || chmod 0600 "/etc/config/$config" || exit 1
done
/usr/libexec/zgz-router migrate-xray-path >/dev/null 2>&1 || true
if ! /usr/libexec/zgz-server remove-legacy; then
	echo 'zirgozar: could not migrate the server settings' >&2
	[ ! -f "$upgrade_configs" ] || exit 1
fi
/usr/libexec/zgz-lb retire-console-password >/dev/null 2>&1 || { echo 'zirgozar: could not retire the old HAProxy console password' >&2; exit 1; }
# BEGIN DIRECT DNS COMPATIBILITY MIGRATION
# Apply the compatibility default once to existing installations.
# Keep subsequent administrator choices across package upgrades.
if ! uci -q get zirgozar.config.direct_dns_compatible_migrated | grep -Fxq 1; then
        uci set "zirgozar.config.direct_dns_protocol=" || exit 1
        uci set "zirgozar.config.direct_dns_compatible_migrated=1" || exit 1
        uci commit zirgozar || exit 1
fi
# END DIRECT DNS COMPATIBILITY MIGRATION
# Keep the private snapshot until configuration migrations succeed.
rm -f "$upgrade_configs" || exit 1
/usr/libexec/zgz-nodes retire-patterniha >/dev/null 2>&1 || true
/usr/libexec/zgz-router rebind >/dev/null 2>&1 || true
touch /etc/crontabs/root
sed -i '\|/usr/libexec/zgz-|d' /etc/crontabs/root
echo '*/15 * * * * /usr/libexec/zgz-refresh >/dev/null 2>&1' >> /etc/crontabs/root
echo '*/5 * * * * /usr/libexec/zgz-stats sample >/dev/null 2>&1' >> /etc/crontabs/root
bounded 15 /usr/libexec/zgz-router schedule sync >/dev/null 2>&1 || true
/etc/init.d/cron reload >/dev/null 2>&1
# Verify a real RPC reply and the installed schema; never use SIGHUP reload.
/usr/libexec/zgz-rpc ensure >/dev/null 2>&1 || true
# Always in the boot sequence; the main switch decides whether it runs.
/etc/init.d/zirgozar enable >/dev/null 2>&1
/etc/init.d/zirgozar-clients enable >/dev/null 2>&1
/etc/init.d/zirgozar-clients start >/dev/null 2>&1
/etc/init.d/zirgozar-led enable >/dev/null 2>&1
/etc/init.d/zirgozar-led restart >/dev/null 2>&1
/etc/init.d/zirgozar-server enable >/dev/null 2>&1
# Ahead of the network, so that the Kill switch - when it is on - is in place
# before the first packet; with the setting off it does nothing.
/etc/init.d/zirgozar-killswitch enable >/dev/null 2>&1
# The package manager's remove step took it down for the upgrade; the setting
# says whether it comes back.
/usr/libexec/zgz-rules ks apply >/dev/null 2>&1
/usr/libexec/zgz-deps auto </dev/null >/dev/null 2>&1 &
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null
# Static LuCI assets and caches do not require restarting the web server.
exit 0
endef

define Package/zirgozar/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
# A Kill switch left behind would shut the network with nothing left to
# open it again.
/usr/libexec/zgz-rules ks down >/dev/null 2>&1
/etc/init.d/zirgozar-killswitch disable >/dev/null 2>&1
/etc/init.d/zirgozar-clients stop >/dev/null 2>&1
/etc/init.d/zirgozar-clients disable >/dev/null 2>&1
/etc/init.d/zirgozar-led stop >/dev/null 2>&1
/etc/init.d/zirgozar-led disable >/dev/null 2>&1
/etc/init.d/zirgozar-server stop >/dev/null 2>&1
/etc/init.d/zirgozar-server disable >/dev/null 2>&1
/etc/init.d/zirgozar stop >/dev/null 2>&1
/etc/init.d/zirgozar disable >/dev/null 2>&1
sed -i '\|/usr/libexec/zgz-|d' /etc/crontabs/root 2>/dev/null
/etc/init.d/cron reload >/dev/null 2>&1
exit 0
endef

$(eval $(call BuildPackage,zirgozar))

# Transfer ownership of the former UI files without removing user settings.
define Package/zirgozar/CONTROL +=

Replaces: luci-app-zirgozar
endef
APK_SCRIPTS_zirgozar += --info "replaces:luci-app-zirgozar"
