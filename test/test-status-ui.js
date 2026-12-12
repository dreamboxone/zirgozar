/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/status.js'), 'utf8');
function element(tag, attrs, children) {
	const el = { tag, attrs: attrs || {}, children: [], textContent: typeof children === 'string' ? children : '',
		appendChild(child) { this.children.push(child); return child; },
		getAttribute(key) { return this.attrs[key] ?? null; },
		setAttribute(key, value) { this.attrs[key] = value; },
		querySelector(selector) { for (const child of this.children) { if (child.id === selector.slice(1)) return child; const found = child.querySelector?.(selector); if (found) return found; } return null; }
	};
	el.id = el.attrs.id;
	if (Array.isArray(children)) el.children = children;
	let text = typeof children === 'string' ? children : '';
	Object.defineProperty(el, 'textContent', { get: () => text + el.children.map(child => child.textContent || '').join(''), set: value => { text=String(value); el.children=[]; } });
	Object.defineProperty(el, 'firstChild', { get: () => text ? {textContent:text} : el.children[0] });
	el.removeChild = child => { if(text) text=''; else el.children.splice(el.children.indexOf(child),1); };
	return el;
}
let language = 'fa', requests = 0, finish;
const storage = new Map();
const api = new Function('rpc', 'i18n', 'pui', 'E', 'document', 'Node', 'window', 'uci', 'L', source.slice(0, source.indexOf('\nreturn baseclass.extend(')) + '\nreturn {coreName, coreTile, coreCard, statusMessage, badge, bindMainSwitch, mainSwitchChanged, syncMainSwitch, savedUsagePeriod, usageTotals, usageCard, socialCheck, check, line, shortcut, ispToggle, setEnabled: function(value) {usageEnabled=value;renderUsage();}, setScope: function(nodes) {scope=nodes;}, setTraffic: function(data) {usageData=data;renderUsage();}};')(
	{ declare: spec => spec.method === 'check' ? () => { requests++; return new Promise(resolve => { finish = resolve; }); } : () => Promise.resolve({}) },
	{ tr: value => value, get: () => language }, { ms: value => value + ' ms', icon: name => element('span', {class:'mk-ico', name}, '') }, element, { getElementById: () => null, createTextNode: text => ({textContent:text}) }, class Node {},
	{ requestAnimationFrame() {}, localStorage: { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value) } }, { get: () => '0' },
	{ url: (...parts) => '/' + parts.join('/') }
);
assert.equal(api.coreName('xray', '/usr/libexec/zirgozar/xray-patterniha'), 'Xray (patterniha)');
assert.equal(api.coreName('xray', '/usr/libexec/zirgozar/xray'), 'Xray');
assert.equal(api.coreName('xray'), 'Xray');
assert.equal(api.coreName('sing-box-lx', '/usr/libexec/zirgozar/sing-box-lx'), 'sing-box-lx');
const coreCard = api.coreCard();
api.setScope([coreCard]);
api.coreTile('Xray (patterniha)', '26.12.1', true, { bridge: 'openvpn', bridge_version: '2.7.8' });
assert.equal(coreCard.children[0].attrs.class, 'pwp-usage-title');
assert.deepEqual(coreCard.children[0].children.map(el => el.textContent), ['', 'Core']);
const details = coreCard.querySelector('#pwp-core-details');
const coreRows = () => details.children.map(row => row.children.map(el => el.textContent));
assert.deepEqual(coreRows(), [['Traffic routing core', 'Xray (patterniha)', '26.12.1'], ['VPN core', 'OpenVPN', '2.7.8']]);
assert.equal(coreCard.querySelector('#pwp-core-v').textContent, 'RUNNING');
api.coreTile('Xray', '26.12.1', true, { bridge: 'zgz-ikev2' });
assert.deepEqual(coreRows()[1], ['VPN core', 'ikev2']);
api.coreTile('Xray', '26.12.1', true);
assert.deepEqual(coreRows()[1], ['VPN core', 'Xray', '26.12.1']);
api.coreTile('Xray', '26.12.1', true, { bridge: 'WireGuard (kernel)' }, false);
assert.deepEqual(coreRows(), [['VPN core', 'WireGuard (kernel)']]);
api.coreTile('sslocal', '1.25.0', true, { bridge: 'sslocal', bridge_version: '1.25.0' }, false);
assert.deepEqual(coreRows(), [['VPN core', 'sslocal', '1.25.0']]);
api.coreTile('-', '', null);
assert.deepEqual(coreRows(), [['Traffic routing core', '-'], ['VPN core', '-']]);
const nodeShortcut = api.shortcut('settings', 'Choose node', 'cbi-zirgozar-config-node', true);
const nodeRow = api.line('Node name', 'pwp-node', nodeShortcut);
const nodeValue = nodeRow.children[1];
assert.equal(nodeValue.attrs.dir, 'ltr');
assert.equal(nodeValue.children[0].querySelector('#pwp-node').id, 'pwp-node');
assert.equal(nodeValue.children[1], nodeShortcut);
assert.match(nodeShortcut.attrs.href, /settings#cbi-zirgozar-config-node$/);

const ispToggle = api.ispToggle();
const ispRow = api.line('Internet', 'pwp-isp', ispToggle);
api.setScope([ispRow]);
api.syncMainSwitch({wan_isp: 'Iran Telecommunication Company'});
assert.equal(ispToggle.attrs['aria-expanded'], 'false');
assert.equal(ispToggle.children[0].attrs.name, 'eye-off');
ispToggle.attrs.click();
assert.equal(ispToggle.attrs['aria-expanded'], 'true');
assert.equal(ispToggle.children[0].attrs.name, 'eye');
assert.equal(ispRow.querySelector('#pwp-isp').textContent, 'مخابرات ایران');
ispToggle.attrs.click();
assert.equal(ispToggle.attrs['aria-expanded'], 'false');
assert.equal(ispToggle.children[0].attrs.name, 'eye-off');
assert.equal(ispRow.querySelector('#pwp-isp').textContent, '-');

const traffic = { today: { up: 1e9, down: 2e9 }, week: { up: 4e9, down: 8e9 }, month: { up: 99e9, down: 99e9 }, days: [
	{ d: '2026-09-17', up: 900e9, down: 900e9 }, { d: '2026-09-18', up: 2e9, down: 3e9 }, { d: '2026-10-17', up: 1e9, down: 2e9 }
] };
assert.deepEqual(api.usageTotals(traffic, 'month'), { up: 3e9, down: 5e9 });
const usage = api.usageCard(); api.setScope([usage]); api.setTraffic(traffic);
assert.equal(usage.children.find(child => child.tag === 'a').attrs.href, '/admin/services/zirgozar/other#cbi-zirgozar-config-stats_enabled');
assert.equal(usage.querySelector('#pwp-usage-total').textContent, '3.00');
assert.equal(usage.querySelector('#pwp-period-today').attrs['aria-selected'], 'true');
usage.querySelector('#pwp-period-week').attrs.click();
assert.equal(usage.querySelector('#pwp-usage-up').textContent, '4.00');
assert.equal(usage.querySelector('#pwp-usage-down').textContent, '8.00');
assert.equal(usage.querySelector('#pwp-usage-total').textContent, '12.00');
usage.querySelector('#pwp-period-month').attrs.click();
assert.equal(api.savedUsagePeriod(), 'month');
storage.set('zirgozar.usage.period', 'invalid');
assert.equal(api.savedUsagePeriod(), 'today');
storage.set('zirgozar.usage.period', 'month');
assert.equal(usage.querySelector('#pwp-usage-total').textContent, '8.00');
api.setTraffic(null); assert.equal(usage.querySelector('#pwp-usage-total').textContent, '—');
assert.equal(usage.querySelector('#pwp-period-month').textContent, '۳۰ر');
api.setEnabled(false);
for (const key of ['up','down','total']) assert.equal(usage.querySelector('#pwp-usage-' + key).textContent, 'Disabled');
assert.equal(usage.querySelector('#pwp-period-month').disabled, true);
api.setEnabled(true);
assert.equal(usage.querySelector('#pwp-period-month').disabled, false);
language = 'en'; assert.equal(api.usageCard().querySelector('#pwp-period-month').textContent, '1m');
const social = api.socialCheck('site', 'Instagram', 'instagram', '#df458e', 'https://www.instagram.com'); api.setScope([social]);
const pending = social.attrs.click(); social.attrs.click(); assert.equal(requests, 1); assert.equal(social.disabled, true);
finish({ms:321,ttfb_ms:123,http_code:200});
pending.then(async () => {
	assert.equal(social.querySelector('#site-v').textContent, '123 ms'); assert.equal(social.disabled, false);
	assert.equal(social.querySelector('#site-v').title, 'Total request time: 321 ms\nHTTP 200');
	const failed = social.attrs.click(); finish({ms:0,http_code:403}); await failed;
	assert.equal(social.querySelector('#site-v').textContent, 'HTTP 403');
	const refused = social.attrs.click(); finish({ms:250,http_code:403}); await refused;
	assert.equal(social.querySelector('#site-v').textContent, '250 ms');
	assert.equal(social.querySelector('#site-v').title, 'Total request time: 250 ms\nHTTP 403');
	assert.match(social.querySelector('#site-v').className, /mk-wait/);
	console.log('Status cards passed: real URL results, duplicate prevention, GB totals, 7/30-day ranges and languages');
}).catch(error => { console.error(error); process.exitCode=1; });

let switchValue='0';
const switchOption={formvalue:()=>switchValue,getUIElement:()=>({setValue:value=>{switchValue=value;}})};
api.syncMainSwitch({enabled:false}); api.bindMainSwitch(switchOption,'config');
assert.equal(api.badge({enabled:false}).textContent,'Main switch is off');
switchValue='1'; api.mainSwitchChanged('1');
assert.equal(api.badge({enabled:false}).textContent,'Switch on pending apply');
api.syncMainSwitch({enabled:false}); assert.equal(switchValue,'1','polling preserves pending edits');
api.syncMainSwitch({enabled:true});
assert.equal(api.badge({enabled:true,connected:true}).textContent,'Connected');
switchValue='0'; api.mainSwitchChanged('0');
assert.equal(api.badge({enabled:true,connected:true}).textContent,'Switch off pending apply');
api.syncMainSwitch({enabled:false});
assert.equal(api.badge({enabled:false}).textContent,'Main switch is off');
api.syncMainSwitch({enabled:true}); assert.equal(switchValue,'1','untouched switch follows external changes');
api.syncMainSwitch({}); assert.equal(switchValue,'1');
assert.equal(api.badge({}).textContent,'Status unavailable');
for (const connectivity of ['checking', 'failed', 'unknown']) {
	const badge = api.badge({enabled:true,running:true,status:'ready',connected:false,connectivity});
	assert.equal(badge.textContent,'Tunnel running');
	assert.doesNotMatch(badge.attrs.class, /warn|error|\bok\b/, 'unverified connectivity is neutral');
}
assert.equal(api.badge({enabled:true,running:true,status:'failed',connected:false}).textContent,'Could not connect');
assert.equal(api.badge({enabled:true,running:true,status:'starting',connected:false}).textContent,'Starting…');
console.log('Main switch: pending changes, applied state, external changes and unavailable status passed');
const emptyList = 'No enabled configs are available. Add or enable a manual config or a subscription.';
assert.equal(api.statusMessage({connected:true,message:emptyList}), '');
assert.equal(api.statusMessage({connected:false,message:emptyList}), emptyList);
assert.equal(api.statusMessage({connected:true,message:'There is no node list yet: empty'}), '');
assert.equal(api.statusMessage({connected:true,message:'DNS protection failed'}), 'DNS protection failed');
console.log('Connected status hides only obsolete list warnings');


const stateStorage = new Map();
const stateCache = new Function('rpc', 'i18n', 'window', source.slice(0, source.indexOf('\nreturn baseclass.extend(')) + '\nreturn { cachedState, rememberState };')(
	{ declare: () => () => Promise.resolve({}) }, {tr: value => value},
	{sessionStorage: {getItem: key => stateStorage.get(key), setItem: (key, value) => stateStorage.set(key, value)}}
);
assert.equal(stateCache.cachedState(), null);
stateCache.rememberState({enabled:true, connected:true, server:'Home', core_name:'Xray', core_version:'26.10.31', message:'Old warning', password:'secret'});
assert.deepEqual(stateCache.cachedState(), {enabled:true, connected:true, server:'Home', core_name:'Xray', core_version:'26.10.31', stale:true});
assert.equal(api.badge({enabled:true, connected:true, stale:true}).textContent, 'Status unavailable');
stateCache.rememberState({});
assert.equal(stateCache.cachedState().connected, true, 'empty responses preserve the last valid snapshot');
stateCache.rememberState({enabled:false, connected:false, core_running:false});
assert.equal(stateCache.cachedState().connected, false, 'disconnection replaces the previous connection');
stateStorage.set('zirgozar.dashboard.state.v1', '{broken');
assert.equal(stateCache.cachedState(), null);
stateStorage.set('zirgozar.dashboard.state.v1', JSON.stringify({time:Date.now()-86400001,state:{enabled:true}}));
assert.equal(stateCache.cachedState(), null, 'expired snapshots are ignored');
console.log('Dashboard cache: connection, disconnection, invalid responses, private fields and expiry passed');

api.bindMainSwitch({getUIElement() {throw new Error('form is still mounting');}}, 'config');
assert.doesNotThrow(() => api.syncMainSwitch({enabled:true}));
console.log('Dashboard state can refresh before the settings form finishes mounting');
const countryStorage = new Map();
let images = [];
const orb = element('div', {id:'pwp-country-orb'}, [element('span', {}, 'globe')]);
orb.getAttribute = key => orb.attrs[key];
function exitApi() {
 return new Function('rpc','i18n','window','document','E', source.slice(0, source.indexOf('\nreturn baseclass.extend(')) + '\nreturn {renderExit,retainedExitCountry};')(
  {declare:()=>()=>Promise.resolve({})}, {tr:v=>v,get:()=> 'en'},
  {localStorage:{getItem:k=>countryStorage.get(k),setItem:(k,v)=>countryStorage.set(k,v)}},
  {getElementById:()=>orb}, (tag,attrs)=>{const img=element(tag,attrs);images.push(img);return img;});
}
const flags=exitApi();
flags.renderExit({exit_cc:'FI'});
assert.equal(orb.children[0].textContent,'globe','placeholder stays until first flag loads');
images[0].attrs.load({target:images[0]});
const finnishFlag=orb.children[0];
flags.renderExit({exit_cc:''});
flags.renderExit({enabled:false});
assert.equal(orb.children[0],finnishFlag,'empty responses and disconnect preserve flag');
assert.equal(exitApi().retainedExitCountry(''),'FI','last country survives page reload');
flags.renderExit({exit_cc:'DE'});
const failedImage=images.at(-1);
failedImage.attrs.error();
assert.equal(orb.children[0],finnishFlag,'failed replacement keeps previous flag');
flags.renderExit({exit_cc:'DE'});
const germanFlag=images.at(-1);
germanFlag.attrs.load({target:germanFlag});
assert.equal(orb.children[0],germanFlag,'loaded new country replaces flag');
flags.renderExit({exit_cc:'FR'});
const staleImage=images.at(-1);
flags.renderExit({exit_cc:'DE'});
staleImage.attrs.load({target:staleImage});
assert.equal(orb.children[0],germanFlag,'outdated image cannot replace latest country');
console.log('Country flag: retained across empty responses, disconnect and reload; safe image replacement passed');
