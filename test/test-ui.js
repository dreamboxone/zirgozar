/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
 */
'use strict';
require('./test-checksites.js');
require('./test-status-ui.js');
require('./test-status-freshness.js');
require('./test-home-ui.js');
require('./test-nodes-ui.js');
require('./test-balancing-ui.js');
require('./test-node-picker.js');
require('./test-node-save.js');
require('./test-i18n.js');
require('./test-update-check.js');
require('./test-routing-ui.js');
require('./test-bpf.js');
require('./test-toml.js');
require('./test-node-load.js');
require('./test-presets.js');
require('./test-transport-ui.js');
require('./test-xdrive.js');

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const resources = path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources');

const settings = fs.readFileSync(path.join(resources, 'view/zirgozar/settings.js'), 'utf8');
const routingCoreOption = new Function('form', '_',
	settings.slice(settings.indexOf('function routingCoreOption('), settings.indexOf('\nreturn view.extend(')) + '\nreturn routingCoreOption;');
const unavailable = { xray: false, xray_patterniha: false, singbox: false, singbox_lx: false };
for (const [installed, expected, saved, shown] of [
	[ { ...unavailable, xray: true }, ['xray'], 'xray-patterniha', 'xray' ],
	[ { ...unavailable, singbox: true }, ['singbox'], 'sing-box', 'singbox' ],
	[ { ...unavailable, singbox_lx: true }, ['singbox-lx'], 'singbox', 'singbox-lx' ],
	[ { ...unavailable, xray_patterniha: true }, ['xray-patterniha'], 'xray', 'xray-patterniha' ],
	[ { xray: true, xray_patterniha: true, singbox: true, singbox_lx: true },
	  ['xray', 'xray-patterniha', 'singbox', 'singbox-lx'], 'singbox-lx', 'singbox-lx' ],
	[ unavailable, [], 'xray', 'No core installed' ],
	[ null, [], 'xray', 'Could not check installed cores.' ]
]) {
	const choices = [];
	const field = { value: key => choices.push(key) };
	const ListValue = function() {};
	const DummyValue = function() {};
	ListValue.prototype.cfgvalue = () => saved;
	routingCoreOption({ ListValue, DummyValue }, text => text)({
		taboption(tab, type, name) {
			assert.equal(tab, 'main');
			assert.equal(type, expected.length ? ListValue : DummyValue);
			assert.equal(name, expected.length ? 'core_engine' : '_routing_core_status');
			return field;
		}
	}, installed);
	assert.deepEqual(choices, expected);
	assert.equal(field.cfgvalue('config'), shown);
}

const logfa = new Function('baseclass', fs.readFileSync(path.join(resources, 'zirgozar/logfa.js'), 'utf8'))({ extend: value => value });
for (const [file, pattern, prefix] of [
	['zgz-dns', /dns_failed "([^"]+)"/g, 'DNS protection failed: '],
	['zgz-cores', /self_fail "([^"]+)"/g, 'update: ']
]) {
	const script = fs.readFileSync(path.join(__dirname, '../package/zirgozar/files', file), 'utf8');
	for (const match of script.matchAll(pattern)) {
		const message = prefix + match[1];
		assert.match(logfa.sentence(message), /[\u0600-\u06ff]/);
		assert.ok(!logfa.sentence(message).includes(match[1]), message);
	}
}
assert.equal(logfa.line('2026-10-17 16:00:33: DNS is isolated from the system upstream settings (port 1054)'),
	'1405/07/25 16:00:33: DNS از تنظیمات سرورهای بالادستی سیستم جدا شده است (پورت 1054)');
assert.equal(logfa.sentence('update: unknown diagnostic 192.0.2.1:443'), 'به‌روزرسانی: unknown diagnostic 192.0.2.1:443');
assert.equal(logfa.line('2026-11-23 21:20:40: core rejected configuration: 2026/11/23 17:50:37.629748 [Info] infra/conf/serial: Reading config: &{Name:/var/etc/zirgozar.nogeo.json Format:json}'),
	'1405/09/02 21:20:40: هسته پیکربندی را رد کرد: [اطلاعات] خواندن کانفیگ: /var/etc/zirgozar.nogeo.json (فرمت JSON)');
