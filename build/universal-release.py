#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Orchestrate the universal release without changing the native trust model."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import runpy
import shutil
import subprocess
from urllib.request import Request, urlopen
import os
import sys
import tempfile
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
PLAN = runpy.run_path(str(HERE / 'offline-zip-plan.py'))
ZIP = runpy.run_path(str(HERE / 'assemble-offline-zips.py'))
STAGE = runpy.run_path(str(HERE / 'stage-package-feed.py'))


def version_check(version):
    if not re.fullmatch(r'\d+\.\d+\.\d+-r\d+', version):
        raise ValueError('Invalid release version')
    return version


def matrices(plan):
    groups = ZIP['inventory'](plan)
    rows = []
    for group in plan['packages']:
        for variant in group['existing_collector_variants']:
            rows.append(dict(variant, manager=group['manager'], group=group['group']))
    rows.sort(key=lambda r: (r['manager'], r['identity']))
    # GitHub Actions has a limit of 256 jobs per matrix.
    if not rows or len(rows) > 256:
        raise ValueError('Variant matrix requires explicit sharding')
    seen = set()
    for row in rows:
        key = (row['manager'], row['release'], row['arch'])
        row['online_owner'] = key not in seen
        seen.add(key)
    online = sorted(seen)
    collections = []
    for manager,release,arch in online:
        matching = [r for r in rows if (r['manager'],r['release'],r['arch']) == (manager,release,arch)]
        for group in sorted({r['group'] for r in matching}):
            members = [r for r in matching if r['group'] == group]
            collections.append(dict(manager=manager,release=release,arch=arch,group=group,
                                    identities=[r['identity'] for r in members],
                                    online_owner=any(r['online_owner'] for r in members)))
    return {'collections': {'include': collections}, 'variants': {'include': rows},
            'groups': {'include': [{'manager': m, 'group': n.removeprefix('packages_'+m+'_').removesuffix('.zip'), 'name': n} for m,n,_ in groups]},
            'online': {'include': [dict(manager=m, release=r, arch=a) for m,r,a in online]}}


def previous_run(repository, current):
    """Select a recent successful tagged build from the same release workflow."""
    url = f'https://api.github.com/repos/{repository}/actions/workflows/release.yml/runs'
    request = Request(url + '?event=push&status=success&per_page=50', headers={
        'Authorization': 'Bearer ' + os.environ['GH_TOKEN'],
        'Accept': 'application/vnd.github+json',
    })
    try:
        with urlopen(request, timeout=15) as response:
            runs = json.load(response)['workflow_runs']
    except (OSError, ValueError, KeyError) as error:
        print(f'Could not look up prior dependency artifacts: {error}', file=sys.stderr)
        return ''
    return next((str(run['id']) for run in runs
                 if str(run['id']) != current
                 and (run.get('head_repository') or {}).get('full_name') == repository
                 and re.fullmatch(r'v\d+\.\d+\.\d+-r\d+', run['head_branch'] or '')), '')


def digest(path):
    return STAGE['digest'](ZIP['checked_file'](path))


def main_names(version):
    return {f'luci-app-zirgozar-{version_check(version)}.{m}' for m in ('apk', 'ipk')}


def portable_names(version, arch):
    version_check(version)
    if not re.fullmatch(r'[a-z0-9_-]+', arch):
        raise ValueError('Invalid package architecture')
    return {f'zirgozar-portable-{version}.{arch}.apk',
            f'zirgozar-portable_{version}_{arch}.ipk'}


def stage_portable(artifacts, output, version, arches):
    output.mkdir()
    for arch in sorted(arches):
        directory = artifacts / f'zirgozar-packages-{arch}' / 'portable'
        for name in sorted(portable_names(version, arch)):
            shutil.copyfile(ZIP['checked_file'](directory / name), output / name)


