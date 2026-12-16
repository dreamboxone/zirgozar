#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export SOURCE_DATE_EPOCH=1700000000
for copy in first second; do
    mkdir -p "$work/$copy/source/.git" "$work/$copy/dist"
    if [ "$copy" = first ]; then
        printf 'license\n' > "$work/$copy/source/LICENSE"
        printf 'executable\n' > "$work/$copy/source/core"
    else
        printf 'executable\n' > "$work/$copy/source/core"
        printf 'license\n' > "$work/$copy/source/LICENSE"
    fi
    chmod 755 "$work/$copy/source/core"
    chmod 644 "$work/$copy/source/LICENSE"
    ln -s LICENSE "$work/$copy/source/notice"
    printf 'excluded\n' > "$work/$copy/source/.git/config"
    case "$copy" in first) stamp=1600000000 ;; second) stamp=1650000000 ;; esac
    touch -d "@$stamp" "$work/$copy/source" "$work/$copy/source/core" "$work/$copy/source/LICENSE"
    cp -p "$work/$copy/source/core" "$work/$copy/source/LICENSE" "$work/$copy/dist/"
    sh "$root/build/archive-softfloat.sh" tar "$work/$copy.tar.gz" "$work/$copy" source
    sh "$root/build/archive-softfloat.sh" zip "$work/$copy.zip" "$work/$copy/dist" core LICENSE
done
cmp "$work/first.tar.gz" "$work/second.tar.gz"
cmp "$work/first.zip" "$work/second.zip"
mkdir "$work/extracted"
tar -xzf "$work/first.tar.gz" -C "$work/extracted"
test -x "$work/extracted/source/core"
test "$(readlink "$work/extracted/source/notice")" = LICENSE
test ! -e "$work/extracted/source/.git"
unzip -q "$work/first.zip" -d "$work/extracted/zip"
test -x "$work/extracted/zip/core"
cmp "$work/extracted/zip/LICENSE" "$work/first/dist/LICENSE"
test "$(stat -c %Y "$work/first/dist/core")" = 1600000000
# A failed normalization must not replace an existing output archive.
if SOURCE_DATE_EPOCH=invalid sh "$root/build/archive-softfloat.sh" zip "$work/first.zip" "$work/first/dist" core; then
    exit 1
fi
cmp "$work/first.zip" "$work/second.zip"
echo "Supplemental tar and ZIP archives are repeatable for identical inputs"
