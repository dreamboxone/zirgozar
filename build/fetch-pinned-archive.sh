#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Download a fixed archive with resumable attempts and authenticate before use.
set -eu

url=$1
digest=$2
archive=$3
partial=$archive.part
alternate=
case "$url" in
    https://downloads.openwrt.org/releases/*)
        alternate="https://mirror.math.princeton.edu/pub/openwrt/${url#https://downloads.openwrt.org/}"
        ;;
esac

valid() {
    printf '%s  %s\n' "$digest" "$1" | sha256sum --check --status
}

if [ -L "$archive" ] || [ -L "$partial" ]; then
    echo 'Refusing a symlinked archive or partial download' >&2
    exit 1
fi
if [ -f "$archive" ] && valid "$archive"; then
    exit 0
fi
rm -f -- "$archive"

attempt=1
while [ "$attempt" -le 12 ]; do
    source=$url
    if [ "$attempt" -gt 4 ] && [ -n "$alternate" ]; then
        source=$alternate
    fi
    status=0
    curl -q --fail --silent --show-error --location \
        --proto '=https' --proto-redir '=https' --http1.1 \
        --connect-timeout 20 --max-time 180 --continue-at - \
        -o "$partial" "$source" || status=$?
    if [ -f "$partial" ] && valid "$partial"; then
        mv -- "$partial" "$archive"
        exit 0
    fi
    # A range-unaware mirror can reject resumption. Restart that attempt.
    if [ "$status" -eq 22 ] || [ "$status" -eq 33 ] || [ "$status" -eq 0 ]; then
        rm -f -- "$partial"
    fi
    if [ "$attempt" -eq 12 ]; then
        echo 'Archive download or SHA-256 verification failed' >&2
        exit 1
    fi
    attempt=$((attempt + 1))
    sleep 5
done
