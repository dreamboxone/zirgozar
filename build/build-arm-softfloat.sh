#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors

set -eu
umask 022

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
name=$1
mkdir -p "$2"
output=$(CDPATH='' cd -- "$2" && pwd)
case "$name" in
	sing-box-lx)
		repo=Leadaxe/sing-box-lx
		commit=b5db574026d89c70136cb488a755da6398d6cfc8
		tag_var=LX_SOFTFLOAT_TAG
		;;
	aether)
		repo=CluvexStudio/Aether
		commit=88393a60b4976f334446ce59f125fa7426fa4ec7
		tag_var=AETHER_SOFTFLOAT_TAG
		;;
	*) exit 2 ;;
esac

tag=$(sed -n "s/^$tag_var=//p" "$root/package/zirgozar/files/zgz-cores")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
src="$work/$name"
git -c advice.detachedHead=false clone --depth 1 --branch "$tag" "https://github.com/$repo.git" "$src"
test "$(git -C "$src" rev-parse HEAD)" = "$commit"
cpu=cortex-a9,vfp=off,vfp-d32=off,neon=off

if [ "$name" = sing-box-lx ]; then
	base="sing-box-${tag#v}-linux-arm-softfloat"
	dist="$work/$base"
	mkdir "$dist"
	cd "$src"
	git submodule update --init --depth 1 --jobs 4 -- submodules
	GOTOOLCHAIN=$(cat go.version)
	export GOTOOLCHAIN
	# Cronet's prebuilt ARM library needs VFP.
	tags=$(make -s -f Makefile.lx lx-print-tags)
	tags=$(printf '%s\n' "$tags" | sed 's/with_naive_outbound,//')
	CGO_ENABLED=0 GOOS=linux GOARCH=arm GOARM=7,softfloat \
		sh "$root/build/go-softfloat-build.sh" "-X github.com/sagernet/sing-box/constant.Version=${tag#v} -checklinkname=0 -buildid=" \
		-mod=readonly -trimpath -tags "$tags" -o "$dist/sing-box" ./cmd/sing-box
	cp LICENSE "$dist/"
	qemu-arm -cpu "$cpu" "$dist/sing-box" version | grep -F "sing-box version ${tag#v}"
	archive="$output/$base.tar.gz"
	sh "$root/build/archive-softfloat.sh" tar "$archive" "$work" "$base"
	sh "$root/build/archive-softfloat.sh" tar "$output/${name}_arm-softfloat-source.tar.gz" "$work" "$name"
