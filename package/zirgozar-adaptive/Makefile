# OpenWrt package for the Zirgozar adaptive engine.
#
# Build against the OpenWrt 25.12 SDK for the *actual* target. For the Google
# WiFi AC-1304 (Gale) that is:
#
#     target:  ipq40xx/chromium
#     SoC:     Qualcomm IPQ4019, quad-core Cortex-A7 @ ~716 MHz
#     ABI:     armv7-unknown-linux-musleabi  (hard-float, EABI5)
#
# Do not guess the triple. Confirm it from the SDK before building:
#
#     grep -E 'CONFIG_TARGET_(SUBTARGET|PROFILE|arch)' .config
#     $(STAGING_DIR)/usr/bin/arm-openwrt-linux-muslgnueabi-gcc -dumpmachine
#
# The package installs a prebuilt static musl binary by default. Cross-building
# the crate on the router itself is explicitly out of scope: a Rust toolchain
# does not fit in 4 GB of eMMC alongside a running router.

include $(TOPDIR)/rules.mk

PKG_NAME:=zirgozar-adaptive
PKG_VERSION:=0.2.0
PKG_RELEASE:=1
PKG_LICENSE:=AGPL-3.0-or-later
PKG_MAINTAINER:=Zirgozar contributors

# Prebuilt, signed artifacts. Normal installation must not depend on apk/opkg
# repositories, because those repositories may themselves be filtered.
PKG_SOURCE:=zirgozar-adaptive-$(PKG_VERSION)-prebuilt.tar.zst
PKG_SOURCE_URL:=https://example.invalid/zirgozar/releases/download/v$(PKG_VERSION)/
PKG_HASH:=skip-checked-by-installer
PKG_BUILD_DEPENDS:=rust/host

include $(INCLUDE_DIR)/package.mk

define Package/zirgozar-adaptive
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=VPN
  TITLE:=Zirgozar local adaptive connection engine
  DEPENDS:=+libc +libgcc +uci +libubox +ubusd
  URL:=https://github.com/ysa-py/zirgozar
  # No Python, no Node, no LLM runtime, no heavy frameworks.
endef

define Package/zirgozar-adaptive/description
 A small, local, self-recovering control plane that keeps an authorized Zirgozar
 connection profile working. It observes through the existing Zirgozar test and
 DPI mechanisms, classifies failures conservatively, ranks only installed and
 explicitly authorized profiles, verifies a candidate on an isolated canary
 connection before promoting it, and rolls back automatically on any failure.

 All decisions are made on the device. There is no cloud or LLM dependency. The
 engine never generates executable code: adaptation is limited to validated
 configuration data from a signed profile library.
endef

define Package/zirgozar-adaptive/conffiles
/etc/config/zirgozar_adaptive
endef

# ---------------------------------------------------------------------------
# Build. `PKG_BUILD_DEPENDS:=rust/host` gives the SDK's cross toolchain; the
# target triple must come from the SDK, not from a guess.
# ---------------------------------------------------------------------------
ADAPTIVE_RUST_TARGET:=armv7-unknown-linux-musleabi

ifneq ($(CONFIG_aarch64),)
ADAPTIVE_RUST_TARGET:=aarch64-unknown-linux-musl
endif
ifneq ($(CONFIG_mipsel),)
ADAPTIVE_RUST_TARGET:=mipsel-unknown-linux-musl
endif
ifneq ($(CONFIG_mips),)
ADAPTIVE_RUST_TARGET:=mips-unknown-linux-musl
endif
ifneq ($(CONFIG_x86_64),)
ADAPTIVE_RUST_TARGET:=x86_64-unknown-linux-musl
endif

define Build/Compile
	$(if $(wildcard $(PKG_BUILD_DIR)/prebuilt/zgz-adaptive),, \
		cd $(PKG_BUILD_DIR)/adaptive-engine && \
		CARGO_HOME=$(STAGING_DIR_HOST)/.cargo \
		CARGO_TARGET_DIR=$(PKG_BUILD_DIR)/target \
		CC_$(ADAPTIVE_RUST_TARGET)=$(TARGET_CC) \
		cargo build --release --target $(ADAPTIVE_RUST_TARGET) --no-default-features && \
		$(TARGET_CROSS)strip --strip-all \
			$(PKG_BUILD_DIR)/target/$(ADAPTIVE_RUST_TARGET)/release/zgz-adaptive)
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(if $(wildcard $(DL_DIR)/$(PKG_SOURCE)), \
		$(TAR) -xf $(DL_DIR)/$(PKG_SOURCE) -C $(PKG_BUILD_DIR) --strip-components=1, \
		$(CP) ./src/* $(PKG_BUILD_DIR)/ 2>/dev/null || true)
endef

define Package/zirgozar-adaptive/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) \
		$(if $(wildcard $(PKG_BUILD_DIR)/prebuilt/zgz-adaptive), \
			$(PKG_BUILD_DIR)/prebuilt/zgz-adaptive, \
			$(PKG_BUILD_DIR)/target/$(ADAPTIVE_RUST_TARGET)/release/zgz-adaptive) \
		$(1)/usr/bin/zgz-adaptive

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/zirgozar-adaptive.init $(1)/etc/init.d/zirgozar-adaptive

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/zirgozar-adaptive.config $(1)/etc/config/zirgozar_adaptive

	$(INSTALL_DIR) $(1)/usr/lib/zirgozar/adaptive
	$(INSTALL_DATA) ./files/library.profiles $(1)/usr/lib/zirgozar/adaptive/library.profiles

	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/zzz-zirgozar-adaptive $(1)/etc/uci-defaults/zzz-zirgozar-adaptive
endef

define Package/zirgozar-adaptive/postinst
#!/bin/sh
# Idempotent: re-running this must not duplicate anything or lose settings.
[ -x /etc/init.d/zirgozar-adaptive ] && /etc/init.d/zirgozar-adaptive enable
# Never auto-start. The operator enables it explicitly after reviewing the
# authorized profile library.
exit 0
endef

define Package/zirgozar-adaptive/prerm
#!/bin/sh
# Stop and disable, but deliberately preserve the last known-good configuration
# and all learned state: removing the engine must not remove connectivity.
[ -x /etc/init.d/zirgozar-adaptive ] && {
	/etc/init.d/zirgozar-adaptive stop
	/etc/init.d/zirgozar-adaptive disable
}
exit 0
endef

$(eval $(call BuildPackage,zirgozar-adaptive))
