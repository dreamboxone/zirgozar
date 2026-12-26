#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
helper="$root/build/normalize-variant-artifacts.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
v1=24.10.6-x86-64-x86_64-6.6.1~aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-r1
v2=24.10.6-x86-generic-x86_64-6.6.1~bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-r1
fixture() { mkdir -p "$1/project" "$1/openwrt"; printf data > "$1/project/Packages.gz"; }
check() { test -f "$1/project/Packages.gz" && test -d "$1/openwrt"; }
reject() { if sh "$helper" "$1" "$2"; then echo 'Invalid input accepted' >&2; exit 1; fi; }
fixture "$work/single/$v1"
sh "$helper" "$work/single" "$work/out1"
check "$work/out1/$v1"
fixture "$work/flat/$v1"; fixture "$work/flat/$v2"
sh "$helper" "$work/flat" "$work/out2"
check "$work/out2/$v1"; check "$work/out2/$v2"
fixture "$work/wrapped/universal-variants-a/$v1"; fixture "$work/wrapped/universal-variants-b/$v2"
sh "$helper" "$work/wrapped" "$work/out3"
check "$work/out3/$v1"; check "$work/out3/$v2"
fixture "$work/duplicate/universal-variants-a/$v1"; fixture "$work/duplicate/universal-variants-b/$v1"
reject "$work/duplicate" "$work/out4"
mkdir "$work/empty"; reject "$work/empty" "$work/out5"
fixture "$work/mixed/$v1"; fixture "$work/mixed/universal-variants-a/$v2"
reject "$work/mixed" "$work/out6"
mkdir -p "$work/linked"; ln -s "$work/out1/$v1" "$work/linked/$v1"
reject "$work/linked" "$work/out7"
mkdir -p "$work/empty-wrapper/universal-variants-a"; reject "$work/empty-wrapper" "$work/out8"
fixture "$work/hidden/$v1"; touch "$work/hidden/.unexpected"
reject "$work/hidden" "$work/out9"
mkdir "$work/dangling"; ln -s "$work/missing" "$work/dangling/$v1"
reject "$work/dangling" "$work/out10"
printf 'PASS: 10 artifact layout tests\n'
