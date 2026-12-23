/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const assert = require('node:assert/strict');
const { capture } = require('./luci-helpers.cjs');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/transport.js'), 'utf8');
const nodes = [
 {'.name':'a', link:'vless://uuid@example.com:443'},
 {'.name':'b', name:'Backup', link:'socks5://127.0.0.1:1080'},
 {'.name':'c', link:'trojan://password@example.org:443'},
 {'.name':'helper', link:'aether://masque'},
 {'.name':'json', link:JSON.stringify({outbounds:[{protocol:'socks'}]})}
];
const read = (id, key) => nodes.find(n => n['.name'] === id)?.[key];
const transport = new Function('baseclass','form','uci','i18n',source)(
 {extend:x=>x}, {Value:'value',ListValue:'list'}, {sections:()=>nodes,get:(...args)=>read(args[1],args[2])}, {tr:x=>x}
);
assert.equal(transport.validateFallback(nodes,'a','b',read),true);
assert.equal(transport.validateFallback(nodes,'a','a',read), 'Fallback and proxy chains must not contain loops or missing configs.');
assert.notEqual(transport.validateFallback(nodes,'a','helper',read),true);
assert.notEqual(transport.validateFallback(nodes,'a','gone',read),true);
nodes[1].fallback_failed='c'; nodes[2].fallback_no_ip='a';
assert.notEqual(transport.validateFallback(nodes,'a','b',read),true,'indirect cycle rejected');
delete nodes[2].fallback_no_ip; nodes[2].chain_proxy='1'; nodes[2].preproxy_node='a';
assert.notEqual(transport.validateFallback(nodes,'a','b',read),true,'fallback through pre-proxy cycle rejected');
delete nodes[1].fallback_failed; delete nodes[2].chain_proxy;
const fields={};
transport.addFields({option(type,key,label,description){return fields[key]={type,label,description,choices:[],dependencies:[],value(v){this.choices.push(v);},depends(key,value){this.dependencies.push([key,value]);}}},formvalue:()=>undefined},x=>x,x=>x,'a');
assert.equal(fields.tcp_handshake_timeout.datatype,'and(uinteger,range(0,2147483647))');
assert.equal(fields.tcp_keepalive_count.datatype,'and(uinteger,range(0,127))');
assert.deepEqual(fields.happy_eyeballs_success.choices,['','tcpConnected','tlsHandshakeComplete']);
assert.equal(fields.happy_eyeballs_interleave.datatype, 'range(1,32)');
assert.deepEqual(fields.happy_eyeballs_assure.choices, ['', '1', '0']);
assert.deepEqual(fields.happy_eyeballs_assure.dependencies, [['happy_eyeballs', '1']]);
assert.deepEqual(fields.fallback_pass_address.choices, ['', '1', '0']);
assert.equal(fields.fallback_pass_address.dependencies[0][1].test('_none'), false);
assert.deepEqual(fields.fallback_failed.choices,['','_none','b','c','json']);
assert.equal(fields.fallback_failed.validate('a','b'),true);
console.log('Transport form: timeout ranges, native config choices, deleted targets and fallback/proxy cycles passed');

const resources = path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources');
const nodeSource = fs.readFileSync(path.join(resources, 'view/zirgozar/node.js'), 'utf8');
const api = capture(nodeSource, ["parseLink","buildLink"], { view: { extend: value => value }, rpc: { declare: () => () => Promise.resolve({}) }, i18n: { tr: value => value } });
const nodeLinks = new Function('baseclass', 'i18n', fs.readFileSync(path.join(resources, 'zirgozar/nodelink.js'), 'utf8'))(
 { extend: value => value }, { tr: value => value });
const resolver = { tag: 'ech-dns', protocol: 'freedom' };
const profile = api.parseLink('vless://uuid@example.com:443?security=tls&tcpUserTimeout=15000&cp=X25519%2C+P-256&esr=1&' +
 new URLSearchParams({ echOutbound: JSON.stringify(resolver, null, 2) }).toString());
const extended = api.parseLink(api.buildLink(profile, 'PattNG'));
assert.equal(extended.rest.tut, '15000');
assert.equal(extended.rest.tcpUserTimeout, undefined);
assert.equal(extended.rest.cp, 'X25519, P-256');
assert.equal(extended.rest.esr, '1');
assert.deepEqual(JSON.parse(extended.rest.echOutbound), resolver);
const settings = { protocol: 'masque', settings: { address: 'example.com', port: 443, remoteDNS: ['1.1.1.1'] },
 streamSettings: { network: 'masque', security: 'tls', tlsSettings: { alpn: ['h2'], echOutbound: JSON.stringify(resolver) },
  sockopt: { tcpUserTimeout: 3000 }, masqueSettings: { path: '/masque', headers: { 'User-Agent': 'test + client' } } } };