assert.equal(logfa.sentence('core rejected configuration: Failed to start: main: failed to load config files: [/var/etc/zirgozar.nogeo.json] > infra/conf: failed to build outbound config with tag proxy > infra/conf: vless without TLS or other encryption is prohibited unless the server address is a private IP or domain'),
	'هسته پیکربندی را رد کرد: راه‌اندازی ناموفق بود. خروجی «proxy» در کانفیگ /var/etc/zirgozar.nogeo.json رد شد: Xray استفاده از VLESS بدون TLS یا رمزنگاری دیگر را فقط برای IP یا دامنه خصوصی مجاز می‌داند.');
assert.equal(logfa.sentence('core rejected configuration: Xray 26.11.9 (Xray, Penetrates Everything.) 676eaf6 (go1.27.3 linux/arm)'),
	'هسته پیکربندی را رد کرد: Xray 26.11.9، شناسه ساخت 676eaf6، Go 1.27.3 (linux/arm)');
assert.equal(logfa.sentence('core rejected configuration: 2026/11/23 17:50:37.629748 [Warning] unfamiliar diagnostic'),
	'هسته پیکربندی را رد کرد: 2026/11/23 17:50:37.629748 [Warning] unfamiliar diagnostic');
console.log('Persian runtime logs passed: DNS protection and update failures');

const logSource = fs.readFileSync(path.join(resources, 'view/zirgozar/log.js'), 'utf8');
const logBox = new Function('rpc', 'i18n', 'E', logSource.slice(0, logSource.indexOf('\nreturn view.extend(')) + '\nreturn box;');
for (const lang of ['fa', 'en']) {
	const box = logBox({ declare: () => () => {} }, { tr: value => value, get: () => lang }, (tag, attrs) => ({ tag, attrs }))();
	assert.equal(box.attrs.dir, lang === 'fa' ? 'rtl' : 'ltr');
	if (lang === 'fa') assert.ok(box.attrs.style.includes('text-align:right'));
}
console.log('Runtime and node log directions passed: Persian RTL, English LTR');

// A small DOM stand-in lets the shipped renderer run without a browser.
function element(tag, attrs, children) {
	return { tag, attrs, children: children || [],
		appendChild(child) { this.children.push(child); } };
}

const source = fs.readFileSync(path.join(resources, 'zirgozar/ui.js'), 'utf8');
const { capture } = require('./luci-helpers.cjs');
function sharedHelpers(names, dependencies = {}) {
    return capture(source, names, {
        baseclass: { extend: value => value }, rpc: { declare: () => () => Promise.resolve({}) },
        i18n: { tr: value => value }, navigation: { mount() {}, navigate() {} }, ...dependencies
    });
}
const { matchControlHeight: matchHeight } = sharedHelpers(['matchControlHeight']);
let headerHeight = 58, headerWrites = 0;
const languageControl = { style: { height: '', setProperty(name, value, priority) { assert.equal(name, 'height'); assert.equal(priority, 'important'); this.height = value; headerWrites++; } } };
const themeControl = { getBoundingClientRect: () => ({ height: headerHeight }) };
matchHeight(languageControl, themeControl);
assert.equal(languageControl.style.height, '58px');
matchHeight(languageControl, themeControl);
assert.equal(headerWrites, 1);
headerHeight = 48; matchHeight(languageControl, themeControl);
assert.equal(languageControl.style.height, '48px');
headerHeight = 0; matchHeight(languageControl, themeControl);
assert.equal(languageControl.style.height, '48px');
console.log('Language selector matches theme control height and follows size changes');
const ui = new Function('baseclass', 'rpc', 'i18n', 'L', 'E', 'navigation', source)(
	{ extend: value => value }, { declare: () => () => Promise.resolve({}) },
	{ tr: value => value },
	{ toArray: value => value == null ? [] : Array.isArray(value) ? value : [value] },
	element, {mount(){}, navigate(){}}
);

