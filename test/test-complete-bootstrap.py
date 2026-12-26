#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the complete-install bootstrap without a live router or network.

This tests control flow; real APK authenticity and transactions are tested
separately. Only fixture paths and external commands are substituted.
"""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
VERSION = '5.10.3-r1'
IDENTITY = '25.12.7-x86-64-x86_64-6.12.122-1-4ccadfe0a10b67abfe7925d582844108'
MAIN = f'zirgozar-{VERSION}.x86_64.apk'
CARRIER = f'zirgozar-complete-{VERSION}.{IDENTITY}.apk'
MOCK = r'''#!/bin/sh
set -eu
record() { printf '%s\n' "$1" >> "$FIXTURE/trace"; }
case "${0##*/}" in
id) [ "$*" = -u ]; echo 0 ;;
jsonfilter)
    [ "$1" = -i ] && [ "$3" = -e ]
    case "$4" in
        '@.tag_name') echo "v$VERSION" ;;
        "@.assets[@.name=\"$MAIN\"].url") echo 'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/1' ;;
        "@.assets[@.name=\"$CARRIER\"].url")
            if [ "$CASE" != missing-carrier ]; then echo 'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/2'; fi ;;
        '@.assets[@.name="COMPLETE_LAYOUT"].url')
            if [ "$CASE" != missing-layout ]; then echo 'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/3'; fi ;;
        *) exit 2 ;;
    esac ;;
wget)
    while [ "$1" != -O ]; do shift; done
    out=$2
    url=$3
    case "$url" in
        */releases/latest) printf fixture > "$out"; exit 0 ;;
        */assets/1) name=$MAIN ;;
        */assets/2) name=$CARRIER ;;
        */assets/3) name=COMPLETE_LAYOUT ;;
        https://dreamboxone.github.io/zirgozar/zirgozar.pem) name=zirgozar.pem ;;
        *) exit 2 ;;
    esac
    record "fetch:$name"
    cp "$FIXTURE/assets/$name" "$out" ;;
apk)
    if [ "$1" = version ]; then
        [ "$*" = "version -t $VERSION 5.10.2-r4" ]
        printf '>\n'; exit 0
    fi
    if [ "$1" != --keys-dir ]; then record "unexpected-apk:$*"; exit 2; fi
    action=$3
    for last do :; done
    name=${last##*/}
    record "$action:$name"
    case "$action" in
        verify)
            if [ "$CASE" = bad-bootstrap ] && [ "$name" = "$MAIN" ]; then exit 1; fi
            if [ "$CASE" = bad-carrier ] && [ "$name" = "$CARRIER" ]; then exit 1; fi ;;
        extract)
            [ "$name" = "$MAIN" ]
            shift 3
            [ "$1" = --destination ]
            helper="$2/usr/libexec/zgz-complete-install"
            mkdir -p "${helper%/*}"
            cp "$FIXTURE/helper" "$helper"
            chmod 755 "$helper" ;;
        *) exit 2 ;;
    esac ;;
*) exit 2 ;;
esac
'''
HELPER = '''#!/bin/sh
set -eu
printf 'helper:%s\\n' "$1" >> "$FIXTURE/trace"
case "$1" in
identity) [ "$#" -eq 1 ]; printf '%s\\n' "$IDENTITY" ;;
plan|install)
    [ "$#" -eq 3 ]
    [ "${2##*/}" = "$CARRIER" ]
    [ "$3" = "$VERSION" ]
    [ -s "$2" ]
    [ "$CASE" != "$1-failure" ] ;;
*) exit 1 ;;
esac
'''


class Bootstrap(unittest.TestCase):
    def run_case(self, mode):
        with tempfile.TemporaryDirectory(prefix='zgz-bootstrap-test-') as tmp:
            root = Path(tmp)
            binpath = root / 'bin'
            binpath.mkdir()
            for name in ('sh', 'cat', 'sed', 'grep', 'cp', 'sha256sum', 'mktemp', 'rm', 'mkdir', 'mv', 'ln', 'chmod', 'awk', 'wc'):
                (binpath / name).symlink_to(shutil.which(name))
            for name in ('id', 'jsonfilter', 'wget', 'apk'):
                f = binpath / name
                f.write_text(MOCK)
                f.chmod(0o755)
            (root / 'helper').write_text(HELPER)
            (root / 'openwrt_release').write_text("DISTRIB_RELEASE='25.12.7'\nDISTRIB_ARCH='x86_64'\n")
            keys = root / 'keys'
            keys.mkdir()
            assets = root / 'assets'
            assets.mkdir()
            public = PROJECT / 'build/keys/zirgozar.pem'
            shutil.copyfile(public, assets / 'zirgozar.pem')
            if mode == 'bad-key':
                (assets / 'zirgozar.pem').write_text('untrusted key')
            if mode not in ('missing-key', 'bad-key'):
                shutil.copyfile(public, keys / 'zirgozar.pem')
            (assets / MAIN).write_text('bootstrap fixture')
            (assets / CARRIER).write_text('carrier fixture')
            (assets / 'COMPLETE_LAYOUT').write_text('wrong\n' if mode == 'bad-layout' else 'complete-apk-v1\n')
            source = (PROJECT / 'install.sh').read_text().replace('/etc/openwrt_release', str(root / 'openwrt_release')).replace('/etc/apk/keys', str(keys))
            script = root / 'install.sh'
            script.write_text(source)
            env = dict(os.environ, PATH=str(binpath), FIXTURE=tmp, CASE=mode, MAIN=MAIN, CARRIER=CARRIER, VERSION=VERSION, IDENTITY=IDENTITY)
            result = subprocess.run(['/bin/sh', str(script)], env=env, text=True, capture_output=True, timeout=30)
            trace = (root / 'trace').read_text().splitlines()
            self.assertFalse(any(line.startswith('unexpected-apk:') for line in trace), trace)
            installed_key = keys / 'zirgozar.pem'
            if mode == 'bad-key':
                self.assertFalse(installed_key.exists())
            else:
                self.assertEqual(installed_key.read_bytes(), public.read_bytes())
            self.assertFalse(list(keys.glob('.zirgozar-key.*')))
            return result, trace

    def test_existing_or_missing_release_key(self):
        for mode in ('success', 'missing-key'):
            with self.subTest(mode=mode):
                result, trace = self.run_case(mode)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                expected = ['fetch:' + MAIN]
                if mode == 'missing-key':
                    expected.append('fetch:zirgozar.pem')
                expected += ['fetch:COMPLETE_LAYOUT', 'verify:' + MAIN, 'extract:' + MAIN, 'helper:identity', 'fetch:' + CARRIER, 'verify:' + CARRIER, 'helper:plan', 'helper:install']
                self.assertEqual(trace, expected)

    def test_incomplete_or_untrusted_release_fails_closed(self):
        for mode, forbidden in (('bad-key', 'verify:' + MAIN), ('missing-layout', 'helper:identity'), ('bad-layout', 'verify:' + MAIN), ('bad-bootstrap', 'extract:' + MAIN), ('missing-carrier', 'helper:plan'), ('bad-carrier', 'helper:plan'), ('plan-failure', 'helper:install')):
            with self.subTest(mode=mode):
                result, trace = self.run_case(mode)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertNotIn(forbidden, trace)
                self.assertNotIn('helper:install', trace)
                self.assertIn('Error:', result.stderr)

    def test_failed_install_not_reported_as_success(self):
        result, trace = self.run_case('install-failure')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(trace[-1], 'helper:install')
        self.assertNotIn(f'Zirgozar {VERSION} installed.', result.stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)
