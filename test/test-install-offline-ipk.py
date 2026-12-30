#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise IPK installer control flow without changing the host system."""
import gzip
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
VERSION = '5.10.4-r2'
ARCH = 'x86_64'
KERNEL = '6.6.127~' + 'a' * 32 + '-r1'
OPKG = r'''#!/bin/sh
printf '%s\t' "$@" >> "$CALLS"
printf '\n' >> "$CALLS"
case "$1" in
    status)
        case "$2" in
            kernel) version=6.6.127~aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-r1 ;;
            zirgozar|zirgozar-native)
                if [ -e "$STATE" ]; then version=5.10.4-r2
                elif [ -n "${DOWNGRADE:-}" ]; then version=99.0.0-r1
                else exit 0; fi ;;
            sstp-client) [ -e "$STATE" ] || exit 0; version=1.0.22-r3 ;;
            dnsmasq) [ -n "${STOCK:-}" ] && [ ! -e "$STATE.removed" ] || exit 0; version=${STOCK_VERSION:-2.93-r1} ;;
            dnsmasq-full) [ -e "$STATE" ] || exit 0; version=2.93-r1 ;;
            *) exit 0 ;;
        esac
        printf 'Package: %s\nVersion: %s\nStatus: install ok installed\n' "$2" "$version" ;;
    compare-versions)
        case "$3" in "<=") [ "$2" != 99.0.0-r1 ] && [ "$2" != 2.94-r1 ] ;; ">=") [ "$2" = "$4" ] ;; *) exit 1 ;; esac ;;
    -f)
        [ "$OPKG_CONF_DIR" != /etc/opkg ] || exit 1
        grep -Fxq 'option check_signature' "$2" || exit 1
        if grep -Eq '^src' "$2"; then exit 1; fi
        shift 2
        case "$1" in
            --offline-root)
                root=$2; shift 2
                [ -f "$root/usr/lib/opkg/status" ] || exit 1
                [ -d "$root/var/lock" ] || { echo 'Missing isolated OPKG lock directory' >&2; exit 1; }
                case "$1:$2" in
                    status:kernel) grep -A1 '^Package: kernel$' "$root/usr/lib/opkg/status" ;;
                    status:dnsmasq) ! grep -Fxq 'Package: dnsmasq' "$root/usr/lib/opkg/status" ;;
                    --noaction:install) case "$3" in */dnsmasq_*) [ -z "${FAIL_RECOVERY_PLAN:-}" ] || exit 1 ;; *) [ -z "${FAIL_PLAN:-}" ] || exit 1 ;; esac ;;
                    *) exit 1 ;;
                esac ;;
            --noaction) [ -z "${FAIL_PLAN:-}" ] || exit 1 ;;
            remove) touch "$STATE.removed" ;;
            install)
                case "$2" in
                    */dnsmasq_*) rm -f "$STATE.removed" ;;
                    *)
                        [ -z "${FAIL_INSTALL:-}" ] || exit 1
                        touch "$STATE"
                        for archive do
                            case "$archive" in */zirgozar-xray_*.ipk)
                                mkdir -p "$(dirname "$XRAY")"; touch "$XRAY"; chmod +x "$XRAY" ;;
                            esac
                        done ;;
                esac ;;
            *) exit 1 ;;
        esac ;;
    *) exit 1 ;;
esac
'''


