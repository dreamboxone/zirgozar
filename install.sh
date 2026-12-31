#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Install the latest Zirgozar release on OpenWrt (BusyBox ash or Bash).
set -eu

pkg_exec() { "$@"; }
# Keep this function identical in install.sh and zgz-common.sh.
pkg_network() {
	(
	umask 077
	dir="$(mktemp -d /tmp/zgz-feed.XXXXXX)" || exit 1
	trap 'rm -f "$dir/log" "$dir/feeds"; rmdir "$dir"' EXIT
	rc=0
	if [ -n "${ZGZ_FEED_STATE:-}" ] && [ -f "$ZGZ_FEED_STATE" ]; then
		echo 'Previous connection failed' >"$dir/log"
		rc=1
	else
		pkg_exec "$@" >"$dir/log" 2>&1 || rc=$?
	fi
	cat "$dir/log"
	if grep -qiE 'signature (check )?failed|untrusted signature|certificate verification failed|checksum mismatch|hash mismatch' "$dir/log"; then exit 1; fi
	[ "$rc" != 0 ] || exit 0
	# Never retry an authenticity failure or replay a partially applied transaction.
	grep -qiE 'signature|certificate|untrusted|checksum|hash mismatch|BAD archive|BAD data|SSL|TLS|conflict|no space|incompatible|^Configuring |^\( *[0-9]+/[0-9]+\) (Installing|Upgrading|Removing)' "$dir/log" && exit "$rc"
	grep -qiE 'timed? out|timeout|connection (failed|refused|reset)|temporary error|name resolution|resolve|network unreachable|network is unreachable|HTTP[^0-9]*(404|5[0-9][0-9])|failed to download' "$dir/log" || exit "$rc"
	pm=$1
	shift
	case "$pm" in
		apk)
			for list in /etc/apk/repositories.d/distfeeds.list /etc/apk/repositories.d/zirgozar-kmods.list; do
				[ -r "$list" ] || continue
				sed -nE 's#^https?://downloads\.openwrt\.org/((releases/|snapshots/)[A-Za-z0-9_./+~-]+)$#https://mirror-03.infra.openwrt.org/\1#p' "$list"
			done >"$dir/feeds"
			set -- --repositories-file "$dir/feeds" "$@"
			;;
		opkg)
			grep -Eq '^option[[:space:]]+check_signature([[:space:]]+1)?[[:space:]]*$' /etc/opkg.conf || exit "$rc"
			if grep -Eq '^option[[:space:]]+(check_signature[[:space:]]+0|no_check_certificate|force_signature)' /etc/opkg.conf; then exit "$rc"; fi
			export OPKG_CONF_DIR="$dir"
			grep -E '^(dest|lists_dir|arch|option)[[:space:]]' /etc/opkg.conf >"$dir/feeds" || exit "$rc"
			sed -nE 's#^(src/gz[[:space:]]+[^[:space:]]+[[:space:]]+)https?://downloads\.openwrt\.org/((releases/|snapshots/)[A-Za-z0-9_./+~-]+)$#\1https://mirror-03.infra.openwrt.org/\2#p' /etc/opkg/distfeeds.conf >>"$dir/feeds" || exit "$rc"
			set -- -f "$dir/feeds" "$@"
			;;
		*) exit "$rc" ;;
	esac
	grep -q 'https://mirror-03.infra.openwrt.org/' "$dir/feeds" || exit "$rc"
	echo "Retrying with the OpenWrt infrastructure mirror" >&2
	if [ "$3" != update ] && [ ! -f "${ZGZ_FEED_STATE:-}" ]; then
		pkg_exec "$pm" "$1" "$2" update || exit 1
	fi
	pkg_exec "$pm" "$@" || exit $?
	if [ -n "${ZGZ_FEED_STATE:-}" ]; then : > "$ZGZ_FEED_STATE"; fi
	)
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
fetch() { wget -4 -T 90 -O "$1" "$2"; }
fetch_asset() {
    asset_name=$2
    asset_url=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$asset_name\"].url")
    [ -n "$asset_url" ] || die "Asset $asset_name was not found in release $tag."
    case "$asset_url" in https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/[0-9]*) ;; *) die 'Invalid asset URL.' ;; esac
    wget -4 -T 90 --header='Accept: application/octet-stream' -O "$1" "$asset_url"
}

