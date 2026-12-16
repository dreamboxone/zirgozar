#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Normalize supplemental archives on the GNU/Linux release build host.
set -eu
umask 022
format=${1:?expected tar or zip}
output=${2:?expected output archive}
directory=${3:?expected input directory}
shift 3
[ "$#" -gt 0 ] || exit 2
epoch=${SOURCE_DATE_EPOCH:-1700000000}
case "$epoch" in ''|*[!0-9]*) echo "Invalid SOURCE_DATE_EPOCH" >&2; exit 2 ;; esac
# ZIP stores DOS timestamps and cannot represent dates before 1980.
# Use an even second, in UTC, for consistent DOS timestamp encoding.
export TZ=UTC LC_ALL=C
output=$(realpath -m "$output")
directory=$(realpath "$directory")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
case "$format" in
    tar)
        tar --sort=name --format=gnu --mtime="@$epoch" --owner=0 --group=0 \
            --numeric-owner --exclude=.git -cf "$work/archive.tar" -C "$directory" -- "$@"
        gzip -n -c "$work/archive.tar" > "$work/archive.tar.gz"
        mv -f "$work/archive.tar.gz" "$output"
        ;;
    zip)
        [ "$epoch" -le 4354819199 ] || { echo "ZIP timestamp out of range" >&2; exit 2; }
        if [ "$epoch" -lt 315532800 ]; then epoch=315532800; fi
        epoch=$((epoch - epoch % 2))
        mkdir "$work/stage"
        for name do
            case "$name" in ''|.*|*/*|-*) echo "Invalid ZIP member name" >&2; exit 2 ;; esac
            [ -f "$directory/$name" ] && [ ! -L "$directory/$name" ] || exit 2
            cp -p "$directory/$name" "$work/stage/$name"
            touch -d "@$epoch" "$work/stage/$name"
        done
        (cd "$work/stage" && zip -X -q "$work/archive.zip" "$@")
        mv -f "$work/archive.zip" "$output"
        ;;
    *) echo "Unsupported archive format" >&2; exit 2 ;;
esac