function render(option, value) {
	option.cbid = () => 'new-config';
	ui.checkboxes(option);
	return option.renderWidget('new-config', 0, value);
}

// LuCI does not create keylist until option.value() is called. An empty
// balancing candidate list must still allow the new config page to render.
assert.equal(render({}, undefined).children.length, 0);
assert.equal(render({ keylist: [], vallist: [] }, []).children.length, 0);

const choices = { keylist: ['node-a', 'node-b'], vallist: ['First node', 'Second node'] };
const box = render(choices, ['node-b']);
assert.equal(box.children.length, 2);
assert.equal(box.children[0].children[0].attrs.checked, null);
assert.equal(box.children[1].children[0].attrs.checked, '');
assert.equal(box.children[1].children[1].children, 'Second node');
assert.equal(render({ keylist: ['node-a'] }, 'node-a').children[0].children[1].children, 'node-a');
assert.equal(render({ keylist: ['node-a'], default: ['node-a'] }, undefined)
	.children[0].children[0].attrs.checked, '');

console.log('Config checkbox rendering passed: missing, empty, populated and default choices');

// A missing or stale preference follows LuCI; explicit choices remain intact.
for (const [saved, expected] of [[null, 'auto'], ['auto', 'auto'], ['old', 'auto'], ['dark', 'dark'], ['light', 'light']]) {
    const { themeMode } = sharedHelpers(['themeMode'], { localStorage: { getItem: () => saved } });
    assert.equal(themeMode(), expected);
}
assert.equal(sharedHelpers(['themeMode'], { localStorage: {
    getItem: () => { throw new Error('Storage unavailable'); }
} }).themeMode(), 'auto');
console.log('Theme preferences passed: follow by default, explicit modes and unavailable storage');
function themedElement() {
	const classes = new Set(), properties = new Map();
	return { isConnected: true, parentElement: null,
		classList: { toggle: (name, on) => on ? classes.add(name) : classes.delete(name), contains: name => classes.has(name), remove: name => classes.delete(name) },
		style: { getPropertyValue: name => properties.get(name), setProperty: (name, value) => properties.set(name, value) },
		appendChild() {}, remove() {} };
}
let hostDark = false, preference = 'auto', removedThemeTimer = false;
let modernColor = null, modernPixels = [255, 255, 255, 255];
const themeBody = themedElement(), themeRoot = themedElement();
themeRoot.parentElement = themeBody;
const synchronize = sharedHelpers(['followTheme'], {
    E: () => themedElement(),
    document: { body: themeBody, querySelector: () => null,
        createElement: () => ({ getContext: () => ({ fillRect() {}, getImageData: () => ({ data: modernPixels }) }) }) },
    getComputedStyle: () => ({ backgroundColor: modernColor || (hostDark ? 'rgb(24, 24, 24)' : 'rgb(255, 255, 255)'),
        color: hostDark ? 'rgb(240, 240, 240)' : 'rgb(30, 30, 30)', borderTopColor: 'rgb(90, 90, 90)',
        borderRadius: '16px', padding: '0px', boxShadow: 'none', fontSize: '14px', fontWeight: '400', fontFamily: 'sans-serif' }),
    localStorage: { getItem: () => preference },
    window: { setInterval: () => 1, clearInterval: id => { assert.equal(id, 1); removedThemeTimer = true; } }
}).followTheme(themeRoot);
synchronize();
assert.ok(themeRoot.classList.contains('mk-follow'));
assert.ok(!themeRoot.classList.contains('mk-dark'));
assert.equal(themeRoot.style.getPropertyValue('--zgz-card-radius'), '16px');
assert.equal(themeRoot.style.getPropertyValue('--zgz-card-padding'), '20px');
assert.equal(themeRoot.style.getPropertyValue('--zgz-button-radius'), '16px');
assert.equal(themeRoot.style.getPropertyValue('--zgz-control-radius'), '16px');
assert.equal(themeBody.style.getPropertyValue('--zgz-font'), 'sans-serif');
hostDark = true; synchronize();
assert.ok(themeRoot.classList.contains('mk-dark'));
assert.ok(themeBody.classList.contains('pwp-dark'));
assert.equal(themeBody.style.getPropertyValue('--zgz-panel'), 'rgb(24, 24, 24)');
modernColor = 'lab(100% 0 0)'; synchronize();
assert.ok(!themeRoot.classList.contains('mk-dark'));
modernColor = 'lab(8% 0 -7)'; modernPixels = [24, 24, 24, 255]; synchronize();
assert.ok(themeRoot.classList.contains('mk-dark'));
preference = 'light'; synchronize();
assert.ok(!themeRoot.classList.contains('mk-follow'));
assert.ok(!themeBody.classList.contains('pwp-follow'));
themeRoot.isConnected = false; synchronize();
assert.ok(removedThemeTimer);
assert.ok(!themeBody.classList.contains('pwp-dark'));
console.log('Theme synchronization passed: host changes, modal colours, manual opt-out and navigation cleanup');
function paletteTheme(panel, text, accent, onAccent) {
	const root = themedElement(); root.parentElement = themedElement();
    const sync = sharedHelpers(['followTheme'], {
        E: (tag, attrs) => { assert.equal(typeof tag, 'string'); return Object.assign(themedElement(), { attrs }); },
        document: { body: themedElement() },
        getComputedStyle: node => Object.assign({ backgroundColor: panel, color: text, borderTopColor: text,
            borderRadius: '12px', padding: '16px', boxShadow: 'none', fontSize: '14px', fontWeight: '500', fontFamily: 'sans-serif' },
            node.attrs?.style?.includes('--brand') ? { backgroundColor: accent, color: onAccent } : {}),
        localStorage: { getItem: () => 'auto' }, window: { setInterval: () => 1 }
    }).followTheme(root);
	sync();
	return name => root.style.getPropertyValue('--zgz-' + name);
}
const legacyPalette = paletteTheme('rgb(245, 245, 245)', 'rgb(0, 0, 0)', 'rgb(255, 255, 255)', 'rgb(51, 119, 204)');
assert.equal(legacyPalette('accent'), 'rgb(51, 119, 204)', 'OpenWrt white button surfaces must not become white accent text');
assert.equal(legacyPalette('on-accent'), 'rgb(255, 255, 255)');
const materialPalette = paletteTheme('rgb(255, 255, 255)', 'rgb(0, 0, 0)', 'rgb(93, 192, 210)', 'rgb(255, 255, 255)');
assert.equal(materialPalette('accent'), 'rgb(93, 192, 210)', 'Keep the host button colour');
assert.equal(materialPalette('on-accent'), '#000', 'Light native buttons need dark labels');
assert.notEqual(materialPalette('accent-ink'), materialPalette('accent'), 'Accent text needs a stronger shade on white cards');
const darkPalette = paletteTheme('rgb(37, 37, 38)', 'rgb(230, 230, 230)', 'rgb(96, 105, 201)', 'rgb(255, 255, 255)');
assert.equal(darkPalette('accent'), 'rgb(96, 105, 201)');
assert.notEqual(darkPalette('accent-ink'), darkPalette('accent'), 'Accent text needs a lighter shade on dark cards');
console.log('Native theme contrast passed: OpenWrt white buttons, Material light buttons and Argon dark cards');
assert.equal(ui.uptimeText(0), '00:00:00');
assert.equal(ui.uptimeText(90061.9), '1 day 01:01:01');
assert.equal(ui.uptimeText(null), '-');
assert.equal(ui.uptimeText(-1), '-');

