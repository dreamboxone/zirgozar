#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the complete universal online control flow with isolated fixtures."""
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
VERSION = '5.10.4-r2'
ARCH = 'x86_64'
MOCK = r'''
set -eu
record() { printf '%s\n' "$1" >> "$FIXTURE/trace"; }
fail() { printf '%s\n' "$*" >&2; exit 1; }
case "${0##*/}" in
id) echo 0 ;;
jsonfilter)
    case "$4" in
        '@.tag_name') if [ "$SCENARIO" = wrong-version ]; then echo v5.10.4-r1; else echo "v$VERSION"; fi ;;
        "@.assets[@.name=\"$APP\"].url") echo 'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/1' ;;
        '@.assets[@.name="PORTABLE-SHA256SUMS"].url') if [ "$PORTABLE" = 1 ]; then echo 'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/2'; fi ;;
        '@.assets[@.name="PORTABLE-SHA256SUMS.sig"].url') if [ "$PORTABLE" = 1 ]; then echo 'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/3'; fi ;;
    esac ;;
wget)
    while [ "$1" != -O ]; do shift; done
    out=$2; url=$3
    case "$url" in
        */releases/latest|*/releases/tags/*) record "release:${url##*/}"; source="$FIXTURE/release.json" ;;
        */assets/1) record fetch:application; source="$FIXTURE/assets/$APP" ;;
        */assets/2) record fetch:checksums; source="$FIXTURE/assets/PORTABLE-SHA256SUMS" ;;
        */assets/3) record fetch:signature; source="$FIXTURE/assets/PORTABLE-SHA256SUMS.sig" ;;
        https://dreamboxone.github.io/zirgozar/zirgozar.pem|https://dreamboxone.github.io/zirgozar/zirgozar-usign.pub) record fetch:key; [ "$SCENARIO" != key-download-error ] || fail 'key unavailable'; source="$FIXTURE/assets/${url##*/}" ;;
        https://dreamboxone.github.io/zirgozar/openwrt-*) record "fetch:${url##*/}"; source="$FIXTURE/assets/${url##*/}" ;;
        *) fail 'Unexpected download URL' ;;
    esac
    [ -f "$source" ] || fail 'missing fixture asset'
    cp "$source" "$out"
    case "$SCENARIO:$source" in bad-bytes:*zirgozar-native*) echo tampered > "$out" ;; esac ;;
usign) record verify:index; [ "$SCENARIO" != bad-signature ] || fail 'bad signature' ;;
sstpc) echo 'Zirgozar TLS policy: 1' ;;
apk|opkg)
    [ "${0##*/}" = "$MANAGER" ] || exit 2
    for arg do case "$arg" in --allow-untrusted|--force-depends|*xray*) fail 'Unexpected argument' ;; esac; done
    case "$1" in
        --keys-dir)
            case "$3" in
                verify) record verify:packages; case "$SCENARIO" in bad-signature|bad-bytes) fail 'bad signature' ;; esac ;;
                adbdump) IFS='|' read -r p v a < "$4" || [ -n "$a" ]; if [ "$SCENARIO:$p" = wrong-arch:zirgozar-native ]; then a=wrong; fi
                    printf 'info:\n  name: %s\n  version: %s\n  arch: %s\npaths: # 1 items\n' "$p" "$v" "$a" ;;
                *) exit 2 ;;
            esac ;;
        --no-network|status)
            if [ "$1:${2:-}:${3:-}" = '--no-network:info:-e' ]; then
                [ "$SCENARIO:$4" = portable:xl2tpd ]
                exit $?
            fi
            for package do :; done
            if [ "$SCENARIO:$package" = downgrade:zirgozar ]; then v=99.0.0-r1
            elif [ "$package" = dnsmasq ] && [ -f "$FIXTURE/stock-dns" ]; then case "$SCENARIO" in stock-newer*) v=2.90-r4 ;; stock-older*) v=2.99-r1 ;; *) v=2.93-r1 ;; esac
            elif [ "$package" = dnsmasq-full ] && [ -f "$FIXTURE/full-dns" ]; then v=2.93-r1
            elif [ -e "$FIXTURE/installed" ] || [ "$SCENARIO" = upgrade ]; then
                case "$package" in zirgozar|zirgozar-native) if [ "$SCENARIO" = upgrade ] && [ ! -e "$FIXTURE/installed" ]; then v=5.10.4-r1; else v=$VERSION; fi ;; sstp-client) v=1.0.22-r3 ;; *) exit 0 ;; esac
            else exit 0; fi
            if [ "$MANAGER" = apk ]; then printf '%s-%s %s {fixture} [installed]\n' "$package" "$v" "$ARCH"
            else printf 'Package: %s\nVersion: %s\nStatus: install ok installed\n' "$package" "$v"; fi ;;
        version) if [ "$3" = 99.0.0-r1 ]; then echo '>'; else echo '='; fi ;;
        compare-versions) [ "$3" = "<=" ] && [ "$2" != 99.0.0-r1 ] && [ "$2" != 2.99-r1 ] ;;
        update) record refresh; [ "$SCENARIO" != refresh-error ] || fail 'repository unavailable' ;;
        --cache)
            if [ "$4" = --download-only ]; then
                record dns-download
                [ "$SCENARIO" != stock-download-error ] || fail 'download unavailable'
                if [ "$SCENARIO" = stock-newer-mismatch ]; then v=2.94-r1; else v=2.93-r1; fi
                printf replacement > "$2/dnsmasq-full_${v}_$ARCH.ipk"
            else
                record dns-replace
                [ "$SCENARIO" != stock-replacement-error ] || fail 'replacement failed'
                : > "$FIXTURE/full-dns"
            fi ;;
        download)
            [ "$2" = dnsmasq ] || exit 2
            record dns-rollback-download
            printf rollback > "dnsmasq_2.93-r1_$ARCH.ipk" ;;
        remove)
            case "$2" in dnsmasq) rm "$FIXTURE/stock-dns"; record dns-remove ;; dnsmasq-full) rm "$FIXTURE/full-dns"; record dns-remove-full ;; *) exit 2 ;; esac
            printf changed > "$FIXTURE/etc/config/dhcp"
            printf changed > "$FIXTURE/etc/dnsmasq.conf" ;;
        add|install|--noaction)
            if [ "$1" = --noaction ] && [ "$2" = remove ]; then record dns-remove-plan; exit 0; fi
            if [ "$1" = install ] && [ "$#" = 2 ]; then
                case "$2" in */dnsmasq_2.93-r1_*.ipk) record dns-restore; : > "$FIXTURE/stock-dns"; exit 0 ;; esac
            fi
            count=0; plan=0
            for arg do case "$arg" in *.apk|*.ipk) count=$((count+1)) ;; --simulate|--noaction) plan=1 ;; esac; done
            expected=3; [ "$PORTABLE" = 0 ] || expected=1
            [ "$count" = "$expected" ] || fail 'Wrong package count'
            if [ "$MANAGER:$SCENARIO" = apk:portable ]; then
                case " $* " in *' xl2tpd '*) ;; *) fail 'Installed L2TP package would be dropped' ;; esac
                case " $* " in *' ppp-mod-pptp '*) fail 'Unexpected optional VPN package' ;; esac
            fi
            if [ "$plan" = 1 ]; then
                record plan; case "$SCENARIO" in plan-error|stock-plan-error) fail 'unsatisfied dependency' ;; esac
            else
                record install; [ "$SCENARIO" != install-error ] || fail 'cannot install'
                : > "$FIXTURE/installed"
                if [ "$SCENARIO" != stale ]; then printf '%s\n' "$VERSION" > "$FIXTURE/etc/zirgozar/version"; fi
            fi ;;
        *) fail "Unexpected manager arguments: $*" ;;
    esac ;;
*) exit 2 ;;
esac
'''


