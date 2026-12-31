# Upgrade Zirgozar on OpenWrt

Use this guide to update Zirgozar on a router that is keeping its current
OpenWrt firmware. If you also need to change the firmware, follow the
[OpenWrt upgrade guide](https://openwrt.org/docs/guide-user/installation/generic.sysupgrade)
for your device first. APK packages are for OpenWrt 25.12 and later; IPK
packages are for OpenWrt 24.10. Match the package to the firmware and CPU
architecture.

1. Make a configuration backup from **System → Backup / Flash Firmware** in
   LuCI and download it off the router. Keep it private because it can contain
   VPN credentials. Keep a direct LAN connection to the router during the
   upgrade.
2. Leave the existing Zirgozar package installed. Follow the
   [standard installation instructions](../README.en.md#-2-installation)
   to upgrade in place. The installer selects the right package and installs
   missing prerequisites from the router's OpenWrt repositories.
   Use the SSH installer for the first upgrade from a release whose built-in
   updater cannot read the architecture packages. For example, the updater
   shipped in `5.10.2-r4` expects a standalone package named after the router
   architecture. The `5.10.5` release uses a different layout, which causes
   the older updater to report a missing package even on supported hardware.
   The current `zirgozar` package includes LuCI.
3. Check that the version in LuCI matches the release you installed. Verify
   your saved subscriptions, routing settings, server peers and client access
   settings before reconnecting. The upgrade removes the old bundled
   Patterniha subscription only if its settings and nodes are untouched.
   Customized subscriptions are kept.

For installation from a downloaded architecture ZIP, use `sh install.sh --bundle`.
The installer authenticates the local package and uses the same OpenWrt
dependency resolver and DNS preparation as the online installer.

## If the upgrade stops

If the server or HAProxy settings migration fails after the package manager
restores the original configuration, current packages retain a private
snapshot at `/etc/zirgozar/.config-before-upgrade.tar`. Copy it to private
storage off the router before retrying, because a new package transaction can
replace it. Keep the system backup too. Check the package-manager error and
resolve the reported problem before retrying. The package removes its local
snapshot once both migrations succeed.

If you cannot recover access through LuCI, connect over the LAN and use the
router's backup recovery procedure. Older packages may need their matching
configuration backup if you reinstall them.

## Verified upgrade

The official signed x86_64 APK for v5.9.26-r3 was upgraded in place on an
OpenWrt 25.12.6 QEMU guest to a v5.9.26-r4 APK built from
`9fe9832f790cf27dd870daf987b7b97158738a4b` and signed with a disposable lab key.
APK signature verification stayed enabled. The test created a system backup
before upgrading and verified the retained DNS preference, user subscription,
client settings and server configuration. It also checked that the untouched
Patterniha subscription was removed, all three configuration files were
private, and the upgrade snapshot was cleaned up. This run covers the x86_64
APK path in a virtual machine.
