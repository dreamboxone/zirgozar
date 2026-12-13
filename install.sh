#!/bin/sh
# Install the latest Zirgozar release on OpenWrt (BusyBox ash or Bash).
set -eu

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
fetch() { wget -4 -T 90 -O "$1" "$2"; }

[ "$(id -u)" -eq 0 ] || die 'Run this script as root on the router.'
[ -r /etc/openwrt_release ] || die 'Only OpenWrt firmware is supported.'
. /etc/openwrt_release
[ -n "${DISTRIB_RELEASE:-}" ] || die 'Cannot determine the OpenWrt version.'
[ -n "${DISTRIB_ARCH:-}" ] || die 'Cannot determine the package architecture.'
case "$DISTRIB_ARCH" in *[!a-zA-Z0-9_-]*) die 'Invalid package architecture.' ;; esac
for tool in wget jsonfilter sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || die "Required command not found: $tool"
done

# Use the firmware's package manager, including vendor builds and snapshots.
if command -v opkg >/dev/null 2>&1; then
    manager=opkg
elif command -v apk >/dev/null 2>&1; then
    manager=apk
else
    die 'Neither opkg nor apk was found.'
fi
printf 'OpenWrt %s, architecture %s, package manager %s\n' "$DISTRIB_RELEASE" "$DISTRIB_ARCH" "$manager"

work=$(mktemp -d /tmp/zirgozar-install.XXXXXX)
trap 'rm -f "$work"/*; rmdir "$work"' EXIT
trap 'exit 1' HUP INT TERM
fetch "$work/release.json" https://api.github.com/repos/dreamboxone/zirgozar/releases/latest
tag=$(jsonfilter -i "$work/release.json" -e '@.tag_name')
case "$tag" in v[0-9]*) ;; *) die 'Cannot determine the latest release.' ;; esac
version=${tag#v}
case "$version" in *[!a-zA-Z0-9.+_-]*) die 'Invalid release version.' ;; esac
if [ "$manager" = apk ]; then
    package="zirgozar-$version.$DISTRIB_ARCH.apk"
else
    package="zirgozar_${version}_${DISTRIB_ARCH}.ipk"
fi
asset_url=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$package\"].url")
[ -n "$asset_url" ] || die "Package $package was not found in release $tag."
case "$asset_url" in https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/[0-9]*) ;; *) die 'Invalid package URL.' ;; esac
wget -4 -T 90 --header='Accept: application/octet-stream' -O "$work/$package" "$asset_url"

if [ "$manager" = apk ]; then
    key_hash=5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5 # gitleaks:allow -- SHA-256 of the public APK signing key
    if ! printf '%s  %s\n' "$key_hash" /etc/apk/keys/zirgozar.pem | sha256sum -c - >/dev/null 2>&1; then
        fetch "$work/zirgozar.pem" "https://github.com/dreamboxone/zirgozar/releases/download/$tag/zirgozar.pem"
        printf '%s  %s\n' "$key_hash" "$work/zirgozar.pem" | sha256sum -c - || die 'APK signing key checksum mismatch.'
        chmod 0644 "$work/zirgozar.pem"
        mkdir -p /etc/apk/keys
        mv "$work/zirgozar.pem" /etc/apk/keys/zirgozar.pem
    fi
    apk update
    apk add --upgrade "$work/$package"
else
    opkg update
    # Download the replacement and rollback packages before touching DNS.
    if opkg status dnsmasq | grep -q '^Status: .* installed$' &&
        ! opkg status dnsmasq-full | grep -q '^Status: .* installed$'; then
        backup=/tmp/zirgozar-dnsmasq-backup
        [ ! -e "$backup" ] || die "Backup already exists: $backup; check it before retrying."
        mkdir "$backup"
        cp -p /etc/config/dhcp "$backup/dhcp.keep"
        opkg --cache "$backup" install --download-only dnsmasq-full
        (cd "$backup" && opkg download dnsmasq)
        set -- "$backup"/dnsmasq_*.ipk
        [ "$#" -eq 1 ] && [ -s "$1" ] || die "DNS rollback package missing; backup: $backup"
        opkg --force-depends remove dnsmasq
        if ! opkg --cache "$backup" install dnsmasq-full; then
            opkg install "$1" || die "DNS rollback failed; restore packages and dhcp.keep from $backup"
            cp -p "$backup/dhcp.keep" /etc/config/dhcp
            /etc/init.d/dnsmasq restart
            die "dnsmasq-full installation failed; dnsmasq restored. Backup: $backup"
        fi
        cp -p "$backup/dhcp.keep" /etc/config/dhcp
        /etc/init.d/dnsmasq restart
        printf 'DNS/DHCP backup saved in %s\n' "$backup"
    fi
    opkg install "$work/$package"
fi
printf 'Zirgozar %s installed. Open Services > Zirgozar in LuCI and refresh with Ctrl+F5.\n' "$version"
