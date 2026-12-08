#!/bin/sh
# Exercise the real build driver without downloading compilers or touching dist.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$WORK/bin" "$WORK/engine"
cp "$ROOT/adaptive-engine/build-cross.sh" "$WORK/engine/build-cross.sh"
cat > "$WORK/bin/rustup" <<'SH'
#!/bin/sh
printf 'rustup %s\n' "$*" >> "$CALLS"
[ "$3" != "${FAIL_INSTALL:-}" ]
SH
cat > "$WORK/bin/cargo" <<'SH'
#!/bin/sh
printf 'cargo %s\n' "$*" >> "$CALLS"
[ "$1 $2 $3 $4" = 'build --release --locked --target' ] || exit 8
[ "$5" != "${FAIL_BUILD:-}" ] || exit 9
mkdir -p "target/$5/release"
printf '%s\n' "$5" > "target/$5/release/zgz-adaptive"
SH
chmod +x "$WORK/bin/"*
PATH="$WORK/bin:$PATH"
CALLS="$WORK/calls"
export PATH CALLS
run() { sh "$WORK/engine/build-cross.sh" "$@" > "$WORK/out" 2>&1; }
fail() { echo "FAIL: $*" >&2; cat "$WORK/out" >&2; exit 1; }
arm=armv7-unknown-linux-musleabihf
x86=x86_64-unknown-linux-musl
dist="$WORK/engine/dist"

run "$arm" "$x86" || fail 'successful build failed'
(cd "$dist" && sha256sum -c SHA256SUMS) || fail 'invalid checksums'
[ "$(wc -l < "$dist/SHA256SUMS")" -eq 2 ] || fail 'missing target'
echo 'ok - all requested builds are checksummed'

# Leave a stale x86 output; the new manifest must describe only this invocation.
run "$arm" || fail 'subset build failed'
[ "$(wc -l < "$dist/SHA256SUMS")" -eq 1 ] || fail 'stale target checksummed'
grep -q arm_cortex-a7 "$dist/SHA256SUMS" || fail 'wrong subset'
echo 'ok - subset excludes stale target from manifest'

: > "$CALLS"
FAIL_BUILD="$arm"; export FAIL_BUILD
if run "$arm" "$x86"; then fail 'cargo failure was hidden'; fi
[ ! -f "$dist/SHA256SUMS" ] || fail 'failure left success manifest'
[ ! -f "$dist/arm_cortex-a7_neon-vfpv4/zgz-adaptive" ] || fail 'stale failed binary remains'
grep -q "cargo build --release --locked --target $x86" "$CALLS" || fail 'remaining target not attempted'
echo 'ok - compile failure exits nonzero, removes stale output, attempts remaining targets'
unset FAIL_BUILD

: > "$CALLS"
FAIL_INSTALL="$arm"; export FAIL_INSTALL
if run "$arm"; then fail 'target install failure was hidden'; fi
if grep -q '^cargo ' "$CALLS"; then fail 'cargo used after failed target install'; fi
[ ! -f "$dist/SHA256SUMS" ] || fail 'target failure left manifest'
echo 'ok - target installation failure is explicit'
unset FAIL_INSTALL

: > "$CALLS"
if run mips-unknown-linux-musl; then fail 'unsupported MIPS accepted'; fi
[ ! -s "$CALLS" ] || fail 'unsupported target invoked tools'
echo 'ok - unsupported tier-3 target rejected before build'

run "$arm" "$x86" || fail 'retry failed'
(cd "$dist" && sha256sum -c SHA256SUMS) || fail 'retry checksum failure'
echo 'ok - retry recovers after failed build'