// Entering the app in a new session must not reload an already current UI.
const { BUILD: installedBuild, OWN_FILES: ownedFiles } = sharedHelpers(['BUILD','OWN_FILES']);
const reloadRequests = ownedFiles.length + 1;
async function cacheCase(installed, stamp, seen, repeats = 1) {
	const local = new Map(seen ? [['zirgozar-ui', seen]] : []), session = new Map();
	const storage = map => ({ getItem: key => map.get(key) || null,
		setItem: (key, value) => map.set(key, value) });
	let fetched = 0, reloaded = 0;
    const { freshen } = sharedHelpers(['freshen'], {
        window: { localStorage: storage(local), sessionStorage: storage(session) },
        L: { env: { base_url: '/resources', resource_version: 'test' }, resource: file => file },
        fetch: () => { fetched++; return Promise.resolve({ ok: true }); },
        location: { reload: () => { reloaded++; } }
    });
	for (let i = 0; i < repeats; i++) freshen(installed, stamp);
	await new Promise(resolve => setImmediate(resolve));
	return { fetched, reloaded };
}
(async () => {
	assert.deepEqual(await cacheCase(installedBuild, 'same', 'same'), { fetched: 0, reloaded: 0 });
	assert.deepEqual(await cacheCase(installedBuild.replace(/-r(\d+)$/, '-$1'), 'same', 'same'), { fetched: 0, reloaded: 0 });
	assert.deepEqual(await cacheCase(installedBuild.replace(/-r(\d+)$/, (match, n) => { assert.equal(match, '-r' + n); return '-r' + (Number(n) + 1); }), 'same', 'same'), { fetched: reloadRequests, reloaded: 1 });
	assert.deepEqual(await cacheCase(installedBuild, 'new', 'old', 2), { fetched: reloadRequests, reloaded: 1 });
	assert.deepEqual(await cacheCase(installedBuild, 'first', null, 2), { fetched: reloadRequests, reloaded: 1 });
	assert.deepEqual(await cacheCase(installedBuild.replace(/-r(\d+)$/, (match, n) => { assert.equal(match, '-r' + n); return '-r' + (Number(n) + 1); }), 'first', null, 2), { fetched: reloadRequests, reloaded: 1 });
	assert.deepEqual(await cacheCase('', '', null), { fetched: 0, reloaded: 0 });
	console.log('UI cache refresh passed: first fingerprint, updates and hotpatches reload once');
	let now = 0, tick, reads = 0, removed = false;
	const uptimeNode = { isConnected: true, textContent: '' };
	const sync = ui.uptimeTicker(uptimeNode,
		() => { reads++; return reads === 1 ? Promise.resolve({ uptime: 8 }) : Promise.reject(new Error('offline')); },
		() => now, { add: (callback, interval) => { tick = callback; assert.equal(interval, 1); },
			remove: callback => { assert.equal(callback, tick); removed = true; } });
	sync(100);
	now = 1000; await tick();
	assert.equal(uptimeNode.textContent, '00:01:41');
	assert.equal(reads, 0);
	now = 61000; await tick();
	assert.equal(uptimeNode.textContent, '00:00:08');
	now = 121000; await tick();
	assert.equal(uptimeNode.textContent, '00:01:08');
	now = 124000; await tick();
	assert.equal(uptimeNode.textContent, '00:01:11');
	uptimeNode.isConnected = false; await tick();
	assert.equal(removed, true);
	console.log('Live uptime passed: advances without page refresh, resyncs after reboot, survives RPC failure and stops on navigation');
})().catch(error => { console.error(error); process.exitCode = 1; });

