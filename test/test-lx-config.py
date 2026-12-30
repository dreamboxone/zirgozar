# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
from base64 import b64encode
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
files = root / 'package/zirgozar/files'
node = {
    'type': 'vless', 'tag': 'native LX', 'server': 'example.com', 'server_port': 443,
    'uuid': '11111111-2222-3333-4444-555555555555',
    'encryption': 'mlkem768x25519plus.native.0rtt.test',
    'tls': {'enabled': True, 'server_name': 'example.com',
            'utls': {'enabled': True, 'fingerprint': 'chrome'},
            'reality': {'enabled': True, 'public_key': 'OO2OqOYyZ2fdqXTWku23mRI0Hz7-1eYEoFsKANj6hn8', 'short_id': 'abcd', 'key_share': 'classical'}},
    'transport': {'type': 'xhttp', 'path': '/xh', 'mode': 'packet-up',
                  'headers': {'X-Custom': 'Keep Case'}, 'x_padding_bytes': '100-1000',
                  'xmux': {'max_concurrency': '16-32'}}
}

def convert(node, extra=()):
    parsed = subprocess.run(['awk', '-f', str(files / 'zgz-parse')], input=json.dumps({'outbounds':[node]}, indent=2), text=True, capture_output=True, check=True).stdout
    rows = parsed.splitlines()
    assert len(rows) == 1, parsed
    payload = json.loads(rows[0].split('\t')[5])
    payload['tag'] = 'proxy'
    result = subprocess.run(['ucode', str(files / 'zgz-sbconfig'), 'mode=test', *extra], input=json.dumps({'outbounds':[payload]}), text=True, capture_output=True, check=True)
    out = json.loads(result.stdout)
    return payload, next(n for n in out['outbounds'] + out.get('endpoints', []) if n['tag'] == 'proxy'), out

payload, actual, config = convert(node)
assert payload['settings']['encryption'] == node['encryption']
assert 'vnext' not in payload['settings']
assert actual['encryption'] == node['encryption']
assert actual['tls']['reality']['key_share'] == 'classical'
assert actual['transport']['headers'] == node['transport']['headers']
assert actual['transport']['x_padding_bytes'] == '100-1000'
assert actual['transport']['xmux'] == node['transport']['xmux']
# An independently parsed next node must not inherit the previous one's metadata.
plain = dict(node, tag='plain', transport={'type':'ws','path':'/ws'}, encryption='none')
_, plain_out, _ = convert(plain)
assert plain_out['transport']['type'] == 'ws' and 'xmux' not in plain_out['transport']

