#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu
version=2.15.0
arch=$1
case "$arch" in
	arm_cortex-*) cpu=arm32v7 ;;
	arm_xscale|arm_arm926*|arm_arm1176*) cpu=arm32 ;;
	aarch64_*) cpu=arm64 ;;
	mipsel_*) cpu=mips32elsf ;;
	mips_*) cpu=mips32sf ;;
	mips64el_*) cpu=mips64el ;;
	mips64_*) cpu=mips64 ;;
	x86_64) cpu=x86_64 ;;
	i386_pentium4) cpu=i686 ;;
	riscv64_*) cpu=riscv64 ;;
	loongarch64_*) cpu=loong64 ;;
	*) echo "Unsupported HEV target: $arch" >&2; exit 1 ;;
esac
# SHA-256 of upstream static release assets, checked even on cache hits.
case "$cpu" in
	arm32v7) digest=f7de67faa729917faeb3d7153d5bbe6de48e715121d0b48c2cb06211c0f449b7 ;;
	arm32) digest=ebea6a04b8c7f194b67354ca9711cb1624c44fa367bcaf3d287c359134c8f5e1 ;;
	arm64) digest=ab921ac9c3ee297ee4a0713cf46d704c74242d551ef133faf42ab176c4cbd1ec ;;
	mips32elsf) digest=4f1087528f3ac9b6a5ed01287dd62384663d725354a1508b55c8d4b725add43e ;;
	mips32sf) digest=74a51de7cf1c3dccaa97f7bf14a9f2aa7b52d6f3eae16d25c81af6aadd3bc781 ;;
	mips64el) digest=07312c27d3c1f530c1636a1fbc2115d326bc7e7f394a4d6fd9b0e811a72d5bc0 ;;
	mips64) digest=d8bdc74eb9f8b8b1e938d1cd4732493321b9b05a63d8bfcac5107f32d761aa70 ;;
	x86_64) digest=d25fdbb2f51ef271bf31d926b3bc4f3086dd5ced4f2a51cd4628870ed476e37d ;;
	i686) digest=89346ce0b27c233622a78304833fe6e7ecc8685747dfd78ae5897eb1fec5643b ;;
	riscv64) digest=5133b65de692a7473ad8f651b8dbb1fab209997ff368f34abe38cc0c09c748bc ;;
	loong64) digest=8beb69492a314105eaf8763f343be9b1a7b8fa56ceaee232812eef1b182e1460 ;;
esac
out=$2
case "$out" in
	--mapping) printf '%s %s\n' "$cpu" "$digest"; exit 0 ;;
	--metadata) printf '%s %s %s\n' "$version" "$cpu" "$digest"; exit 0 ;;
esac
valid() {
	printf '%s  %s\n' "$digest" "$1" | sha256sum -c - >/dev/null
}
if [ -s "$out" ] && valid "$out"; then exit 0; fi
tmp="$(mktemp "$out.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
curl -q --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --retry 3 --connect-timeout 15 --max-time 120 \
	-o "$tmp" "https://github.com/heiher/hev-socks5-tproxy/releases/download/$version/hev-socks5-tproxy-linux-$cpu"
valid "$tmp"
chmod 0755 "$tmp"
mv -f "$tmp" "$out"
