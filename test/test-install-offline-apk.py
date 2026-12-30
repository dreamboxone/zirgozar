#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise offline router control flow with disposable command fixtures."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
VERSION = '5.10.4-r2'
ARCH = 'x86_64'
KERNEL = '6.12.112-1-' + 'a' * 32

APK = r'''#!/bin/sh
printf '%s\t' "$@" >> "$CALLS"
printf '\n' >> "$CALLS"
cmd=; last=; simulate=0
for arg do
    case "$arg" in list|version|verify|adbdump|add|info) [ -n "$cmd" ] || cmd=$arg ;; --simulate) simulate=1 ;; esac
    last=$arg
done
case "$cmd" in
    list)
        case "$last" in
            kernel) printf 'kernel-6.12.112~aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-r1 installed\n' ;;
            zirgozar) [ -z "${DOWNGRADE:-}" ] || echo 'zirgozar-99.0.0-r1 installed' ;;
        esac ;;
    version) echo '>' ;;
    verify) [ "$(cat "$last")" != bad ] || exit 1 ;;
    adbdump)
        read -r name version arch < "$last" || :
        printf 'info:\n  name: %s\n  version: %s\n  arch: %s\n  depends: # 2 items\n    - libc\n    - zirgozar-native=5.10.4-r2\n  provides: # 1 item\n    - ignored\npaths:\n' "$name" "$version" "$arch" ;;
    add)
        if [ "$simulate" = 1 ]; then [ -z "${FAIL_PLAN:-}" ] || exit 1;
        else
            for arg do case "$arg" in */zirgozar-xray-*.apk) mkdir -p "$(dirname "$XRAY")"; touch "$XRAY"; chmod +x "$XRAY" ;; esac; done
        fi ;;
esac
exit 0
'''


