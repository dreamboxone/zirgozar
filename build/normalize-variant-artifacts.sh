#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Normalize single- and multi-artifact download layouts without merging duplicates.
set -eu
[ "$#" -eq 2 ] || { echo 'Usage: normalize-variant-artifacts.sh COLLECTIONS VARIANTS' >&2; exit 2; }
source_dir=$1
output=$2
fail() { printf '%s\n' "$*" >&2; exit 1; }
[ -d "$source_dir" ] && [ ! -L "$source_dir" ] && [ ! -e "$output" ] && [ ! -L "$output" ] || fail 'Invalid collection or output directory'
exists() { [ -e "$1" ] || [ -L "$1" ]; }
mkdir -- "$output"
move_variant() {
    name=${1##*/}
    [ -d "$1" ] && [ ! -L "$1" ] && printf '%s\n' "$name" | LC_ALL=C grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+-[a-z0-9_~.-]+$' || fail "Invalid variant: $1"
    ! exists "$output/$name" || fail "Duplicate variant: $name"
    mv -- "$1" "$output/"
}
layout=
for entry in "$source_dir"/* "$source_dir"/.[!.]* "$source_dir"/..?*; do
    exists "$entry" || continue
    case ${entry##*/} in
        universal-variants-*)
            [ "$layout" != flat ] && [ -d "$entry" ] && [ ! -L "$entry" ] || fail "Unexpected collection: $entry"
            layout=wrapped
            found=0
            for variant in "$entry"/* "$entry"/.[!.]* "$entry"/..?*; do
                exists "$variant" || continue
                found=1
                move_variant "$variant"
            done
            [ "$found" -eq 1 ] || fail "Empty collection: $entry"
            ;;
        *)
            [ "$layout" != wrapped ] || fail "Unexpected flat variant: $entry"
            layout=flat
            move_variant "$entry"
            ;;
    esac
done
[ -n "$layout" ] || fail 'No downloaded variant artifacts'
