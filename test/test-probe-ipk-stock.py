#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import runpy
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

MOD = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'build/probe-ipk-stock.py'))
KERNEL = '6.6.127~' + 'a'*32 + '-r1'
MANIFEST = f'kernel - {KERNEL}\nlibc - 1.2.5-r4\ndnsmasq - 2.90-r4\n'

class Stock(unittest.TestCase):
    def test_manifest(self):
        self.assertEqual(MOD['parse_manifest'](MANIFEST,KERNEL)['dnsmasq'], '2.90-r4')
        for bad in (MANIFEST+'libc - 2-r1\n', MANIFEST.replace(KERNEL, '6.6.127'), MANIFEST.replace('libc - 1.2.5-r4\n',''), MANIFEST+'dnsmasq-full - 2.90-r4\n', MANIFEST+'bad line\n'):
            with self.assertRaises(ValueError):
                MOD['parse_manifest'](bad,KERNEL)

    def test_root_comparison(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            status = root / 'usr/lib/opkg/status'
            status.parent.mkdir(parents=True)
            packages = MOD['parse_manifest'](MANIFEST, KERNEL)
            status.write_text(''.join(f'Package: {n}\nVersion: {v}\nStatus: install ok installed\n\n' for n,v in packages.items()))
            self.assertEqual(MOD['compare_root']({'packages': packages},root),(3,3))
            status.write_text(status.read_text().replace('2.90-r4','2.93-r1'))
            with self.assertRaises(ValueError):
                MOD['compare_root']({'packages': packages},root)

    def test_authenticated_manifest(self):
        import hashlib
        data = MANIFEST.encode()
        checksum = hashlib.sha256(data).hexdigest()
        name = 'openwrt-24.10.6-ipq40xx-chromium.manifest'
        row = dict(release='24.10.6', target='ipq40xx/chromium', arch='arm_cortex-a7_neon-vfpv4', kernel=KERNEL, status='authenticated-metadata')
        def fetch(url, dest):
            dest.write_bytes((checksum+' *'+name+'\n').encode() if url.endswith('/sha256sums') else b'signature' if url.endswith('.asc') else data)
        probe = MOD['inspect'].__globals__['PROBE']
        with patch.dict(probe, FETCH=fetch, VERIFY=lambda *a: None):
            self.assertEqual(MOD['inspect'](row)['packages']['kernel'], KERNEL)
            data = b'tampered'
            with self.assertRaisesRegex(ValueError,'checksum mismatch'):
                MOD['inspect'](row)
        with patch.dict(probe, FETCH=fetch, VERIFY=lambda *a: (_ for _ in ()).throw(ValueError('signature rejected'))):
            with self.assertRaisesRegex(ValueError, 'signature rejected'):
                MOD['inspect'](row)

    def test_signed_rootfs_fallback(self):
        import hashlib, io, tarfile
        data = MANIFEST.encode()
        status = ''.join(f'Package: {n}\nVersion: {v}\nStatus: install ok installed\n\n'
                         for n,v in MOD['parse_manifest'](MANIFEST,KERNEL).items()).encode()
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode='w:gz') as archive:
            member = tarfile.TarInfo('./usr/lib/opkg/status')
            member.size = len(status)
            archive.addfile(member, io.BytesIO(status))
        data = buffer.getvalue()
        name = 'openwrt-24.10.6-malta-be-rootfs.tar.gz'
        row = dict(release='24.10.6', target='malta/be', arch='mips_24kc', kernel=KERNEL, status='authenticated-metadata')
        def fetch(url, dest):
            dest.write_bytes((hashlib.sha256(data).hexdigest()+' *'+name+'\n').encode() if url.endswith('/sha256sums') else b'signature' if url.endswith('.asc') else data)
        probe = MOD['inspect'].__globals__['PROBE']
        with patch.dict(probe, FETCH=fetch, VERIFY=lambda *a: None):
            result = MOD['inspect'](row)
            self.assertEqual(result['stock_source'], 'rootfs')
            self.assertEqual(result['packages'], MOD['parse_manifest'](MANIFEST,KERNEL))
            self.assertEqual(result['manifest']['filename'],name)

    def test_profile_manifest_selection(self):
        import hashlib
        name = 'openwrt-24.10.6-realtek-rtl931x-device.manifest'
        data = MANIFEST.encode()
        row = dict(release='24.10.6', target='realtek/rtl931x', arch='mips_24kc', kernel=KERNEL, status='authenticated-metadata')
        def fetch(url, dest):
            dest.write_bytes((hashlib.sha256(data).hexdigest()+' *'+name+'\n').encode() if url.endswith('/sha256sums') else b'signature' if url.endswith('.asc') else data)
        with patch.dict(MOD['inspect'].__globals__['PROBE'], FETCH=fetch, VERIFY=lambda *a: None):
            self.assertEqual(MOD['inspect'](row)['manifest']['filename'],name)

if __name__ == '__main__':
    unittest.main()