with tempfile.TemporaryDirectory() as directory:
    bridge = Path(directory) / 'bridge.json'
    for version, explicit, lower, upper in [
        ('1.14.6', '', '20s', '40s'), ('1.14.6-lx.43', '25s', '25s', None),
        ('1.13.0', '15-30', '15s', None), ('1.14.6', '15-30', '15s', '30s'),
    ]:
        bridge.write_text(json.dumps({'type': 'hysteria2', 'server': 'example.com', 'port': 443,
                                     'ports': '20000-30000', 'hop_interval': explicit}))
        result = subprocess.run(['ucode', str(files / 'zgz-sbconfig'), 'mode=bridge', f'bridge={bridge}',
                                 'bridgeport=10808', 'hopping=20-40', f'lxversion={version}'],
                                text=True, capture_output=True, check=True)
        out = next(o for o in json.loads(result.stdout)['outbounds'] if o['type'] == 'hysteria2')
        assert out['server_ports'] == ['20000:30000']
        assert out['hop_interval'] == lower and out.get('hop_interval_max') == upper
        assert out['tls']['min_version'] == '1.2'

    pin = '0123456789abcdef' * 4
    pin_base64 = b64encode(bytes.fromhex(pin)).decode()
    bridge_command = ['ucode', str(files / 'zgz-sbconfig'), 'mode=bridge', f'bridge={bridge}']
    bridge.write_text(json.dumps({'type': 'anytls', 'server': 'example.com', 'port': 443,
                                  'password': 'fixture', 'pin': pin}))
    invalid = subprocess.run(bridge_command, text=True, capture_output=True)
    assert invalid.returncode and 'requires sing-box with certificate pinning support' in invalid.stderr
    supported = subprocess.check_output(bridge_command + ['certpin=1'], text=True)
    assert json.loads(supported)['outbounds'][0]['tls']['certificate_sha256'] == [pin_base64]

    hy2_link = ('hysteria2://fixture@192.0.2.1:34098?security=tls&insecure=1'
                '&obfs=salamander&obfs-password=fixture%40%23%25%24%40pw&fastopen=0')
    native_command = ['ucode', str(files / 'zgz-sbconfig'), 'mode=test', f'bridge={bridge}']
    socks_config = json.dumps({'outbounds': [{'tag': 'proxy', 'protocol': 'socks',
                                             'settings': {'address': '127.0.0.1', 'port': 10808}}]})
    for fingerprint, error in [(pin, None), ('invalid', 'must be 64 hexadecimal digits'),
                               ('', 'Hysteria2 authentication requires verified TLS')]:
        link = hy2_link + (f'&pinSHA256={fingerprint}' if fingerprint else '')
        parsed = subprocess.check_output(['awk', '-f', str(files / 'zgz-parse')],
                                         input=link + '#Hysteria2\n', text=True)
        payload = json.loads(parsed.rstrip('\n').split('\t')[5])
        bridge.write_text(json.dumps(payload))
        for command, config_input in [(bridge_command, None), (native_command, socks_config)]:
            result = subprocess.run(command + ['certpin=1'], input=config_input,
                                    text=True, capture_output=True)
            if error:
                assert result.returncode and error in result.stderr
                continue
            assert result.returncode == 0, result.stderr
            out = next(o for o in json.loads(result.stdout)['outbounds'] if o['type'] == 'hysteria2')
            assert out['tls']['certificate_sha256'] == [pin_base64] and not out['tls']['insecure']
            assert out['obfs'] == {'type': 'salamander', 'password': 'fixture@#%$@pw'}
            assert out['password'] == 'fixture' and out['server_port'] == 34098
            unsupported = subprocess.run(command, input=config_input, text=True, capture_output=True)
            assert unsupported.returncode and 'requires sing-box with certificate pinning support' in unsupported.stderr

    parsed = subprocess.check_output(['awk', '-f', str(files / 'zgz-parse')],
                                     input='anytls://fixture@example.com:443?pinSHA256=invalid\n', text=True)
    bridge.write_text(parsed.rstrip('\n').split('\t')[5])
    malformed = subprocess.run(bridge_command + ['certpin=1'], text=True, capture_output=True)
    assert malformed.returncode and 'must be 64 hexadecimal digits' in malformed.stderr

    native = {'type': 'hysteria2', 'server': 'example.com', 'server_port': 443, 'password': 'fixture',
              'tls': {'enabled': True, 'min_version': '1.3', 'certificate_sha256': [pin_base64]}}
    parsed = subprocess.check_output(['awk', '-f', str(files / 'zgz-parse')],
                                     input=json.dumps({'outbounds': [native]}), text=True)
    bridge.write_text(parsed.rstrip('\n').split('\t')[5])
    unsupported = subprocess.run(bridge_command, text=True, capture_output=True)
    assert unsupported.returncode and 'requires sing-box with certificate pinning support' in unsupported.stderr
    supported = json.loads(subprocess.check_output(bridge_command + ['certpin=1'], text=True))
    tls = supported['outbounds'][0]['tls']
    assert tls['min_version'] == '1.3' and tls['certificate_sha256'] == [pin_base64]

    xray = {'outbounds': [{'tag': 'proxy', 'protocol': 'trojan',
                           'settings': {'address': 'example.com', 'port': 443, 'password': 'fixture'},
                           'streamSettings': {'security': 'tls', 'tlsSettings': {'pinnedPeerCertSha256': pin}}}]}
    result = subprocess.run(['ucode', str(files / 'zgz-sbconfig'), 'mode=test'],
                            input=json.dumps(xray), text=True, capture_output=True)
    assert result.returncode and 'Explicit Xray certificate verification requires Xray' in result.stderr

masque = {'type':'masque', 'tag':'warp', 'server':'162.159.198.2', 'server_port':443,
          'profile':'cloudflare', 'tls':{'server_name':'www.microsoft.com'},
          'private_key':'test-private', 'public_key':'test-public', 'ip':'172.16.0.2/32',
          'ipv6':'2606:4700:110::2/128','vhttp':'h2','mtu':1280}
_, actual, _ = convert(masque)
for key, value in masque.items():
    if key != 'tag': assert actual[key] == value, (key, actual)

options = {'quic_sniff_decoy': {'mode':'detour','outbound_type':['masque','wireguard'],
                               'detour_type':['vless'],'send':'retry'},
           'mtu_align': {'mode':'clamp','except':['proxy']},
           'masque': {'idle_timeout':'2m'}, 'trusttunnel': {'idle_timeout':'5m'}}
