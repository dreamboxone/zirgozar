/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const resources = path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources');
const catalog = new Function('baseclass', fs.readFileSync(path.join(resources, 'zirgozar/connectionchecks.js'), 'utf8'))({extend: value => value});
assert.equal(catalog.sites.length, 13);
assert.deepEqual(catalog.selected().map(s => s.id), ['ig', 'reddit', 'x']);
assert.equal(catalog.selected('none').length, 0);
assert.equal(catalog.selected('steam steam invalid').length, 1);
assert.equal(catalog.selected(catalog.sites.map(s => s.id)).length, 4);
assert.equal(catalog.selected('steam')[0].url, 'https://store.steampowered.com');
assert.deepEqual(catalog.selected('radiojavan').map(s=>s.id), ['youtube']);
assert.equal(catalog.selected('youtube')[0].url, 'https://www.youtube.com');
assert.equal(catalog.selected('telegram')[0].url, 'https://telegram.org');
assert.deepEqual(catalog.selected('soft98').map(s => s.id), ['telegram']);
assert.ok(!catalog.sites.some(s => s.id === 'soft98'));
for (const site of catalog.sites.filter(s => !s.mark)) {
	const filename = site.icon || site.id + (site.id === 'arvancloud' ? '.svg' : '.ico');
	const icon = fs.readFileSync(path.join(resources, 'zirgozar/site-icons', filename));
	if (!filename.endsWith('.svg')) assert.ok(['00000100','89504e47'].includes(icon.subarray(0,4).toString('hex')), site.id + ' must contain an ICO or PNG favicon, not an error page');
	else assert.match(icon.toString(), /<svg\b/);
}
assert.equal(catalog.selected('custom', 'My site', 'https://example.com/test#section')[0].url, 'https://example.com/test');
assert.equal(catalog.selected('custom', 'My site', 'javascript:alert(1)').length, 0);
assert.equal(catalog.normalizeUrl('https://user@example.com'), null);
const other = fs.readFileSync(path.join(resources, 'view/zirgozar/other.js'), 'utf8');
assert.doesNotMatch(other, /connection_check_sites|led_enabled/);
const appearance = fs.readFileSync(path.join(resources, 'view/zirgozar/appearance.js'), 'utf8');
const start = appearance.indexOf("s = m.section(form.NamedSection, 'config', 'zirgozar', _('Connection check settings'));");
const end = appearance.indexOf('var titleField =', start);
let saved, change;
const listeners = [], autosaved = [];
const inputs = catalog.sites.map((site, i) => ({value:site.id, checked: i < 4, disabled: false}));
const widget = {classList: {add() {}}, querySelectorAll: () => inputs, addEventListener: (event, fn) => {listeners.push(fn);change=()=>listeners.forEach(listener=>listener());}};
const option = {option:'connection_check_sites', map:{readonly:false}, value() {}, transformChoices() {return {};}, cbid() {return 'sites';}, getValidator() {return this.validate;}};
let control;
const ui = {Select: class {constructor(value, choices, settings) {control=this;assert.equal(settings.widget, 'checkbox'); assert.equal(settings.multiple, true);} render() {this.node=widget;return widget;} setUpdateEvents() {} setChangeEvents() {}}};
let capture;
const document = {
	addEventListener(type, fn) { assert.equal(type, 'click'); capture = fn; },
	removeEventListener(type, fn) { assert.equal(type, 'click'); assert.equal(fn, capture); capture = null; }
};
const visited = [];
new Function('m','form','_','checksites','uci','ui','callAction','document','pui',
	'var s,o,pendingSiteSave=Promise.resolve();\n' + appearance.slice(start,end))(
	{section: () => ({option: () => option})}, {}, s => s, catalog,
	{get: () => saved, set: (config, section, key, value) => {saved=value;}}, ui,
	(name,arg)=>{assert.equal(name,'check_sites');autosaved.push(arg);return Promise.resolve({ok:true});}, document,
	{navigate(href) { visited.push(href); return Promise.resolve(); }});
