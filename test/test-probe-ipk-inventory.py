#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import runpy
from pathlib import Path
import unittest

MODULE = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'build/probe-ipk-inventory.py'))


class Inventory(unittest.TestCase):
    def test_artifacts(self):
        digest = '0' * 64
        files = ['openwrt-24.10.6-x86-64-rootfs.tar.gz', 'openwrt-imagebuilder-24.10.6-x86-64.Linux-x86_64.tar.zst', 'not-an-image']
        text = '\n'.join(digest + ' *' + name for name in files)
        result = MODULE['artifacts'](text, 'x86/64')
        self.assertEqual(result['rootfs'], dict(filename=files[0], sha256=digest))
        self.assertEqual(result['imagebuilder']['filename'], files[1])
        self.assertEqual(MODULE['artifacts'](text, 'ipq40xx/chromium'), {})
        with self.assertRaises(ValueError):
            MODULE['artifacts'](text + '\n' + digest + ' *' + files[0], 'x86/64')

    def test_kernel(self):
        version = '6.6.127~' + 'a'*32 + '-r1'
        text = f'Package: kernel\nVersion: {version}\nArchitecture: x86_64\n'
        self.assertEqual(MODULE['kernel_version'](text, 'x86_64'), version)
        for invalid in ('', text+'\n'+text, text.replace('x86_64','mips_24kc'), text.replace(version, '6.6.127')):
            with self.assertRaises(ValueError):
                MODULE['kernel_version'](invalid, 'x86_64')


    def test_signed_profile_kernel(self):
        data = {'linux_kernel': {'version': '6.6.127', 'release': '1', 'vermagic': 'a'*32}}
        version = '6.6.127~' + 'a'*32 + '-r1'
        self.assertEqual(MODULE['profile_kernel'](data), version)
        self.assertEqual(MODULE['kernel_directory'](version), '6.6.127-1-' + 'a'*32)
        for invalid in ({}, {'linux_kernel': {'version': '6.6.127', 'release': '1', 'vermagic': '../bad'}}):
            with self.assertRaises(ValueError):
                MODULE['profile_kernel'](invalid)

    def test_signed_kmod_identity(self):
        version = '6.6.127~' + 'a'*32 + '-r1'
        first = f'Package: kmod-tun\nArchitecture: x86_64\nDepends: kernel (= {version}), libc\n'
        second = first.replace('kmod-tun', 'kmod-wireguard')
        self.assertEqual(MODULE['kmod_identity'](first+'\n'+second, 'x86_64'), version)
        for invalid in ('', first.replace('x86_64','all'), first.replace('kernel (= ', 'kernel (>= '), first+'\n'+second.replace('a'*32,'b'*32)):
            with self.assertRaises(ValueError):
                MODULE['kmod_identity'](invalid, 'x86_64')


    def test_signed_transitive_kmod_identity(self):
        version = '6.6.127~' + 'a'*32 + '-r1'
        direct = f'Package: kmod-tun\nArchitecture: x86_64\nDepends: kernel (= {version})\n'
        meta = 'Package: kmod-meta\nArchitecture: x86_64\nDepends: kmod-tun\n'
        self.assertEqual(MODULE['kmod_identity'](direct+'\n'+meta, 'x86_64'), version)
        for invalid in (meta, direct+'\n'+meta.replace('kmod-tun','kmod-absent'), direct+'\n'+meta.replace('kmod-tun','kmod-tun | kmod-other')):
            with self.assertRaises(ValueError):
                MODULE['kmod_identity'](invalid, 'x86_64')

    def test_signed_stock_manifest_kernel(self):
        version = '6.6.127~' + 'a'*32 + '-r1'
        content = 'libc - 1.2.5-r4\nkernel - ' + version + '\n'
        self.assertEqual(MODULE['stock_manifest_kernel'](content), version)
        for invalid in ('libc - 1.2.5-r4', content+content, content.replace(version, '6.6.127')):
            with self.assertRaises(ValueError):
                MODULE['stock_manifest_kernel'](invalid)

    def test_dotted_kernel_directory_discovery(self):
        good = '6.6.127-1-' + 'a'*32
        other = '6.6.127-1-' + 'b'*32
        html = (f'<a href="{good}/">kernel</a><a href="{good}/">duplicate</a>'
                f'<a href="../{other}/">parent</a><a href="{other}/?x=1">query</a>'
                '<a href="packages/">packages</a><a href="../">parent</a>')
        self.assertEqual(MODULE['kmod_directories'](html), [good])
        self.assertEqual(MODULE['kmod_directories'](html+f'<a href="{other}/">second</a>'), [good, other])
        self.assertEqual(MODULE['kmod_directories']('<a href="packages/">packages</a>'), [])

    def test_signed_index_arch(self):
        one = 'Package: libc\nArchitecture: x86_64\n'
        self.assertEqual(MODULE['signed_index_arch'](one+'\nPackage: data\nArchitecture: all\n'), 'x86_64')
        for invalid in ('', one+'\n'+one.replace('x86_64','mips_24kc'), 'Package: broken\n'):
            with self.assertRaises(ValueError):
                MODULE['signed_index_arch'](invalid)

    def test_stock_manifest_artifact(self):
        name = 'openwrt-24.10.6-ipq40xx-chromium.manifest'
        checksum = 'a'*64
        result = MODULE['artifacts'](checksum+' *'+name, 'ipq40xx/chromium')
        self.assertEqual(result['package_manifest'], {'filename': name, 'sha256': checksum})


