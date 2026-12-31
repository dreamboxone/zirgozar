#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Package the official, digest-checked Xray release for offline installation.
# Usage: build-offline-xray.sh ARCH TAG APK SIGN_KEY OUTPUT_DIRECTORY
set -eu
fail() { echo "Offline Xray: $*" >&2; exit 1; }
valid_tag() {
    printf '%s\n' "$1" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' || fail 'Expected an exact upstream release tag'
}
fetch() {
    curl -q -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 \
        --retry 4 --connect-timeout 20 --max-time 300 -o "$2" "$1"
}
verify_archive() {
    want=$(sed -n 's/^SHA2-256=[[:space:]]*\([0-9a-fA-F]\{64\}\)[[:space:]]*$/\1/p' "$2" | tr 'A-F' 'a-f')
    [ "${#want}" = 64 ] || fail 'Missing or ambiguous official SHA-256 digest'
    got=$(sha256sum "$1")
    [ "${got%% *}" = "$want" ] || fail 'Official archive digest mismatch'
}
if [ "${1:-}" = --fetch ]; then
    [ "$#" = 4 ] || fail 'Usage: --fetch ASSET TAG OUTPUT_DIRECTORY'
    asset=$2 tag=$3 output=$4
    case "$asset" in
        arm64-v8a|arm32-v5|arm32-v6|arm32-v7a|mips32le|mips32|mips64le|mips64|64|32|riscv64|loong64) ;;
        *) fail 'Unsupported upstream asset' ;;
    esac
    valid_tag "$tag"
    mkdir "$output"
    name="Xray-linux-$asset.zip"
    url="https://github.com/XTLS/Xray-core/releases/download/$tag/$name"
    fetch "$url.dgst" "$output/$name.dgst"
    fetch "$url" "$output/$name"
    verify_archive "$output/$name" "$output/$name.dgst"
    exit
fi
if [ "${1:-}" = --asset ]; then
    [ "$#" = 2 ] || fail 'Usage: --asset ARCH'
    arch=$2
else
    [ "$#" = 5 ] || fail 'Usage: build-offline-xray.sh ARCH TAG APK SIGN_KEY OUTPUT_DIRECTORY'
    arch=$1 tag=$2 apk=$3 key=$4 output=$5
    valid_tag "$tag"
    [ -x "$apk" ] && [ -r "$key" ] || fail 'APK tool and signing key are required'
    [ ! -e "$output" ] && [ ! -L "$output" ] || fail 'Output already exists'
fi
# Use the conservative ARM build on targets that do not advertise VFP.
# The OpenWrt package architecture must still be exact, even when two
# architectures share the same official upstream executable.
bin=xray
case "$arch" in
    aarch64_*) asset=arm64-v8a; goarch=arm64 ;;
    arm_arm926ej-s|arm_xscale|arm_cortex-a7|arm_cortex-a9|arm_cortex-a9_neon) asset=arm32-v5; goarch=arm ;;
    arm_arm1176jzf-s_vfp) asset=arm32-v6; goarch=arm ;;
    arm_cortex-a*_*vfp*) asset=arm32-v7a; goarch=arm ;;
    mipsel_*) asset=mips32le; goarch=mipsle; bin=xray_softfloat ;;
    mips_*) asset=mips32; goarch=mips; bin=xray_softfloat ;;
    mips64el_*) asset=mips64le; goarch=mips64le ;;
    mips64_*) asset=mips64; goarch=mips64 ;;
    x86_64) asset=64; goarch=amd64 ;;
    i386_pentium4) asset=32; goarch=386 ;;
    riscv64_*) asset=riscv64; goarch=riscv64 ;;
    loongarch64_*) asset=loong64; goarch=loong64 ;;
    *) fail "Unsupported architecture: $arch" ;;
esac
printf '%s\n' "$arch" | grep -Eq '^[a-z0-9][a-z0-9_-]*$' || fail 'Invalid architecture'
if [ "$1" = --asset ]; then
    printf '%s\n' "$asset"
    exit
