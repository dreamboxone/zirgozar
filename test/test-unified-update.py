#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
"""Run the production updater against unified and legacy release fixtures."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'package/zirgozar/files/zgz-cores').read_text()
common = (ROOT / 'package/zirgozar/files/zgz-common.sh').read_text()
network = common[common.index('pkg_network() {'):].split('\npkg_refresh() {', 1)[0] + '\npkg_refresh() {' + common.split('\npkg_refresh() {', 1)[1].split('\n}', 1)[0] + '\n}\n'
def extract(name, opener='{', closer='}'):
    marker = f'{name}() {opener}'
    return marker + source.split(marker, 1)[1].split('\n' + closer, 1)[0] + '\n' + closer + '\n'


functions = (extract('stable_app_tag', '(', ')') + extract('app_release_tag', '(', ')')
             + extract('ver_key') + extract('ver_newer')
             + 'self_fail() {' + source.split('self_fail() {', 1)[1].split('\ncmd_remove() {', 1)[0])

with tempfile.TemporaryDirectory(prefix='zgz-unified-update-') as directory:
    base = Path(directory)
    for manager in ('apk', 'opkg'):
        for layout in ('unified', 'unified-no-ui-asset', 'legacy', 'missing-ui', 'bad-layout', 'bad-package', 'install-error', 'hook-warning', 'refresh-error', 'dependency-error', 'stale-version', 'future-no-layout'):
            if layout == 'future-no-layout' and manager != 'apk':
                continue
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
            if layout == 'future-no-layout':
                (release / 'PACKAGE_LAYOUT').write_text('unified-v1\n')
                new_main = main.replace('5.8.5-r2', '5.10.2-r5')
                (release / main).rename(release / new_main)
                main = new_main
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
                prelude += 'apk() { case "$1" in info) echo dnsmasq-full ;; version) if [ "$SCENARIO" = future-no-layout ]; then echo ">"; else echo "<"; fi ;; *) package_call "$@" ;; esac; }\n'
            else:
                prelude += 'opkg() { if [ "$1" = list-installed ]; then echo dnsmasq-full; else package_call "$@"; fi; }\n'
            if layout == 'future-no-layout':
                prelude = prelude.replace('v5.8.5-r2', 'v5.10.2-r5')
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
            if layout == 'future-no-layout':
                assert not (work / 'refresh-phase').exists()
                assert 'release is incomplete' in (run / 'result').read_text()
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

# Complete releases select a carrier by exact firmware/target/ABI identity.
# Once announced, missing or rejected carriers must never use legacy feeds.
with tempfile.TemporaryDirectory(prefix='zgz-complete-update-') as directory:
    base = Path(directory)
    identity = '25.12.7-ipq40xx-chromium-test-6.12.122-1-' + 'a' * 32
    carrier = f'zirgozar-complete-5.8.5-r2.{identity}.apk'
    for scenario in ('success', 'missing', 'bad-layout', 'bad-carrier', 'wrong-identity', 'plan-error', 'install-error'):
        work = base / scenario
        release, run, etc, lib = (work / n for n in ('release', 'run', 'etc', 'lib'))
        for path in (release, run, etc, lib):
            path.mkdir(parents=True)
        (etc / 'version').write_text('5.8.5-r1\n')
        (release / 'zirgozar-5.8.5-r2.test.apk').write_bytes(b'legacy')
        (release / 'PACKAGE_LAYOUT').write_text('unified-v1\n')
        (release / 'COMPLETE_LAYOUT').write_text('complete-apk-v1\n')
        if scenario != 'missing':
            (release / carrier).write_bytes(b'carrier')
        (release / 'SHA256SUMS').write_text(''.join(
            hashlib.sha256(f.read_bytes()).hexdigest() + '  ' + f.name + '\n'
            for f in release.iterdir()))
        if scenario == 'bad-layout':
            (release / 'COMPLETE_LAYOUT').write_text('corrupt\n')
        if scenario == 'bad-carrier':
            (release / carrier).write_bytes(b'corrupt')
        helper = lib / 'zgz-complete-install'
        helper.write_text('''#!/bin/sh
case "$1" in
identity) echo "$IDENTITY"; exit 0 ;;
plan|install)
    printf '%s\\n' "$1" >> "$WORK/helper-calls"
    [ "${2##*/}" = "$CARRIER" ] && [ "$3" = 5.8.5-r2 ] || exit 1
    [ "$SCENARIO" != "$1-error" ] || exit 1
    if [ "$1" = install ]; then echo 5.8.5-r2 > "$ZGZ_ETC/version"; fi ;;
*) exit 1 ;;
esac
''')
        helper.chmod(0o755)
        script = work / 'run.sh'
        script.write_text('''set -eu
log() { :; }
warn() { :; }
log_line() { :; }
openwrt_arch() { echo test; }
latest_tag() { echo v5.8.5-r2; }
zgz_version() { cat "$ZGZ_ETC/version"; }
apk() { touch "$WORK/legacy-called"; return 1; }
pkg_refresh() { touch "$WORK/legacy-called"; return 1; }
public_release_curl() {
    destination=''
    while [ "$#" -gt 0 ]; do
        if [ "$1" = -o ]; then shift; destination="$1"; else url="$1"; fi
        shift
    done
    if [ -n "$destination" ]; then cp "$RELEASE/${url##*/}" "$destination";
    else cat "$RELEASE/${url##*/}"; fi
}
download_checked() { cp "$RELEASE/${1##*/}" "$2"; }
''' + functions.replace('/etc/init.d/zirgozar', '/bin/true') + '\ninstall_self\n')
        env = dict(os.environ, WORK=str(work), RELEASE=str(release), SELF_DIR=str(work / 'download'),
                   SELF_REPO='test/repo', SELF_RESULT=str(run / 'result'), ZGZ_RUN=str(run),
                   ZGZ_ETC=str(etc), ZGZ_VERSION_FILE=str(etc / 'version'), ZGZ_LIB=str(lib),
                   SCENARIO=scenario, CARRIER=carrier,
                   IDENTITY=identity if scenario != 'wrong-identity' else identity + 'bad')
        result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True, timeout=30)
        assert (result.returncode == 0) == (scenario == 'success'), (scenario, result.stderr)
        assert not (work / 'legacy-called').exists(), scenario
        calls = (work / 'helper-calls').read_text().splitlines() if (work / 'helper-calls').exists() else []
        assert calls == ({'success': ['plan', 'install'], 'plan-error': ['plan'],
                          'install-error': ['plan', 'install']}.get(scenario, [])), (scenario, calls)
        assert not (run / 'self-update-phase').exists(), scenario
        print(f'PASS: complete updater {scenario}, no legacy fallback')

# Fresh installs and one-time migrations use a verified native APK only as
# bootstrap. No package-manager transaction is allowed before the carrier plan.
installer = (ROOT / 'install.sh').read_text()
bootstrap = 'install_complete_apk() {' + installer.split('install_complete_apk() {', 1)[1].split('\n}', 1)[0] + '\n}'
bootstrap = bootstrap.replace('/etc/apk/keys/zirgozar.pem', '$WORK/pinned.pem')
with tempfile.TemporaryDirectory(prefix='zgz-complete-bootstrap-') as directory:
    base = Path(directory)
    for scenario in ('success', 'missing-layout', 'bad-layout', 'bad-bootstrap',
                     'missing-helper', 'bad-identity', 'missing-carrier',
                     'bad-carrier', 'plan-error', 'install-error'):
        work = base / scenario
        work.mkdir()
        (work / 'pinned.pem').write_text('fixture key')
        (work / 'bootstrap.apk').write_text('fixture package')
        helper = work / 'fixture-helper'
        helper.write_text('''#!/bin/sh
printf '%s\\n' "$1" >> "$WORK/helper-calls"
case "$1" in
identity) if [ "$SCENARIO" = bad-identity ]; then echo '../bad'; else echo "$IDENTITY"; fi ;;
plan|install)
    test "${2##*/}" = "$CARRIER" && test "$3" = 5.10.2-r5 || exit 1
    [ "$SCENARIO" != "$1-error" ] ;;
*) exit 1 ;;
esac
''')
        helper.chmod(0o755)
        script = work / 'run.sh'
        script.write_text('''set -eu
work=$WORK
package=bootstrap.apk
version=5.10.2-r5
die() { echo "$*" >&2; exit 1; }
fetch_asset() {
    case "$2" in
    COMPLETE_LAYOUT)
        [ "$SCENARIO" != missing-layout ] || return 1
        if [ "$SCENARIO" = bad-layout ]; then echo wrong; else echo complete-apk-v1; fi > "$1" ;;
    "$CARRIER") [ "$SCENARIO" != missing-carrier ] || return 1; echo carrier > "$1" ;;
    *) return 1 ;;
    esac
}
apk() {
    [ "$1" = --keys-dir ] && [ "$2" = "$WORK/keys" ] || exit 99
    cmp "$2/zirgozar.pem" "$WORK/pinned.pem" || exit 99
    shift 2
    case "$1" in
    verify)
        printf '%s\\n' "${2##*/}" >> "$WORK/verified"
        case "$SCENARIO:${2##*/}" in
        bad-bootstrap:bootstrap.apk|bad-carrier:zirgozar-complete-*) return 1 ;;
        esac ;;
    extract)
        grep -Fxq bootstrap.apk "$WORK/verified" || exit 99
        [ "$2" = --destination ] && [ "$4" = --no-chown ] || exit 99
        mkdir -p "$3/usr/libexec"
        [ "$SCENARIO" = missing-helper ] || cp "$WORK/fixture-helper" "$3/usr/libexec/zgz-complete-install" ;;
    *) exit 99 ;;
    esac
}
''' + bootstrap + '\ninstall_complete_apk\n')
        identity = '25.12.7-ipq40xx-chromium-test-6.12.122-1-' + 'a' * 32
        env = dict(os.environ, WORK=str(work), SCENARIO=scenario, IDENTITY=identity,
                   CARRIER=f'zirgozar-complete-5.10.2-r5.{identity}.apk')
        result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True, timeout=30)
        assert (result.returncode == 0) == (scenario == 'success'), (scenario, result.stderr)
        assert result.returncode != 99, (scenario, 'Unexpected package-manager call')
        calls = (work / 'helper-calls').read_text().splitlines() if (work / 'helper-calls').exists() else []
        expected = {'success': ['identity', 'plan', 'install'],
                    'plan-error': ['identity', 'plan'], 'install-error': ['identity', 'plan', 'install'],
                    'bad-identity': ['identity'], 'missing-carrier': ['identity'], 'bad-carrier': ['identity']}
        assert calls == expected.get(scenario, []), (scenario, calls, result.stderr)
        print(f'PASS: complete bootstrap {scenario}')

# Universal releases have no public SHA256SUMS or architecture-specific app
# asset. The installed, authenticated helper must receive an exact version.
with tempfile.TemporaryDirectory(prefix='zgz-universal-update-') as directory:
    base = Path(directory)
    for manager in ('apk', 'opkg'):
        for scenario in ('success', 'component-latest', 'portable', 'portable-checksums', 'failure', 'stale',
                         'missing-helper', 'wrong-asset', 'wrong-tag', 'downgrade'):
            work = base / f'{manager}-{scenario}'
            work.mkdir()
            run = work / 'run'
            run.mkdir()
            etc = work / 'etc'
            etc.mkdir()
            lib = work / 'lib'
            lib.mkdir()
            (etc / 'version').write_text('5.10.6-r1\n' if scenario == 'downgrade' else '5.10.2-r4\n')
            (etc / 'settings').write_text('preserve\n')
            ext = 'apk' if manager == 'apk' else 'ipk'
            asset = f'luci-app-zirgozar-5.10.5-r1.{ext}'
            if scenario == 'wrong-asset':
                asset = 'unrelated-' + asset
            assets = [asset]
            if scenario.startswith('portable'):
                assets.append('PORTABLE-SHA256SUMS')
            releases = [
                {'tag_name': 'v-sstp-1.0.22-r3-matrix3', 'draft': False, 'prerelease': False},
                {'tag_name': 'v5.10.6-r1', 'draft': False, 'prerelease': True},
                {'tag_name': 'v5.10.5-r1', 'draft': False, 'prerelease': False},
            ]
            (work / 'releases.json').write_text(json.dumps(releases))
            (work / 'release.json').write_text(json.dumps({
                'tag_name': 'v-sstp-1.0.22-r3-matrix3' if scenario == 'wrong-tag' else 'v5.10.5-r1',
                'assets': [{'browser_download_url': 'https://github.com/test/repo/releases/download/v5.10.5-r1/' + name}
                           for name in assets],
            }))
            if scenario != 'missing-helper':
                helper = lib / 'zgz-install-online'
                helper.write_text('''#!/bin/sh
set -eu
[ "$*" = '--version 5.10.5-r1' ]
printf '%s\\n' "$*" > "$WORK/helper-call"
[ "$SCENARIO" != failure ] || exit 23
[ "$SCENARIO" = stale ] || echo 5.10.5-r1 > "$ZGZ_VERSION_FILE"
''')
                helper.chmod(0o755)
            prelude = '''set -eu
log() { :; }
warn() { :; }
log_line() { :; }
openwrt_arch() { echo aarch64_cortex-a53; }
latest_tag() {
    if [ "$SCENARIO" = component-latest ]; then echo v-sstp-1.0.22-r3-matrix3; else echo v5.10.5-r1; fi
}
public_release_curl() {
    destination=''
    while [ "$#" -gt 0 ]; do
        if [ "$1" = -o ]; then shift; destination="$1"; else url="$1"; fi
        shift
    done
    printf '%s\\n' "$url" >> "$WORK/release-requests"
    case "$url" in
        */SHA256SUMS)
            [ "$SCENARIO" = portable-checksums ] || return 1
            printf 'stub  %s\\nstub  PORTABLE-SHA256SUMS\\n' "$ASSET" ;;
        */releases?per_page=10) cp "$WORK/releases.json" "$destination" ;;
        */releases/tags/v5.10.5-r1) cp "$WORK/release.json" "$destination" ;;
        *) return 1 ;;
    esac
}
jsonfilter() {
    python3 - "$@" <<'JSONFILTER'
import json
import re
import sys
try:
    _, path, _, expression = sys.argv[1:]
    with open(path) as stream:
        data = json.load(stream)
    match = re.fullmatch(r'@\\[(\\d+)\\]\\.(tag_name|draft|prerelease)', expression)
    if match:
        value = data[int(match[1])][match[2]]
        print(json.dumps(value) if isinstance(value, bool) else value)
    elif expression == '@.tag_name':
        print(data['tag_name'])
    elif expression == '@.assets[*].browser_download_url':
        for asset in data['assets']:
            print(asset['browser_download_url'])
    else:
        sys.exit(1)
except (OSError, ValueError, IndexError, KeyError, TypeError):
    sys.exit(1)
JSONFILTER
}
'''
            # command -v sees the correct mock manager without invoking a
            # package transaction. A manager invocation is a fixture failure.
            prelude += manager + '() { touch "$WORK/legacy-called"; return 99; }\n'
            safe = functions.replace('/etc/init.d/zirgozar', '/bin/true').replace(
                '/usr/libexec/zirgozar/.update-cache/', str(work / 'cache') + '/')
            script = work / 'run.sh'
            script.write_text(prelude + safe + '\ninstall_self\n')
            env = dict(os.environ, WORK=str(work), SELF_DIR=str(work / 'download'),
                       SELF_REPO='test/repo', SELF_RESULT=str(run / 'result'), ZGZ_RUN=str(run),
                       ZGZ_ETC=str(etc), ZGZ_VERSION_FILE=str(etc / 'version'),
                       ZGZ_LIB=str(lib), ASSET=asset, SCENARIO=scenario)
            result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True, timeout=30)
            success = ('success', 'component-latest', 'portable', 'portable-checksums')
            assert (result.returncode == 0) == (scenario in success), (manager, scenario, result.stdout, result.stderr)
            assert not (work / 'legacy-called').exists(), (manager, scenario)
            assert (work / 'helper-call').exists() == (scenario in (*success, 'failure', 'stale')), (manager, scenario)
            assert not (run / 'self-update-phase').exists(), (manager, scenario)
            assert (etc / 'settings').read_text() == 'preserve\n'
            if scenario in success:
                assert (run / 'result').read_text() == 'ok 5.10.5-r1\n'
            if scenario == 'component-latest':
                requests = (work / 'release-requests').read_text().splitlines()
                assert requests[0].endswith('/releases?per_page=10'), requests
                assert all('/v-sstp-' not in url and '/releases/latest' not in url for url in requests), requests
            if scenario == 'downgrade':
                assert 'Refusing to downgrade' in (run / 'result').read_text()
                assert (etc / 'version').read_text() == '5.10.6-r1\n'
            print(f'PASS: universal updater {manager} {scenario}')