plain['encryption']='none'
plain['tls']={'enabled':True,'server_name':'example.com'}
_, _, lx_config = convert(plain, ['lxcore=1', 'lx='+json.dumps(options)])
assert lx_config['lx'] == options
assert 'lx' not in convert(plain)[2]
# Stable lx.34+ removed the old key; preserve the selected paths and retry policy.
for version in ['1.14.4-lx.34', '1.14.4-lx.35']:
    migrated = convert(plain, ['lxcore=1', 'lxversion='+version, 'lx='+json.dumps(options)])[2]['lx']
    assert 'quic_sniff_decoy' not in migrated
    assert migrated['sniff_guard'] == {
        'nodes': {'outbound_type':['masque','wireguard']},
        'quic': {'method':'decoy_first_byte',
                 'detour_type': {'*':'never','direct':'never','vless':'clean'}}}
for mode in ['off', 'direct', 'detour', 'all']:
    for send in ['retry', 'always']:
        opts = {'quic_sniff_decoy':{'mode':mode,'send':send}}
        guard = convert(plain, ['lxcore=1','lxversion=1.14.4-lx.35','lx='+json.dumps(opts)])[2]['lx']['sniff_guard']
        paths = guard['quic']['detour_type']
        label = 'clean' if send == 'retry' else 'suspect'
        assert paths['direct'] == (label if mode in ['direct','all'] else 'never')
        assert paths.get('vless', 'never') == (label if mode in ['detour','all'] else 'never')
        assert guard['quic']['method'] == ('off' if mode == 'off' else 'decoy_first_byte')
assert convert(plain, ['lxcore=1','lxversion=1.14.4-lx.33','lx='+json.dumps(options)])[2]['lx'] == options
modern = ['lxcore=1','lxversion=1.14.4-lx.37']
detour = convert(plain, modern+['lx='+json.dumps(options)])[2]['lx']
assert 'mtu_align' not in detour
assert detour['detour'] == {'mtu_align':'clamp','except_outbounds':['proxy']}
configured = dict(options, detour={'strip':False,'mtu_align':'off'})
assert convert(plain, modern+['lx='+json.dumps(configured)])[2]['lx']['detour'] == {
    'strip':False,'mtu_align':'off','except_outbounds':['proxy']}
assert convert(plain, modern+['lx='+json.dumps(dict(options, detour=False))])[2]['lx']['detour'] is False
assert convert(plain, modern+['lx={"detour":true}'])[2]['lx'] == {'detour':True}
current = convert(plain, ['lxcore=1','lxversion=1.14.7-lx.50','lx='+json.dumps(options)])[2]
assert current['lx'] == convert(plain, modern+['lx='+json.dumps(options)])[2]['lx']
try: convert(plain, ['lxcore=1','lxversion=1.14.4-lx.36','lx={"detour":false}'])
except subprocess.CalledProcessError as error: assert '1.14.4-lx.37' in error.stderr
else: raise AssertionError('new detour controls accepted by an older LX core')

for old, expected in [('detour','detour'), (True,'all'), (False,'off')]:
    assert convert(plain, ['lxcore=1','lx='+json.dumps({'quic_sniff_decoy':old})])[2]['lx']['quic_sniff_decoy']=={'mode':expected}
for invalid, extra in [({'awg_masquerade':'all'}, ['lxcore=1']),
                       ({'wg':{'idle_suspend':'1m'}}, ['lxcore=1']),
                       (options, ['lxcore=1','lxlegacy=1']),
                       ({'masque':{'idle_timeout':'2m'}}, ['lxcore=1','newmasque=1']),
                       (options, []), ([], ['lxcore=1'])]:
    try: convert(plain, extra+['lx='+json.dumps(invalid)])
    except subprocess.CalledProcessError: pass
    else: raise AssertionError('unsupported LX settings accepted')

endpoint={'type':'masque-client','tag':'new masque','server':'example.com','server_port':443,
          'profile':'standard','path':'/connect-ip','version':3,
          'tls':{'enabled':True,'server_name':'example.com'},'on_demand':True}
_, actual, new_config=convert(endpoint,['newmasque=1','certpin=1'])
assert actual['type']=='masque-client' and actual['on_demand'] is True
assert actual['path']=='/connect-ip' and actual in new_config['endpoints']
assert convert({**endpoint, 'handshake_detour_warmup':'auto'},
               ['newmasque=1','certpin=1'])[1]['handshake_detour_warmup']=='auto'
