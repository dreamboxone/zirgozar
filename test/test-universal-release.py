#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('universal_release', ROOT/'build/universal-release.py')
U=importlib.util.module_from_spec(spec);spec.loader.exec_module(U)
V='5.10.4-r2'
A='x86_64'


def plan():
    groups=[]
    for m,r,k in [('apk','25.12.7','6.12.122-1-'+'a'*32),('ipk','24.10.6','6.6.127~'+'b'*32+'-r1')]:
        row=dict(release=r,target='x86/64',arch=A,kernel=k)
        row['identity']=U.ZIP['identity'](row)
        rows=[row]
        if m=='apk':
            other=dict(row,target='x86/generic')
            other.pop('identity');other['identity']=U.ZIP['identity'](other);rows.append(other)
        groups.append(dict(manager=m,group=A,name=f'packages_{m}_{A}.zip',architectures=[A],existing_collector_variants=rows,unresolved_architectures=[]))
    return dict(ipk_full_inventory_verified=True,missing_sstp_inputs=[],packages=groups)


class Release(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name)
        self.plan=plan()

    def put(self,path,data=b'fixture'):
        path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data);return path

    def artifact(self,arch):
        p=self.root/'artifacts'/('zirgozar-packages-'+arch)
        for n in U.main_names(V):self.put(p/n,n.encode())
        for n in (f'zirgozar-native-{V}.apk',f'zirgozar-native_{V}_{arch}.ipk'):
            self.put(p/'dependencies'/arch/n)
        self.put(p/'zirgozar-build.pem',(ROOT/'build/keys/zirgozar.pem').read_bytes())
        return p

    def test_matrix_has_one_online_owner_per_firmware_arch(self):
        m=U.matrices(self.plan)
        self.assertEqual(len(m['variants']['include']),3)
        self.assertEqual(len(m['groups']['include']),2)
        self.assertEqual(len(m['online']['include']),2)
        self.assertEqual(sum(r['online_owner'] for r in m['variants']['include']),2)
        for m0 in ('apk','ipk'):
            rows=[r for r in m['variants']['include'] if r['manager']==m0]
            self.assertEqual(sum(r['online_owner'] for r in rows),1)
        with self.assertRaises(ValueError):U.selected_variant(self.plan,'ipk','missing')
        self.assertEqual(U.selected_variant(self.plan,'apk',self.plan['packages'][0]['existing_collector_variants'][0]['identity'])['arch'],A)

    def test_split_target_groups_share_one_online_repository(self):
        p = copy.deepcopy(self.plan)
        original = p['packages'][0]
        variant = original['existing_collector_variants'].pop()
        separate = dict(original, group=A+'_separate', name='packages_apk_'+A+'_separate.zip',
                        existing_collector_variants=[variant])
        p['packages'].append(separate)
        matrix = U.matrices(p)
        collections = [r for r in matrix['collections']['include'] if r['manager'] == 'apk']
        self.assertEqual(len(collections), 2)
        self.assertEqual(sum(r['online_owner'] for r in collections), 1)
        self.assertEqual(len(matrix['online']['include']), 2)
        self.assertEqual(sum(len(r['identities']) for r in collections), 2)

    def test_incomplete_plan_is_rejected(self):
        for k,v in [('ipk_full_inventory_verified',False),('missing_sstp_inputs',[{'arch':A}])]:
            with self.assertRaises(ValueError):U.matrices(dict(self.plan,**{k:v}))
        p=copy.deepcopy(self.plan)
        row=p['packages'][0]['existing_collector_variants'][0]
        p['packages'][0]['existing_collector_variants']=[]
        for i in range(256):
            v=dict(row,target=f'x86/test{i}');v.pop('identity');v['identity']=U.ZIP['identity'](v);p['packages'][0]['existing_collector_variants'].append(v)
        with self.assertRaisesRegex(ValueError,'sharding'):U.matrices(p)

    def test_main_identity_and_all_artifacts(self):
        a=self.artifact(A);b=self.artifact('aarch64_generic')
        out=self.root/'main'
        U.stage_main(a.parent,out,V,[A,'aarch64_generic'])
        self.assertEqual({p.name for p in out.iterdir()},U.main_names(V))
        for mode in ('different','key','missing-native','missing-arch'):
            with self.subTest(mode=mode):
                b=self.artifact('aarch64_generic')
                if mode=='different':self.put(b/f'luci-app-zirgozar-{V}.apk',b'changed')
                elif mode=='key':self.put(b/'zirgozar-build.pem',b'wrong')
                elif mode=='missing-native':(b/'dependencies/aarch64_generic'/f'zirgozar-native-{V}.apk').unlink()
                else:
                    with self.assertRaises(ValueError):U.stage_main(a.parent,self.root/'bad',V,[A])
                    continue
                with self.assertRaises(ValueError):U.stage_main(a.parent,self.root/'bad',V,[A,'aarch64_generic'])
                self.assertFalse((self.root/'bad').exists())
        with self.assertRaises(ValueError):U.main_names('../bad')

    def test_portable_assets_cover_every_requested_architecture(self):
        arches = [A, 'aarch64_generic']
        artifacts = self.root / 'artifacts'
        expected = set()
        for arch in arches:
            artifact = self.artifact(arch)
            for name in U.portable_names(V, arch):
                self.put(artifact / 'portable' / name)
                expected.add(name)
        out = self.root / 'portable'
        U.stage_portable(artifacts, out, V, arches)
        self.assertEqual({path.name for path in out.iterdir()}, expected)
        for name in U.main_names(V) | {g['name'] for g in self.plan['packages']}:
            self.put(out / name)
        for name in ('PORTABLE-SHA256SUMS', 'PORTABLE-SHA256SUMS.sig'):
            self.put(out / name)
        U.verify_release(self.plan, out, V, arches)
        (out / sorted(expected)[0]).unlink()
        with self.assertRaises(ValueError):
            U.verify_release(self.plan, out, V, arches)
        with self.assertRaises(ValueError):
            U.portable_names(V, '../bad')

    def test_architecture_zips_include_only_matching_application_and_trust_files(self):
        arches = [A, 'aarch64_generic']
        release = self.root / 'release'
        for arch in arches:
            for name in U.portable_names(V, arch):
                self.put(release / name, name.encode())
        for name in U.main_names(V) | {'PORTABLE-SHA256SUMS.sig'}:
            self.put(release / name)
        sums = release / 'PORTABLE-SHA256SUMS'
        def write_sums():
            sums.write_text(''.join(f'{U.digest(path)}  {path.name}\n'
                                    for path in sorted(release.glob('zirgozar-portable*'))))
        write_sums()
        bundles = self.root / 'bundles'
        U.stage_architecture_zips(release, bundles, V, arches)
        for archive in bundles.iterdir():
            archive.rename(release / archive.name)
        U.verify_portable_release(release, V, arches)
        self.assertEqual(len(list(release.glob('packages_*.zip'))), 4)
        package = release / sorted(U.portable_names(V, A))[0]
        package.write_bytes(b'changed after assembly')
        with self.assertRaisesRegex(ValueError, 'signed checksum list'):
            U.verify_portable_release(release, V, arches)
        write_sums()
        with self.assertRaisesRegex(ValueError, 'Bundled file differs'):
            U.verify_portable_release(release, V, arches)

    def test_verified_sstp_inputs_and_collectors(self):
        artifact=self.artifact(A);sstp=self.root/'sstp';sstp.mkdir()
        for r in U.matrices(self.plan)['online']['include']:
            m,release=r['manager'],r['release']
            name=f'sstp-client-1.0.22-r3.{release}.{A}.apk' if m=='apk' else f'sstp-client_1.0.22-r3_{release}_{A}.ipk'
            self.put(sstp/name)
        manifest=''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.name+'\n' for p in sorted(sstp.iterdir()))
        self.put(sstp/'SHA256SUMS',manifest.encode())
        pin={'manifest_sha256':hashlib.sha256(manifest.encode()).hexdigest()}
        p=Path(self.root/'pin');self.put(p,json.dumps(pin).encode())
        original=Path.read_text
        def read_text(path,*args,**kw):
            if path==ROOT/'build/sstp-release.json':return json.dumps(pin)
            return original(path,*args,**kw)
        xray=self.root/'xray'
        self.put(xray/'zirgozar-xray-26.12.22-r1.apk');self.put(xray/f'zirgozar-xray_26.12.22-r1_{A}.ipk')
        with patch.object(Path,'read_text',read_text),patch.object(U,'run') as run:
            for m,r,k in [('apk','25.12.7',0),('ipk','24.10.6',1)]:
                row=self.plan['packages'][k]['existing_collector_variants'][0]
                args=argparse.Namespace(manager=m,release=r,arch=A,version=V,artifact=artifact,sstp=sstp,
                   output=self.root/'online'/m,apk=self.root/'apk',apk_key=self.root/'apk.key',ipk_key=self.root/'usign.key',
                   usign=self.root/'usign',ipkg_index=self.root/'index',solver_root=self.root/'solver',xray=xray,xray_version='v26.12.22',identity=row['identity'])
                self.assertEqual(U.inputs_for(m,r,A,V,artifact,sstp)[2].parent,sstp)
                U.collect(args,self.plan);call=run.call_args.args
                self.assertIn(ROOT/'build'/f'collect-offline-{m}.py',call)
                self.assertIn('--kernel',call);self.assertIn(row['kernel'],call)
                if m=='ipk':self.assertIn(ROOT/'build/prepare-ipk-stock-state.py',run.call_args_list[-2].args)
                U.online(args,self.plan);call=run.call_args.args
                self.assertIn('--mode',call);self.assertIn('online',call);self.assertNotIn('--xray',call)
                args.arch='missing'
                with self.assertRaises(ValueError):U.online(args,self.plan)
                args.arch=A;args.xray_version='bad'
                with self.assertRaises(ValueError):U.collect(args,self.plan)
            for m,r,a in [('bad','24.10.6',A),('apk','24.10.6',A),('apk','25.12.7','../bad')]:
                with self.assertRaises(ValueError):U.inputs_for(m,r,a,V,artifact,sstp)
            self.put(sstp/f'sstp-client-1.0.22-r3.25.12.7.{A}.apk',b'tampered')
            with self.assertRaisesRegex(ValueError,'reviewed manifest'):U.inputs_for('apk','25.12.7',A,V,artifact,sstp)

    def test_group_zip_and_exact_public_inventory(self):
        main=self.root/'main';out=self.root/'release'
        for name in U.main_names(V):self.put(main/name)
        for g in self.plan['packages']:
            m=g['manager'];variants=self.root/m
            for row in g['existing_collector_variants']:
                path=variants/row['identity'];project=path/'project';official=path/'openwrt/base'
                index=['packages.adb'] if m=='apk' else ['Packages.gz','Packages.sig']
                for name in index:self.put(project/name);self.put(official/name)
                for name,v in [('zirgozar-native',V),('sstp-client','1.0.22-r3'),('zirgozar-xray','26.12.22-r1')]:
                    self.put(project/(f'{name}-{v}.apk' if m=='apk' else f'{name}_{v}_{A}.ipk'))
                self.put(official/f'libc-1-r1.{m}')
            U.group_zip(self.plan,m,A,variants,main,out,V)
            with zipfile.ZipFile(out/g['name']) as z:
                self.assertIsNone(z.testzip());self.assertIn(f'luci-app-zirgozar-{V}.{m}',z.namelist())
                self.assertEqual(len([n for n in z.namelist() if n.endswith('/project/'+index[0])]),len(g['existing_collector_variants']))
            with self.assertRaises(ValueError):U.group_zip(self.plan,m,A,variants,main,out,V)
            with self.assertRaises(ValueError):U.group_zip(self.plan,m,'bad',variants,main,out,V)
            (variants/'extra').mkdir()
            with self.assertRaises(ValueError):U.group_zip(self.plan,m,A,variants,main,self.root/'bad',V)
        for n in U.main_names(V):self.put(out/n)
        U.verify_release(self.plan,out,V)
        self.put(out/'SHA256SUMS')
        with self.assertRaises(ValueError):U.verify_release(self.plan,out,V)

    def test_stage_online_site_preserves_families_and_rejects_cores(self):
        artifacts=self.root/'repositories'
        for row in U.matrices(self.plan)['online']['include']:
            m,r,a=(row[k] for k in ('manager','release','arch'))
            directory=artifacts/f'universal-online-{r}-{a}'
            names=([f'zirgozar-{V}.apk',f'zirgozar-native-{V}.apk','sstp-client-1.0.22-r3.apk','packages.adb'] if m=='apk' else
                [f'zirgozar_{V}_all.ipk',f'zirgozar-native_{V}_{a}.ipk',f'sstp-client_1.0.22-r3_{a}.ipk','Packages','Packages.gz','Packages.sig'])
            for name in names:self.put(directory/name)
        out=self.root/'site'
        U.stage_feed(self.plan,artifacts,out,V)
        for family,release in [('24.10','24.10.6'),('25.12','25.12.7')]:
            self.assertEqual({p.name for p in (out/f'openwrt-{family}'/A).iterdir()}, {p.name for p in (out/f'openwrt-{release}'/A).iterdir()})
        self.assertEqual((out/'release-tag.txt').read_text(),'v'+V+'\n')
        with self.assertRaises(ValueError):U.stage_feed(self.plan,artifacts,out,V)
        self.put(artifacts/f'universal-online-25.12.7-{A}'/'zirgozar-xray.apk')
        with self.assertRaisesRegex(ValueError,'Unexpected signed'):U.stage_feed(self.plan,artifacts,self.root/'bad',V)
        (artifacts/f'universal-online-25.12.7-{A}'/'zirgozar-xray.apk').unlink()
        (artifacts/'extra').mkdir()
        with self.assertRaises(ValueError):U.stage_feed(self.plan,artifacts,self.root/'bad',V)

    def test_cli_dispatch(self):
        import sys
        common=['--version',V,'--manager','apk','--artifact','native','--sstp','sstp','--output','out','--apk','apk','--apk-key','apk.key','--ipk-key','ipk.key','--usign','usign','--ipkg-index','index']
        cases=[('plan',[], 'matrices'),('stage-main',['--artifacts','inputs','--output','out','--version',V],'stage_main'),
            ('stage-portable',['--artifacts','inputs','--output','out','--version',V],'stage_portable'),
            ('collect',common+['--identity','fixture','--xray','xray','--xray-version','v26.12.22','--solver-root','solver'],'collect'),
            ('online',common+['--release','25.12.7','--arch',A],'online'),
            ('zip',['--manager','apk','--group',A,'--version',V,'--variants','variants','--main','main','--output','out'],'group_zip'),
            ('stage-feed',['--artifacts','inputs','--output','site','--version',V],'stage_feed'),
            ('verify',['--directory','release','--version',V],'verify_release')]
        for name,args,fn in cases:
            with self.subTest(name=name),patch.dict(U.PLAN,{'plan':lambda:self.plan}),patch.object(U,fn,return_value={}) as call,patch.object(sys,'argv',['universal-release.py',name,*args]):
                U.cli();call.assert_called_once()


if __name__=='__main__':unittest.main()