require('./test-dns-form.js');

require('./test-info-cache.js');

require('./test-navigation.js');


async function checkAdditionalModules(read, assert) {
	const languages = [], notifications = [];
	const translate = { tr: value => value, setLang: value => languages.push(value) };
	const element = (tag, attrs, children) => ({ tag, attrs, children });
	const extend = { extend: value => value };
	const clients = new Function('view', 'baseclass', 'uci', 'ui', 'i18n', 'frame', 'L', 'E', read('zirgozar/clients.js'))(
		extend, extend, { load: pkg => { assert.equal(pkg, 'zirgozar'); return Promise.resolve(); },
			get: (pkg, section, key) => { assert.equal(pkg + '/' + section + '/' + key, 'zirgozar/config/lang'); return 'fa'; } },
		{ addNotification: (...args) => notifications.push(args) }, translate, { page: value => value },
		{ url: (...parts) => '/' + parts.join('/') }, element
	);
	assert.equal(clients.url('dashboard'), '/admin/services/zirgozar/users');
	for (const section of ['dashboard', 'details', 'wifi', 'firewall', 'bandwidth']) {
		const handlers = { load() { assert.equal(this, handlers); return 'loaded'; },
			render(data) { assert.equal(this, handlers); return data; } };
		const page = clients.view(section, handlers);
		assert.equal(await page.load(), 'loaded');
		const [nav, content] = page.render('loaded');
		assert.equal(nav.tag, 'nav');
		assert.equal(nav.attrs['aria-label'], 'User Management');
		const active = nav.children.filter(link => link.attrs['aria-current'] === 'page');
		assert.equal(active.length, 1);
		assert.equal(active[0].attrs.href, clients.url(section === 'details' ? 'dashboard' : section));
		assert.equal(content.children, 'loaded');
	}
	assert.deepEqual(languages, ['fa', 'fa', 'fa', 'fa', 'fa']);
	const table = element('table', {}, []);
	const scroll = clients.scrollTable(table, 'Devices');
	assert.equal(scroll.attrs.role, 'region');
	assert.equal(scroll.attrs.tabindex, '0');
	assert.equal(scroll.attrs['aria-label'], 'Devices');
	assert.equal(scroll.children, table);
	const result = { success: true };
	assert.equal(clients.checkResult(result), result);
	for (const [response, firewall] of [[null, false], [{success: 1}, false],
		[{error: 'Disable firewall flow offloading before applying client policies.'}, true],
		[{error: 'Disable hardware flow offloading before applying client policies.'}, true]]) {
		let caught;
		try { clients.checkResult(response); } catch (error) { caught = error; }
		assert.ok(caught instanceof Error);
		assert.equal(caught.firewallSettings, firewall);
		clients.showError(caught);
		const notice = notifications[notifications.length - 1];
		assert.equal(notice[2], 'danger');
		assert.equal(notice[1].children.length, firewall ? 3 : 1);
		if (firewall) assert.equal(notice[1].children[2].attrs.href, '/admin/network/firewall');
	}
	const qr = new Function('baseclass', 'document', read('zirgozar/qr.js'))(extend, {
		createElementNS(ns, tag) {
			assert.equal(ns, 'http://www.w3.org/2000/svg');
			assert.equal(tag, 'svg');
			return { attrs: {}, setAttribute(key, value) { this.attrs[key] = value; } };
		}
	});
	const small = qr.encode('hello');
	assert.equal(small.length, 21);
	assert.ok(small.every(row => row.length === 21 && row.every(bit => typeof bit === 'boolean')));
	assert.deepEqual(qr.encode('hello'), small);
	assert.notDeepEqual(qr.encode('world'), small);
	for (const [ox, oy] of [[0, 0], [14, 0], [0, 14]]) {
		for (let y = 0; y < 7; y++) for (let x = 0; x < 7; x++) {
			const border = x === 0 || x === 6 || y === 0 || y === 6;
			const center = x >= 2 && x <= 4 && y >= 2 && y <= 4;
			assert.equal(small[oy + y][ox + x], border || center);
		}
	}
	assert.ok(qr.encode('آزمون فارسی').length >= 21);
	assert.ok(qr.encode('x'.repeat(2800)).length > 100);
	assert.equal(qr.encode('x'.repeat(4000)), null);
	assert.equal(qr.svg('x'.repeat(4000)), null);
	const svg = qr.svg('hello', 160);
	assert.equal(svg.attrs.viewBox, '0 0 29 29');
	assert.equal(svg.attrs.width, 160);
	assert.equal(svg.attrs.height, 160);
	assert.equal(svg.attrs['shape-rendering'], 'crispEdges');
	assert.ok(svg.innerHTML.includes('<rect width="29" height="29" fill="#fff"/>'));
	assert.equal((svg.innerHTML.match(/h1v1h-1z/g) || []).length, small.flat().filter(Boolean).length);
	assert.ok(qr.svg('<script>alert(1)</script>').innerHTML.indexOf('<script>') < 0);
	const nodeSource = read('view/zirgozar/node.js');
	async function load(search, uci, calls) {
		const rpc = { declare: spec => (...args) => {
			calls.push([spec.method, ...args]);
			if (spec.method === 'nodes') return Promise.resolve({ nodes: [{tag:'manual'}, {tag:'profile', sources:['file:saved']}] });
			if (spec.method === 'nodeorigins') return Promise.resolve({ origins: {manual:'manual'} });
			return Promise.resolve({});
		}};
		const view = new Function('view', 'rpc', 'i18n', 'window', 'uci', 'pui', 'URLSearchParams', nodeSource)(
			extend, rpc, translate, {location:{search}}, uci, {loadInfo: (key, fn) => { assert.ok(key); return fn(); }, infoRevision: () => ''}, URLSearchParams
		);
		return view.load();
	}
	let calls = [];
	let data = await load('?new=file', {load: () => Promise.resolve('config')}, calls);
	assert.equal(data[0], 'config');
	assert.deepEqual(calls, []);
	data = await load('?new=file', {load: () => Promise.reject(new Error('offline'))}, calls);
	assert.equal(data[0], null);
	assert.deepEqual(calls, []);
	data = await load('?sid=profile', {load: () => Promise.resolve('config'), get: () => '{"outbounds":[]}'}, calls);
	assert.deepEqual(calls, []);
	assert.equal(data[0], 'config');
	calls = [];
	data = await load('?new=1', {load: () => Promise.resolve('config')}, calls);
	assert.deepEqual(data[3], {profile:'saved', manual:'manual'});
	assert.ok(calls.some(call => call[0] === 'nodeorigins' && call[1] === 'manual'));
	assert.ok(calls.some(call => call[0] === 'balancingnodes'));
}

