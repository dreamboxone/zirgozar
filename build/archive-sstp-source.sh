#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors

set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT="${1:?Output directory required}"
LOCAL_SOURCE="${2:-}"
LOCAL_FEED="${3:-}"

mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd)"

NAME="sstp-client-1.0.22-r3-source"
HASH="351bf191994cffcbb611fc675b6f35aa86d7d031fe76eddcb2c79cc56f7bae71"

test ! -e "$OUTPUT/$NAME.tar.gz"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

DEST="$WORK/$NAME"
mkdir -p "$DEST/upstream" "$DEST/recipes" "$DEST/build"

SOURCE="$DEST/upstream/sstp-client-1.0.22.tar.gz"

if [ -n "$LOCAL_SOURCE" ]; then
    cp "$LOCAL_SOURCE" "$SOURCE"
else
    curl -q -fsSL \
        --proto '=https' \
        --proto-redir '=https' \
        --tlsv1.2 \
        --retry 4 \
        --connect-timeout 20 \
        --max-time 180 \
        https://gitlab.com/sstp-project/sstp-client/-/archive/1.0.22/sstp-client-1.0.22.tar.gz \
        -o "$SOURCE"
fi

printf '%s  %s\n' "$HASH" "$SOURCE" | sha256sum -c -

if [ -n "$LOCAL_FEED" ]; then
    FEED="$LOCAL_FEED"
else
    FEED="$WORK/packages"
    git init -q "$FEED"

    for revision in \
        093d551675b1119a06ef224d419905e8d6b2af1a \
        68f46d5b72031fee03fb43cce1ec09899c4e7dc2 \
        ef7746c5e9ffc9ba128c4cf76e9e22fb52872f7a
    do
        git -C "$FEED" fetch --no-tags --depth=1 \
            https://git.openwrt.org/feed/packages.git "$revision"
    done
fi

export_recipe() {
    release="$1"
    revision="$2"

    mkdir -p "$DEST/recipes/$release"

    git -C "$FEED" archive "$revision" net/sstp-client |
        tar -xf - -C "$DEST/recipes/$release"

    python3 "$ROOT/build/prepare-sstp.py" \
        "$DEST/recipes/$release/net/sstp-client"

    printf '%s\n' "$revision" \
        > "$DEST/recipes/$release/UPSTREAM_COMMIT"
}

export_recipe 25.12.6 093d551675b1119a06ef224d419905e8d6b2af1a
export_recipe 25.12.7 68f46d5b72031fee03fb43cce1ec09899c4e7dc2
export_recipe 24.10.6 ef7746c5e9ffc9ba128c4cf76e9e22fb52872f7a

for file in \
    prepare-sstp.py \
    build-sstp.sh \
    build-sstp-targets.py \
    fetch-sstp-sdk.py \
    verify-sdk.py \
    sstp-sdk-lock.json \
    sstp-sdk-targets.json
do
    cp "$ROOT/build/$file" "$DEST/build/"
done

cp -R "$ROOT/build/patches" "$DEST/build/"
mkdir "$DEST/build/keys"

cp "$ROOT/build/keys/openwrt-build-signing.asc" \
    "$DEST/build/keys/"

cp "$ROOT/LICENSE" "$DEST/ZIRGOZAR-LICENSE"

cat > "$DEST/README.txt" <<'NOTICE'
SSTP client 1.0.22-r3

Upstream:
https://gitlab.com/sstp-project/sstp-client

Upstream revision:
bc803ece45b25fa707f64f3903c07a48bdfae115

The upstream source archive contains the original license notices.

The OpenWrt recipes preserve their original license notices.
The accompanying patches and build scripts describe the modifications.

Build with an authenticated OpenWrt SDK matching the release and
architecture recorded in build/sstp-sdk-lock.json.

Example:
python3 build/build-sstp-targets.py x86_64 \
    --output dist --downloads downloads

SSTP modifications include authenticated TLS before HTTP,
minimum TLS 1.2, and removal of the PPP credential-file conflict.
NOTICE

tar --sort=name \
    --mtime=@0 \
    --owner=0 \
    --group=0 \
    --numeric-owner \
    -cf "$WORK/$NAME.tar" \
    -C "$WORK" "$NAME"

gzip -n -9 "$WORK/$NAME.tar"

mv "$WORK/$NAME.tar.gz" "$OUTPUT/"

sha256sum "$OUTPUT/$NAME.tar.gz"