class Online(unittest.TestCase):
    def run_case(self, manager, scenario, ok=False, portable=False, bundle=False):
        with tempfile.TemporaryDirectory(prefix='zgz-online-test-') as name:
            root = Path(name)
            binpath = root/'bin'
            binpath.mkdir()
            for command in ('sh','cat','sed','grep','cp','sha256sum','mktemp','rm',
                            'mkdir','mv','ln','chmod','awk','wc','rmdir','gzip'):
                (binpath/command).symlink_to(shutil.which(command))
            for command in ('id','jsonfilter','wget','sstpc','usign',manager):
                f = binpath/command
                f.write_text('#!/bin/sh\n'+MOCK)
                f.chmod(0o755)
            release = '25.12.7' if manager == 'apk' else '24.10.6'
            ext = 'apk' if manager == 'apk' else 'ipk'
            app = f'luci-app-zirgozar-{VERSION}.{ext}'
            if portable:
                release = 'SNAPSHOT' if manager == 'apk' else '23.05.5'
                app = (f'zirgozar-portable-{VERSION}.{ARCH}.apk' if manager == 'apk'
                       else f'zirgozar-portable_{VERSION}_{ARCH}.ipk')
            config = root/'etc/zirgozar'
            config.mkdir(parents=True)
            (config/'version').write_text('5.10.4-r1\n')
            (config/'settings').write_text('preserve\n')
            (root/'etc/config').mkdir()
            (root/'etc/config/dhcp').write_text('original DHCP\n')
            (root/'etc/dnsmasq.conf').write_text('original DNS\n')
            (root/'etc/init.d').mkdir()
            service = root/'etc/init.d/dnsmasq'
            service.write_text('#!/bin/sh\nprintf "dns-restart\\n" >> "$FIXTURE/trace"\n')
            service.chmod(0o755)
            if scenario.startswith('stock-'):
                (root/'stock-dns').touch()
            (root/'etc/openwrt_release').write_text(f"DISTRIB_RELEASE='{release}'\nDISTRIB_ARCH='{ARCH}'\n")
            if manager == 'apk':
                key = root/'etc/apk/keys/zirgozar.pem'
                keyfile = ROOT/'build/keys/zirgozar.pem'
            else:
                key = root/'etc/opkg/keys/993e47c0a35d38ee'
                keyfile = ROOT/'build/keys/zirgozar-usign.pub'
                (root/'etc/opkg.conf').write_text('option check_signature\n')
            key.parent.mkdir(parents=True)
            if scenario not in ('missing-key', 'bad-downloaded-key', 'key-download-error', 'symlink-key'):
                shutil.copyfile(keyfile,key)
            if scenario == 'bad-key': key.write_text('untrusted')
            if scenario == 'symlink-key':
                key.symlink_to(root/'unexpected-key')
            helpers = root/'usr/libexec/zirgozar'
            helpers.mkdir(parents=True)
            for helper in ('hev-socks5-tproxy','zgz-amnezia'):
                (helpers/helper).write_text('fixture')
                (helpers/helper).chmod(0o755)
            assets = root/'assets'
            assets.mkdir()
            shutil.copyfile(keyfile, assets/keyfile.name)
            if manager == 'apk':
                shutil.copyfile(keyfile, assets/'zirgozar.pem')
                if scenario == 'bad-downloaded-key':
                    (assets/'zirgozar.pem').write_text('untrusted')
            rows = []
            for package, version, arch in (('zirgozar',VERSION,'noarch' if manager=='apk' else 'all'),
                                           ('zirgozar-native',VERSION,ARCH),('sstp-client','1.0.22-r3',ARCH)):
                filename = f'{package}-{version}.apk' if manager=='apk' else f'{package}_{version}_{arch}.ipk'
                payload = f'{package}|{version}|{arch}\n'.encode()
                path = assets/(app if package=='zirgozar' else filename)
                path.write_bytes(payload)
                if scenario == 'wrong-arch' and package == 'zirgozar-native': arch='wrong'
                rows.append(f'Package: {package}\nVersion: {version}\nArchitecture: {arch}\n'
                            f'Filename: {filename}\nSHA256sum: {hashlib.sha256(payload).hexdigest()}\n')
            if manager=='opkg':
                (assets/'Packages.gz').write_bytes(gzip.compress('\n'.join(rows).encode()))
                (assets/'Packages.sig').write_text('fixture signature')
            if portable:
                payload = f'zirgozar|{VERSION}|{ARCH}\n'.encode()
                (assets/app).write_bytes(payload)
                checksum = '0' * 64 if scenario == 'bad-bytes' else hashlib.sha256(payload).hexdigest()
                (assets/'PORTABLE-SHA256SUMS').write_text(f'{checksum}  {app}\n')
                (assets/'PORTABLE-SHA256SUMS.sig').write_text('fixture signature')
            response = {'tag_name': 'v'+('5.10.4-r1' if scenario=='wrong-version' else VERSION),
                        'assets': [{'name':app,'url':'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/1'}]}
            (root/'release.json').write_text(json.dumps(response))
            source = (ROOT/'install.sh').read_text()
            # Never operate on host keys, configuration, executable paths, or services.
            source = source.replace('/etc/',str(root)+'/etc/').replace('/usr/libexec/',str(root)+'/usr/libexec/').replace('/tmp/zirgozar-dnsmasq-backup',str(root)+'/dnsmasq-backup')
            script = (assets if bundle else root)/'install.sh'
            script.write_text(source)
            trace = root/'trace'
            trace.touch()
            env = dict(os.environ,PATH=str(binpath),FIXTURE=name,SCENARIO=scenario,MANAGER=manager,ARCH=ARCH,VERSION=VERSION,APP=app,
                       PORTABLE='1' if portable else '0')
            args = ['install.sh', '--bundle'] if bundle else [str(script), '--version', VERSION]
            result = subprocess.run(['/bin/sh', *args], cwd=script.parent, env=env, text=True, capture_output=True, timeout=30)
            calls=trace.read_text().splitlines()
            if bundle:
                self.assertFalse(any(c.startswith(('release:', 'fetch:')) for c in calls), calls)
            if portable:
                self.assertFalse(any(c in ('fetch:Packages.gz', 'fetch:Packages.sig') or 'sstp' in c for c in calls))
            self.assertEqual(result.returncode == 0,ok,(manager,scenario,result.stdout,result.stderr,calls))
            self.assertEqual((config/'settings').read_text(),'preserve\n')
            self.assertEqual((root/'etc/config/dhcp').read_text(),'original DHCP\n')
            self.assertEqual((root/'etc/dnsmasq.conf').read_text(),'original DNS\n')
            if scenario.startswith('stock-'):
                self.assertEqual((root/'stock-dns').exists(),not ok)
                self.assertEqual((root/'full-dns').exists(),ok)
                if 'dns-remove' in calls:
                    self.assertLess(calls.index('dns-rollback-download'),calls.index('dns-remove'))
                if scenario in ('stock-replacement-error','stock-plan-error'):
                    self.assertIn('dns-restore',calls)
            self.assertFalse(any('xray' in c for c in calls),calls)
            if ok:
                self.assertLess(calls.index('refresh'),calls.index('plan'))
                self.assertEqual(calls[-2:],['plan','install'])
                self.assertEqual((config/'version').read_text(),VERSION+'\n')
            elif scenario not in ('stale','install-error'):
                self.assertNotIn('install',calls)
            if not ok and scenario in ('missing-key','bad-key','bad-signature','bad-bytes','wrong-version','wrong-arch','downgrade','bad-downloaded-key','key-download-error','symlink-key'):
                self.assertNotIn('refresh',calls)
            if scenario in ('bad-key','symlink-key') or (manager == 'opkg' and scenario == 'missing-key' and not portable):
                self.assertFalse(any(c.startswith('fetch:') for c in calls))
            if scenario == 'missing-key' and ok:
                self.assertEqual(key.read_bytes(),keyfile.read_bytes())
                self.assertEqual(key.stat().st_mode & 0o777, 0o644)
                if not bundle:
                    self.assertLess(calls.index('fetch:key'),calls.index('fetch:application'))
            if manager == 'apk':
                if scenario in ('bad-downloaded-key','key-download-error'):
                    self.assertFalse(key.exists())
                    self.assertNotIn('fetch:application',calls)
                elif scenario == 'bad-key':
                    self.assertEqual(key.read_text(),'untrusted')

                elif scenario == 'symlink-key':
                    self.assertTrue(key.is_symlink())
                elif scenario != 'missing-key':
                    self.assertNotIn('fetch:key',calls)
            if scenario == 'plan-error': self.assertIn('plan',calls)
            return calls

    def test_portable_installs_with_native_feeds_on_unlisted_firmware(self):
        for manager in ('apk', 'opkg'):
            with self.subTest(manager=manager):
                self.run_case(manager, 'portable', ok=True, portable=True)
                self.run_case(manager, 'upgrade', ok=True, portable=True)
                self.run_case(manager, 'plan-error', portable=True)
                self.run_case(manager, 'bad-signature', portable=True)
                self.run_case(manager, 'bad-bytes', portable=True)

    def test_architecture_bundles_share_native_install_and_verify_signatures(self):
        for manager in ('apk', 'opkg'):
            with self.subTest(manager=manager):
                self.run_case(manager, 'missing-key', ok=True, portable=True, bundle=True)
                self.run_case(manager, 'bad-signature', portable=True, bundle=True)
                self.run_case(manager, 'bad-bytes', portable=True, bundle=True)
        self.run_case('opkg', 'missing-key', ok=True, portable=True)

    def test_success(self):
        for manager in ('apk','opkg'):
            for scenario in ('success', 'upgrade'):
                with self.subTest(manager=manager, scenario=scenario): self.run_case(manager,scenario,True)

    def test_reject_before_refresh(self):
        for manager in ('apk','opkg'):
            for scenario in ('missing-key','bad-key','bad-signature','bad-bytes','wrong-version','wrong-arch','downgrade'):
                with self.subTest(manager=manager,scenario=scenario): self.run_case(manager,scenario, manager == 'apk' and scenario == 'missing-key')

    def test_apk_key_bootstrap_failures(self):
        for scenario in ('bad-downloaded-key','key-download-error','symlink-key'):
            with self.subTest(scenario=scenario): self.run_case('apk',scenario)

    def test_stock_dns_replacement_and_rollback(self):
        for scenario in ('stock-success','stock-plan-error','stock-replacement-error','stock-download-error','stock-newer-success','stock-newer-mismatch','stock-older-rejected'):
            with self.subTest(scenario=scenario): self.run_case('opkg',scenario,scenario in ('stock-success','stock-newer-success'))

    def test_native_failures(self):
        for manager in ('apk','opkg'):
            for scenario in ('refresh-error','plan-error','install-error','stale'):
                with self.subTest(manager=manager,scenario=scenario): self.run_case(manager,scenario)


if __name__ == '__main__':
    unittest.main()