# Universal packages use the exact-release signed project feed for the two
# native prerequisites on historical releases. The architecture packages
# resolve system dependencies through the router's native OpenWrt feeds.
valid_version() { [ "$(printf '%s\n' "$1" | wc -l)" = 1 ] && printf '%s\n' "$1" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+$'; }

# Select only stable application tags, never component releases or drafts.
stable_app_tag() (
    i=0
    while [ "$i" -lt 10 ]; do
        candidate=$(jsonfilter -i "$1" -e "@[$i].tag_name" 2>/dev/null) || return 1
        [ -n "$candidate" ] || return 1
        draft=$(jsonfilter -i "$1" -e "@[$i].draft" 2>/dev/null) || return 1
        prerelease=$(jsonfilter -i "$1" -e "@[$i].prerelease" 2>/dev/null) || return 1
        if [ "$draft" = false ] && [ "$prerelease" = false ] &&
            printf '%s\n' "$candidate" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+$'; then
            printf '%s\n' "$candidate"
            return 0
        fi
        i=$((i + 1))
    done
    return 1
)

online_installed() {
    if [ "$manager" = apk ]; then
        online_list=$(apk --no-network list --installed "$1") || return 1
        printf '%s\n' "$online_list" | awk -v p="$1-" 'index($1,p)==1 { print substr($1,length(p)+1) }'
    else
        online_list=$(opkg status "$1") || { [ -z "$online_list" ] || return 1; }
        printf '%s\n' "$online_list" | awk '/^Version: / { v=$2 } /^Status: .* installed$/ { print v; v="" }'
    fi
}

online_no_downgrade() {
    online_current=$(online_installed "$1") || die "Cannot inspect $1."
    [ -n "$online_current" ] || return 0
    if [ "$manager" = apk ]; then
        case "$(apk version -t "$online_current" "$2")" in '<'|'=') : ;; *) die "Refusing to downgrade $1." ;; esac
    else
        opkg compare-versions "$online_current" "<=" "$2" || die "Refusing to downgrade $1."
    fi
}

online_key() {
    [ -f "$1" ] && [ ! -L "$1" ] &&
        printf '%s  %s\n' "$2" "$1" | sha256sum -c - >/dev/null ||
        die 'Register the trusted Zirgozar signing key first (install-key.sh).'
}

# Bootstrap only the pinned public APK key. Never replace an unexpected
# existing key or import a key before verifying its exact digest.
online_apk_key() (
    online_register_key /etc/apk/keys/zirgozar.pem 5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5 zirgozar.pem
)

online_register_key() (
    key=$1; hash=$2; name=$3
    if [ -e "$key" ] || [ -L "$key" ]; then
        online_key "$key" "$hash"
        exit 0
    fi
    umask 077
    mkdir -p "${key%/*}"
    pending=$(mktemp "${key%/*}/.zirgozar-key.XXXXXX") || die 'Cannot prepare project key.'
    trap 'rm -f "$pending"' EXIT
    trap 'exit 1' HUP INT TERM
    if [ -n "$bundle" ]; then
        [ -f "$bundle/$name" ] && [ ! -L "$bundle/$name" ] || die 'Project public key is missing from this ZIP.'
        cp "$bundle/$name" "$pending" || die 'Cannot copy project key.'
    else
        fetch "$pending" "https://dreamboxone.github.io/zirgozar/$name" || die 'Project public key download failed.'
    fi
    online_key "$pending" "$hash"
    chmod 0644 "$pending"
    # Same-directory hard link publishes atomically without overwriting a key.
    if ! ln "$pending" "$key"; then
        online_key "$key" "$hash"
    fi
    online_key "$key" "$hash"
    printf 'Zirgozar signing key trusted: %s\n' "$key"
)

online_apk_metadata() {
    online_meta=$(apk --keys-dir "$work/project-keys" adbdump "$1") || die 'Cannot read APK metadata.'
    online_meta=$(printf '%s\n' "$online_meta" | sed -n '/^info:/,/^paths:/p')
    [ "$(printf '%s\n' "$online_meta" | sed -n 's/^  name: //p')" = "$2" ] &&
        [ "$(printf '%s\n' "$online_meta" | sed -n 's/^  version: //p')" = "$3" ] &&
        [ "$(printf '%s\n' "$online_meta" | sed -n 's/^  arch: //p')" = "$4" ] || die 'APK package identity mismatch.'
}

