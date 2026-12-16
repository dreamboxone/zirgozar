#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
export GOENV=off GOWORK=off GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local CGO_ENABLED=0
unset ZGZ_GO_LDFLAGS
export GOFLAGS=
printf 'module example.invalid/fixture\n\ngo 1.22\n' > go.mod
cat > main.go <<'EOF'
package main
import "fmt"
var version = "unset"
var marker = "default"
func main() { fmt.Println(version, marker) }
EOF
builder="$root/build/go-softfloat-build.sh"
sh "$builder" '-X main.version=fixture' -trimpath -o release .
test "$(./release)" = 'fixture default'
if go tool nm release > release-symbols.txt 2>&1; then
    if grep -q ' T main.main$' release-symbols.txt; then exit 1; fi
fi
GOFLAGS=-trimpath sh "$builder" '-X main.version=fixture' -o debug .
go tool nm debug > debug-symbols.txt
grep -q ' T main.main$' debug-symbols.txt
test "$(./debug)" = 'fixture default'
ZGZ_GO_LDFLAGS='' sh "$builder" '-X main.version=fixture' -o explicit .
go tool nm explicit > explicit-symbols.txt
grep -q ' T main.main$' explicit-symbols.txt
ZGZ_GO_LDFLAGS='-X main.marker=custom' sh "$builder" '-X main.version=fixture' -o custom .
test "$(./custom)" = 'fixture custom'
if GOFLAGS=-ldflags=-s sh "$builder" '-X main.version=fixture' -o conflict .; then
    echo 'Unexpected acceptance of ambiguous linker flags' >&2
    exit 1
fi
test ! -e conflict
# Aether transport helpers have no mandatory Go linker flags.
sh "$builder" '' -trimpath -o transport-release .
test "$(./transport-release)" = 'unset default'
if go tool nm transport-release > transport-symbols.txt 2>&1; then
    if grep -q ' T main.main$' transport-symbols.txt; then exit 1; fi
fi
GOFLAGS=-trimpath sh "$builder" '' -o transport-debug .
go tool nm transport-debug > transport-debug.txt
grep -q ' T main.main$' transport-debug.txt
ZGZ_GO_LDFLAGS='' GOFLAGS='-trimpath -mod=vendor' sh "$builder" '' -o vendor-debug .
go tool nm vendor-debug > vendor-debug.txt
grep -q ' T main.main$' vendor-debug.txt
ZGZ_GO_LDFLAGS='-X main.marker=transport' GOFLAGS=-mod=vendor sh "$builder" '' -o vendor-custom .
test "$(./vendor-custom)" = 'unset transport'
echo 'Supplemental Go linker flags, version metadata and debug symbols passed'