const masque = api.parseLink(nodeLinks.recordLink(['n0', 'MASQUE', 'masque', 'example.com', 443, JSON.stringify(settings)].join('\t')));
assert.equal(masque.alpn, 'h2');
assert.equal(masque.masque_dns, '1.1.1.1');
assert.equal(masque.rest.tut, '3000');
assert.deepEqual(JSON.parse(masque.rest.echOutbound), resolver);
assert.deepEqual(JSON.parse(api.parseLink(api.buildLink(masque, 'MASQUE')).masque_headers), settings.streamSettings.masqueSettings.headers);
const share = (protocol, config) => nodeLinks.recordLink(
 ['n0', 'Fixture نام', protocol, '2001:db8::1', 443, JSON.stringify(config)].join('\t'));
const hyPin = '0123456789abcdef'.repeat(4);
const hyLink = share('hysteria2', { password: 'fixture', insecure: true, pin: hyPin,
 obfs: 'salamander', obfs_password: 'fixture@#%$@pw' });
const hyProfile = api.parseLink(hyLink);
assert.equal(hyProfile.hy2_obfs_password, 'fixture@#%$@pw');
assert.equal(new URL(api.buildLink(hyProfile, 'Hysteria2')).searchParams.get('pinSHA256'), hyPin);
const hopProfile = api.parseLink('hysteria2://fixture@[2001:db8::1]:4000,4002-4004/?hop_interval=5-8&pinSHA256=' + hyPin);
assert.equal(hopProfile.address, '2001:db8::1');
assert.equal(hopProfile.port, '4000');
assert.equal(hopProfile.hy_ports, '4000,4002-4004');
assert.equal(api.parseLink(api.buildLink(hopProfile, 'Hopping')).hy_hop, '5-8');
const realmLink = new URL(share('hysteria2', {
	realm: 'realm://token@rdv.example:443/rendezvous', password: 'fixture', pin: hyPin,
	stun: 'stun.example:3478,[2001:db8::2]:3478'
}));
assert.equal(realmLink.protocol, 'hysteria2+realm:');
assert.equal(realmLink.username, 'token');
assert.equal(realmLink.searchParams.get('auth'), 'fixture');
assert.deepEqual(realmLink.searchParams.getAll('stun'), ['stun.example:3478', '[2001:db8::2]:3478']);
const endpoint = { users: [{ id: '11111111-2222-3333-4444-555555555555', flow: 'xtls-rprx-vision' }] };
const reality = new URL(share('vless', {
 settings: { vnext: [endpoint] },
 streamSettings: { network: 'xhttp', security: 'reality',
  realitySettings: { publicKey: 'fixture-key', shortId: 'aa', spiderX: '/start' },
  xhttpSettings: { path: '/test path', extra: { fixture: true } } }
}));
assert.equal(reality.hostname, '[2001:db8::1]');
assert.equal(reality.username, endpoint.users[0].id);
assert.equal(reality.searchParams.get('flow'), 'xtls-rprx-vision');
assert.equal(reality.searchParams.get('pbk'), 'fixture-key');
assert.equal(reality.searchParams.get('path'), '/test path');
assert.deepEqual(JSON.parse(reality.searchParams.get('extra')), { fixture: true });

const vmess = share('vmess', { settings: { vnext: [endpoint] },
 streamSettings: { network: 'kcp', kcpSettings: { seed: 'fixture', mtu: 1350, tti: 50 } } });
const decoded = JSON.parse(Buffer.from(vmess.slice('vmess://'.length), 'base64').toString('utf8'));
assert.equal(decoded.ps, 'Fixture نام');
assert.equal(decoded.path, 'fixture');
assert.equal(decoded.mtu, 1350);
assert.equal(decoded.tti, 50);

const hysteria = new URL(share('hysteria2', {
 password: 'a/b c', ports: '443,8443', hop_interval: '15s',
 obfs: { type: 'salamander', password: 'fictional' }
}));
assert.equal(decodeURIComponent(hysteria.username), 'a/b c');
assert.equal(hysteria.searchParams.get('mport'), '443,8443');
assert.equal(hysteria.searchParams.get('hop_interval'), '15s');
assert.equal(hysteria.searchParams.get('obfs-password'), 'fictional');
assert.equal(share('unsupported', {}), '');

console.log('PattNG transport fields and IPv6, VLESS, VMess, Hysteria2 and MASQUE record exports passed');


