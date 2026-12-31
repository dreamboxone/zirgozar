#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise offline Xray packaging with controlled download and APK fixtures."""
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'build/build-offline-xray.sh'


class OfflineXray(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.bin = self.work / 'bin'
        self.bin.mkdir()
        self.archive = self.work / 'fixture.zip'
        self.checksum = self.work / 'fixture.dgst'
        self.calls = self.work / 'calls'
        self.key = self.work / 'key.pem'
        self.key.write_text('fixture')
        self.output = self.work / 'output'
        self.fixture()
        self.write_tool('curl', '''#!/bin/sh
set -eu
while [ "$1" != -o ]; do shift; done
out=$2; url=$3
printf '%s\\n' "$url" >> "$CALLS"
case "$url" in *.dgst) cp "$FIXTURE_DIGEST" "$out" ;; *) cp "$FIXTURE_ARCHIVE" "$out" ;; esac
''')
        self.write_tool('go', '''#!/bin/sh
set -eu
printf 'fixture: go1.26\\n\\tbuild\\tGOOS=linux\\n\\tbuild\\tCGO_ENABLED=0\\n\\tbuild\\tGOARCH=%s\\n' "$TEST_GOARCH"
printf '\\tbuild\\tGOARM=%s\\n\\tbuild\\tGOMIPS=%s\\n' "$TEST_GOARM" "$TEST_GOMIPS"
''')
        self.write_tool('openssl', '''#!/bin/sh
set -eu
while [ "$1" != -out ]; do shift; done
printf 'public key fixture\\n' > "$2"
''')
        self.write_tool('chown', '#!/bin/sh\nexit 0\n')
        self.write_tool('apk', '''#!/bin/sh
set -eu
case "$1" in
 mkpkg)
    while [ "$1" != --output ]; do shift; done
    printf 'signed package fixture\\n' > "$2" ;;
 --keys-dir)
    [ "$3" = verify ] && [ -s "$4" ] && [ "${FAIL_VERIFY:-0}" != 1 ] ;;
 *) exit 1 ;;
esac
''')
        self.env = dict(os.environ, PATH=str(self.bin) + ':' + os.environ['PATH'],
                        CALLS=str(self.calls), FIXTURE_ARCHIVE=str(self.archive),
                        FIXTURE_DIGEST=str(self.checksum), TEST_GOARCH='amd64',
                        TEST_GOARM='7', TEST_GOMIPS='softfloat', SOURCE_DATE_EPOCH='0')

    def write_tool(self, name, content):
        path = self.bin / name
        path.write_text(content)
        path.chmod(0o755)

    def fixture(self, omit=None, duplicate=False):
        with zipfile.ZipFile(self.archive, 'w') as archive:
            for name in ('xray', 'xray_softfloat', 'geoip.dat', 'geosite.dat', 'LICENSE', 'README.md', '../outside'):
                if name != omit:
                    archive.writestr(name, name.encode())
            if duplicate:
                archive.writestr('xray', b'duplicate')
        self.checksum.write_text('SHA2-256= ' + hashlib.sha256(self.archive.read_bytes()).hexdigest() + '\n')

    def execute(self, arch='x86_64', tag='v26.11.9', ok=True, **env):
        result = subprocess.run(['sh', str(SCRIPT), arch, tag, str(self.bin / 'apk'),
                                 str(self.key), str(self.output)], env=dict(self.env, **env),
                                text=True, capture_output=True, timeout=30)
        self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
        if not ok:
            self.assertFalse(self.output.exists())
        return result

    def inspect_ipk(self, arch, binary='xray'):
        name = f'zirgozar-xray_26.11.9-r1_{arch}.ipk'
        self.assertEqual({p.name for p in self.output.iterdir()}, {name, 'zirgozar-xray-26.11.9-r1.apk'})
        with tarfile.open(self.output / name) as package:
            with tarfile.open(fileobj=io.BytesIO(package.extractfile('./control.tar.gz').read())) as control:
                text = control.extractfile('./control').read().decode()
                self.assertIn(f'Architecture: {arch}\n', text)
                self.assertIn('Package: zirgozar-xray\n', text)
                self.assertIn('Version: 26.11.9-r1\n', text)
            with tarfile.open(fileobj=io.BytesIO(package.extractfile('./data.tar.gz').read())) as data:
                member = './usr/libexec/zirgozar/offline-xray/xray'
                self.assertEqual(data.extractfile(member).read(), binary.encode())
                self.assertEqual(data.getmember(member).mode, 0o755)
                for name in ('geoip.dat', 'geosite.dat', 'LICENSE', 'README.md', 'SOURCE'):
                    self.assertGreater(data.getmember('./usr/share/zirgozar/xray/' + name).size, 0)
        self.assertFalse((self.work / 'outside').exists())

    def test_build_both_formats(self):
        self.execute()
        self.inspect_ipk('x86_64')
        self.assertEqual(self.calls.read_text().splitlines(), [
            'https://github.com/XTLS/Xray-core/releases/download/v26.11.9/Xray-linux-64.zip.dgst',
            'https://github.com/XTLS/Xray-core/releases/download/v26.11.9/Xray-linux-64.zip'])

    def test_one_upstream_archive_can_build_multiple_architectures(self):
        upstream = self.work / 'upstream'
        tag = 'v26.11.9'
        subprocess.run(['sh', str(SCRIPT), '--fetch', 'arm64-v8a', tag, str(upstream)],
                       env=self.env, check=True, timeout=30)
        for arch in ('aarch64_generic', 'aarch64_cortex-a53'):
            self.output = self.work / arch
            self.execute(arch, TEST_GOARCH='arm64', ZGZ_XRAY_ARCHIVE_DIR=str(upstream))
            self.inspect_ipk(arch)
        self.assertEqual(len(self.calls.read_text().splitlines()), 2)
        (upstream / 'Xray-linux-arm64-v8a.zip').write_bytes(b'changed')
        self.output = self.work / 'invalid'
        self.execute('aarch64_generic', TEST_GOARCH='arm64', ZGZ_XRAY_ARCHIVE_DIR=str(upstream), ok=False)

    def test_all_architectures_have_explicit_mapping(self):
        # Exercise only URL and build-setting selection, without 30 copies of
        # the same fixture package. A deliberately bad digest stops before build.
        arches = json.loads((ROOT / 'build/ci-architectures.json').read_text())
        self.checksum.write_text('invalid\n')
        for arch in arches:
            with self.subTest(arch=arch):
                result = self.execute(arch, ok=False)
                self.assertIn('official SHA-256 digest', result.stderr)
        self.assertEqual(len(self.calls.read_text().splitlines()), 2 * len(arches))

    def test_mips_softfloat(self):
        self.execute('mipsel_24kc', TEST_GOARCH='mipsle')
        self.inspect_ipk('mipsel_24kc', 'xray_softfloat')

    def test_reject_wrong_build_settings(self):
        self.execute(TEST_GOARCH='arm64', ok=False)
        self.execute('mipsel_24kc', TEST_GOARCH='mipsle', TEST_GOMIPS='hardfloat', ok=False)
        self.execute('arm_cortex-a7_neon-vfpv4', TEST_GOARCH='arm', TEST_GOARM='5', ok=False)

    def test_reject_corrupt_or_missing_members(self):
        self.checksum.write_text('SHA2-256= ' + '0' * 64 + '\n')
        self.execute(ok=False)
        self.fixture(omit='geosite.dat')
        self.execute(ok=False)
        self.fixture(omit='xray_softfloat')
        self.execute('mipsel_24kc', TEST_GOARCH='mipsle', ok=False)
        self.fixture(duplicate=True)
        self.execute(ok=False)

    def test_bad_arguments_and_failed_signature(self):
        self.execute('unknown', ok=False)
        self.execute(tag='v26.11.9-beta', ok=False)
        self.execute(FAIL_VERIFY='1', ok=False)
        self.assertEqual(list(self.work.glob('.offline-xray.*')), [])


if __name__ == '__main__':
    unittest.main()
