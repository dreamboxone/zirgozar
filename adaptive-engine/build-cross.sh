#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Cross-build the static musl zgz-adaptive for OpenWrt targets.
#
#   ./build-cross.sh                       # all tier-2 targets
#   ./build-cross.sh armv7-unknown-linux-musleabihf
#
# Output: dist/<openwrt-arch>/zgz-adaptive, plus a SHA256SUMS file. The
# Google WiFi AC-1304 (ipq40xx/chromium, ARCH_PACKAGES arm_cortex-a7_neon-vfpv4)
# uses armv7-unknown-linux-musleabihf (hard-float ABI, static musl).
#
# MIPS (mips/mipsel-unknown-linux-musl) is tier 3 in Rust and needs a nightly
# toolchain with -Zbuild-std; set ZGZ_BUILD_MIPS=1 to attempt it. It is NOT
# advertised unless that build actually succeeded.
#
# Linking uses rustc's bundled rust-lld and self-contained musl, so no C
# cross-compiler is required. Nothing is compiled on the router.

set -eu
cd "$(dirname "$0")"

arch_of() {
	case "$1" in
		armv7-unknown-linux-musleabihf) echo arm_cortex-a7_neon-vfpv4 ;;
		aarch64-unknown-linux-musl) echo aarch64_generic ;;
		x86_64-unknown-linux-musl) echo x86_64 ;;
		mipsel-unknown-linux-musl) echo mipsel_24kc ;;
		mips-unknown-linux-musl) echo mips_24kc ;;
		*) echo "unsupported target $1" >&2; return 1 ;;
	esac
}

TARGETS="${*:-armv7-unknown-linux-musleabihf aarch64-unknown-linux-musl x86_64-unknown-linux-musl}"
mkdir -p dist
: > dist/BUILD.log
for t in $TARGETS; do
	arch="$(arch_of "$t")"
	rustup target add "$t" >/dev/null 2>&1 || true
	upper="$(echo "$t" | tr 'a-z-' 'A-Z_')"
	if env "CARGO_TARGET_${upper}_LINKER=rust-lld" \
		"CARGO_TARGET_${upper}_RUSTFLAGS=-C link-self-contained=yes -C linker-flavor=ld.lld" \
		cargo build --release --locked --target "$t" >>dist/BUILD.log 2>&1; then
		mkdir -p "dist/$arch"
		cp "target/$t/release/zgz-adaptive" "dist/$arch/zgz-adaptive"
		echo "built   $t -> dist/$arch/zgz-adaptive ($(wc -c < "dist/$arch/zgz-adaptive") bytes)"
	else
		echo "FAILED  $t (see dist/BUILD.log)" >&2
	fi
done
(cd dist && find . -name zgz-adaptive -type f | sort | xargs sha256sum > SHA256SUMS)
