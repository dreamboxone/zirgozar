/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
 */
'use strict';
const assert = require('node:assert/strict');
const { capture } = require('./luci-helpers.cjs');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/node.js'), 'utf8');
const api = capture(source, ["parseLink","buildLink","blankNode","AETHER_FIELDS","aetherExitNodes","readAetherCountries"], { view: { extend: value => value }, rpc: { declare: () => () => Promise.resolve({}) }, i18n: { tr: value => value } });
const exitNodes = api.aetherExitNodes;
assert.deepEqual(exitNodes([
	{ '.name': 'v1', name: 'Saved VLESS', link: 'vless://id@example.com:443' },
	{ '.name': 'wg1', link: '[Interface]\nPrivateKey = key\n[Peer]\nPublicKey = peer' },
	{ '.name': 'awg', link: '[Interface]\nJc = 4' },
	{ '.name': 'off', enabled: '0', link: 'trojan://pass@example.com:443' },
	{ '.name': 'hy', link: 'hysteria2://pass@example.com:443' },
	{ '.name': 'self', link: 'aether://?protocol=masque' }
], 'self'), [ { tag: 'v1', label: 'Saved VLESS' }, { tag: 'wg1', label: 'wg1' } ]);
assert.deepEqual(exitNodes([{ '.name': 'v1', link: 'vless://id@example.com:443' }], 'v1'), []);
assert.match(source, /aetherExitNodes\(uci\.sections\('zirgozar', 'node'\), sid\)/);
const example = 'aether://?protocol=wg-over-masque&scan=balanced&ip=v4&transport=h2&outer=162.159.198.204%3A443#aether';
const f = api.parseLink(example);
assert.equal(f.proto, 'aether');
assert.equal(f.aether_protocol, 'wg-over-masque');
assert.equal(f.aether_outer, '162.159.198.204:443');
assert.equal(f.aether_transport, 'h2');
assert.equal(api.buildLink(f, f.name), example);
for (const protocol of ['wg', 'masque', 'gool', 'mim', 'wg-over-masque']) {
	const original = 'aether://?protocol=' + protocol + '&ip=both&outer=%5B2001%3Adb8%3A%3A1%5D%3A443&tor=only&custom=value#test';
	const parsed = api.parseLink(original);
	const roundtrip = api.parseLink(api.buildLink(parsed, parsed.name));
	assert.deepEqual(roundtrip, parsed);
	assert.equal(roundtrip.rest.custom, 'value');
}
console.log('Aether form import and export passed, including unknown parameters and IPv6');

const pasted = 'aether://?protocol=masque&transport=h2&scan=verified&ip=v4&sni=www.cloudflare.com &fingerprint=semi-python&api_ech=0&perf=low#Aether-H2';
const imported = api.parseLink(pasted);
assert.ok(imported, 'Pasted Aether link opens the structured editor');
for (const [key, value] of Object.entries({ protocol: 'masque', transport: 'h2', scan: 'verified', ip: 'v4', sni: 'www.cloudflare.com', fingerprint: 'semi-python', api_ech: '0', perf: 'low' }))
	assert.equal(imported['aether_' + key], value, key);
