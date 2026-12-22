#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
"""Run the production updater against unified and legacy release fixtures."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'package/zirgozar/files/zgz-cores').read_text()
common = (ROOT / 'package/zirgozar/files/zgz-common.sh').read_text()
network = common[common.index('pkg_network() {'):].split('\npkg_refresh() {', 1)[0] + '\npkg_refresh() {' + common.split('\npkg_refresh() {', 1)[1].split('\n}', 1)[0] + '\n}\n'
functions = 'self_fail() {' + source.split('self_fail() {', 1)[1].split('\ncmd_remove() {', 1)[0]

with tempfile.TemporaryDirectory(prefix='zgz-unified-update-') as directory:
    base = Path(directory)
    for manager in ('apk', 'opkg'):
        for layout in ('unified', 'unified-no-ui-asset', 'legacy', 'missing-ui', 'bad-layout', 'bad-package', 'install-error', 'hook-warning', 'refresh-error', 'dependency-error', 'stale-version'):
            work = base / f'{manager}-{layout}'
            release = work / 'release'
            release.mkdir(parents=True)
            run = work / 'run'
            run.mkdir()
            etc = work / 'etc'
            etc.mkdir()
            (etc / 'version').write_text('5.8.5-r1\n')
            (etc / 'settings').write_text('keep my configuration\n')
            main = ('zirgozar-5.8.5-r2.test.apk' if manager == 'apk'
                    else 'zirgozar_5.8.5-r2_test.ipk')
            ui = ('luci-app-zirgozar-5.8.5-r2.apk' if manager == 'apk'
                  else 'luci-app-zirgozar_5.8.5-r2_all.ipk')
            (release / main).write_bytes(b'unified application including UI')
            if layout not in ('missing-ui', 'unified-no-ui-asset'):
                (release / ui).write_bytes(b'compatibility' if layout != 'legacy' else b'legacy UI')
            if layout in ('unified', 'unified-no-ui-asset', 'bad-layout', 'bad-package', 'install-error', 'hook-warning', 'refresh-error', 'dependency-error', 'stale-version'):
                (release / 'PACKAGE_LAYOUT').write_text('unified-v1\n')
            sums = ''.join(hashlib.sha256(p.read_bytes()).hexdigest() + '  ' + p.name + '\n'
                           for p in release.iterdir())
            (release / 'SHA256SUMS').write_text(sums)
            if layout == 'bad-layout':
                (release / 'PACKAGE_LAYOUT').write_text('unverified layout\n')
            if layout == 'bad-package':
                (release / main).write_bytes(b'corrupt package')
            script = work / 'run.sh'
            prelude = '''set -eu
log() { :; }
warn() { log_line "$*"; }
log_line() { printf '%s\\n' "$*" >> "$WORK/runtime-log"; }
openwrt_arch() { echo test; }
latest_tag() { echo v5.8.5-r2; }
zgz_version() { cat "$ZGZ_ETC/version"; }
free_bytes() { echo 999999999; }
space_for() { return 0; }
pkg_exec() { "$@"; }
pkg_failure() { log_line "$(cat "$1")"; }
package_call() {
  case "$1" in
    update)
      cat "$ZGZ_RUN/self-update-phase" > "$WORK/refresh-phase"
      [ "$SCENARIO" != refresh-error ] || { echo 'Repository unavailable'; return 1; }
      touch "$WORK/index-fresh" ;;
    --simulate|--noaction)
      test -f "$WORK/index-fresh" || return 1
      cat "$ZGZ_RUN/self-update-phase" > "$WORK/preflight-phase"
      printf '%s\n' "$@" > "$WORK/preflight"
      [ "$SCENARIO" != dependency-error ] || { echo 'cannot find dependency coreutils-stat'; return 1; } ;;
    *) test -f "$WORK/preflight" || return 1; transaction "$@" ;;
  esac
}
download_checked() { cp "$RELEASE/${1##*/}" "$2"; }
public_release_curl() { curl "$@"; }
curl() {
  destination=''
  while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then shift; destination="$1"; else url="$1"; fi
    shift
  done
  if [ -n "$destination" ]; then cp "$RELEASE/${url##*/}" "$destination";
  else cat "$RELEASE/${url##*/}"; fi
}
transaction() {
  cat "$ZGZ_RUN/self-update-phase" > "$WORK/install-phase"
  printf '%s\\n' "$@" > "$WORK/transaction"
  case "$SCENARIO" in
    install-error)
      echo 'ERROR: could not write executable: Read-only file system' >&2
      printf 'installer progress %s\\n' one two three four
      return 23 ;;
    hook-warning)
      echo 'zirgozar post-install: schedule sync failed (exit 4)' >&2 ;;
  esac
  [ "$SCENARIO" = stale-version ] || echo 5.8.5-r2 > "$ZGZ_ETC/version"
}
'''
            if manager == 'apk':
                prelude += 'apk() { if [ "$1" = info ]; then echo dnsmasq-full; else package_call "$@"; fi; }\n'
            else:
                prelude += 'opkg() { if [ "$1" = list-installed ]; then echo dnsmasq-full; else package_call "$@"; fi; }\n'
            # No real services or persistent cache paths are touched by tests.
            safe = functions.replace('/etc/init.d/zirgozar', '/bin/true').replace(
                '/usr/libexec/zirgozar/.update-cache/', str(work / 'cache') + '/')
            script.write_text(prelude + network + safe + '\nself_seed_package() { cat "$ZGZ_RUN/self-update-phase" >> "$WORK/cache-phase"; }\ninstall_self\n')
            env = dict(os.environ, WORK=str(work), RELEASE=str(release), SELF_DIR=str(work / 'download'), SCENARIO=layout,
                       SELF_REPO='test/repo', SELF_RESULT=str(run / 'result'), ZGZ_RUN=str(run),
                       ZGZ_ETC=str(etc), ZGZ_VERSION_FILE=str(etc / 'version'), ZGZ_LIB=str(work / 'no-delta'))
            result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True, timeout=30)
            success = layout in ('unified', 'unified-no-ui-asset', 'legacy', 'hook-warning')
            assert (result.returncode == 0) == success, (manager, layout, result.stdout, result.stderr)
            transaction = work / 'transaction'
            assert transaction.exists() == (success or layout in ('install-error', 'stale-version')), (manager, layout)
            assert not (run / 'self-update-phase').exists(), 'Completed or failed update must clear its phase'
            if success:
                assert (work / 'refresh-phase').read_text().strip() == 'preparing'
                assert (work / 'preflight-phase').read_text().strip() == 'preparing'
                assert (work / 'install-phase').read_text().strip() == 'installing'
                assert set((work / 'cache-phase').read_text().split()) == {'finalizing'}
                args = transaction.read_text()
                assert main in args
                if manager == 'apk':
                    assert args.splitlines()[0] == 'add'
                    assert '--allow-untrusted' not in args
                assert (ui in args) == (layout == 'legacy')
                assert (run / 'result').read_text() == 'ok 5.8.5-r2\n'
            if layout == 'install-error':
                report = (work / 'runtime-log').read_text()
                assert f'{manager} package installation failed (exit 23)' in report
                assert 'ERROR: could not write executable: Read-only file system' in report
            if layout == 'refresh-error':
                assert not (work / 'preflight').exists()
                assert 'Could not refresh package repositories' in (run / 'result').read_text()
            if layout == 'dependency-error':
                assert (work / 'preflight').exists()
                assert 'cannot find dependency coreutils-stat' in (work / 'runtime-log').read_text()
                assert 'The required packages could not be resolved' in (run / 'result').read_text()
            if layout == 'stale-version':
                assert 'does not match the requested release' in (run / 'result').read_text()
            if layout == 'hook-warning':
                assert 'schedule sync failed (exit 4)' in (work / 'runtime-log').read_text()
            assert (etc / 'settings').read_text() == 'keep my configuration\n'
            print(f'PASS: {manager} {layout}, verified transaction and preserved settings')

print('All unified/legacy updater tests passed')

# Exercise the actual release download, mirror mapping and digest gate, not a
# permissive stub for a fallback. Only the network and free-space checks are
# simulated. An authentication error or bad downloaded digest must fail.
with tempfile.TemporaryDirectory(prefix='zgz-release-mirror-') as directory:
    work = Path(directory)
    payload = b'verified release payload\n' * 100
    (work / 'payload').write_bytes(payload)
    download = common[common.index('download_checked() {'):].split('\n}\n', 1)[0] + '\n}\n'
    helpers = source[source.index('self_download_package() {'):source.index('\nself_seed_package() {')]
    runner = work / 'mirror.sh'
    runner.write_text('''set -eu
log() { :; }
warn() { :; }
say_message() { :; }
space_for() { return 0; }
remote_size() { wc -c < "$WORK/payload"; }
mirrors_for() { :; }
openwrt_arch() { echo x86_64; }
public_release_curl() { curl "$@"; }
curl() {
    dest=''
    while [ "$#" -gt 0 ]; do
        if [ "$1" = -o ]; then shift; dest="$1"; else url="$1"; fi
        shift
    done
    printf '%s\\n' "$url" >> "$WORK/calls"
    case "$url:$SCENARIO" in
        https://github.com/*:transport|https://github.com/*:bad-mirror) return 7 ;;
        https://github.com/*:tls) return 60 ;;
        *:bad-primary|https://dreamboxone.github.io/*:bad-mirror)
            cp "$WORK/payload" "$dest"; printf corrupt >> "$dest" ;;
        *) cp "$WORK/payload" "$dest" ;;
    esac
}
''' + download + helpers + '\nself_download_package "$1" main\n')
    for manager, asset, mirror_asset in (
        ('apk', 'zirgozar-5.9.26-r3.x86_64.apk', 'openwrt-25.12/x86_64/zirgozar-5.9.26-r3.apk'),
        ('opkg', 'zirgozar_5.9.26-r3_x86_64.ipk', 'openwrt-24.10/x86_64/zirgozar_5.9.26-r3_x86_64.ipk'),
    ):
        primary = f'https://github.com/dreamboxone/zirgozar/releases/download/v5.9.26-r3/{asset}'
        mirror = f'https://dreamboxone.github.io/zirgozar/{mirror_asset}'
        (work / 'SHA256SUMS').write_text(hashlib.sha256(payload).hexdigest() + '  ' + asset + '\n')
        for scenario in ('primary', 'transport', 'tls', 'bad-primary', 'bad-mirror'):
            (work / 'calls').unlink(missing_ok=True)
            (work / asset).unlink(missing_ok=True)
            env = dict(os.environ, WORK=str(work), SELF_DIR=str(work), ZGZ_RUN=str(work),
                       ZGZ_LIB=str(work / 'no-delta'), SCENARIO=scenario)
            result = subprocess.run(['sh', str(runner), primary], env=env, capture_output=True, text=True, timeout=20)
            assert (result.returncode == 0) == (scenario in ('primary', 'transport')), (manager, scenario, result.stderr)
            assert (work / 'calls').read_text().splitlines() == (
                [primary, mirror] if scenario in ('transport', 'bad-mirror') else [primary])
            print(f'PASS: {manager} release mirror {scenario}')
