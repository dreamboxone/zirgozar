#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors

set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(cd "${1:?SDK directory required}" && pwd)"
ARCH="${2:?Architecture required}"
MODE="${3:-build}"
OPENWRT="${4:-25.12.6}"
VERSION="1.0.22-r3"

case "$ARCH" in
    *[!a-zA-Z0-9_-]*|'') exit 1 ;;
esac

case "$OPENWRT" in
    25.12.6)
        FORMAT=apk
        BASE_COMMIT=64900e756efa667774214f9c6b17c113222e01f7
        PACKAGES_COMMIT=093d551675b1119a06ef224d419905e8d6b2af1a
        PKG="$SDK/bin/packages/$ARCH/packages/sstp-client-$VERSION.apk"
        ;;
    25.12.7)
        FORMAT=apk
        BASE_COMMIT=9b2171e9c4934faed2e074f9075c26686b55b505
        PACKAGES_COMMIT=68f46d5b72031fee03fb43cce1ec09899c4e7dc2
        PKG="$SDK/bin/packages/$ARCH/packages/sstp-client-$VERSION.apk"
        ;;
    24.10.6)
        FORMAT=ipk
        BASE_COMMIT=ec8eeaa8fbd3122b9b9e68b7db02707884a19c9c
        PACKAGES_COMMIT=ef7746c5e9ffc9ba128c4cf76e9e22fb52872f7a
        PKG="$SDK/bin/packages/$ARCH/packages/sstp-client_${VERSION}_${ARCH}.ipk"
        ;;
    *)
        echo "Unsupported OpenWrt release" >&2
        exit 1
        ;;
esac

case "$MODE" in
    build)
        test "$(id -u)" != 0

        cd "$SDK"

        test ! -e feeds.conf

        grep -Fx \
            "src-git packages https://git.openwrt.org/feed/packages.git^$PACKAGES_COMMIT" \
            feeds.conf.default

        case "$OPENWRT" in
            25.12.6|25.12.7)
                grep -Fx \
                    "src-git --root=package base https://git.openwrt.org/openwrt/openwrt.git^$BASE_COMMIT" \
                    feeds.conf.default
                ;;
            24.10.6)
                grep -Fx \
                    "src-git-full base https://git.openwrt.org/openwrt/openwrt.git;v24.10.6" \
                    feeds.conf.default

                sed "s|^src-git-full base https://git.openwrt.org/openwrt/openwrt.git;v24.10.6$|src-git base https://git.openwrt.org/openwrt/openwrt.git^$BASE_COMMIT|" \
                    feeds.conf.default > feeds.conf
                ;;
        esac

        ./scripts/feeds update base packages

        test "$(git -C feeds/base rev-parse HEAD)" = "$BASE_COMMIT"
        test "$(git -C feeds/packages rev-parse HEAD)" = "$PACKAGES_COMMIT"

        if [ "$OPENWRT" = "24.10.6" ]; then
            ./scripts/feeds install -p base \
                libevent2 libopenssl ppp resolveip
        fi

        ./scripts/feeds install -p packages sstp-client

        python3 "$ROOT/build/prepare-sstp.py" \
            feeds/packages/net/sstp-client

        make defconfig

        JOBS=2
        if [ "${GITHUB_ACTIONS:-false}" = true ]; then
            CPU_COUNT="$(nproc)"
            MEMORY_KB="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"

            case "$CPU_COUNT" in
                ''|*[!0-9]*) CPU_COUNT=2 ;;
            esac

            case "$MEMORY_KB" in
                ''|*[!0-9]*) MEMORY_KB=0 ;;
            esac

            if [ "$CPU_COUNT" -ge 4 ] &&
               [ "$MEMORY_KB" -ge 8388608 ]; then
                JOBS=4
            fi
        fi

        echo "SSTP compilation jobs: $JOBS"
        make -j"$JOBS" package/feeds/packages/sstp-client/compile V=s
        ;;
    --verify-only)
        ;;
    *)
        exit 1
        ;;
esac

test -s "$PKG"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ "$FORMAT" = apk ]; then

    APK="$SDK/staging_dir/host/bin/apk"

    test -x "$APK"

    "$APK" adbdump "$PKG" > "$WORK/metadata"

    grep -Fx "  name: sstp-client" "$WORK/metadata"
    grep -Fx "  version: $VERSION" "$WORK/metadata"
    grep -Fx "  arch: $ARCH" "$WORK/metadata"

    grep -Eq '^[[:space:]]+- name: sstpc$' "$WORK/metadata"

    grep -Eq '^[[:space:]]+- name: sstp-pppd-plugin\.so$' \
        "$WORK/metadata"

else

    tar -tzf "$PKG" > "$WORK/members"

    for part in control data; do
        member="$(grep -Ex "(\./)?$part\.tar\.gz" "$WORK/members")"
        tar -xOzf "$PKG" "$member" > "$WORK/$part.tar.gz"
    done

    member="$(tar -tzf "$WORK/control.tar.gz" |
        grep -Ex '(\./)?control')"

    tar -xOzf "$WORK/control.tar.gz" "$member" > "$WORK/control"

    grep -Fx 'Package: sstp-client' "$WORK/control"
    grep -Fx "Version: $VERSION" "$WORK/control"
    grep -Fx "Architecture: $ARCH" "$WORK/control"

    tar -tzf "$WORK/data.tar.gz" > "$WORK/metadata"

    grep -Ex '(\./)?usr/bin/sstpc' "$WORK/metadata"

    grep -Ex '(\./)?usr/lib/sstp-pppd-plugin\.so' \
        "$WORK/metadata"

fi

if grep -Fq 'chap-secrets' "$WORK/metadata"; then
    echo "ERROR: PPP credential file conflict" >&2
    exit 1
fi

sha256sum "$PKG"

echo "SSTP package metadata verified: $OPENWRT / $ARCH / $FORMAT"