def portable_bundles(directory, version, arches):
    for arch in sorted(arches):
        for package in sorted(portable_names(version, arch)):
            manager = package.rsplit('.', 1)[1]
            key = 'zirgozar.pem' if manager == 'apk' else 'zirgozar-usign.pub'
            files = {'install.sh': ROOT / 'install.sh', key: HERE / 'keys' / key,
                     package: directory / package}
            if manager == 'ipk':
                files.update({name: directory / name for name in
                              ('PORTABLE-SHA256SUMS', 'PORTABLE-SHA256SUMS.sig')})
            yield f'packages_{manager}_{arch}.zip', files


def stage_architecture_zips(portable, output, version, arches):
    output.mkdir()
    for name, files in portable_bundles(portable, version, arches):
        ZIP['write_zip'](output / name, [(member, ZIP['checked_file'](path))
                                         for member, path in files.items()])


def verify_portable_release(directory, version, arches):
    bundles = dict(portable_bundles(directory, version, arches))
    expected = main_names(version) | set(bundles) | {'PORTABLE-SHA256SUMS', 'PORTABLE-SHA256SUMS.sig'}
    packages = {name for arch in arches for name in portable_names(version, arch)}
    expected.update(packages)
    if {p.name for p in directory.iterdir()} != expected:
        raise ValueError('Public release must contain one ZIP and package for each architecture and package manager')
    for name in expected:
        ZIP['checked_file'](directory / name)
    sums = (directory / 'PORTABLE-SHA256SUMS').read_text(encoding='ascii').splitlines()
    wanted = {f'{digest(directory / name)}  {name}' for name in packages}
    if len(sums) != len(wanted) or set(sums) != wanted:
        raise ValueError('Architecture packages do not match the signed checksum list')
    for name, files in bundles.items():
        with ZipFile(directory / name) as archive:
            if sorted(archive.namelist()) != sorted(files):
                raise ValueError(f'Unexpected ZIP members: {name}')
            for member, path in files.items():
                with archive.open(member) as stream:
                    if hashlib.file_digest(stream, 'sha256').hexdigest() != digest(path):
                        raise ValueError(f'Bundled file differs from its release input: {name}/{member}')
    print(f'Validated {len(bundles)} architecture ZIPs and their matching release packages')


def stage_main(artifacts, output, version, arches):
    names = main_names(version)
    expected = {'zirgozar-packages-' + a for a in arches}
    if not expected or {p.name for p in artifacts.iterdir()} != expected:
        raise ValueError('Missing or unexpected architecture build artifact')
    reference = {}
    for arch in sorted(arches):
        directory = artifacts / ('zirgozar-packages-' + arch)
        for name in sorted(names):
            path = directory / name
            checksum = digest(path)
            if name in reference and reference[name][1] != checksum:
                raise ValueError(f'Universal main package differs on {arch}: {name}')
            reference[name] = (path, checksum)
        if digest(directory / 'zirgozar-build.pem') != digest(HERE / 'keys/zirgozar.pem'):
            raise ValueError('Unexpected main APK signing key')
        for name in (f'zirgozar-native-{version}.apk', f'zirgozar-native_{version}_{arch}.ipk'):
            digest(directory / 'dependencies' / arch / name)
    output.mkdir()
    for name,(path,_) in reference.items():
        shutil.copyfile(path, output / name)


def application_inputs(manager, arch, version, artifact):
    version_check(version)
    if not re.fullmatch(r'[a-z0-9_-]+', arch) or manager not in ('apk','ipk'):
        raise ValueError('Invalid native package identity')
    main = artifact / f'luci-app-zirgozar-{version}.{manager}'
    native = artifact / 'dependencies' / arch / (f'zirgozar-native-{version}.apk' if manager == 'apk' else f'zirgozar-native_{version}_{arch}.ipk')
    return ZIP['checked_file'](main), ZIP['checked_file'](native)


def inputs_for(manager, release, arch, version, artifact, sstp_dir):
    if (manager, release) not in {('apk','25.12.6'),('apk','25.12.7'),('ipk','24.10.6')}:
        raise ValueError('Unsupported firmware release')
    main, native = application_inputs(manager, arch, version, artifact)
    name = f'sstp-client-1.0.22-r3.{release}.{arch}.apk' if manager == 'apk' else f'sstp-client_1.0.22-r3_{release}_{arch}.ipk'
    sstp = sstp_dir / name
    manifest = sstp_dir / 'SHA256SUMS'
    pin = json.loads((HERE / 'sstp-release.json').read_text())
    if digest(manifest) != pin['manifest_sha256'] or STAGE['read_manifest'](manifest).get(name) != digest(sstp):
        raise ValueError('SSTP input does not match the reviewed manifest')
    return main, native, sstp


