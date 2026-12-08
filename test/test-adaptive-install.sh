#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# adaptive-engine/install.sh: signature, checksum, idempotency, interrupted
# install, low RAM/storage, rollback and uninstall - against a throwaway root
# with a stand-in `usign` (the real signer is OpenWrt's; this tests the
# installer's handling of its verdicts, not usign's cryptography).
# Needs a runnable zgz-adaptive: set ZGZ_ADAPTIVE_BIN or build adaptive-engine.

cd "$(dirname "$0")/.." || exit 1
. test/rig.sh
SRC="${ZGZ_ADAPTIVE_BIN:-adaptive-engine/dist/x86_64/zgz-adaptive}"
[ -x "$SRC" ] || SRC="adaptive-engine/target/release/zgz-adaptive"
[ -x "$SRC" ] || { echo "skip: no runnable zgz-adaptive binary"; exit 0; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
INST="$PWD/adaptive-engine/install.sh"
export ZGZ_ADAPTIVE_ROOT="$T/root" ZGZ_OPENWRT_ARCH=testarch ZGZ_ADAPTIVE_PUBKEY="$T/pub"
mkdir -p "$T/bin" "$T/root/etc/zirgozar" "$T/root/usr/libexec" "$T/bundle/testarch"
: > "$T/pub"
printf '#!/bin/sh\n[ ! -e "%s/usign.bad" ]\n' "$T" > "$T/bin/usign"; chmod +x "$T/bin/usign"
PATH="$T/bin:$PATH"; export PATH
cp "$SRC" "$T/bundle/testarch/zgz-adaptive"
for f in zirgozar-adaptive.init zirgozar-adaptive.rpcd zirgozar_adaptive.config; do cp package/zirgozar-adaptive/files/$f "$T/bundle/$f"; done
mk_sums() { (cd "$T/bundle" && find . -type f ! -name 'SHA256SUMS*' | sort | xargs sha256sum > SHA256SUMS; echo sig > SHA256SUMS.sig); }
mk_sums
printf 'MemAvailable:  300000 kB\n' > "$T/meminfo"; export ZGZ_MEMINFO="$T/meminfo"
run() { sh "$INST" "$@" 2>&1; }
BIN="$T/root/usr/libexec/zgz-adaptive"

out="$(run install --dir "$T/bundle")"; check "$?" 0 'a signed bundle installs'
[ -x "$BIN" ] && ok 'binary installed and runnable' || bad "binary missing: $out"
[ -x "$T/root/etc/init.d/zirgozar-adaptive" ] && [ -x "$T/root/usr/libexec/rpcd/zirgozar-adaptive" ] && ok 'init and rpcd plugin installed' || bad 'service files missing'
grep -q "option enabled '0'" "$T/root/etc/config/zirgozar_adaptive" && ok 'the service ships disabled' || bad 'default config enabled'
out="$(run install --dir "$T/bundle")"; case "$out" in *'already installed'*) ok 'a second run is idempotent' ;; *) bad "second run: $out" ;; esac
printf 'config adaptive main\n\toption enabled 1\n' > "$T/root/etc/config/zirgozar_adaptive"
run install --dir "$T/bundle" >/dev/null
grep -q 'enabled 1' "$T/root/etc/config/zirgozar_adaptive" && ok 'an existing config is preserved' || bad 'config overwritten'

# Bad signature: nothing changes.
rm -rf "$T/root"; mkdir -p "$T/root/etc/zirgozar"; : > "$T/usign.bad"
out="$(run install --dir "$T/bundle")"; check "$?" 1 'an invalid signature is refused'
[ ! -e "$BIN" ] && ok 'and nothing is installed' || bad 'installed despite a bad signature'
rm -f "$T/usign.bad"

# Tampered artifact.
echo tamper >> "$T/bundle/testarch/zgz-adaptive"
out="$(run install --dir "$T/bundle")"; check "$?" 1 'a tampered binary is refused'
case "$out" in *'checksum mismatch'*) ok 'with a checksum diagnosis' ;; *) bad "tamper: $out" ;; esac
[ ! -e "$BIN" ] && ok 'and nothing is installed after tampering' || bad 'tampered binary installed'
cp "$SRC" "$T/bundle/testarch/zgz-adaptive"

# A binary that does not run on this device never replaces the installed one.
run install --dir "$T/bundle" >/dev/null; good="$(sha256sum "$BIN" | cut -d' ' -f1)"
printf '#!/bin/sh\nexit 3\n' > "$T/bundle/testarch/zgz-adaptive"; mk_sums
out="$(run install --dir "$T/bundle")"; check "$?" 1 'a wrong-ABI/non-running binary is refused'
check "$(sha256sum "$BIN" | cut -d' ' -f1)" "$good" 'and the working binary stays in place'
cp "$SRC" "$T/bundle/testarch/zgz-adaptive"; mk_sums

# Interrupted install recovery.
printf 'installing\n' > "$T/root/etc/zirgozar/adaptive.install"; echo partial > "$BIN.new"
out="$(run install --dir "$T/bundle")"; check "$?" 0 'an interrupted install is recovered'
[ ! -e "$BIN.new" ] && grep -q '^installed' "$T/root/etc/zirgozar/adaptive.install" && ok 'half-written file removed and state finalized' || bad 'recovery incomplete'

# Low memory and low storage.
printf 'MemAvailable:  1000 kB\n' > "$T/meminfo"
out="$(run install --dir "$T/bundle")"; check "$?" 1 'low RAM is refused'
printf 'MemAvailable:  300000 kB\n' > "$T/meminfo"
ZGZ_DF_KB=10 out="$(ZGZ_DF_KB=10 run install --dir "$T/bundle")"; check "$?" 1 'low storage is refused'

# Upgrade, rollback, uninstall.
cp "$SRC" "$T/bundle/testarch/zgz-adaptive"; printf 'padding' >> "$T/bundle/testarch/zgz-adaptive"; mk_sums
old="$(sha256sum "$BIN" | cut -d' ' -f1)"
out="$(run install --dir "$T/bundle")"; check "$?" 0 'an upgrade to a different, runnable binary installs'
check "$(sha256sum "$BIN.prev" | cut -d' ' -f1)" "$old" 'and keeps the previous binary for rollback'
cp "$SRC" "$T/bundle/testarch/zgz-adaptive"; mk_sums; run install --dir "$T/bundle" >/dev/null
[ -f "$BIN.prev" ] || cp -p "$BIN" "$BIN.prev"
run rollback >/dev/null; check "$?" 0 'rollback succeeds when a previous version exists'
run uninstall >/dev/null
[ ! -e "$BIN" ] && [ -e "$T/root/etc/config/zirgozar_adaptive" ] && ok 'uninstall removes the program and keeps settings' || bad 'uninstall wrong'
run uninstall --purge >/dev/null
[ ! -e "$T/root/etc/config/zirgozar_adaptive" ] && ok 'uninstall --purge removes settings too' || bad 'purge incomplete'
out="$(run rollback)"; check "$?" 1 'rollback with nothing to roll back to fails clearly'
rig_report
