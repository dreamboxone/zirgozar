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
network = common[common.index('pkg_network() {'):common.index('pkg_refresh() {')]
functions = 'self_fail() {' + source.split('self_fail() {', 1)[1].split('\ncmd_remove() {', 1)[0]

with tempfile.TemporaryDirectory(prefix='zgz-unified-update-') as directory:
    base = Path(directory)
    for manager in ('apk', 'opkg'):
        for layout in ('unified', 'legacy', 'missing-ui', 'bad-layout', 'bad-package', 'install-error', 'hook-warning'):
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
            if layout != 'missing-ui':
                (release / ui).write_bytes(b'compatibility' if layout != 'legacy' else b'legacy UI')
            if layout in ('unified', 'bad-layout', 'bad-package', 'install-error', 'hook-warning'):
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
download_checked() { cp "$RELEASE/${1##*/}" "$2"; }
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
  echo 5.8.5-r2 > "$ZGZ_ETC/version"
}
'''
            if manager == 'apk':
                prelude += 'apk() { if [ "$1" = info ]; then echo dnsmasq-full; else transaction "$@"; fi; }\n'
            else:
                prelude += 'opkg() { if [ "$1" = list-installed ]; then echo dnsmasq-full; else transaction "$@"; fi; }\n'
            # No real services or persistent cache paths are touched by tests.
            safe = functions.replace('/etc/init.d/zirgozar', '/bin/true').replace(
                '/usr/libexec/zirgozar/.update-cache/', str(work / 'cache') + '/')
            script.write_text(prelude + network + safe + '\nself_seed_package() { cat "$ZGZ_RUN/self-update-phase" >> "$WORK/cache-phase"; }\ninstall_self\n')
            env = dict(os.environ, WORK=str(work), RELEASE=str(release), SELF_DIR=str(work / 'download'), SCENARIO=layout,
                       SELF_REPO='test/repo', SELF_RESULT=str(run / 'result'), ZGZ_RUN=str(run),
                       ZGZ_ETC=str(etc), ZGZ_VERSION_FILE=str(etc / 'version'), ZGZ_LIB=str(work / 'no-delta'))
            result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True, timeout=30)
            success = layout in ('unified', 'legacy', 'hook-warning')
            assert (result.returncode == 0) == success, (manager, layout, result.stdout, result.stderr)
            transaction = work / 'transaction'
            assert transaction.exists() == (success or layout == 'install-error'), (manager, layout)
            assert not (run / 'self-update-phase').exists(), 'Completed or failed update must clear its phase'
            if success:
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
            if layout == 'hook-warning':
                assert 'schedule sync failed (exit 4)' in (work / 'runtime-log').read_text()
            assert (etc / 'settings').read_text() == 'keep my configuration\n'
            print(f'PASS: {manager} {layout}, verified transaction and preserved settings')

print('All unified/legacy updater tests passed')