def selected_variant(plan, manager, identity):
    matches = [r for r in matrices(plan)['variants']['include'] if r['manager'] == manager and r['identity'] == identity]
    if len(matches) != 1:
        raise ValueError('Variant is not in the complete release plan')
    return matches[0]


def run(*args):
    subprocess.run([str(x) for x in args], check=True)


def collect(args, plan):
    row = selected_variant(plan, args.manager, args.identity)
    m,r,a,k,t = (row[x] for x in ('manager','release','arch','kernel','target'))
    main, native = application_inputs(m, a, args.version, args.artifact)
    if not re.fullmatch(r'v\d+\.\d+\.\d+', args.xray_version):
        raise ValueError('Expected exact Xray release')
    xray = args.xray / (f'zirgozar-xray-{args.xray_version.removeprefix("v")}-r1.apk' if m == 'apk' else f'zirgozar-xray_{args.xray_version.removeprefix("v")}-r1_{a}.ipk')
    ZIP['checked_file'](xray)
    cmd = ['python3', HERE / f'collect-offline-{m}.py', '--main',main,'--native',native,'--xray',xray,
           '--version',args.version,'--release',r,'--target',t,'--arch',a,'--kernel',k,'--output',args.output]
    if m == 'apk':
        cmd += ['--apk',args.apk,'--official-key',HERE/'keys/openwrt-25.12.pem','--public-key',HERE/'keys/zirgozar.pem','--key',args.apk_key]
        if getattr(args, 'previous', None):
            try:
                run(*cmd, '--previous', args.previous)
                return
            except subprocess.CalledProcessError:
                print('Retrying APK collection with fresh archives', flush=True)
        run(*cmd)
    else:
        with tempfile.TemporaryDirectory(prefix='zgz-target-state-') as tmp:
            state = Path(tmp)/'state'
            run('python3',HERE/'prepare-ipk-stock-state.py','--target',t,'--arch',a,'--kernel',k,'--usign',args.usign,
                '--keys',args.solver_root/'etc/opkg/keys','--output',state)
            cmd += ['--firmware-root',state,'--solver-root',args.solver_root,'--usign',args.usign,'--ipkg-index',args.ipkg_index,
                    '--key',args.ipk_key,'--public-key',HERE/'keys/zirgozar-usign.pub']
            if getattr(args, 'cache', None):
                cmd += ['--cache', args.cache]
            run(*cmd)


def online(args, plan):
    m,r,a = args.manager,args.release,args.arch
    if dict(manager=m,release=r,arch=a) not in matrices(plan)['online']['include']:
        raise ValueError('Online repository not in reviewed release plan')
    main,native,sstp = inputs_for(m,r,a,args.version,args.artifact,args.sstp)
    args.output.parent.mkdir(parents=True,exist_ok=True)
    cmd = ['python3',HERE/'build-project-repository.py','--manager',m,'--mode','online','--version',args.version,'--arch',a,
           '--main',main,'--native',native,'--sstp',sstp,'--output',args.output]
    if m=='apk':
        cmd += ['--apk',args.apk,'--key',args.apk_key,'--public-key',HERE/'keys/zirgozar.pem']
    else:
        cmd += ['--usign',args.usign,'--ipkg-index',args.ipkg_index,'--key',args.ipk_key,'--public-key',HERE/'keys/zirgozar-usign.pub']
    run(*cmd)