(function protocolRoundtrips() {
 const b64=value=>Buffer.from(value,'utf8').toString('base64url');
 const name='آزمون #1';
 function check(link,expected) {
  const first=api.parseLink(link);
  assert.ok(first,link);
  for(const [key,value] of Object.entries(expected))assert.deepEqual(first[key],value,key);
  const output=api.buildLink(first,name);
  const restored=api.parseLink(output);
  assert.ok(restored,output);
  assert.equal(restored.name,name);
  for(const [key,value] of Object.entries(expected))assert.deepEqual(restored[key],value,'roundtrip '+key);
 }
 check('ssr://'+b64('vpn.example:443:auth_sha1_v4:aes-256-cfb:tls1.2_ticket_auth:'+b64('fixture:secret')+'/?obfsparam='+b64('cdn.example')+'&protoparam='+b64('123:token')+'&remarks='+b64('Fixture')),
  {proto:'ssr',address:'vpn.example',port:'443',ssr_protocol:'auth_sha1_v4',ssr_method:'aes-256-cfb',ssr_obfs:'tls1.2_ticket_auth',password:'fixture:secret',ssr_obfs_param:'cdn.example',ssr_protocol_param:'123:token'});
 for(const type of ['grpc','kcp','ws']){
  const vm={v:'2',ps:'Fixture',add:'2001:db8::1',port:443,id:'11111111-2222-3333-4444-555555555555',aid:0,scy:'auto',net:type,type:type==='grpc'?'multi':'none',host:'cdn.example',path:'fixture',tls:'tls',sni:'vpn.example',alpn:'h2',fp:'chrome',custom:'retained'};
  const expected={proto:'vmess',address:vm.add,port:'443',uuid:vm.id,type,security:'tls',sni:vm.sni};
  if(type==='grpc')Object.assign(expected,{service_name:'fixture',grpc_mode:'multi'});
  if(type==='kcp')expected.kcp_seed='fixture';
  if(type==='ws')expected.path='fixture';
  check('vmess://'+b64(JSON.stringify(vm)),expected);
 }
 check('warp://license@auto?mode=cfon&country=de&scan=1&rtt=100&ipv=6&dns=1.1.1.1&reserved=1%2C2%2C3',
  {proto:'warp',warp_key:'license',warp_endpoint:'',warp_mode:'psiphon',warp_country:'DE',warp_scan:'1',warp_rtt:'100',warp_ipv:'6',warp_dns:'1.1.1.1',warp_reserved:'1,2,3'});
 check('warp://auto?mode=masque&noize=off&mt=h3',{proto:'warp',warp_mode:'masque',warp_noize:'off',warp_mt:'h3'});
 check('warp://vpn.example:443?mode=wiw',{proto:'warp',warp_endpoint:'vpn.example:443',warp_mode:'gool'});
 check('openconnect://user:p%40ss@vpn.example/office?flavor=gp&group=staff&fingerprint=fixture',
  {proto:'openconnect',user:'user',password:'p@ss',address:'vpn.example',port:'443',oc_path:'/office',oc_flavor:'gp',oc_group:'staff',oc_fpr:'fixture',insecure:'0'});
 check('tailscale://fixture@controlplane.tailscale.com?exit_node=office&hostname=router',
  {proto:'tailscale',ts_key:'fixture',ts_control:'',ts_exit:'office',ts_hostname:'router'});
 check('tailscale://fixture@control.example:8443?hostname=router',{proto:'tailscale',ts_key:'fixture',ts_control:'control.example:8443',ts_hostname:'router'});
 check('mierus://user:p%40ss@[2001:db8::1]?port=4000-4010&protocol=UDP&multiplexing=MULTIPLEXING_HIGH&handshake-mode=HANDSHAKE_STANDARD&profile=Fixture',
  {proto:'mieru',user:'user',password:'p@ss',address:'2001:db8::1',port:'4000',mieru_range:'4000-4010',mieru_transport:'UDP',mieru_mux:'MULTIPLEXING_HIGH',mieru_handshake:'HANDSHAKE_STANDARD'});
 check('sq://user:fixture@vpn.example?sni=cdn.example&udp_mode=datagram&zero_rtt=true',
  {proto:'shadowquic',user:'user',password:'fixture',address:'vpn.example',port:'443',sni:'cdn.example',sq_udp:'datagram',sq_zero_rtt:'1'});
 check('pptp://user:fixture@vpn.example?mppe=0&mtu=1300',{proto:'pptp',user:'user',password:'fixture',address:'vpn.example',port:'1723',pptp_mppe:'0',l2tp_mtu:'1300'});
 check('sstp://user:fixture@vpn.example',{proto:'sstp',user:'user',password:'fixture',address:'vpn.example',port:'443',l2tp_mtu:'1400'});
 check('ss://'+b64('aes-128-gcm:fixture')+'@vpn.example:443?plugin=simple-obfs%3Bobfs%3Dhttp',
  {proto:'shadowsocks',ss_method:'aes-128-gcm',password:'fixture',ss_plugin:'obfs-local',ss_plugin_opts:'obfs=http'});
 check('ss://'+b64('aes-128-gcm:fixture@vpn.example:443'),{proto:'shadowsocks',ss_method:'aes-128-gcm',password:'fixture',address:'vpn.example',port:'443'});
 check('socks5://'+b64('user:fixture')+'@vpn.example:1080?uot=1',{proto:'socks',user:'user',password:'fixture',uot:'1'});
 check('http://user:fixture@vpn.example:443?httpVersion=2&httpNoFallback=1',{proto:'http',user:'user',password:'fixture',http_version:'2',http_no_fallback:'1'});
 check('hysteria://vpn.example:443?auth=fixture&peer=cdn.example&obfsParam=token&alpn=h3&mport=4000-4010&hop_interval=20s&upmbps=10Mbps&downmbps=20Mbps',
  {proto:'hysteria',password:'fixture',sni:'cdn.example',hy1_obfs:'token',alpn:'h3',hy_ports:'4000-4010',hy_hop:'20',hy_up:'10',hy_down:'20'});
 check('hy2://fixture@vpn.example:443?obfs=salamander&obfs-password=token&sni=cdn.example&ports=4000-4010&hopInterval=20s&up=10&down=20',
  {proto:'hysteria2',password:'fixture',sni:'cdn.example',hy2_obfs:'salamander',hy2_obfs_password:'token',hy_ports:'4000-4010',hy_hop:'20',hy_up:'10',hy_down:'20',insecure:'0'});
 check('tuic://11111111-2222-3333-4444-555555555555:fixture@vpn.example:443?sni=cdn.example&alpn=h3&congestion_control=bbr&udp_relay_mode=native&zero_rtt=true&heartbeat=15s',
  {proto:'tuic',uuid:'11111111-2222-3333-4444-555555555555',password:'fixture',sni:'cdn.example',alpn:'h3',cc:'bbr',tuic_udp:'native',tuic_zero_rtt:'1',tuic_heartbeat:'15'});
 check('ssh://user@vpn.example:22?key='+b64('fixture key'),{proto:'ssh',user:'user',password:'',ssh_key:'fixture key'});
 check('anytls://fixture@vpn.example:443?peer=cdn.example&fp=chrome&alpn=h2',{proto:'anytls',password:'fixture',sni:'cdn.example',fp:'chrome',alpn:'h2',insecure:'0'});
 check('snell://fixture@vpn.example:443?version=5&obfs=http&obfs-host=cdn.example',{proto:'snell',snell_psk:'fixture',snell_version:'4',snell_obfs:'http',snell_obfs_host:'cdn.example'});
 check('snell://fixture@vpn.example:443?version=6&mode=1',{proto:'snell',snell_psk:'fixture',snell_version:'6',snell_mode:'1'});
 for(const [scheme,quic] of [['naive+quic','1'],['naive+https','0']])
  check(scheme+'://user:fixture@vpn.example:443?sni=cdn.example',{proto:'naive',user:'user',password:'fixture',naive_quic:quic,sni:'cdn.example'});
 for(const [scheme,proto] of [['balancing','_balancing'],['shunt','_shunt'],['interface','_iface']])
  check(scheme+'://config',{proto});
 assert.equal(api.buildLink({proto:'openvpn',ovpn_profile:' client\n remote vpn.example 1194\n '},name),'client\n remote vpn.example 1194');
 assert.equal(api.buildLink({proto:'unknown'},name),'');
 for(const invalid of ['','not a link','vless://a@host name:443','vless://a@host','vless://a@[2001:db8::1]',
  'ssr://'+b64('bad'),'vmess://'+b64('{bad'),'openconnect://','mieru://user:pass@host?port=1&port=2',
  'mieru://host?port=1','mieru://user:pass@host?port=bad','pptp://user@host','l2tp://user@host',
  'ikev2://host:500','ikev2://user@host:500','ikev2://host:500?credential_kind=unknown',
  'wireguard+file://bad%2Fref@host:51820','wireguard+file://ref@host:51820?presharedkey=fixture',
  'wireguard://fixture@host:51820?psk_file=1']){
  assert.equal(api.parseLink(invalid),null,invalid);
 }
 console.log('Protocol roundtrips: escaped credentials, options, IPv6 and invalid inputs passed');
})();