assert.equal(option.validate('config', ['ig','x','intel','steam']), true);
assert.equal(typeof option.validate('config', ['ig','x','intel','steam','soft98']), 'string');
option.renderWidget('config', 0, ['ig','x','intel','steam']);
assert.deepEqual(control.getValue(), ['ig','reddit','x','youtube']);
option.write('config', control.getValue());
assert.equal(saved, 'ig reddit x youtube', 'saving must read the checkbox widget, not the radio-only Select implementation');
assert.equal(inputs.filter(i => i.disabled).length, catalog.sites.length - 4);
inputs[0].checked=false; change();
assert.equal(inputs.filter(i => i.disabled).length, 0);
const home = '/cgi-bin/luci/admin/services/zirgozar/settings';
let prevented = false;
capture({target:{closest(selector) {
	assert.equal(selector, '.mk-sidebar-link[href]');
	return {href: home};
}}, button:0, preventDefault() { prevented = true; }});
assert.equal(prevented, true);
assert.deepEqual(visited, [], 'navigation waits for the automatic save');
option.write('config', ['youtube','cloudflare']);
assert.equal(saved, 'youtube cloudflare');
assert.deepEqual(option.cfgvalue('config'), ['youtube','cloudflare']);
option.remove('config'); assert.equal(saved, 'none');
assert.deepEqual(option.cfgvalue('config'), []);
setImmediate(()=>{
	assert.deepEqual(autosaved, ['reddit x youtube'], 'checkbox changes save immediately without applying the form');
	assert.deepEqual(visited, [home]);
	assert.equal(capture, null, 'the temporary navigation listener is removed after saving');
});

async function customSiteRemoval() {
	const titleKey = 'connection_check_custom_title';
	const urlKey = 'connection_check_custom_url';
	const sitesKey = 'connection_check_sites';
	const config = { [titleKey]: 'My site', [urlKey]: 'https://example.com/', [sitesKey]: 'youtube custom' };
	const fields = {};
	const notices = [];
	const requests = [];
	let rejectRemove = true, renders = 0;
	const widget = { isConnected: true, replaceWith() { renders++; } };
	const element = (tag, attrs, children) => ({
		tag, children, disabled: attrs.disabled != null, addEventListener(type, listener) { this[type] = listener; }
	});
	const formSection = { option(type, key) {
		const input = { value: config[key], setValue(value) { this.value = value; } };
		return fields[key] = { map: { readonly: false }, formvalue: () => input.value, getUIElement: () => input };
	} };
	const sites = { cbid: () => 'sites', cfgvalue: () => config[sitesKey], load: () => Promise.resolve(), renderWidget() {} };
	const end = appearance.indexOf('var led =', start);
	new Function('s','o','form','_','checksites','uci','ui','callAction','document','queueSiteSave','E', appearance.slice(appearance.indexOf('var titleField =', start), end))(
		formSection, sites, {}, key => key, catalog, {
			get: (pkg, sec, key) => config[key], set: (pkg, sec, key, value) => { config[key] = value; },
			unset: (pkg, sec, key) => { delete config[key]; }
		}, { addNotification: (where, notice) => { notices.push(notice.children); } },
		(name, arg) => { requests.push([name, arg]); return Promise.resolve(rejectRemove ? {error: 'Save failed'} : {ok: true, sites: 'youtube'}); },
		{ getElementById: () => widget }, save => Promise.resolve().then(save).catch(error => { notices.push(error.message); }), element
	);
	const [add, slot] = fields._add_check_site.renderWidget('config').children;
	const remove = slot.children;
	assert.equal(slot.hidden, false);
	remove.click();
	assert.equal(add.disabled, true);
	assert.equal(widget.inert, true);
	await new Promise(resolve => setImmediate(resolve));
	assert.deepEqual(notices, ['Save failed']);
	assert.equal(config[titleKey], 'My site');
	assert.equal(slot.hidden, false);
	assert.equal(remove.disabled, false);

	rejectRemove = false;
	remove.click();
	await new Promise(resolve => setImmediate(resolve));
	assert.deepEqual(requests, [['check_site_custom_remove', ''], ['check_site_custom_remove', '']]);
	assert.deepEqual(config, {[sitesKey]: 'youtube'});
	assert.equal(fields[titleKey].formvalue(), '');
	assert.equal(fields[urlKey].formvalue(), '');
	assert.equal(slot.hidden, true);
	assert.equal(widget.inert, false);
	assert.equal(renders, 1);
	console.log('Custom connection check: removal clears the fields and selection; a failed save preserves the site');
}
customSiteRemoval().catch(error => { console.error(error); process.exitCode = 1; });
console.log('Connection check sites: defaults, URLs, four-site limit, checkbox state and saved choices passed');