checkAdditionalModules(name => fs.readFileSync(path.join(resources, name), 'utf8'), assert)
	.then(() => console.log('Client navigation, accessible tables, failure handling, offline QR and complete node loading passed'))
	.catch(error => { console.error(error); process.exitCode = 1; });


async function checkLogAndAcl(read, assert) {
	const translate = { tr: value => value, get: () => language, setLang: value => { language = value; } };
	let language = 'en', logEnabled = '1', logData = {text:'first\n<script>literal</script>\n', core:'core first\ncore last\n'};
	const timers = [], polls = [], boxes = [], deletes = [], copies = [], requests = [];
	const element = (tag, attrs, children) => {
		const item = {tag, attrs, children, textContent:'', scrollTop:0};
		if (tag === 'pre') boxes.push(item);
		return item;
	};
	const extend = {extend: value => value};
	const log = new Function('view','rpc','poll','uci','i18n','pui','logfa','window','E',read('view/zirgozar/log.js'))(
		extend, {declare: spec => (...args) => {
			requests.push([spec.method, ...args]);
			if (spec.method === 'log') return Promise.resolve(logData);
			logData = {};
			return Promise.resolve({});
		}}, {add: (fn, delay) => { assert.equal(delay, 5); polls.push(fn); }},
		{load: () => Promise.resolve('config'), get: (pkg, section, key) => {
			assert.equal(pkg, 'zirgozar'); assert.equal(section, 'config');
			return key === 'lang' ? language : logEnabled;
		}},
		translate, {page: value => value, card: (...args) => args[3],
			copyBtn: fn => { copies.push(fn); return element('button'); },
			btn: (label, style, fn) => { assert.equal(label,'Delete'); assert.equal(style,'danger mk-small'); deletes.push(fn); return element('button'); }},
		{text: () => { throw new Error('translation unavailable'); }, core: value => value},
		{setTimeout: fn => timers.push(fn)}, element);
	assert.deepEqual(await log.load(), [{}, 'config']);
	log.render();
	assert.equal(boxes.length, 2);
	assert.equal(boxes[0].attrs.dir, 'ltr');
	boxes[0].scrollTop = 42;
	await polls[0]();
	assert.equal(boxes[0].textContent, '<script>literal</script>\nfirst');
	assert.equal(boxes[0].scrollTop, 42);
	assert.equal(copies[1](), 'core last\ncore first');
	await deletes[0]();
	assert.ok(requests.some(r => r[0] === 'action' && r[1] === 'clear_log'));
	assert.equal(boxes[0].textContent, 'Nothing has been logged yet.');
	logEnabled = '0';
	await deletes[1]();
	assert.ok(requests.some(r => r[0] === 'action' && r[1] === 'clear_core_log'));
	assert.equal(boxes[1].textContent, 'The node log is switched off in Settings → Log.');
	language = 'fa';
	logData = {text:'untranslated',core:'core'};
	log.render();
	await polls[1]();
	assert.equal(boxes[2].attrs.dir, 'rtl');
	assert.equal(boxes[2].textContent, 'untranslated');
	assert.equal(timers.length, 2);
	assert.equal(log.handleSave, null);

	const options = new Map(), sorted = [];
	function makeOption(key) {
		const option = {keylist: [], value(value) { this.keylist.push(value); }, depends() {}};
		options.set(key, option);
		return option;
	}
	const form = {Map: class {
		constructor(pkg) { assert.equal(pkg, 'zirgozar'); }
		section() { return {tab() {}, option: (...args) => makeOption(args[1]),
			taboption: (...args) => {
				assert.ok(['main', 'proxy'].includes(args[0]));
				return makeOption(args[2]);
			}}; }
		render() { return Promise.resolve('map'); }
	}};
	const acl = new Function('view','form','rpc','uci','i18n','pui','E',read('view/zirgozar/acl.js'))(
		extend, form, {declare: spec => () => spec.method === 'lan' ?
			Promise.resolve({interfaces:[{dev:'br-lan',net:'lan'}]}) : Promise.reject(new Error('offline'))},
		{load: () => Promise.resolve('config'), get: () => 'en',
			sections: (pkg,type) => {
				assert.equal(pkg, 'zirgozar');
				assert.ok(['acl_rule', 'node'].includes(type));
				return type === 'acl_rule' ? [{interface:'old-lan'}] : [{'.name':'office',name:'Office'}];
			}},
		translate, {loadInfo: (key, fn) => {assert.ok(key);return fn();},
			sortable: (...args) => sorted.push(args), page: value => value}, element);
	const data = await acl.load();
	assert.deepEqual(data, [{interfaces:[{dev:'br-lan',net:'lan'}]}, {}, 'config']);
	assert.deepEqual(await acl.render(data), ['map']);
	assert.deepEqual(sorted, [['map','zirgozar']]);
	assert.deepEqual(options.get('interface').keylist, ['', 'br-lan', 'old-lan']);
	assert.deepEqual(options.get('node').keylist, ['office']);
	const validateSource = options.get('sources').validate;
	for (const value of ['','192.0.2.4','192.0.2.0/24','192.0.2.1-192.0.2.9','02:00:00:00:00:01','ipset:lanlist'])
		assert.equal(validateSource('rule', value), true);
	for (const value of ['192.0.2.256','192.0.2.0/33','192.0.2.1/24-192.0.2.9','bad-mac','ipset:','192.0.2.1;other'])
		assert.notEqual(validateSource('rule', value), true);
	for (const key of ['tcp_no_redir_ports','udp_no_redir_ports','tcp_redir_ports','udp_redir_ports']) {
		const validate = options.get(key).validate;
		assert.equal(validate('rule','80, 443, 1000:2000'),true);
		assert.notEqual(validate('rule','80;443'),true);
		assert.notEqual(validate('rule','invalid'),true);
	}
}

checkLogAndAcl(name => fs.readFileSync(path.join(resources, name), 'utf8'), assert)
	.then(() => console.log('Complete log rendering and ACL form validation passed'))
	.catch(error => { console.error(error); process.exitCode = 1; });