else
	target=armv7-unknown-linux-musleabi
	sdk=openwrt-toolchain-25.12.5-bcm53xx-generic_gcc-14.3.0_musl_eabi.Linux-x86_64.tar.zst
	for attempt in 1 2 3 4; do
		status=0
		curl -q -fsSL --http1.1 --connect-timeout 20 --max-time 180 --continue-at - \
			"https://downloads.openwrt.org/releases/25.12.5/targets/bcm53xx/generic/$sdk" -o "$work/$sdk" || status=$?
		[ "$status" -ne 0 ] || break
		[ "$attempt" -lt 4 ] || exit "$status"
		# Some mirrors ignore range requests. Retry those from the start.
		[ "$status" -ne 33 ] || rm -f "$work/$sdk"
		sleep 5
	done
	printf '%s  %s\n' 79ce8143304de300dba8b66cce77388cc33caac0fda558509618da9e54c5b3b0 "$work/$sdk" | sha256sum -c
	mkdir "$work/toolchain"
	tar --zstd -xf "$work/$sdk" -C "$work/toolchain" --strip-components=1
	compiler=$(find "$work/toolchain" -name arm-openwrt-linux-muslgnueabi-gcc | head -1)
	test -x "$compiler"
	compiler=${compiler%-gcc}
	rustup target add "$target"
	export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABI_LINKER="$compiler-gcc"
	export CC_armv7_unknown_linux_musleabi="$compiler-gcc"
	export CXX_armv7_unknown_linux_musleabi="$compiler-g++"
	export AR_armv7_unknown_linux_musleabi="$compiler-ar"
	sysroot=${compiler%/bin/*}
	# OpenWrt GCC adds STAGING_DIR/usr/include. Keep host libc headers out.
	export STAGING_DIR="$sysroot"
	export BINDGEN_EXTRA_CLANG_ARGS_armv7_unknown_linux_musleabi="--target=$target --sysroot=$sysroot -isystem$sysroot/include"
	export RUSTFLAGS="${RUSTFLAGS:+$RUSTFLAGS }--cfg libc_unstable_musl_v1_2_3"
	export CMAKE_TOOLCHAIN_FILE_armv7_unknown_linux_musleabi="$work/arm.cmake"
	cat > "$CMAKE_TOOLCHAIN_FILE_armv7_unknown_linux_musleabi" <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR arm)
set(CMAKE_C_COMPILER "$compiler-gcc")
set(CMAKE_CXX_COMPILER "$compiler-g++")
set(OPENSSL_NO_ASM ON CACHE BOOL "")
EOF
	cd "$src/aether"
	cargo build --locked --release --features tor --target "$target" --bin aether
	dist="$work/aether-dist"
	mkdir -p "$dist/pt" "$dist/LICENSES"
	cp "${CARGO_TARGET_DIR:-target}/$target/release/aether" "$dist/"
	qemu-arm -cpu "$cpu" "$dist/aether" --version | grep -F "${tag#v}"
	qemu-arm -cpu "$cpu" "$dist/aether" --help | grep -F -- '--gool-peer'
	# Apply only to the pinned upstream tree; reject incompatible changes.
	git -C "$src" apply --check "$root/build/aether-transport-flags.patch"
	git -C "$src" apply "$root/build/aether-transport-flags.patch"
	export ZGZ_GO_BUILDER="$root/build/go-softfloat-build.sh"
	GOTOOLCHAIN=go1.26.10 bash ../pt-build.sh linux arm "$dist/pt" 7,softfloat "$dist/LICENSES"
	GOTOOLCHAIN=go1.26.10 bash ../psiphon-build.sh linux arm "$dist/pt" 7,softfloat "$dist/LICENSES"
	cp ../LICENSE "$dist/LICENSES/aether-LICENSE.txt"
	python3 ../third-party-notices.py --target "$target" --features tor --output "$dist/LICENSES/THIRD-PARTY-NOTICES.txt"
	qemu-arm -cpu "$cpu" "$dist/pt/lyrebird" -version
	qemu-arm -cpu "$cpu" "$dist/pt/psiphon-tunnel-core" -version
	archive="$output/aether-linux-arm-softfloat.tar.gz"
	sh "$root/build/archive-softfloat.sh" tar "$archive" "$dist" aether pt LICENSES
	# Include the exact original revision and the local build modifications.
	# Do not archive the compiler caches or downloaded dependencies.
	mkdir -p "$work/export/$name/zirgozar-build"
	git -C "$src" archive --format=tar HEAD > "$work/upstream.tar"
	tar -xf "$work/upstream.tar" -C "$work/export/$name"
	cp "$root/build/aether-transport-flags.patch" "$root/build/go-softfloat-build.sh" "$work/export/$name/zirgozar-build/"
	printf '%s\n' "$commit" > "$work/export/$name/zirgozar-build/upstream-commit"
	cat > "$work/export/$name/zirgozar-build/README.txt" <<'NOTICE'
The source above is the unmodified upstream Git revision recorded in
upstream-commit. Zirgozar's ARM Linux build applies aether-transport-flags.patch
from the source root using git apply, then sets ZGZ_GO_BUILDER to the absolute
path of zirgozar-build/go-softfloat-build.sh when invoking pt-build.sh and
psiphon-build.sh. See the Zirgozar build-arm-softfloat.sh build instructions.
The patch preserves upstream licensing and notice generation.
NOTICE
	sh "$root/build/archive-softfloat.sh" tar "$output/${name}_arm-softfloat-source.tar.gz" "$work/export" "$name"
fi

(cd "$output" && sha256sum "$(basename "$archive")" > "$(basename "$archive").sha256")