fi
version=${tag#v}-r1
parent=$(dirname "$output")
mkdir -p "$parent"
work=$(mktemp -d "$parent/.offline-xray.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM
name="Xray-linux-$asset.zip"
url="https://github.com/XTLS/Xray-core/releases/download/$tag/$name"
if [ -n "${ZGZ_XRAY_ARCHIVE_DIR:-}" ]; then
    archive_zip="$ZGZ_XRAY_ARCHIVE_DIR/$name"
    archive_digest="$archive_zip.dgst"
else
    archive_zip="$work/archive.zip"
    archive_digest="$work/archive.dgst"
    fetch "$url.dgst" "$archive_digest"
    fetch "$url" "$archive_zip"
fi
verify_archive "$archive_zip" "$archive_digest"
# Extract only the expected regular entries. Never unpack arbitrary paths.
payload="$work/payload"
python3 - "$archive_zip" "$payload" "$bin" <<'PY'
import shutil
import stat
import sys
import zipfile
from pathlib import Path
archive, payload, binary = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
with zipfile.ZipFile(archive) as source:
    for name, destination, mode in (
        (binary, 'usr/libexec/zirgozar/offline-xray/xray', 0o755),
        ('geoip.dat', 'usr/share/zirgozar/xray/geoip.dat', 0o644),
        ('geosite.dat', 'usr/share/zirgozar/xray/geosite.dat', 0o644),
        ('LICENSE', 'usr/share/zirgozar/xray/LICENSE', 0o644),
        ('README.md', 'usr/share/zirgozar/xray/README.md', 0o644),
    ):
        members = [entry for entry in source.infolist() if entry.filename == name]
        if len(members) != 1:
            raise SystemExit(f'Missing or duplicate Xray archive member: {name}')
        entry = members[0]
        kind = stat.S_IFMT(entry.external_attr >> 16)
        if kind not in (0, stat.S_IFREG) or not 0 < entry.file_size <= 256 * 1024**2:
            raise SystemExit(f'Invalid Xray archive member: {name}')
        path = payload / destination
        path.parent.mkdir(parents=True, exist_ok=True)
        with source.open(entry) as inp, path.open('wb') as out:
            shutil.copyfileobj(inp, out)
        path.chmod(mode)
PY
# Check the actual embedded Go build settings, not merely the archive name.
# In particular, never silently substitute the hard-float MIPS32 binary.
go version -m "$payload/usr/libexec/zirgozar/offline-xray/xray" > "$work/go-build-info"
for setting in GOOS=linux CGO_ENABLED=0 "GOARCH=$goarch"; do
    grep -Eq "^[[:space:]]+build[[:space:]]+$setting$" "$work/go-build-info" || fail "Unexpected Go setting: $setting"
done
case "$asset" in
    mips32|mips32le) grep -Eq '^[[:space:]]+build[[:space:]]+GOMIPS=softfloat$' "$work/go-build-info" || fail 'MIPS32 soft-float build required' ;;
    arm32-v*) level=${asset#arm32-v}; level=${level%a}
        grep -Eq "^[[:space:]]+build[[:space:]]+GOARM=$level(,.*)?$" "$work/go-build-info" || fail 'Unexpected ARM build level' ;;
esac
# The MPL source location remains available alongside the upstream license.
printf '%s\n%s\n' "$url" "https://github.com/XTLS/Xray-core/tree/$tag" > "$payload/usr/share/zirgozar/xray/SOURCE"
# Publish both formats from the same verified payload. IPKs are authenticated
# by the signed repository index; APKs also carry a native package signature.
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}" LC_ALL=C
case "$SOURCE_DATE_EPOCH" in ''|*[!0-9]*) fail 'Invalid SOURCE_DATE_EPOCH' ;; esac
find "$payload" -type d -exec chmod 0755 {} +
chown -R 0:0 "$payload"
find "$payload" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
mkdir "$work/out" "$work/control" "$work/asm" "$work/keys"
archive() {
    tar --sort=name --format=gnu --mtime="@$SOURCE_DATE_EPOCH" --numeric-owner --owner=0 --group=0 -I 'gzip -n' "$@"
}
size=$(find "$payload" -type f -printf '%s\n' | awk '{n+=$1} END {printf "%.0f\n", n}')
cat > "$work/control/control" <<EOF
Package: zirgozar-xray
Version: $version
Architecture: $arch
Installed-Size: $size
Section: net
License: MPL-2.0
Source: https://github.com/XTLS/Xray-core/tree/$tag
Description: Official Xray core and routing data for offline installation
EOF
printf '2.0\n' > "$work/asm/debian-binary"
archive -C "$payload" -cf "$work/asm/data.tar.gz" .
archive -C "$work/control" -cf "$work/asm/control.tar.gz" .
archive -C "$work/asm" -cf "$work/out/zirgozar-xray_${version}_${arch}.ipk" ./debian-binary ./data.tar.gz ./control.tar.gz
openssl pkey -in "$key" -pubout -out "$work/keys/zirgozar.pem"
"$apk" mkpkg --info name:zirgozar-xray --info "version:$version" --info "arch:$arch" \
    --info license:MPL-2.0 --info origin:zirgozar-xray --info url:https://github.com/XTLS/Xray-core \
    --info 'description:Official Xray core and routing data for offline installation' \
    --files "$payload" --sign-key "$key" --output "$work/out/zirgozar-xray-$version.apk"
"$apk" --keys-dir "$work/keys" verify "$work/out/zirgozar-xray-$version.apk"
[ ! -e "$output" ] && [ ! -L "$output" ] || fail 'Output appeared during build'
mv "$work/out" "$output"
printf 'Built verified Xray packages: %s (%s)\n' "$version" "$arch"