online_opkg_check() {
    online_key /etc/opkg/keys/993e47c0a35d38ee 3fe78a04cab32718175e46488c3386151483a1256b48ed9a3c93b7a3d4df3bc0
    grep -Eq '^option[[:space:]]+check_signature([[:space:]]+1)?[[:space:]]*$' /etc/opkg.conf || die 'Enable OPKG signature checking first.'
    if grep -Eq '^option[[:space:]]+(check_signature[[:space:]]+0|no_check_certificate|force_signature)' /etc/opkg.conf; then die 'Unsafe OPKG configuration.'; fi
}

online_ipk_fetch() {
    # The uncompressed index has already been checked with the pinned usign
    # key. Require one exact name, version and architecture, then check bytes.
    online_record=$(awk -v wanted="$1" -v ver="$2" -v arch="$3" '
        BEGIN { RS=""; FS="\n" }
        {
            p=v=a=f=h=""
            for (i=1;i<=NF;i++) {
                if ($i ~ /^Package: /) p=substr($i,10)
                if ($i ~ /^Version: /) v=substr($i,10)
                if ($i ~ /^Architecture: /) a=substr($i,15)
                if ($i ~ /^Filename: /) f=substr($i,11)
                if ($i ~ /^SHA256sum: /) h=substr($i,12)
            }
            sub(/^\.\//,"",f)
            if (p==wanted && v==ver && a==arch) { print f "|" h; n++ }
        }
        END { if (n!=1) exit 1 }
    ' "$work/Packages") || die "Signed index has no unique $1 $2 for $3."
    online_filename=${online_record%%|*}
    online_digest=${online_record#*|}
    [ "$online_filename" = "${1}_${2}_${3}.ipk" ] || die 'Invalid signed IPK filename.'
    printf '%s\n' "$online_digest" | grep -Eq '^[0-9a-f]{64}$' || die 'Invalid signed IPK digest.'
    # The app is the public release asset; its digest must also appear in the
    # signed native index. The other packages are downloaded from that feed.
    if [ "$1" = zirgozar ]; then
        fetch_asset "$4" "$package" || die 'Application download failed.'
    else
        fetch "$4" "$online_feed/$online_filename" || die "Dependency download failed: $1."
    fi
    printf '%s  %s\n' "$online_digest" "$4" | sha256sum -c - || die 'IPK signature-index checksum mismatch.'
}

online_dns_restore() {
    if [ -n "$(online_installed dnsmasq-full)" ]; then
        opkg remove dnsmasq-full || die "DNS rollback requires manual repair: $dns_backup"
    fi
    opkg install "$dns_rollback" || die "DNS rollback failed: $dns_backup"
    cp -p "$dns_backup/dhcp" /etc/config/dhcp
    cp -p "$dns_backup/dnsmasq.conf" /etc/dnsmasq.conf
    /etc/init.d/dnsmasq restart || die "DNS restart failed: $dns_backup"
}

online_dns_prepare() {
    dns_version=$(online_installed dnsmasq) || die 'Cannot inspect DNS packages.'
    [ -n "$dns_version" ] && [ -z "$(online_installed dnsmasq-full)" ] || return 0
    # Keep the replacement and an authenticated recovery package available.
    # Stable feeds may no longer contain the firmware's original version.
    dns_backup=$(mktemp -d /tmp/zirgozar-dnsmasq-backup.XXXXXX)
    cp -p /etc/config/dhcp /etc/dnsmasq.conf "$dns_backup/"
    pkg_network opkg --cache "$dns_backup" install --download-only dnsmasq-full || die "Cannot download DNS replacement: $dns_backup"
    (cd "$dns_backup" && pkg_network opkg download dnsmasq) || die "Cannot download DNS rollback: $dns_backup"
    set -- "$dns_backup/dnsmasq_"*"_${DISTRIB_ARCH}.ipk"
    [ "$#" = 1 ] && [ -s "$1" ] || die "DNS recovery archive missing or ambiguous: $dns_backup"
    dns_rollback=$1
    dns_recovery_version=${dns_rollback##*/}
    dns_recovery_version=${dns_recovery_version#dnsmasq_}
    dns_recovery_version=${dns_recovery_version%_${DISTRIB_ARCH}.ipk}
    printf '%s\n' "$dns_recovery_version" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9.+~_-]*$' || die 'Invalid DNS recovery version.'
    opkg compare-versions "$dns_version" "<=" "$dns_recovery_version" || die 'DNS recovery would downgrade the installed package.'
    if [ "$dns_recovery_version" != "$dns_version" ]; then
        set -- "$dns_backup/dnsmasq-full_${dns_recovery_version}_${DISTRIB_ARCH}.ipk"
        [ -s "$1" ] || die 'DNS recovery and replacement versions differ.'
        printf 'DNS recovery will use authenticated dnsmasq %s instead of %s if needed.\n' "$dns_recovery_version" "$dns_version"
    fi
    opkg --noaction remove dnsmasq || die 'Stock DNS cannot be safely removed.'
    opkg remove dnsmasq || die "Could not remove stock DNS: $dns_backup"
    cp -p "$dns_backup/dhcp" /etc/config/dhcp
    cp -p "$dns_backup/dnsmasq.conf" /etc/dnsmasq.conf
    if ! pkg_network opkg --cache "$dns_backup" install dnsmasq-full; then
        online_dns_restore
        die "DNS replacement failed; original DNS restored: $dns_backup"
    fi
    cp -p "$dns_backup/dhcp" /etc/config/dhcp
    cp -p "$dns_backup/dnsmasq.conf" /etc/dnsmasq.conf
    if ! /etc/init.d/dnsmasq restart; then
        online_dns_restore
        die "DNS restart failed; original DNS restored: $dns_backup"
    fi
}

install_universal() {
    printf '%s\n' "$DISTRIB_RELEASE" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die 'No exact project feed for this firmware.'
    online_feed="https://dreamboxone.github.io/zirgozar/openwrt-$DISTRIB_RELEASE/$DISTRIB_ARCH"
    main="$work/$package"
    if [ "$manager" = apk ]; then
        online_apk_key || die 'Project signing key setup failed.'
        mkdir "$work/project-keys"
        cp /etc/apk/keys/zirgozar.pem "$work/project-keys/zirgozar.pem"
        native="$work/zirgozar-native-$version.apk"
        sstp="$work/sstp-client-1.0.22-r3.apk"
        fetch_asset "$main" "$package" || die 'Application download failed.'
        fetch "$native" "$online_feed/${native##*/}" || die 'Native helper unavailable for this firmware.'
        fetch "$sstp" "$online_feed/${sstp##*/}" || die 'SSTP unavailable for this firmware.'
        apk --keys-dir "$work/project-keys" verify "$main" "$native" "$sstp" || die 'Project package signature rejected.'
        online_apk_metadata "$main" zirgozar "$version" noarch
        online_apk_metadata "$native" zirgozar-native "$version" "$DISTRIB_ARCH"
        online_apk_metadata "$sstp" sstp-client 1.0.22-r3 "$DISTRIB_ARCH"
    else
        online_opkg_check
        native="$work/zirgozar-native_${version}_${DISTRIB_ARCH}.ipk"
        sstp="$work/sstp-client_1.0.22-r3_${DISTRIB_ARCH}.ipk"
        fetch "$work/Packages.gz" "$online_feed/Packages.gz" || die 'Signed project feed unavailable for this firmware.'
        fetch "$work/Packages.sig" "$online_feed/Packages.sig" || die 'Project feed signature unavailable.'
        gzip -dc "$work/Packages.gz" > "$work/Packages" || die 'Invalid project feed index.'
        usign -V -p /etc/opkg/keys/993e47c0a35d38ee -m "$work/Packages" -x "$work/Packages.sig" || die 'Project feed signature rejected.'
        online_ipk_fetch zirgozar "$version" all "$main"
        online_ipk_fetch zirgozar-native "$version" "$DISTRIB_ARCH" "$native"
        online_ipk_fetch sstp-client 1.0.22-r3 "$DISTRIB_ARCH" "$sstp"
    fi
    online_no_downgrade zirgozar "$version"
    online_no_downgrade zirgozar-native "$version"
    online_no_downgrade sstp-client 1.0.22-r3
    if [ "$(online_installed sstp-client)" = 1.0.22-r3 ]; then
        sstpc --version 2>/dev/null | grep -Fxq 'Zirgozar TLS policy: 1' || die 'Installed SSTP policy differs.'
    fi
    pkg_network "$manager" update || die 'Could not refresh the native repositories.'
    if [ "$manager" = apk ]; then
        pkg_network apk add --simulate --upgrade "$main" "$native" "$sstp" || die 'Native dependency resolution failed.'
        pkg_network apk add --upgrade "$main" "$native" "$sstp" || die 'Native installation failed.'
    else
        dns_backup=''
        online_dns_prepare
        if ! pkg_network opkg --noaction install "$main" "$native" "$sstp"; then
            [ -z "$dns_backup" ] || online_dns_restore
            die 'Native dependency resolution failed.'
        fi
        pkg_network opkg install "$main" "$native" "$sstp" || die 'Native installation failed.'
    fi
    [ "$(online_installed zirgozar)" = "$version" ] && [ "$(cat /etc/zirgozar/version)" = "$version" ] &&
        [ "$(online_installed zirgozar-native)" = "$version" ] && [ "$(online_installed sstp-client)" = 1.0.22-r3 ] || die 'Installed package version mismatch.'
    sstpc --version 2>/dev/null | grep -Fxq 'Zirgozar TLS policy: 1' || die 'Installed SSTP policy verification failed.'
    [ -x /usr/libexec/zirgozar/hev-socks5-tproxy ] && [ -x /usr/libexec/zirgozar/zgz-amnezia ] || die 'Native helper missing.'
}

install_portable() {
    online_no_downgrade zirgozar "$version"
    if [ "$manager" = apk ]; then
        package="zirgozar-portable-$version.$DISTRIB_ARCH.apk"
        online_apk_key || die 'Project signing key setup failed.'
        mkdir "$work/project-keys"
        cp /etc/apk/keys/zirgozar.pem "$work/project-keys/zirgozar.pem"
        portable_asset "$work/$package" "$package" || die 'Cannot read the application package.'
        apk --keys-dir "$work/project-keys" verify "$work/$package" || die 'Project package signature rejected.'
        online_apk_metadata "$work/$package" zirgozar "$version" "$DISTRIB_ARCH"
        # Preserve optional transport packages already installed by an older
        # Zirgozar release, even if they were only implicit APK dependencies.
        set -- "$work/$package"
        for dep in iptables-mod-tproxy iptables-mod-conntrack-extra ppp xl2tpd ppp-mod-pppol2tp kmod-l2tp kmod-pppol2tp ppp-mod-pptp kmod-mppe libopenssl-legacy strongswan-default strongswan-swanctl strongswan-mod-openssl strongswan-mod-eap-identity strongswan-mod-eap-md5 strongswan-mod-eap-mschapv2 strongswan-mod-md4 strongswan-mod-md5 kmod-xfrm-interface kmod-crypto-gcm kmod-crypto-seqiv wireguard-tools kmod-wireguard; do
            if apk --no-network info -e "$dep" >/dev/null 2>&1; then set -- "$@" "$dep"; fi
        done
        pkg_network apk update || die 'Could not refresh the native repositories.'
        pkg_network apk add --simulate --upgrade "$@" || die 'Native dependency resolution failed.'
        pkg_network apk add --upgrade "$@" || die 'Native installation failed.'
    else
        package="zirgozar-portable_${version}_${DISTRIB_ARCH}.ipk"
        online_register_key /etc/opkg/keys/993e47c0a35d38ee 3fe78a04cab32718175e46488c3386151483a1256b48ed9a3c93b7a3d4df3bc0 zirgozar-usign.pub
        online_opkg_check
        portable_asset "$work/PORTABLE-SHA256SUMS" PORTABLE-SHA256SUMS || die 'Application checksums unavailable.'
        portable_asset "$work/PORTABLE-SHA256SUMS.sig" PORTABLE-SHA256SUMS.sig || die 'Application signature unavailable.'
        usign -V -p /etc/opkg/keys/993e47c0a35d38ee -m "$work/PORTABLE-SHA256SUMS" -x "$work/PORTABLE-SHA256SUMS.sig" || die 'Application signature rejected.'
        digest=$(awk -v file="$package" '$2 == file { print $1; n++ } END { if (n != 1) exit 1 }' "$work/PORTABLE-SHA256SUMS") ||
            die 'Signed package unavailable for this architecture.'
        printf '%s\n' "$digest" | grep -Eq '^[0-9a-f]{64}$' || die 'Invalid signed package checksum.'
        portable_asset "$work/$package" "$package" || die 'Cannot read the application package.'
        printf '%s  %s\n' "$digest" "$work/$package" | sha256sum -c - || die 'Application checksum mismatch.'
        pkg_network opkg update || die 'Could not refresh the native repositories.'
        dns_backup=''
        online_dns_prepare
        if ! pkg_network opkg --noaction install "$work/$package"; then
            [ -z "$dns_backup" ] || online_dns_restore
            die 'Native dependency resolution failed.'
        fi
        pkg_network opkg install "$work/$package" || die 'Native installation failed.'
    fi
    [ "$(online_installed zirgozar)" = "$version" ] && [ "$(cat /etc/zirgozar/version)" = "$version" ] ||
        die 'Installed package version mismatch.'
    [ -x /usr/libexec/zirgozar/hev-socks5-tproxy ] && [ -x /usr/libexec/zirgozar/zgz-amnezia ] ||
        die 'Native helper missing.'
    if [ "${ZGZ_DEFER_RESTART:-0}" != 1 ] && command -v uci >/dev/null 2>&1 &&
        [ "$(uci -q get zirgozar.config.enabled || true)" = 1 ]; then
        /etc/init.d/zirgozar restart || die 'Package installed, but restarting Zirgozar failed.'
    fi
}

portable_asset() {
    if [ -z "$bundle" ]; then
        fetch_asset "$1" "$2"
    else
        [ -f "$bundle/$2" ] && [ ! -L "$bundle/$2" ] && cp "$bundle/$2" "$1"
    fi
}

# The architecture-only package is a signed bootstrap for fresh installs and
# routers whose installed updater predates complete carriers. Extract it, but
# never install it before the complete offline transaction has been planned.
install_complete_apk() {
    fetch_asset "$work/COMPLETE_LAYOUT" COMPLETE_LAYOUT || die 'Complete release layout missing.'
    [ "$(cat "$work/COMPLETE_LAYOUT")" = complete-apk-v1 ] || die 'Invalid complete release layout.'
    mkdir -p "$work/keys" "$work/bootstrap"
    cp /etc/apk/keys/zirgozar.pem "$work/keys/zirgozar.pem"
    apk --keys-dir "$work/keys" verify "$work/$package" || die 'Bootstrap package signature rejected.'
    apk --keys-dir "$work/keys" extract --destination "$work/bootstrap" --no-chown "$work/$package" || die 'Bootstrap extraction failed.'
    helper="$work/bootstrap/usr/libexec/zgz-complete-install"
    [ -f "$helper" ] && [ -x "$helper" ] || die 'Signed bootstrap has no complete installer.'
    identity=$(sh "$helper" identity) || die 'Cannot determine complete package identity.'
    case "$identity" in ''|*[!a-zA-Z0-9_.-]*) die 'Invalid complete package identity.' ;; esac
    carrier="zirgozar-complete-$version.$identity.apk"
    fetch_asset "$work/$carrier" "$carrier" || die 'Complete package unavailable for this firmware.'
    apk --keys-dir "$work/keys" verify "$work/$carrier" || die 'Complete package signature rejected.'
    sh "$helper" plan "$work/$carrier" "$version" || die 'Offline dependency check failed.'
    sh "$helper" install "$work/$carrier" "$version" || die 'Complete offline installation failed.'
}

install_complete_ipk() {
    kernel=6.6.127~50daf8372d971124fb3519e8d87e02ae-r1
    [ "$(uname -r)" = 6.6.127 ] &&
        opkg status kernel | grep -Fxq "Version: $kernel" || die 'Unsupported kernel ABI.'
    carrier="zirgozar-complete-$version-openwrt-24.10.6-x86_64.tar.gz"
    fetch_asset "$work/$carrier" "$carrier" || die 'Complete IPK unavailable.'
    digest=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$carrier\"].digest")
    actual=$(sha256sum "$work/$carrier" | awk '{print $1}')
    [ "${#actual}" = 64 ] && [ "$digest" = "sha256:$actual" ] || die 'Complete IPK checksum mismatch.'

    mkdir "$work/offline" "$work/opkg-empty"
    printf '%s\n' 'dest root /' 'arch all 1' 'arch noarch 1' 'arch x86_64 10' \
        'option check_signature' > "$work/opkg.conf"
    offline_opkg() {
        (unset OFFLINE_ROOT; OPKG_CONF_DIR="$work/opkg-empty" opkg -f "$work/opkg.conf" "$@")
    }
    tar -xzf "$work/$carrier" -C "$work/offline" || die 'Complete IPK extraction failed.'
    (cd "$work/offline" && sha256sum -c SHA256SUMS) || die 'Complete IPK contents failed verification.'

    main="$work/offline/packages/$package"
    cmp -s "$work/$package" "$main" || die 'Bundled IPK differs from release IPK.'
    full="$work/offline/packages/dnsmasq-full_2.93-r1_x86_64.ipk"
    rollback="$work/offline/rollback/dnsmasq_2.93-r1_x86_64.ipk"
    [ -s "$full" ] && [ -s "$rollback" ] || die 'Incomplete DNS packages.'
    if offline_opkg status dnsmasq | grep -q '^Status: .* installed$'; then
        backup=$(mktemp -d /tmp/zgz-dnsmasq-rollback.XXXXXX)
        cp -p /etc/config/dhcp /etc/dnsmasq.conf "$rollback" "$backup/"
        offline_opkg remove dnsmasq || die "Could not remove stock dnsmasq; backup: $backup"
        cp -p "$backup/dhcp" /etc/config/dhcp
        cp -p "$backup/dnsmasq.conf" /etc/dnsmasq.conf
        set --
        for dependency in "$work/offline/packages/"*.ipk; do
            [ "$dependency" = "$main" ] || set -- "$@" "$dependency"
        done
        if ! offline_opkg install "$@" || ! /etc/init.d/dnsmasq restart; then
            offline_opkg remove dnsmasq-full || true
            offline_opkg install "$backup/$(basename "$rollback")" ||
                die "DNS rollback failed; backup: $backup"
            cp -p "$backup/dhcp" /etc/config/dhcp
            cp -p "$backup/dnsmasq.conf" /etc/dnsmasq.conf
            /etc/init.d/dnsmasq restart || die "DNS restart failed; backup: $backup"
            die "dnsmasq-full installation failed; DNS restored from $backup"
        fi
    fi
    offline_opkg install "$work/offline/packages/"*.ipk || die 'Complete offline IPK installation failed.'
}

requested=''
bundle=''
case "$#" in
    0) : ;;
    1) [ "$1" = --bundle ] || die 'Usage: install.sh [--version VERSION | --bundle]'
       case "$0" in */*) bundle_dir=${0%/*} ;; *) bundle_dir=. ;; esac
       bundle=$(CDPATH='' cd -- "$bundle_dir" && pwd -P) || die 'Cannot locate the extracted ZIP.' ;;
    2) [ "$1" = --version ] && valid_version "$2" || die 'Usage: install.sh [--version VERSION | --bundle]'; requested=$2 ;;
    *) die 'Usage: install.sh [--version VERSION | --bundle]' ;;
esac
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
ZGZ_FEED_STATE="$work/mirror"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
if [ -n "$bundle" ]; then
    case "$manager" in
        apk) set -- "$bundle"/zirgozar-portable-*."$DISTRIB_ARCH".apk ;;
        opkg) set -- "$bundle"/zirgozar-portable_*_"$DISTRIB_ARCH".ipk ;;
    esac
    [ "$#" = 1 ] && [ -f "$1" ] && [ ! -L "$1" ] || die 'This ZIP does not contain one package for the router architecture and package manager.'
    version=${1##*/}
    case "$manager" in
        apk) version=${version#zirgozar-portable-}; version=${version%."$DISTRIB_ARCH".apk} ;;
        opkg) version=${version#zirgozar-portable_}; version=${version%_"$DISTRIB_ARCH".ipk} ;;
    esac
    valid_version "$version" || die 'Invalid version in the bundled package name.'
    install_portable
    printf 'Zirgozar %s installed. Open Services > Zirgozar in LuCI and refresh with Ctrl+F5.\n' "$version"
    exit 0
fi
release_api=https://api.github.com/repos/dreamboxone/zirgozar/releases
if [ -n "$requested" ]; then
    fetch "$work/release.json" "$release_api/tags/v$requested"
else
    fetch "$work/release.json" "$release_api/latest" || die 'Cannot reach GitHub releases.'
    tag=$(jsonfilter -i "$work/release.json" -e '@.tag_name' 2>/dev/null || true)
    if ! valid_version "${tag#v}" || [ "${tag#v}" = "$tag" ]; then
        fetch "$work/releases.json" "$release_api?per_page=10" || die 'Cannot read application releases.'
        selected=$(stable_app_tag "$work/releases.json") || die 'No stable Zirgozar release found.'
        fetch "$work/release.json" "$release_api/tags/$selected" || die 'Cannot read selected application release.'
        [ "$(jsonfilter -i "$work/release.json" -e '@.tag_name')" = "$selected" ] || die 'Release tag mismatch.'
    fi
fi
tag=$(jsonfilter -i "$work/release.json" -e '@.tag_name')
case "$tag" in v[0-9]*) ;; *) die 'Cannot determine the latest release.' ;; esac
version=${tag#v}
valid_version "$version" || die 'Invalid release version.'
[ -z "$requested" ] || [ "$requested" = "$version" ] || die 'Release version mismatch.'
portable_url=$(jsonfilter -i "$work/release.json" -e '@.assets[@.name="PORTABLE-SHA256SUMS"].url' || true)
if [ -n "$portable_url" ]; then
    install_portable
    printf 'Zirgozar %s installed. Open Services > Zirgozar in LuCI and refresh with Ctrl+F5.\n' "$version"
    exit 0
fi
if [ "$manager" = apk ]; then extension=apk; else extension=ipk; fi
package="luci-app-zirgozar-$version.$extension"
# A historical APK release may have a separate UI asset with the same name.
# Select the new path only when the old architecture-specific asset is absent.
if [ "$manager" = apk ]; then legacy="zirgozar-$version.$DISTRIB_ARCH.apk"; else legacy="zirgozar_${version}_${DISTRIB_ARCH}.ipk"; fi
legacy_url=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$legacy\"].url" || true)
universal_url=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$package\"].url" || true)
if [ -z "$legacy_url" ] && [ -n "$universal_url" ]; then
    install_universal
    printf 'Zirgozar %s installed. Open Services > Zirgozar in LuCI and refresh with Ctrl+F5.\n' "$version"
    exit 0