def group_zip(plan, manager, group, variants, main, output, version):
    selected = [(n,v) for m,n,v in ZIP['inventory'](plan) if m == manager and n == f'packages_{manager}_{group}.zip']
    if len(selected) != 1:
        raise ValueError('Unknown ZIP group')
    name, rows = selected[0]
    if {p.name for p in variants.iterdir()} != {v for v,_ in rows}:
        raise ValueError('ZIP group has missing or unexpected variants')
    with tempfile.TemporaryDirectory(prefix='zgz-group-') as tmp:
        stage=Path(tmp)
        common=stage/'common'/manager
        common.mkdir(parents=True)
        shutil.copyfile(HERE/f'install-offline-{manager}.sh',common/'install.sh')
        shutil.copyfile(ROOT/'install-key.sh',common/'install-key.sh')
        key='zirgozar.pem' if manager=='apk' else 'zirgozar-usign.pub'
        shutil.copyfile(HERE/'keys'/key,common/key)
        filename=f'luci-app-zirgozar-{version_check(version)}.{manager}'
        shutil.copyfile(ZIP['checked_file'](main/filename),common/filename)
        (common/'README.txt').write_text('Zirgozar '+version+'\nExtract the entire ZIP into a short path (for example C:\\zgz). Never skip files. Copy the complete extracted directory, including package-pool and variants, to /tmp/zgz on the router (check free RAM first). Run sh install.sh from that directory for a full offline installation, or sh install.sh --dependencies-only before installing the main package. See the project README for details.\n')
        folder=stage/'variants'/manager
        folder.parent.mkdir()
        folder.symlink_to(variants.resolve(),target_is_directory=True)
        files=ZIP['common_files'](stage,manager,version)
        for identity,arch in rows:
            files.extend(ZIP['variant_files'](stage,manager,identity,arch,version))
        output.mkdir(parents=True,exist_ok=True)
        target=output/name
        if target.exists():
            raise ValueError('Refusing to overwrite ZIP')
        with tempfile.TemporaryDirectory(prefix='.zip-',dir=output) as temp:
            candidate=Path(temp)/name
            ZIP['write_zip'](candidate,files)
            candidate.rename(target)


def verify_release(plan, directory, version, arches=()):
    expected=main_names(version)|{n for _,n,_ in ZIP['inventory'](plan)}
    if arches:
        expected.update({'PORTABLE-SHA256SUMS', 'PORTABLE-SHA256SUMS.sig'})
        for arch in arches:
            expected.update(portable_names(version, arch))
    if {p.name for p in directory.iterdir()} != expected:
        raise ValueError('Public release must contain exactly the main packages and planned ZIPs')
    for name in sorted(expected):
        ZIP['checked_file'](directory/name)
    print(f'Validated exact public release inventory: {len(expected)} assets')


def stage_feed(plan, artifacts, output, version):
    version_check(version)
    expected = matrices(plan)['online']['include']
    names = {f"universal-online-{r['release']}-{r['arch']}" for r in expected}
    if {p.name for p in artifacts.iterdir()} != names or output.exists():
        raise ValueError('Missing or unexpected signed online repositories')
    with tempfile.TemporaryDirectory(prefix='.online-site-',dir=output.parent) as tmp:
        site=Path(tmp)/'site'
        site.mkdir()
        for row in expected:
            manager,release,arch=(row[k] for k in ('manager','release','arch'))
            src=artifacts/f'universal-online-{release}-{arch}'
            if manager=='apk':
                files={f'zirgozar-{version}.apk',f'zirgozar-native-{version}.apk','sstp-client-1.0.22-r3.apk','packages.adb'}
            else:
                files={f'zirgozar_{version}_all.ipk',f'zirgozar-native_{version}_{arch}.ipk',f'sstp-client_1.0.22-r3_{arch}.ipk','Packages','Packages.gz','Packages.sig'}
            if {p.name for p in src.iterdir()} != files:
                raise ValueError('Unexpected signed online repository files: '+src.name)
            dest=site/f'openwrt-{release}'/arch
            dest.mkdir(parents=True)
            for name in sorted(files):shutil.copyfile(ZIP['checked_file'](src/name),dest/name)
        # Preserve the documented family URLs for existing native feed users.
        for release,family in [('24.10.6','24.10'),('25.12.6','25.12'),('25.12.7','25.12')]:
            base=site/f'openwrt-{release}'
            if base.is_dir():
                shutil.copytree(base,site/f'openwrt-{family}',dirs_exist_ok=True)
        for name in ('zirgozar.pem','zirgozar-usign.pub'):
            shutil.copyfile(HERE/'keys'/name,site/name)
        (site/'release-tag.txt').write_text('v'+version+'\n')
        (site/'index.html').write_text('<!doctype html><meta charset="utf-8"><title>Zirgozar signed package feed</title><h1>Zirgozar signed package feed</h1><p>Stable version: '+version+'</p>\n')
        if sum(p.stat().st_size for p in site.rglob('*') if p.is_file()) >= 900_000_000:
            raise ValueError('Feed snapshot exceeds the conservative Pages size budget')
        site.rename(output)


