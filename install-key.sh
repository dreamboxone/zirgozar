#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Register the persistent project key before installing packages.
set -eu
umask 077
fail() { printf 'Zirgozar key: %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail 'Run as root.'
[ -r /etc/openwrt_release ] || fail 'OpenWrt is required.'
case "$#" in
    0) source_file='' ;;
    2) [ "$1" = '--file' ] && [ -f "$2" ] || fail 'Usage: install-key.sh [--file PUBLIC_KEY]'; source_file=$2 ;;
    *) fail 'Usage: install-key.sh [--file PUBLIC_KEY]' ;;
esac
if command -v apk >/dev/null 2>&1 && [ -d /lib/apk ]; then
    name=zirgozar.pem
    expected=5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5
    directory=/etc/apk/keys
    filename=$name
elif command -v opkg >/dev/null 2>&1; then
    name=zirgozar-usign.pub
    expected=3fe78a04cab32718175e46488c3386151483a1256b48ed9a3c93b7a3d4df3bc0
    directory=/etc/opkg/keys
    filename=993e47c0a35d38ee
    command -v usign >/dev/null || fail 'usign is required.'
else
    fail 'No supported package manager found.'
fi
verify() {
    printf '%s  %s\n' "$expected" "$1" | sha256sum -c - >/dev/null || return 1
    if [ "$name" = zirgozar-usign.pub ]; then
        [ "$(usign -F -p "$1")" = "$filename" ]
    fi
}
# Do not replace an unexpected existing key or modify the official keyring.
if [ -e "$directory/$filename" ] || [ -L "$directory/$filename" ]; then
    [ -f "$directory/$filename" ] && [ ! -L "$directory/$filename" ] &&
        verify "$directory/$filename" || fail 'Existing project key is invalid. No key was replaced.'
    printf 'Zirgozar signing key already trusted: %s\n' "$directory/$filename"
    exit 0
fi
mkdir -p "$directory"
work=$(mktemp "$directory/.zirgozar-key.XXXXXX")
trap 'rm -f "$work"' EXIT
trap 'exit 1' HUP INT TERM
if [ -n "$source_file" ]; then
    cp "$source_file" "$work"
else
    wget -4 -T 60 -O "$work" "https://dreamboxone.github.io/zirgozar/$name" || fail 'Key download failed.'
fi
verify "$work" || fail 'Public key verification failed.'
chmod 0644 "$work"
mv "$work" "$directory/$filename"
printf 'Zirgozar signing key trusted: %s\n' "$directory/$filename"