fi
if [ "$manager" = apk ]; then
    package="zirgozar-$version.$DISTRIB_ARCH.apk"
else
    package="zirgozar_${version}_${DISTRIB_ARCH}.ipk"
fi
fetch_asset "$work/$package" "$package"

if [ "$manager" = opkg ]; then
    digest=$(jsonfilter -i "$work/release.json" -e "@.assets[@.name=\"$package\"].digest")
    actual=$(sha256sum "$work/$package" | awk '{print $1}')
    [ "${#actual}" = 64 ] && [ "$digest" = "sha256:$actual" ] || die 'IPK release checksum mismatch.'
fi

if [ "$manager" = apk ]; then
    online_apk_key || die 'Project signing key setup failed.'
    complete_url=$(jsonfilter -i "$work/release.json" -e '@.assets[@.name="COMPLETE_LAYOUT"].url' || true)
    if [ -n "$complete_url" ]; then
        install_complete_apk
    else
        # Historical releases remain installable during the transition only.
        # Never silently fall back to online dependencies for a new release.
        case "$(apk version -t "$version" 5.10.2-r4)" in
            '<'|'=') ;;
            *) die 'The latest release lacks a complete package layout.' ;;
        esac
        pkg_network apk update
        pkg_network apk add --upgrade "$work/$package"
    fi
