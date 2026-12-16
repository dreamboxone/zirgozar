#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Set up a Linux development checkout and run local smoke tests.
# Do not install Zirgozar onto this host or modify router configuration.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
mode=${1:---check}
[ "$#" -le 1 ] || exit 2
case "$mode" in
    --install)
        . /etc/os-release
        if [ "${ID:-}" != ubuntu ] || [ "${VERSION_ID:-}" != 24.04 ]; then
            echo 'Automatic installation supports Ubuntu 24.04 only; install tools manually and use --check.' >&2
            exit 2
        fi
        if [ "$(id -u)" -eq 0 ]; then
            apt-get update
            apt-get install -y --no-install-recommends git ca-certificates curl golang-go nodejs npm \
                python3 python3-coverage python3-jsonschema gawk busybox-static shellcheck \
                fakeroot openssl build-essential zip unzip
        else
            sudo apt-get update
            sudo apt-get install -y --no-install-recommends git ca-certificates curl golang-go nodejs npm \
                python3 python3-coverage python3-jsonschema gawk busybox-static shellcheck \
                fakeroot openssl build-essential zip unzip
        fi
        ;;
    --check) ;;
    *) echo "Usage: sh test/dev-quickstart.sh [--install|--check]" >&2; exit 2 ;;
esac
for tool in git go node python3 gawk busybox shellcheck curl openssl zip unzip; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing tool: $tool" >&2; exit 1; }
done
cd "$root"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GOENV=off GOWORK=off GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off
export RIG_ROOT="$work/rig"
go version
node --version
/usr/bin/python3 --version
/usr/bin/python3 -c 'import jsonschema, coverage'
(
    cd tools/amnezia
    go test ./...
    go vet ./...
    CGO_ENABLED=0 go build -trimpath -o "$work/zgz-amnezia" .
)
go version -m "$work/zgz-amnezia"
sh test/test-package.sh
node test/test-ui.js
node test/test-server-ui.js
/usr/bin/python3 test/test-sbom.py
sh test/test-repeatable-softfloat-archives.sh
echo 'Development smoke checks passed; see docs/development.md for full integration tests.'