class OfflineIPK(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='zgz-ipk-test-')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.bundle = self.root / 'bundle'
        self.variant = self.bundle / 'variants' / f'24.10.6-x86-64-{ARCH}-{KERNEL}'
        self.project = self.variant / 'project'
        self.official = self.variant / 'openwrt/base'
        self.calls = self.root / 'calls'
        self.state = self.root / 'installed'
        self.private_xray = self.root / 'usr/libexec/zirgozar/offline-xray/xray'
        self.env = dict(os.environ, PATH=f'{self.root}/bin:' + os.environ['PATH'],
                        CALLS=str(self.calls), STATE=str(self.state),
                        MOCK_BIN=str(self.root / 'bin'), XRAY=str(self.private_xray))
        self.release = self.root / 'etc/openwrt_release'
        self.put(self.release, f"DISTRIB_RELEASE='24.10.6'\nDISTRIB_TARGET='x86/64'\nDISTRIB_ARCH='{ARCH}'\n")
        self.put(self.root / 'etc/zirgozar/version', VERSION + '\n')
        self.put(self.root / 'etc/config/dhcp', 'original DHCP\n')
        self.put(self.root / 'etc/dnsmasq.conf', 'original DNS\n')
        self.put(self.root / 'etc/init.d/dnsmasq', '#!/bin/sh\nexit 0\n', True)
        self.put(self.root / 'usr/libexec/zgz-router',
                 '#!/bin/sh\n[ "$1" = rebind ] || exit 1\nprintf "rebind checked\\n" >> "' +
                 str(self.root / 'etc/config/dhcp') + '"\n', True)
        self.put(self.root / 'usr/lib/opkg/status', f'Package: kernel\nVersion: {KERNEL}\nStatus: install ok installed\n\nPackage: dnsmasq\nVersion: 2.93-r1\nStatus: install ok installed\n')
        for path in ('usr/libexec/zirgozar/hev-socks5-tproxy', 'usr/libexec/zirgozar/zgz-amnezia', 'usr/bin/xray'):
            self.put(self.root / path, '#!/bin/sh\n', True)
        (self.root / 'rom/etc/opkg/keys').mkdir(parents=True)
        self.bundle.mkdir(parents=True, exist_ok=True)
        (self.root / 'tmp').mkdir()
        shutil.copyfile(ROOT / 'build/keys/zirgozar-usign.pub', self.bundle / 'zirgozar-usign.pub')
        self.put(self.root / 'bin/opkg', OPKG, True)
        self.put(self.root / 'bin/usign', '''#!/bin/sh
case "$1" in -F) echo 993e47c0a35d38ee ;; -V) for last do :; done; grep -Fxq valid "$last" ;; *) exit 1 ;; esac
''', True)
        self.put(self.root / 'bin/uname', '#!/bin/sh\nprintf \'%s\\n\' "${RUNNING_KERNEL:-6.6.127}"\n', True)
        self.put(self.root / 'bin/id', '#!/bin/sh\necho 0\n', True)
        self.put(self.root / 'bin/uci', '#!/bin/sh\nexit 1\n', True)
        self.put(self.root / 'bin/sstpc', '#!/bin/sh\necho "Zirgozar TLS policy: 1"\n', True)
        self.main = self.bundle / f'luci-app-zirgozar-{VERSION}.ipk'
        self.native = self.project / f'zirgozar-native_{VERSION}_{ARCH}.ipk'
        self.sstp = self.project / f'sstp-client_1.0.22-r3_{ARCH}.ipk'
        self.xray = self.project / f'zirgozar-xray_26.11.9-r1_{ARCH}.ipk'
        self.dependency = self.official / f'dnsmasq-full_2.93-r1_{ARCH}.ipk'
        self.index(self.project, [(self.main, 'zirgozar', VERSION, 'all'),
                                  (self.native, 'zirgozar-native', VERSION, ARCH),
                                  (self.sstp, 'sstp-client', '1.0.22-r3', ARCH),
                                  (self.xray, 'zirgozar-xray', '26.11.9-r1', ARCH)])
        self.index(self.official, [(self.dependency, 'dnsmasq-full', '2.93-r1', ARCH)])
        script = (ROOT / 'build/install-offline-ipk.sh').read_text()
        script = re.sub(r'/rom/etc/|(?<!/rom)/etc/|/usr/libexec/|/usr/bin/xray|/usr/local/bin/xray|(?<!plan-root)/usr/lib/opkg/status|/tmp/zgz-dnsmasq-rollback',
                        lambda match: str(self.root) + match[0], script)
        # BusyBox standalone shells can prefer built-in applets over PATH.
        # Override the two host identity commands only in the test fixture.
        script = ('id() { "$MOCK_BIN/id" "$@"; }\n'
                  'uname() { "$MOCK_BIN/uname" "$@"; }\n' + script)
        self.put(self.bundle / 'install.sh', script)
        self.put(self.bundle / 'install-key.sh', '#!/bin/sh\necho registered >> "$CALLS.key"\n')

    def put(self, path, text, executable=False):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        if executable:
            path.chmod(0o755)

    def index(self, directory, rows):
        records = []
        for path, name, version, arch in rows:
            self.put(path, f'{name} fixture\n')
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            records.append(f'Package: {name}\nVersion: {version}\nArchitecture: {arch}\nFilename: ./{path.name}\nSHA256sum: {digest}\n\n')
        (directory / 'Packages.gz').write_bytes(gzip.compress(''.join(records).encode()))
        self.put(directory / 'Packages.sig', 'valid\n')

    def execute(self, *args, ok=True, **env):
        self.calls.unlink(missing_ok=True)
        result = subprocess.run(['busybox', 'ash', str(self.bundle / 'install.sh'), *args],
                                env=dict(self.env, **env), text=True, capture_output=True, timeout=30)
        self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
        calls = [line.rstrip('\t').split('\t') for line in self.calls.read_text().splitlines()] if self.calls.exists() else []
        return [c for c in calls if c[0] == '-f' and 'install' in c]

    def test_plan_and_install(self):
        calls = self.execute('--plan')
        self.assertEqual(len(calls), 1)
        self.assertIn('--noaction', calls[0])
        self.assertIn(str(self.main), calls[0])
        self.assertIn(str(self.xray), calls[0])
        self.assertFalse(Path(str(self.calls) + '.key').exists())
        calls = self.execute()
        self.assertEqual(len(calls), 2)
        self.assertIn(str(self.native), calls[1])
        self.assertIn(str(self.dependency), calls[1])
        self.assertTrue(self.state.exists())

    def test_dependencies_only_and_xray_selection(self):
        system_xray = self.root / 'usr/bin/xray'
        self.put(system_xray, 'system executable\n', True)
        calls = self.execute('--plan')
        self.assertIn(str(self.xray), calls[0])
        calls = self.execute('--dependencies-only')
        self.assertIn(str(self.main), calls[0])
        self.assertNotIn(str(self.main), calls[1])
        self.assertIn(str(self.xray), calls[1])
        self.assertTrue(os.access(self.private_xray, os.X_OK))
        self.assertEqual(system_xray.read_text(), 'system executable\n')

    def test_reject_tampering(self):
        self.put(self.dependency, 'bad digest')
        self.assertFalse(self.execute(ok=False))
        self.put(self.dependency, 'dnsmasq-full fixture\n')
        self.put(self.project / 'Packages.sig', 'bad')
        self.assertFalse(self.execute(ok=False))
        self.assertFalse(self.state.exists())

    def test_signed_index_requires_unique_exact_filename(self):
        path = self.official / 'Packages.gz'
        original = gzip.decompress(path.read_bytes())
        # Valid signature fixture, but the selected filename is ambiguous.
        path.write_bytes(gzip.compress(original + original))
        self.assertFalse(self.execute(ok=False))
        self.assertFalse(self.state.exists())
        # A similarly named entry must not authenticate a local archive.
        path.write_bytes(gzip.compress(original.replace(self.dependency.name.encode(),
                                                        b'other-' + self.dependency.name.encode())))
        self.assertFalse(self.execute(ok=False))
        self.assertFalse(Path(str(self.calls) + '.key').exists())
        # Unrelated signed records do not affect selected archive matching.
        other = original.replace(self.dependency.name.encode(), b'other-' + self.dependency.name.encode())
        path.write_bytes(gzip.compress(other + original))
        self.assertTrue(self.execute('--plan'))

    def test_reject_missing_abi_rollback_and_downgrade(self):
        self.assertFalse(self.execute(ok=False, DOWNGRADE='1'))
        self.assertFalse(self.execute(ok=False, STOCK='1'))
        self.release.write_text(self.release.read_text().replace('24.10.6', '24.10.5'))
        self.assertFalse(self.execute(ok=False))

    def test_stock_dns_replacement_and_rollback(self):
        rollback = self.official / f'dnsmasq_2.93-r1_{ARCH}.ipk'
        self.index(self.official, [(self.dependency, 'dnsmasq-full', '2.93-r1', ARCH),
                                  (rollback, 'dnsmasq', '2.93-r1', ARCH)])
        calls = self.execute('--plan', STOCK='1')
        self.assertEqual(len(calls), 2)
        self.assertIn('--offline-root', calls[0])
        self.assertIn(str(rollback), calls[0])
        self.assertNotIn(str(rollback), calls[1])
        self.assertFalse(Path(str(self.state) + '.removed').exists())
        self.execute(STOCK='1', FAIL_INSTALL='1', ok=False)
        self.assertFalse(Path(str(self.state) + '.removed').exists())
        self.assertEqual((self.root / 'etc/config/dhcp').read_text(), 'original DHCP\n')
        self.execute(STOCK='1')
        self.assertTrue(Path(str(self.state) + '.removed').exists())
        self.assertEqual((self.root / 'etc/dnsmasq.conf').read_text(), 'original DNS\n')
        self.assertEqual((self.root / 'etc/config/dhcp').read_text(), 'original DHCP\nrebind checked\n')

    def test_dependency_only_preserves_stock_dhcp_without_rebind(self):
        rollback = self.official / f'dnsmasq_2.93-r1_{ARCH}.ipk'
        self.index(self.official, [(self.dependency, 'dnsmasq-full', '2.93-r1', ARCH),
                                  (rollback, 'dnsmasq', '2.93-r1', ARCH)])
        self.execute('--dependencies-only', STOCK='1')
        self.assertEqual((self.root / 'etc/config/dhcp').read_text(), 'original DHCP\n')

    def test_newer_recovery_and_preflight(self):
        rollback = self.official / f'dnsmasq_2.93-r1_{ARCH}.ipk'
        self.index(self.official, [(self.dependency, 'dnsmasq-full', '2.93-r1', ARCH),
                                  (rollback, 'dnsmasq', '2.93-r1', ARCH)])
        calls = self.execute('--plan', STOCK='1', STOCK_VERSION='2.90-r1')
        self.assertEqual(len(calls), 2)
        self.assertIn(str(rollback), calls[0])
        self.assertNotIn(str(rollback), calls[1])
        self.assertFalse(self.execute(ok=False, STOCK='1', STOCK_VERSION='2.94-r1'))
        calls = self.execute(ok=False, STOCK='1', STOCK_VERSION='2.90-r1', FAIL_RECOVERY_PLAN='1')
        self.assertEqual(len(calls), 1)
        self.assertIn(str(rollback), calls[0])
        self.assertFalse(Path(str(self.state) + '.removed').exists())
        self.assertFalse(Path(str(self.calls) + '.key').exists())
        self.index(self.official, [(self.dependency, 'dnsmasq-full', '2.93-r1', ARCH),
                                  (rollback, 'dnsmasq', '2.92-r1', ARCH)])
        self.assertFalse(self.execute(ok=False, STOCK='1', STOCK_VERSION='2.90-r1'))

    def test_reject_running_kernel_mismatch(self):
        self.assertFalse(self.execute(ok=False, RUNNING_KERNEL='6.6.126'))
        self.assertFalse(self.state.exists())
        self.assertFalse(Path(str(self.calls) + '.key').exists())

    def test_failed_plan_does_not_install(self):
        calls = self.execute(ok=False, FAIL_PLAN='1')
        self.assertEqual(len(calls), 1)
        self.assertIn('--noaction', calls[0])
        self.assertFalse(self.state.exists())
        self.assertFalse(Path(str(self.calls) + '.key').exists())


if __name__ == '__main__':
    unittest.main()