elif [ "$DISTRIB_RELEASE" = 24.10.6 ] && [ "${DISTRIB_TARGET:-}" = x86/64 ] &&
    [ "$DISTRIB_ARCH" = x86_64 ] && opkg compare-versions "$version" ">=" 5.10.3-r1; then
    install_complete_ipk
else
    pkg_network opkg update
    # Download the replacement and rollback packages before touching DNS.
    if opkg status dnsmasq | grep -q '^Status: .* installed$' &&
        ! opkg status dnsmasq-full | grep -q '^Status: .* installed$'; then
        backup=/tmp/zirgozar-dnsmasq-backup
        [ ! -e "$backup" ] || die "Backup already exists: $backup; check it before retrying."
        mkdir "$backup"
        cp -p /etc/config/dhcp "$backup/dhcp.keep"
        pkg_network opkg --cache "$backup" install --download-only dnsmasq-full
        (cd "$backup" && pkg_network opkg download dnsmasq)
        set -- "$backup"/dnsmasq_*.ipk
        [ "$#" -eq 1 ] && [ -s "$1" ] || die "DNS rollback package missing; backup: $backup"
        opkg --force-depends remove dnsmasq
        if ! pkg_network opkg --cache "$backup" install dnsmasq-full; then
            opkg install "$1" || die "DNS rollback failed; restore packages and dhcp.keep from $backup"
            cp -p "$backup/dhcp.keep" /etc/config/dhcp
            /etc/init.d/dnsmasq restart
            die "dnsmasq-full installation failed; dnsmasq restored. Backup: $backup"
        fi
        cp -p "$backup/dhcp.keep" /etc/config/dhcp
        /etc/init.d/dnsmasq restart
        printf 'DNS/DHCP backup saved in %s\n' "$backup"
    fi
    pkg_network opkg install "$work/$package"
fi
printf 'Zirgozar %s installed. Open Services > Zirgozar in LuCI and refresh with Ctrl+F5.\n' "$version"