assert convert(masque,['lxcore=1','lxversion=1.14.12-lx.65','certpin=1'])[1]['type']=='masque'
for version, disable_cache, optimistic in [('1.14.12', False, True), ('1.13.4', False, False),
                                           ('1.14.12', True, False)]:
    result = subprocess.run(['ucode', str(files / 'zgz-sbconfig'), 'mode=test',
                             'optimisticdns=1', f'lxversion={version}'],
                            input=json.dumps({'outbounds': [], 'dns': {'servers': [{'address': '1.1.1.1',
                                              'tag': 'test'}], 'disableCache': disable_cache}}),
                            text=True, capture_output=True, check=True)
    dns = json.loads(result.stdout)['dns']
    assert dns.get('optimistic') == ({'enabled': True, 'timeout': '5m'} if optimistic else None)
for candidate, extra in [(endpoint, []), (masque, ['newmasque=1'])]:
    try: convert(candidate,extra)
    except subprocess.CalledProcessError: pass
    else: raise AssertionError('incompatible MASQUE schema accepted')

guard_config = convert(plain, ['lxcore=1', 'lxversion=1.14.4-lx.35', 'lx='+json.dumps(options)])[2]
for binary, config in [(os.environ.get('RIG_LX_GUARD'), guard_config), (os.environ.get('RIG_LX_STABLE'), lx_config),
                       (os.environ.get('RIG_LX_CURRENT'), current), (os.environ.get('RIG_LX_NEW'), new_config)]:
    if binary:
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'config.json'
            path.write_text(json.dumps(config))
            subprocess.run([binary,'check','-c',str(path)],check=True)
print('LX root options, legacy decoy migration, router capability guards and MASQUE 1.15 endpoints passed')

trust={'type':'trusttunnel','tag':'native trust','server':'example.com','server_port':443,
       'username':'user','password':'secret','quic':True,'idle_timeout':'3m',
       'tls':{'enabled':True,'server_name':'example.com'}}
parsed=subprocess.run(['awk','-f',str(files/'zgz-parse')],input=json.dumps({'outbounds':[trust]},indent=2),text=True,capture_output=True,check=True).stdout
assert len(parsed.splitlines())==1
bridge=json.loads(parsed.strip().split('\t')[5])
assert bridge['native']==trust
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/'bridge.json'; path.write_text(json.dumps(bridge))
    result=subprocess.run(['ucode',str(files/'zgz-sbconfig'),'mode=bridge','lxcore=1',
                           'bridge='+str(path),'lx='+json.dumps(options)],text=True,capture_output=True,check=True)
    config=json.loads(result.stdout)
    actual=config['outbounds'][0]
    assert actual['type']=='trusttunnel' and actual['idle_timeout']=='3m' and actual['tls']==trust['tls']
    assert config['lx']==options
    if os.environ.get('RIG_LX_STABLE'):
        # The standalone helper has tag out, so its exception must name that tag.
        config['lx']['mtu_align']['except']=['out']
        checked=Path(tmp)/'check.json'; checked.write_text(json.dumps(config))
        subprocess.run([os.environ['RIG_LX_STABLE'],'check','-c',str(checked)],check=True)
    inlet={'outbounds':[{'tag':'proxy','protocol':'socks','settings':{'servers':[{'address':'127.0.0.1','port':10808}]}}]}
    result=subprocess.run(['ucode',str(files/'zgz-sbconfig'),'mode=test','lxcore=1','bridge='+str(Path(tmp)/'bridge.json')],
                          input=json.dumps(inlet),text=True,capture_output=True,check=True)
    actual=next(o for o in json.loads(result.stdout)['outbounds'] if o['tag']=='proxy')
    assert actual['type']=='trusttunnel' and actual['idle_timeout']=='3m'
print('Native TrustTunnel import and helper configuration preserve TLS, QUIC and idle settings')

# Test a real LX binary when supplied; a plain TLS XHTTP node needs no live server.
if os.environ.get('RIG_LX'):
    node['encryption'] = 'none'
    del node['tls']['reality']
    _, _, config = convert(node)
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / 'config.json'
        path.write_text(json.dumps(config))
        subprocess.run([os.environ['RIG_LX'], 'check', '-c', str(path)], check=True)
print('LX imports: encryption, REALITY key_share, XHTTP headers/padding/XMUX, multiline TSV and native MASQUE passed')

