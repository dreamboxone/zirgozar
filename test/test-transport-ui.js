/* SPDX-License-Identifier: AGPL-3.0-or-later */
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