class Offline(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='zgz-offline-test-')
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.bundle = self.root / 'bundle'
        self.variant = self.bundle / 'variants' / f'25.12.6-x86-64-{ARCH}-{KERNEL}'
        self.project = self.variant / 'project'
        self.calls = self.root / 'calls'
        self.private_xray = self.root / 'usr/libexec/zirgozar/offline-xray/xray'
        self.env = dict(os.environ, PATH=f'{self.root}/bin:' + os.environ['PATH'], CALLS=str(self.calls), XRAY=str(self.private_xray))
        self.put(self.root / 'etc/openwrt_release', f"DISTRIB_RELEASE='25.12.6'\nDISTRIB_TARGET='x86/64'\nDISTRIB_ARCH='{ARCH}'\n")
        self.put(self.root / 'etc/zirgozar/version', VERSION + '\n')
        for path in ('usr/libexec/zirgozar/hev-socks5-tproxy', 'usr/libexec/zirgozar/zgz-amnezia'):
            self.put(self.root / path, '#!/bin/sh\n', True)
        for dest, key in [(self.bundle / 'zirgozar.pem', 'zirgozar.pem'),
                          (self.root / 'rom/etc/apk/keys/openwrt-25.12.pem', 'openwrt-25.12.pem')]:
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / 'build/keys' / key, dest)
        self.put(self.root / 'bin/apk', APK, True)
        self.put(self.root / 'bin/uname', '#!/bin/sh\necho 6.12.112\n', True)
        self.put(self.root / 'bin/uci', '#!/bin/sh\nexit 1\n', True)
        self.put(self.root / 'bin/id', '#!/bin/sh\necho 0\n', True)
        self.put(self.root / 'bin/sstpc', '#!/bin/sh\necho "Zirgozar TLS policy: 1"\n', True)
        self.main = self.bundle / f'luci-app-zirgozar-{VERSION}.apk'
        self.put(self.main, f'zirgozar {VERSION} noarch')
        self.put(self.project / f'zirgozar-native-{VERSION}.apk', f'zirgozar-native {VERSION} {ARCH}')
        self.put(self.project / 'sstp-client-1.0.22-r3.apk', f'sstp-client 1.0.22-r3 {ARCH}')
        self.put(self.project / 'zirgozar-xray-26.11.9-r1.apk', f'zirgozar-xray 26.11.9-r1 {ARCH}')
        self.put(self.project / 'packages.adb', 'fixture')
        for feed in ['targets/x86/64/packages', f'targets/x86/64/kmods/{KERNEL}',
                     *[f'packages/{ARCH}/{x}' for x in ('base', 'luci', 'packages', 'routing', 'telephony', 'video')]]:
            self.put(self.variant / 'openwrt' / feed / 'packages.adb', 'fixture')
        # Only the disposable copy refers to fixture paths. No router files or
        # trust settings on the test host are changed.
        script = (ROOT / 'build/install-offline-apk.sh').read_text()
        import re
        script = re.sub(r'/rom/etc/|(?<!/rom)/etc/|/usr/libexec/|/usr/bin/xray|/usr/local/bin/xray',
                        lambda m: str(self.root) + m[0], script)
        self.put(self.bundle / 'install.sh', script)
        self.put(self.bundle / 'install-key.sh', '#!/bin/sh\necho key-registration >> "$CALLS.key"\n')

    def put(self, path, text, executable=False):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        if executable:
            path.chmod(0o755)

    def execute(self, *args, ok=True, **env):
        if self.calls.exists():
            self.calls.unlink()
        result = subprocess.run(['sh', str(self.bundle / 'install.sh'), *args],
                                env=dict(self.env, **env), text=True, capture_output=True, timeout=30)
        self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
        calls = [line.rstrip("\t").split("\t") for line in self.calls.read_text().splitlines()] if self.calls.exists() else []
        return result, [c for c in calls if 'add' in c]

    def test_plan_and_install(self):
        _, adds = self.execute('--plan')
        self.assertEqual(len(adds), 1)
        self.assertIn('--simulate', adds[0])
        self.assertFalse(Path(str(self.calls) + '.key').exists())
        for arg in ('--no-network', '--repositories-file', '/dev/null', str(self.main)):
            self.assertIn(arg, adds[0])
        self.assertTrue(any(x.endswith('/zirgozar-xray-26.11.9-r1.apk') for x in adds[0]))
        _, adds = self.execute()
        self.assertEqual(len(adds), 2)
        self.assertIn('--simulate', adds[0])
        self.assertNotIn('--simulate', adds[1])
        self.assertTrue(Path(str(self.calls) + '.key').exists())

    def test_dependencies_only_and_existing_xray(self):
        system_xray = self.root / 'usr/bin/xray'
        self.put(system_xray, 'system executable\n', True)
        _, adds = self.execute('--dependencies-only')
        for cmd in adds:
            self.assertIn('libc', cmd)
            self.assertNotIn('ignored', cmd)
            self.assertNotIn(str(self.main), cmd)
            self.assertTrue(any('zirgozar-xray' in x for x in cmd))
        self.assertTrue(os.access(self.private_xray, os.X_OK))
        self.assertEqual(system_xray.read_text(), 'system executable\n')

    def test_no_mutation_on_failure(self):
        _, adds = self.execute('--plan', FAIL_PLAN='1', ok=False)
        self.assertEqual(len(adds), 1)
        self.assertFalse(Path(str(self.calls) + '.key').exists())
        _, adds = self.execute(DOWNGRADE='1', ok=False)
        self.assertFalse(adds)
        self.put(self.main, f'zirgozar {VERSION} {ARCH}')
        _, adds = self.execute(ok=False)
        self.assertFalse(adds)
        self.put(self.main, 'bad')
        _, adds = self.execute(ok=False)
        self.assertFalse(adds)

    def test_compact_bundle_missing_package_stops_before_transaction(self):
        import runpy
        import zipfile
        B = runpy.run_path(str(ROOT / 'build/assemble-offline-zips.py'))
        dependency = self.variant / 'openwrt/targets/x86/64/kmods' / KERNEL / 'kmod-nf-conntrack-netlink-6.12.112-r1.apk'
        self.put(dependency, 'official package fixture')
        digest = B['package_digest'](dependency)
        archive = self.root / 'bundle.zip'
        B['write_zip'](archive, [(p.relative_to(self.bundle).as_posix(), p)
                                for p in self.bundle.rglob('*') if p.is_file()])
        shutil.rmtree(self.bundle)
        with zipfile.ZipFile(archive) as z:
            z.extractall(self.bundle)
        payload = self.bundle / 'package-pool' / digest
        content = payload.read_bytes()
        payload.unlink()
        result, adds = self.execute(ok=False)
        self.assertIn('Missing archive payload:', result.stderr)
        self.assertFalse(adds)
        self.assertFalse(Path(str(self.calls) + '.key').exists())
        payload.write_bytes(content)
        _, adds = self.execute('--plan')
        self.assertEqual(len(adds), 1)
        self.assertIn('--simulate', adds[0])
        variant = self.bundle / 'variants' / B['variant_key'](self.variant.name)
        self.assertEqual((variant / dependency.relative_to(self.variant)).read_bytes(), content)
        (variant / 'package-map.txt').unlink()
        _, adds = self.execute(ok=False)
        self.assertFalse(adds)

    def test_wrong_abi_and_key(self):
        self.put(self.root / 'etc/openwrt_release', "DISTRIB_RELEASE='25.12.7'\nDISTRIB_TARGET='x86/64'\nDISTRIB_ARCH='x86_64'\n")
        _, adds = self.execute(ok=False)
        self.assertFalse(adds)
        self.put(self.root / 'etc/openwrt_release', "DISTRIB_RELEASE='25.12.6'\nDISTRIB_TARGET='x86/64'\nDISTRIB_ARCH='x86_64'\n")
        self.put(self.bundle / 'zirgozar.pem', 'invalid')
        _, adds = self.execute(ok=False)
        self.assertFalse(adds)


if __name__ == '__main__':
    unittest.main()