assert.equal(imported.name, 'Aether-H2');
assert.deepEqual(api.parseLink(api.buildLink(imported, imported.name)), imported);
assert.equal(api.parseLink(pasted + '\n' + example), null, 'Several links remain in the text editor');
assert.equal(api.parseLink(pasted.replace('www.cloudflare.com ', 'www.cloud flare.com')), null);
console.log('Pasted Aether query spacing opens the form and preserves settings');
const shared = api.buildLink(imported, imported.name);
assert.match(shared, /[?&]api_ech=0(?:&|#|$)/);
assert.match(shared, /[?&]perf=low(?:&|#|$)/);
assert.equal(imported.aether_api_ech, '0');
assert.equal(imported.aether_perf, 'low');
// Fixtures from PattN AetherFmt tests, including chained hops and exit settings.
for (const link of [
	'aether://162.159.198.1:443?protocol=masque&scan=verified&ip=both&transport=h2&fingerprint=semi-python#Pinned',
	'aether://?protocol=wg&scan=balanced&ip=v4#Scan',
	'aether://?protocol=gool&scan=balanced&ip=v4&outer=162.159.192.1%3A2408&inner=162.159.192.5%3A894#Hops',
	'aether://?protocol=masque&scan=verified&ip=v4&transport=h2&tor=chain&tor_bridges=auto&tor_relays=auto#Tor',
	'aether://?protocol=masque&scan=verified&ip=v4&transport=h2&fm=%7B%22tcp%22%3A%5B%5D%7D&dialMode=code-1#Mask'
]) {
	const node = api.parseLink(link);
	assert.ok(node, link);
	assert.deepEqual(api.parseLink(api.buildLink(node, node.name)), node);
}
console.log('PattN links round-trip, including preservation of perf and api_ech');

const fields = source.match(/var AETHER_EXTRA = '([^']+)'/)[1].split(' ');
const advanced = 'aether://?protocol=masque&scan=verified&' + fields.map((k, i) => k + '=' + encodeURIComponent('test:' + i)).join('&');
const parsedAdvanced = api.parseLink(advanced);
assert.deepEqual(api.parseLink(api.buildLink(parsedAdvanced, parsedAdvanced.name)), parsedAdvanced);
for (const [i, key] of fields.entries()) assert.equal(parsedAdvanced['aether_' + key], 'test:' + i, key);
console.log('All Aether 2.4 advanced fields survive form import and export');

const form = { Value: Symbol('editable'), ListValue: Symbol('fixed'), Flag: Symbol('flag') };
const options = {};
function field(type, name, label) {
	const option = { type, label, choices: [], cfgvalue() { return ''; },
		dependencies: [], depends(...args) { this.dependencies.push(args); },
		value(key, title) { this.choices.push([key, title]); } };
	options[name] = option;
	return option;
}
const editor = source.slice(source.indexOf('var aetherChoices ='), source.indexOf("o = s.option(form.ListValue, 'aether_exit_node'"));
function renderOptions(capabilities, fields) {
	new Function('form', 's', 'field', '_', 'AETHER_FIELDS', 'i18n', 'f', 'data', 'var o;\n' + editor)(
		form, { option: field }, field, value => value, api.AETHER_FIELDS, { get: () => 'en' },
		fields, [null, null, null, null, null, null, [], capabilities]);
	return { ...options };
}
renderOptions([], { aether_sni: 'my.example' });
const sni = options.aether_sni;
assert.equal(sni.label, 'MASQUE SNI');
assert.equal(sni.type, form.Value, 'suggestions leave the field editable');
assert.equal(sni.placeholder, 'chatgpt.com');
assert.match('masque', sni.dependencies[0][0]._aether_protocol);
assert.doesNotMatch('wg', sni.dependencies[0][0]._aether_protocol);
assert.equal(options._aether_advanced.cfgvalue(), '0', 'a saved SNI does not open advanced options');
assert.deepEqual(sni.choices.map(([host]) => host), [
	'chatgpt.com', 'www.chatgpt.com', 'chat.openai.com', 'ws.chatgpt.com',
	'android.chat.openai.com', 'tcr9i.chat.openai.com', 'chess.com', 'openai.com'
]);
const customSni = { ...imported, aether_sni: 'my.example' };
assert.equal(api.parseLink(api.buildLink(customSni, imported.name)).aether_sni, 'my.example');
assert.doesNotMatch(api.buildLink({ ...customSni, aether_sni: '' }, imported.name), /[?&]sni=/);
const newAether = api.parseLink(api.buildLink({ ...api.blankNode(), proto: 'aether' }, 'New'));
assert.deepEqual([
	newAether.aether_protocol, newAether.aether_transport, newAether.aether_scan,
	newAether.aether_ip, newAether.aether_sni, newAether.aether_psiphon, newAether.aether_region,
	newAether.aether_endpoint
], ['masque', 'h2', 'balanced', 'v4', 'chatgpt.com', 'chain', '', '']);
const saved = api.parseLink('aether://?protocol=masque&psiphon=off&region=NL');
assert.match(api.buildLink(saved, ''), /[?&]psiphon=off&region=NL/);
assert.equal(options.aether_region.dependencies[0][0]._proto, 'aether');
console.log('MASQUE SNI is editable in basic Aether options and shows the Zirgozar default');
const modern = api.parseLink('aether://?protocol=wg-over-masque&handshake_via=DE&opener=stun&nat64=NL%2CGB&sni=one.example%2Ctwo.example');
const roundTrip = api.parseLink(api.buildLink(modern, 'Modern'));
assert.deepEqual([roundTrip.aether_handshake_via, roundTrip.aether_opener, roundTrip.aether_nat64, roundTrip.aether_sni],
	['DE', 'stun', 'NL,GB', 'one.example,two.example']);
assert.equal(api.parseLink('aether://?protocol=warp').aether_protocol, 'wg');

assert.equal(newAether.aether_exit_loc, '');
const country = api.parseLink('aether://?protocol=masque&exit_loc=DE&region=DE');
assert.equal(country.aether_exit_loc, 'DE');
assert.match(api.buildLink(country, ''), /[?&]exit_loc=DE/);
for (const value of ['', 'auto']) {
	const cleared = api.buildLink({...country,aether_exit_loc:value,aether_region:value}, '');
	assert.doesNotMatch(cleared, /[?&](exit_loc|region)=/);
}
assert.equal(options.aether_exit_loc.default, 'auto');
assert.equal(options.aether_region.default, 'auto');
assert.equal(options.aether_exit_loc.validate('fixture','auto'), true);
assert.equal(options.aether_region.validate('fixture','auto'), true);
console.log('Aether country defaults and explicit reset to Auto passed');

const draft = api.parseLink('aether://?protocol=masque&exit_loc=DE&region=DE');
const countryMap = (exit, region, advanced = true) => ({lookupOption: key => [{
	isActive: () => key === '_aether_region' || advanced,
	formvalue: () => key === '_aether_exit_loc' ? exit : region
}]});
api.readAetherCountries(countryMap('auto','auto'), 'fixture', draft);
assert.doesNotMatch(api.buildLink(draft, ''), /[?&](exit_loc|region)=/);
api.readAetherCountries(countryMap('SE','NL'), 'fixture', draft);
assert.match(api.buildLink(draft, ''), /[?&]exit_loc=SE/);
assert.match(api.buildLink(draft, ''), /[?&]region=NL/);
api.readAetherCountries(countryMap('auto','auto',false), 'fixture', draft);
assert.match(api.buildLink(draft, ''), /[?&]exit_loc=SE/);
assert.doesNotMatch(api.buildLink(draft, ''), /[?&]region=/);
console.log('Unsaved active country widgets replace stale values without clearing hidden country policy');

const oldCaps = ['--handshake-via', '--enable-grease-sigalgs'];
const fields254 = { aether_scan: 'stealth', aether_handshake_via: 'DE', aether_enable_grease_sigalgs: '1', aether_psiphon_tactics: '1' };
const oldForm = renderOptions(oldCaps, fields254);
assert.ok(oldForm.aether_enable_grease_sigalgs);
const map = { lookupOption: key => key == '_aether_ip' ? [ { formvalue: () => 'v6' } ] : [] };
assert.notEqual(oldForm.aether_handshake_via.validate.call({ map }, 'test', 'DE'), true);
delete options.aether_enable_grease_sigalgs;
const newForm = renderOptions(oldCaps.concat(['handshake-ipv6', 'grease-sigalgs-default',
	'h3-gateway-list', '--psiphon-tactics', 'AETHER_PSIPHON_READY_SECS']), fields254);
assert.equal(newForm.aether_enable_grease_sigalgs, undefined);
assert.equal(fields254.aether_enable_grease_sigalgs, '1');
assert.ok(!newForm.aether_scan.choices.some(([key]) => key === 'stealth'));
assert.equal(newForm.aether_handshake_via.validate.call({ map }, 'test', 'socks5://[::1]:1080'), true);
assert.notEqual(newForm.aether_handshake_via.validate.call({ map }, 'test', 'http://example.test:0'), true);
const h2Map = { lookupOption: key => key == '_aether_transport' ? [{ formvalue: () => 'h2' }] : [] };
assert.equal(newForm.aether_handshake_via.validate.call({ map: h2Map }, 'test', 'DE'), 'Handshake via requires MASQUE over HTTP/3.');
assert.equal(newForm.aether_handshake_via.validate.call({ map: h2Map }, 'test', ''), true);
assert.ok(newForm.aether_handshake_via.dependencies.some(([deps]) => !deps._aether_transport));
assert.deepEqual(newForm.aether_psiphon_tactics.choices.map(([key]) => key), ['auto', 'on', 'off']);
assert.equal(newForm.aether_psiphon_tactics.cfgvalue(), 'on');
assert.match(newForm.aether_scan.description, /fixed list/);
for (const family of ['v4', 'v6', 'both']) {
	const link = 'aether://?protocol=masque&transport=h3&ip=' + family +
		'&handshake_via=socks5%3A%2F%2F%5B%3A%3A1%5D%3A1080&psiphon_ready_secs=90';
	const node = api.parseLink(link);
	assert.deepEqual(api.parseLink(api.buildLink(node, node.name)), node);
}
