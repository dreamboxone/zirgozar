#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Cross-build the static musl zgz-adaptive for OpenWrt targets.
#
#   ./build-cross.sh                       # all tier-2 targets
#   ./build-cross.sh armv7-unknown-linux-musleabihf
#
# Output: dist/<openwrt-arch>/zgz-adaptive, plus a SHA256SUMS file covering
# exactly the targets built by this invocation.
#
# The Google WiFi AC-1304 (ipq40xx/chromium, ARCH_PACKAGES
# arm_cortex-a7_neon-vfpv4) runs an OpenWrt `muslgnueabi` userland, so the
# default ARM target is the soft-float EABI `armv7-unknown-linux-musleabi`,
# which matches both the platform ABI and `.cargo/config.toml`. The hard-float
# spelling `armv7-unknown-linux-musleabihf` is still accepted for boards that
# need it; both map to the same OpenWrt architecture directory.
#
# MIPS (mips/mipsel-unknown-linux-musl) is tier 3 in Rust: no prebuilt std is
# distributed, so it needs a nightly toolchain with -Zbuild-std, rust-src and an
# OpenWrt SDK musl toolchain. This driver does not implement that build and
# rejects MIPS rather than advertising a target it cannot produce.
#
# Linking uses rustc's bundled rust-lld and self-contained musl, so no C
# cross-compiler is required. Nothing is compiled on the router.

set -eu
cd "$(dirname "$0")"

arch_of() {
	case "$1" in
		armv7-unknown-linux-musleabi|armv7-unknown-linux-musleabihf) echo arm_cortex-a7_neon-vfpv4 ;;
		aarch64-unknown-linux-musl) echo aarch64_generic ;;
		x86_64-unknown-linux-musl) echo x86_64 ;;
		*) echo "unsupported target $1" >&2; return 1 ;;
	esac
}

TARGETS="${*:-armv7-unknown-linux-musleabi aarch64-unknown-linux-musl x86_64-unknown-linux-musl}"
# Validate the complete request before touching any existing artifact.
for t in $TARGETS; do arch_of "$t" >/dev/null; done
mkdir -p dist
: > dist/BUILD.log
# A failed retry must not leave a success manifest or a selected stale binary.
rm -f dist/SHA256SUMS
for t in $TARGETS; do
	arch="$(arch_of "$t")"
	rm -f "dist/$arch/zgz-adaptive"
done
manifest="$(mktemp dist/.SHA256SUMS.XXXXXX)"
trap 'rm -f "$manifest"' EXIT
trap 'exit 1' HUP INT TERM
failed=0
for t in $TARGETS; do
	arch="$(arch_of "$t")"
	if ! rustup target add "$t" >>dist/BUILD.log 2>&1; then
		echo "FAILED  $t (target installation; see dist/BUILD.log)" >&2
		failed=1
		continue
	fi
	upper="$(echo "$t" | tr 'a-z-' 'A-Z_')"
	if env "CARGO_TARGET_${upper}_LINKER=rust-lld" \
		"CARGO_TARGET_${upper}_RUSTFLAGS=-C link-self-contained=yes -C linker-flavor=ld.lld" \
		cargo build --release --locked --target "$t" >>dist/BUILD.log 2>&1; then
		mkdir -p "dist/$arch"
		cp "target/$t/release/zgz-adaptive" "dist/$arch/zgz-adaptive"
		# Enumerate only this invocation, not stale files from another target set.
		(cd dist && sha256sum "./$arch/zgz-adaptive") >> "$manifest"
		echo "built   $t -> dist/$arch/zgz-adaptive ($(wc -c < "dist/$arch/zgz-adaptive") bytes)"
	else
		echo "FAILED  $t (see dist/BUILD.log)" >&2
		failed=1
	fi
done
[ "$failed" -eq 0 ] || exit 1
mv -f "$manifest" dist/SHA256SUMS
