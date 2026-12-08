# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# The Rust engine is cross-built by adaptive-engine/build-cross.sh (static
# musl, matching the OpenWrt target's ABI) into prebuilt/<arch>/zgz-adaptive,
# exactly as the xray/sing-box cores are supplied. Nothing is compiled on the
# router.

include $(TOPDIR)/rules.mk

PKG_NAME:=zirgozar-adaptive
PKG_VERSION:=0.2.0
PKG_RELEASE:=1

PKG_MAINTAINER:=routekernel <https://t.me/routekernel1>
PKG_LICENSE:=AGPL-3.0-or-later

include $(INCLUDE_DIR)/package.mk

define Package/zirgozar-adaptive
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Local adaptive profile failover for Zirgozar
  URL:=https://github.com/dreamboxone/zirgozar
  DEPENDS:=+zirgozar +rpcd
endef

define Package/zirgozar-adaptive/description
 A small static Rust daemon that watches the tunnel, classifies failures
 conservatively, and fails over among profiles you explicitly authorize,
 verifying every switch and rolling back on failure. Fully local; no cloud.
endef

define Package/zirgozar-adaptive/conffiles
/etc/config/zirgozar_adaptive
/etc/zirgozar/adaptive-keys
endef

define Build/Compile
endef

define Package/zirgozar-adaptive/install
	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_BIN) ./files/../../../prebuilt/$(ARCH_PACKAGES)/zgz-adaptive $(1)/usr/libexec/zgz-adaptive
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/zirgozar-adaptive.init $(1)/etc/init.d/zirgozar-adaptive
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_DATA) ./files/zirgozar_adaptive.config $(1)/etc/config/zirgozar_adaptive
	$(INSTALL_DIR) $(1)/usr/libexec/rpcd
	$(INSTALL_BIN) ./files/zirgozar-adaptive.rpcd $(1)/usr/libexec/rpcd/zirgozar-adaptive
	$(INSTALL_DIR) $(1)/etc/zirgozar/profiles
endef

define Package/zirgozar-adaptive/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
chmod 0755 /etc/zirgozar /etc/zirgozar/profiles 2>/dev/null
# Boot-enabled, but the UCI switch ships off and no profile is authorized.
/etc/init.d/zirgozar-adaptive enable >/dev/null 2>&1
/etc/init.d/rpcd reload >/dev/null 2>&1
exit 0
endef

define Package/zirgozar-adaptive/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
/etc/init.d/zirgozar-adaptive stop >/dev/null 2>&1
/etc/init.d/zirgozar-adaptive disable >/dev/null 2>&1
exit 0
endef

$(eval $(call BuildPackage,zirgozar-adaptive))