# AWG 3 imports must retain header protection and timing ranges.
awg_extra = {'header_protection_key':'1234567890', 'content_padding_addition':'4-18',
             'rekey_after_time':120, 'rekey_timeout':'5-10', 'reject_after_time':180,
             'keepalive_timeout':10, 'max_handshake_attempts':20}
ini_names = ['HeaderProtectionKey','ContentPaddingAddition','RekeyAfterTime','RekeyTimeout',
             'RejectAfterTime','KeepaliveTimeout','MaxHandshakeAttempts']
ini = '[Interface]\nPrivateKey = test-private\nAddress = 10.0.0.2/32\n'
ini += ''.join(name+' = '+str(value)+'\n' for name,value in zip(ini_names,awg_extra.values(),strict=True))
ini += '[Peer]\nPublicKey = test-public\nEndpoint = example.com:13231\n'
parsed = subprocess.run(['awk','-f',str(files/'zgz-parse')],input=ini,text=True,capture_output=True,check=True).stdout
payload = json.loads(parsed.strip().split('\t')[5])
assert payload['type'] == 'amneziawg' and payload['awg'] == awg_extra
native_awg = {'type':'wireguard','tag':'AWG3','private_key':'test-private','address':['10.0.0.2/32'],
              'peers':[{'address':'example.com','port':13231,'public_key':'test-public'}], **awg_extra}
parsed = subprocess.run(['awk','-f',str(files/'zgz-parse')],input=json.dumps({'endpoints':[native_awg]}),text=True,capture_output=True,check=True).stdout
payload = json.loads(parsed.strip().split('\t')[5])
assert payload['awg'] == awg_extra
print('AWG 3 INI and native imports preserve header protection, padding and timing ranges')

# The flash cache must carry across runtime directories and stop being used
# when the source data changes. Use a recording converter, without geo assets.
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    geo = root / 'geo'
    geo.mkdir()
    for kind in ('geoip', 'geosite'):
        (geo / f'{kind}.dat').write_bytes(b'fixture')
    converter = root / 'geo converter'
    converter.write_text('''#!/bin/sh
while [ "$#" -gt 1 ]; do
    if [ "$1" = -output ]; then
        printf 'test-rule-set' > "$2"
        printf 'built\\n' >> "${0%/*}/conversions"
        exit 0
    fi
    shift
done
exit 1
''')
    converter.chmod(0o700)
    persistent = root / 'persistent'
    command = ['ucode', str(files / 'zgz-sbconfig'), f'geoview={converter}',
               f'geodir={geo}', f'irrsdir={persistent}']
    subprocess.run([*command, f'rsdir={root / "first-run"}', 'mode=warmiran'], check=True)
    calls = root / 'conversions'
    assert calls.read_text().splitlines() == ['built'] * 3
    xray = {'outbounds': [{'tag': 'proxy', 'protocol': 'freedom'}], 'routing': {'rules': [
        {'type': 'field', 'ip': ['geoip:ir', 'geoip:private'], 'outboundTag': 'direct'},
        {'type': 'field', 'domain': ['geosite:ir'], 'outboundTag': 'direct'},
    ]}}
    runtime = root / 'next-run'

    def rule_paths():
        result = subprocess.run([*command, f'rsdir={runtime}'], input=json.dumps(xray),
                                text=True, capture_output=True, check=True)
        return {r['tag']: Path(r['path']) for r in json.loads(result.stdout)['route']['rule_set']}

    paths = rule_paths()
    assert paths and all(path.parent == persistent for path in paths.values())
    assert len(calls.read_text().splitlines()) == 3
    converter.write_text(converter.read_text() + '\n# Updated converter\n')
    subprocess.run([*command, f'rsdir={runtime}', 'mode=warmiran'], check=True)
    assert len(calls.read_text().splitlines()) == 3
    (geo / 'geoip.dat').write_bytes(b'new fixture')
    paths = rule_paths()
    assert paths['geoip-ir'].parent == runtime and paths['geosite-ir'].parent == persistent
    count = len(calls.read_text().splitlines())
    assert rule_paths() == paths and len(calls.read_text().splitlines()) == count
    subprocess.run([*command, f'rsdir={runtime}', 'mode=warmiran'], check=True)
    assert all(path.parent == persistent for path in rule_paths().values())
    assert len(calls.read_text().splitlines()) == count + 2
print('Iran rules survive runtime cleanup and are rebuilt when their source changes')