class AuthenticatedDiscovery(unittest.TestCase):
    """Exercise discovery and report generation with isolated signed-index fixtures.

    Transport and external signature verification are mocked; checksums, index
    parsing, ABI reconciliation, target selection and failure reporting are real.
    """
    def setUp(self):
        import contextlib
        import gzip
        import hashlib
        import json
        import tempfile
        from unittest.mock import patch
        from types import SimpleNamespace
        self.stack = contextlib.ExitStack()
        self.addCleanup(self.stack.close)
        self.work = Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.globals = MODULE['inspect'].__globals__
        self.base = MODULE['BASE']
        self.kernel = '6.6.127~' + 'a'*32 + '-r1'
        self.assets = {}
        self.calls = []
        self.verify_calls = []
        self.signatures = []
        self.gzip, self.hashlib, self.json = gzip, hashlib, json
        def fetch(url, dest):
            self.calls.append(url)
            if url not in self.assets:
                raise OSError('fixture asset missing: ' + url)
            dest.write_bytes(self.assets[url])
        def verify(manifest, signature):
            self.verify_calls.append(manifest.read_bytes())
            if signature.read_bytes() != b'fixture-manifest-signature':
                raise ValueError('manifest signature rejected')
        def usign(args, **kwargs):
            self.assertEqual(args[1:4], ['-V', '-P', str(self.work)])
            plain = Path(args[args.index('-m')+1]).read_bytes()
            sig = Path(args[args.index('-x')+1]).read_bytes()
            self.signatures.append(plain)
            return SimpleNamespace(returncode=int(sig != b'fixture-index-signature'), stderr='fixture signature rejected')
        self.stack.enter_context(patch.dict(self.globals, FETCH=fetch, VERIFY=verify))
        self.stack.enter_context(patch.object(self.globals['subprocess'], 'run', side_effect=usign))

    def index(self, url, text):
        self.assets[url+'/Packages.gz'] = self.gzip.compress(text.encode())
        self.assets[url+'/Packages.sig'] = b'fixture-index-signature'

    def target(self, target='x86/64', arch='x86_64', method='profile'):
        url = self.base + target
        files = {}
        if method != 'directory':
            profile = dict(target=target, version_number='24.10.6', arch_packages=arch)
            if method == 'profile':
                profile['linux_kernel'] = dict(version='6.6.127', release='1', vermagic='a'*32)
            files['profiles.json'] = self.json.dumps(profile).encode()
        else:
            name = 'openwrt-sdk-24.10.6-' + target.replace('/', '-') + '_gcc-13.3.0_musl.Linux-x86_64.tar.zst'
            files[name] = b'fixture SDK (not downloaded)'
        if method == 'manifest':
            files['openwrt-24.10.6-'+target.replace('/','-')+'.manifest'] = ('kernel - '+self.kernel+'\n').encode()
        for name, data in files.items():
            self.assets[url+'/'+name] = data
        self.assets[url+'/sha256sums'] = ''.join(self.hashlib.sha256(data).hexdigest()+' *'+name+'\n' for name,data in files.items()).encode()
        self.assets[url+'/sha256sums.asc'] = b'fixture-manifest-signature'
        core = f'Package: libc\nArchitecture: {arch}\nVersion: 1.2.5-r4\n'
        if method == 'core':
            core += f'\nPackage: kernel\nArchitecture: {arch}\nVersion: {self.kernel}\n'
        self.index(url+'/packages', core)
        directory = MODULE['kernel_directory'](self.kernel)
        self.assets[url+'/kmods/'] = f'<a href="{directory}/">kernel</a>'.encode()
        kmods = f'Package: kmod-tun\nArchitecture: {arch}\nDepends: kernel (= {self.kernel})\n'
        self.index(url+'/kmods/'+directory, kmods)
        return url

    def inspect(self, target, arch):
        return MODULE['inspect'](target, {arch}, self.work/'usign', self.work)

    def test_profile_core_manifest_and_directory(self):
        for method, target, arch in (('profile','x86/64','x86_64'), ('core','x86/generic','i386_pentium4'),
                                      ('manifest','ipq40xx/chromium','arm_cortex-a7_neon-vfpv4'),
                                      ('directory','malta/be64','mips64_mips64r2')):
            with self.subTest(method=method):
                url = self.target(target, arch, method)
                result = self.inspect(target, arch)
                self.assertEqual((result['status'],result['arch'],result['kernel']), ('authenticated-metadata',arch,self.kernel))
                self.assertEqual(result['core_index_sha256'], self.hashlib.sha256(self.gzip.decompress(self.assets[url+'/packages/Packages.gz'])).hexdigest())
                self.assertEqual(result['kmods_index_sha256'], self.hashlib.sha256(self.gzip.decompress(self.assets[url+'/kmods/'+MODULE['kernel_directory'](self.kernel)+'/Packages.gz'])).hexdigest())
                self.assertEqual(len(self.signatures),2)
                self.signatures.clear()
        self.assertEqual(len(self.verify_calls),4)

    def test_reject_bad_evidence(self):
        url = self.target()
        self.assets[url+'/sha256sums.asc'] = b'bad'
        with self.assertRaisesRegex(ValueError,'manifest signature rejected'):
            self.inspect('x86/64','x86_64')
        self.assertFalse(self.signatures)
        url = self.target()
        self.assets[url+'/packages/Packages.sig'] = b'bad'
        with self.assertRaisesRegex(ValueError,'Index signature rejected'):
            self.inspect('x86/64','x86_64')
        url = self.target()
        self.index(url+'/kmods/'+MODULE['kernel_directory'](self.kernel), 'Package: kmod-tun\nArchitecture: x86_64\nDepends: kernel (= '+self.kernel.replace('a'*32,'b'*32)+')\n')
        with self.assertRaisesRegex(ValueError,'disagrees'):
            self.inspect('x86/64','x86_64')
        url = self.target('malta/be64','mips64el_mips64r2','directory')
        with self.assertRaisesRegex(ValueError,'Malta mapping'):
            self.inspect('malta/be64','mips64el_mips64r2')
        url = self.target('malta/be64','mips64_mips64r2','directory')
        self.assets[url+'/kmods/'] = b'<a href="../">parent</a>'
        with self.assertRaisesRegex(ValueError,'Expected one ABI-specific'):
            self.inspect('malta/be64','mips64_mips64r2')
        url = self.target(method='manifest')
        self.assets[url+'/openwrt-24.10.6-x86-64.manifest'] += b'tampered'
        with self.assertRaisesRegex(ValueError,'Stock manifest checksum mismatch'):
            self.inspect('x86/64','x86_64')

    def test_unsupported_architecture_not_successful(self):
        self.target('x86/64','powerpc_464fp')
        result = self.inspect('x86/64','x86_64')
        self.assertEqual(result['status'],'architecture-not-in-build-matrix')
        self.assertNotIn('kernel',result)
        self.assertFalse(self.signatures)

    def test_cli_discovery_and_failed_report(self):
        import sys
        from unittest.mock import patch
        self.target()
        self.assets[self.base] = b'<a href="x86/">x86</a>'
        self.assets[self.base+'x86/'] = b'<a href="64/">64</a><a href="generic/">generic</a>'
        output = self.work/'report.json'
        args = ['probe-ipk-inventory.py','--usign',str(self.work/'usign'),'--keys',str(self.work),'--output',str(output),'--jobs','1']
        with patch.object(sys,'argv',args):
            with self.assertRaises(SystemExit) as result:
                MODULE['main']()
        self.assertEqual(result.exception.code,1)
        report = self.json.loads(output.read_text())
        self.assertEqual(report['discovery'],'directory-listing')
        self.assertEqual([(r['target'],r['status']) for r in report['targets']], [('x86/64','authenticated-metadata'),('x86/generic','failed')])
        self.target('x86/generic','i386_pentium4','core')
        output2 = self.work/'retry.json'
        args[args.index('--output')+1] = str(output2)
        with patch.object(sys,'argv',args+['--previous',str(output)]):
            MODULE['main']()
        retry = self.json.loads(output2.read_text())
        self.assertEqual(retry['discovery'],'prior-listing')
        self.assertTrue(all(r['status']=='authenticated-metadata' for r in retry['targets']))
        args[args.index('--output')+1] = str(self.work/'invalid.json')
        with patch.object(sys,'argv',args+['--target','../bad']):
            with self.assertRaises(SystemExit) as result:
                MODULE['main']()
        self.assertEqual(result.exception.code,2)

if __name__ == '__main__':
    unittest.main()