def cli():
    p=argparse.ArgumentParser(description=__doc__)
    sub=p.add_subparsers(dest='command',required=True)
    sub.add_parser('plan')
    a=sub.add_parser('previous-run')
    a.add_argument('--repository', required=True)
    a.add_argument('--current', required=True)
    for command in ('stage-main', 'stage-portable'):
        a = sub.add_parser(command)
        for name in ('artifacts', 'output'):
            a.add_argument('--' + name, type=Path, required=True)
        a.add_argument('--version', required=True)
    a = sub.add_parser('stage-architecture-zips')
    for name in ('portable', 'output'):
        a.add_argument('--' + name, type=Path, required=True)
    a.add_argument('--version', required=True)
    a = sub.add_parser('verify-portable')
    a.add_argument('--directory', type=Path, required=True)
    a.add_argument('--version', required=True)
    for command in ('collect','online'):
        a=sub.add_parser(command)
        a.add_argument('--manager',choices=('apk','ipk'),required=True)
        a.add_argument('--version',required=True)
        for n in ('artifact','sstp','output','apk','apk-key','ipk-key','usign','ipkg-index'):
            a.add_argument('--'+n,type=lambda s:Path(s).absolute(),required=True)
        if command=='collect':
            a.add_argument('--identity',required=True)
            a.add_argument('--cache', type=Path)
            a.add_argument('--previous', type=Path)
            a.add_argument('--xray-version',required=True)
            for n in ('xray','solver-root'): a.add_argument('--'+n,type=lambda s:Path(s).absolute(),required=True)
        else:
            a.add_argument('--release',required=True); a.add_argument('--arch',required=True)
    a=sub.add_parser('zip')
    for n in ('manager','group','version'): a.add_argument('--'+n,required=True)
    for n in ('variants','main','output'): a.add_argument('--'+n,type=Path,required=True)
    a=sub.add_parser('stage-feed')
    for n in ('artifacts','output'):a.add_argument('--'+n,type=Path,required=True)
    a.add_argument('--version',required=True)
    a=sub.add_parser('verify')
    a.add_argument('--directory',type=Path,required=True);a.add_argument('--version',required=True)
    args=p.parse_args()
    if args.command in ('stage-main', 'stage-portable', 'verify', 'stage-architecture-zips', 'verify-portable'):
        arches = runpy.run_path(str(HERE/'ci-scope.py'))['release_architectures'](ROOT)
        if args.command == 'stage-architecture-zips':
            stage_architecture_zips(args.portable, args.output, args.version, arches)
            return
        if args.command == 'verify-portable':
            verify_portable_release(args.directory, args.version, arches)
            return
        if args.command != 'verify':
            stage = stage_main if args.command == 'stage-main' else stage_portable
            stage(args.artifacts, args.output, args.version, arches)
            return
    if args.command=='previous-run':
        print(previous_run(args.repository, args.current))
        return
    plan=PLAN['plan']()
    if args.command=='plan':
        print(json.dumps(matrices(plan), separators=(',', ':')))
    elif args.command=='collect': collect(args,plan)
    elif args.command=='online': online(args,plan)
    elif args.command=='zip': group_zip(plan,args.manager,args.group,args.variants,args.main,args.output,args.version)
    elif args.command=='stage-feed': stage_feed(plan,args.artifacts,args.output,args.version)
    elif args.command=='verify': verify_release(plan,args.directory,args.version,arches)


if __name__=='__main__':
    cli()
