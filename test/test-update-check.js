/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { capture } = require('./luci-helpers.cjs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/update.js'), 'utf8');
const body = source.slice(source.indexOf('function checking('), source.indexOf('\nfunction checkUpdate('));
const checking = new Function('checkAsked', 'checkKey', 'CHECK_JOB', body + '\nreturn checking;')(Date.now(), 'core:xray', 'Checking for new versions');
for (const job of ['', 'Checking for new versions', 'Checking for new versions: xray']) {
	assert.ok(checking({job}, 'core:xray'));
	for (const key of ['core:sing-box', 'core:haproxy', 'core:xray-patterniha', 'app'])
		assert.ok(!checking({job}, key), `${job}: ${key} must stay still`);
}
const idle = new Function('checkAsked', 'checkKey', 'CHECK_JOB', body + '\nreturn checking;')(0, '', 'Checking for new versions');
assert.ok(!idle({job:'Checking for new versions'}, 'core:sing-box'));
assert.ok(idle({job:'Checking for new versions: haproxy'}, 'core:haproxy'));
assert.ok(!idle({job:'Checking for new versions: haproxy'}, 'core:xray'));
for (const key of ['core:xray', 'core:sing-box', 'core:haproxy', 'all-cores'])
	assert.ok(idle({job:'Checking for new versions: all-cores'}, key));
assert.ok(!idle({job:'Checking for new versions: all-cores'}, 'app'));
console.log('Update checks: only the selected component animates, including generic transitional jobs');
const workingSource = source.slice(source.indexOf('function working('), source.indexOf('\nfunction holdButtons('));
const policy = new Function(
	'var actAsked=0, checkAsked=0, checkKey="", CHECK_JOB="Checking for new versions";' +
	body + workingSource + '\nreturn {working, jobKey, startCheck: () => { checkAsked = Date.now(); }};')();
assert.ok(!policy.working({}));
assert.ok(policy.working({job:'Checking for new versions: all-cores'}));
assert.ok(policy.working({job:'Updating all cores', core_batch_active:'check'}));
assert.ok(policy.working({job:'Updating all cores', core_batch_active:'xray 1 2'}));
assert.equal(policy.jobKey('Installing all cores'), 'cores-install-all');
assert.equal(policy.jobKey('Updating all cores'), 'cores-update-all');
policy.startCheck();
assert.ok(policy.working({}), 'manual install locks before the router acknowledges the check');

String.prototype.format = function(...values) {
	return String(this).replace(/%s/g, () => values.shift());
};

class Element {
	constructor(tag, attrs, content) {
		this.tag = tag;
		this.attrs = attrs;
		this.dataset = {};
		this.children = (Array.isArray(content) ? content : [content]).flat().filter(Boolean);
		this.style = { setProperty: (name, value) => { this.style[name] = value; } };
		const classes = new Set((attrs.class || '').split(' '));
		this.classList = { add: name => classes.add(name), contains: name => classes.has(name) };
		this.children.forEach(child => { if (child instanceof Element) child.parent = this; });
	}
	get firstChild() { return this.children[0]; }
	get lastElementChild() { return this.children.filter(child => child instanceof Element).at(-1); }
	get textContent() { return this.children.map(child => child instanceof Element ? child.textContent : child).join(''); }
	set textContent(text) { this.children = [text]; }
	appendChild(child) { if (child instanceof Element) child.parent = this; this.children.push(child); }
	removeChild(child) { this.children.splice(this.children.indexOf(child), 1); }
	remove() { this.parent.removeChild(this); }
	setAttribute(name, value) { this.attrs[name] = value; }
	querySelector(selector) {
		return descendants(this).find(el => '[data-note="' + el.attrs['data-note'] + '"]' === selector);
	}
}

function descendants(el) {
	return el.children.filter(child => child instanceof Element).flatMap(child => [child, ...descendants(child)]);
}

function mockPage(language = 'en', complete = false) {
	const E = (tag, attrs, content) => new Element(tag, attrs, content);
	const app = E('div', {}), cores = E('div', {}), deps = E('div', {});
	let now = 100000, reply = {}, reloads = 0;
	const calls = [], timers = [];
	const window = { localStorage: { setItem() {} }, setTimeout(fn) { timers.push(fn); return timers.length; } };
	const document = {
		getElementById: id => ({'pwp-app':app, 'pwp-cores':cores, 'zgz-deps':deps})[id],
		querySelector: selector => app.querySelector(selector) || cores.querySelector(selector) || deps.querySelector(selector),
		querySelectorAll: selector => [...descendants(app), ...descendants(cores), ...descendants(deps)].filter(el =>
			selector === '.pwp-vsel' ? el.tag === 'select' : el.tag === 'button')
	};
	const i18n = { tr: key => key, get: () => language, dir: () => language === 'fa' ? 'rtl' : 'ltr',
		setLang: value => assert.equal(value, language) };
	const pui = {
		btn: (label, tone, click, icon) => E('button', {class:'mk-btn ' + tone, click}, [
			E('i', {class:'mk-ico', icon}), E('span', {}, label)
		]),
		bytes: String,
		card: (title, icon, color, body) => E('section', {title, icon, color}, body),
		detailsToggle: () => E('button', {}),
		page: content => E('main', {}, content)
	};
	let state, refresh;
	const rpc = { declare: def => (...args) => {
		calls.push([def.method, ...args]);
		return reply instanceof Error && def.method !== 'system' ? Promise.reject(reply) : Promise.resolve(def.method === 'system' ? state : reply);
	} };
	const L = {url: () => '/log'};
	const updater = complete ? new Function('E', 'i18n', 'pui', 'rpc', 'window', 'document', 'L',
		'view', 'form', 'uci', 'poll', source)(E, i18n, pui, rpc, window, document, L,
		{extend: definition => definition}, {
			Map: class {
				section() { return {option: () => ({})}; }
				render() { return Promise.resolve(E('form', {})); }
			}
		}, {get: () => language, load: async () => 'zirgozar'},
		{add: (callback, interval) => { assert.equal(interval, 10); refresh = callback; }})
		: capture(source, ['render','latestLxVersions','latestXrayVersions','renderDeps','checking','working','jobKey','checkUpdate','act','noteFor','downloadProgress','noRoom'], {
            E,i18n,pui,rpc,window,document,L,view:{extend:definition=>definition},
            Date:{now:()=>now},location:{reload(){reloads++;}}
        });
	const row = (key) => key === 'app' ? app.firstChild : cores.querySelector('[data-note="' + key + '"]').parent;
	const button = (key, icon) => descendants(row(key)).find(el => el.tag === 'button' && el.dataset.icon === icon);
	return { ...updater, row, button, app, cores, deps, calls, timers, document,
        finishCheck:()=>{now+=5001;}, advance:ms=>{now+=ms;}, respond:value=>{reply=value;}, reloads:()=>reloads,
		refresh: next => { state = next; return refresh(); } };
}

const latestPre = {tag:'v1.14.3-lx.25-rc.2',pre:true};
const latestStable = {tag:'v1.14.3-lx.24',pre:false};
const lxVersions = [latestPre, {tag:'v1.14.3-lx.25-rc.1',pre:true}, latestStable, {tag:'v1.14.3-lx.23',pre:false}];
const xrayVersions = [{tag:'v26.11.2',pre:true},{tag:'v26.11.1',pre:true},{tag:'v26.10.31',pre:false},{tag:'v26.10.30',pre:false},{tag:'v26.1.23',pre:false}];
const lx = {name:'sing-box-lx', arch_ok:true, installed:true, ours:true, version:'1.14.3-lx.23', latest:'1.14.3-lx.24', update:true};
const openvpn = {name:'openvpn', arch_ok:true, installed:true, ours:true, version:'2.7.8', latest:'2.7.10', update:true};
const haproxy = {name:'haproxy', arch_ok:true, installed:false, latest:'3.2.28'};
const xray = {name:'xray', arch_ok:true, installed:true, ours:true, version:'26.10.31', latest:'26.10.31'};
const data = (overrides = {}, cores = [openvpn, haproxy, lx, xray]) => ({
	cores: {
		app: {version:'5.9.18-r2', latest:'5.9.19-r1', update:true},
		cores, used_bytes: 3 * 1073741824, singbox_lx_versions:lxVersions, xray_versions:xrayVersions
	},
	...overrides
});
const chips = row => descendants(row).filter(el => el.classList.contains('mk-chip'));
const actions = row => descendants(row).filter(el => el.tag === 'button');
const notes = (page, key) => page.row(key).querySelector('[data-note="' + key + '"]').textContent;
const label = button => button.lastElementChild.textContent;

async function test() {
	const complete = mockPage('en', true);
	assert.equal(await complete.load(), 'zirgozar');
	await complete.render();
	await complete.refresh(data());
	assert.equal(label(complete.button('core:openvpn', 'download')), 'Update');
	await complete.refresh(data({job:'Installing openvpn', progress:30}));
	assert.equal(label(complete.button('core:openvpn', 'download')), '30%');
	assert.ok(complete.button('core:openvpn', 'download').disabled);

	const page = mockPage();
	page.render(data());
	assert.match(page.cores.children.at(-1).textContent, /Storage used by Zirgozar3072\.0 MB/);
	assert.match(page.cores.children.at(-2).textContent, /Free space/);
	assert.deepEqual(page.latestLxVersions(lxVersions), [latestPre, latestStable]);
	assert.deepEqual(page.latestLxVersions([]), []);
	assert.deepEqual(page.latestXrayVersions(xrayVersions).map(v => v.tag), ['v26.11.2','v26.10.31','v26.1.23']);
	assert.equal(page.latestXrayVersions([{tag:'26.1.23',pre:false}]).length, 1);
	for (const [key, latest, old] of [['app','5.9.19-r1','5.9.18-r2'],['core:openvpn','2.7.10','2.7.8']]) {
		const row = page.row(key);
		assert.equal(chips(row).length, 1);
		assert.ok(chips(row)[0].classList.contains('info'));
		assert.match(chips(row)[0].textContent, new RegExp(latest));
		assert.ok(!row.textContent.includes(old));
		assert.equal(label(page.button(key,'download')), 'Update');
	}
	const remove = page.button('core:openvpn','trash');
	assert.equal(remove.textContent, '');
	assert.equal(remove.children.length, 1);
	assert.equal(remove.attrs['aria-label'], 'Remove');
	const missingKey = 'core:haproxy';
	assert.equal(chips(page.row(missingKey))[0].textContent, 'not installed');
	const installButton = page.button(missingKey, 'download');
	await installButton.attrs.click();
	assert.ok(page.button(missingKey, 'download').disabled, 'install stays disabled immediately after the click');
	page.render(data());
	assert.ok(page.button(missingKey, 'download').disabled, 'install stays disabled while the backend job is not visible yet');
	await actions(page.row(missingKey))[0].attrs.click();
	page.render(data({job:'Checking for new versions: haproxy'}));
	assert.equal(chips(page.row(missingKey))[0].textContent, 'not installed');
	page.finishCheck();
	page.render(data());
	assert.equal(chips(page.row(missingKey))[0].textContent, '\u20663.2.28\u2069');
	assert.ok(!chips(page.row(missingKey))[0].classList.contains('ok'));
	assert.equal(label(page.button(missingKey,'download')), 'Install');
	assert.ok(!page.cores.textContent.includes('Up to date'));

	const lxKey = 'core:sing-box-lx';
	const lxSelect = () => descendants(page.row(lxKey)).find(el => el.tag === 'select');
	assert.equal(lxSelect().value, '');
	assert.deepEqual(lxSelect().children.map(option => option.textContent), ['Automatic','1.14.3-lx.25-rc.2 (pre-release)','1.14.3-lx.24']);
	assert.equal(actions(page.row(lxKey)).filter(b => b.dataset.icon === 'download').length, 1);
	await page.button(lxKey,'download').attrs.click();
	assert.deepEqual(page.calls.at(-1), ['action','core_install','sing-box-lx']);
	lxSelect().attrs.change({target:{value:latestPre.tag}});
	assert.equal(label(page.button(lxKey,'download')), 'Install');
	page.render(data());
	assert.equal(lxSelect().value, latestPre.tag);
	await page.button(lxKey,'download').attrs.click();
	assert.deepEqual(page.calls.at(-1), ['action','core_install','sing-box-lx@' + latestPre.tag]);
	lxSelect().attrs.change({target:{value:latestStable.tag}});
	assert.equal(label(page.button(lxKey,'download')), 'Update');
	await page.button(lxKey,'download').attrs.click();
	assert.deepEqual(page.calls.at(-1), ['action','core_install','sing-box-lx@' + latestStable.tag]);
	lxSelect().attrs.change({target:{value:''}});
	page.render(data({}, [{...lx, version:'1.14.3-lx.25-rc.2', update:false}]));
	assert.equal(label(page.button(lxKey,'download')), 'Reinstall');
	await page.button(lxKey,'download').attrs.click();
	assert.deepEqual(page.calls.at(-1), ['action','core_install','sing-box-lx@' + latestPre.tag]);
	page.render(data());
	const xraySelect = descendants(page.row('core:xray')).find(el => el.tag === 'select');
	xraySelect.attrs.change({target:{value:'v26.1.23'}});
	await page.button('core:xray','download').attrs.click();
	assert.deepEqual(page.calls.at(-1), ['action','core_install','xray@v26.1.23']);

	const fa = mockPage('fa');
	const openvpnKey = 'core:openvpn';
	fa.render(data({job:'Installing openvpn', progress:30}));
	assert.equal(label(fa.button(openvpnKey,'download')), '30٪');
	assert.equal(fa.button(openvpnKey,'download').style['--zgz-install-progress'], '30%');
	assert.ok(fa.button(openvpnKey,'download').disabled);
	assert.equal(notes(fa, openvpnKey), '');
	assert.equal(label(fa.button(lxKey,'download')), 'Update');

	fa.render(data({job:'Installing openvpn', progress:-1}));
	assert.ok(fa.button(openvpnKey,'download').classList.contains('mk-running'));
	assert.ok(!fa.button(openvpnKey,'download').classList.contains('zgz-install-progress'));
	fa.render(data({job:'Installing openvpn', progress:20}));
	assert.equal(label(fa.button(openvpnKey,'download')), '20٪');
	fa.render(data({}, [{...openvpn, version:'2.7.10', update:false}]));
	assert.equal(label(fa.button(openvpnKey,'download')), 'Reinstall');
	assert.ok(chips(fa.row(openvpnKey))[0].classList.contains('ok'));
	assert.ok(!fa.button(openvpnKey,'download').disabled);
	assert.ok(!fa.button(openvpnKey,'download').classList.contains('zgz-install-progress'));
	assert.equal(notes(fa, openvpnKey), '');
	await fa.button(openvpnKey,'download').attrs.click();
	assert.deepEqual(fa.calls.at(-1), ['action','core_install','openvpn@reinstall']);
	fa.render(data({core_result:'openvpn ok reinstall 1234'}, [{...openvpn, version:'2.7.10', update:false}]));
	assert.equal(label(fa.button(openvpnKey,'download')), '100٪');
	assert.ok(fa.button(openvpnKey,'download').disabled);

	fa.render(data({job:'Updating Zirgozar', self_phase:'downloading', progress:42}));
	assert.equal(label(fa.button('app','download')), '42٪');
	for (const [phase, pct] of [['preparing',90], ['installing',95], ['restarting',98], ['finalizing',99]]) {
        fa.render(data({job:'Updating Zirgozar', self_phase:phase, progress:-1}));
        assert.equal(label(fa.button('app','download')), pct + '٪');
    }
    fa.render(data({job:'Updating Zirgozar', self_phase:'downloading', progress:100}));
    assert.equal(label(fa.button('app','download')), '90٪');
	const completed = data({self:'ok 5.9.19-r1'});
	completed.cores.app = {...completed.cores.app, version:'5.9.19-r1', update:false};
	fa.render(completed);
	assert.equal(label(fa.button('app','download')), 'Update');
	assert.ok(fa.button('app','download').disabled);
	assert.equal(notes(fa, 'app'), '');
	fa.render(data({self:'error Download failed.', core_result:'openvpn error Installation failed.'}));
	assert.match(notes(fa, 'app'), /Download failed/);
	assert.match(notes(fa, openvpnKey), /Installation failed/);
	fa.render(data({core_result:'openvpn check-error blocked'}));
	assert.match(notes(fa, openvpnKey), /Update check failed/);
	const disclosure = () => descendants(fa.row(openvpnKey)).find(el => el.tag === 'details');
	assert.equal(disclosure().firstChild.textContent, 'More');
	assert.ok(!disclosure().open);
	disclosure().attrs.toggle({currentTarget:{open:true}});
	fa.render(data({core_result:'openvpn check-error blocked'}));
	assert.equal(disclosure().open, true);
	fa.render(data());
	assert.equal(notes(fa, openvpnKey), '');

	const batch = mockPage();
	batch.render(data({job:'Installing all cores', core_batch_active:'xray 1 2', progress:30}));
	const batchButton = () => descendants(batch.cores).find(el => el.dataset.key === 'cores-install-all');
	assert.equal(label(batchButton()), '30%');
	assert.equal(batch.cores.textContent.match(/30%/g).length, 1);
	batch.render(data({job:'Installing all cores', core_batch_active:'haproxy 2 2', progress:-1}));
	assert.equal(label(batchButton()), 'Install all');
	batch.render(data({core_batch_result:['install 2 0']}));
	assert.ok(!batch.cores.textContent.includes('Cores installed:'));
	batch.render(data({core_batch_result:['haproxy error Package not found.', 'install 1 1']}));
	assert.match(batch.cores.textContent, /Package not found/);

    const health = mockPage();
    health.renderDeps({pending:true},{});
    assert.match(health.deps.textContent,/Waiting for the router/);
    const ready={can:{tproxy:true,policy_routing:true,https:true},backend:'nft',missing:[]};
    health.renderDeps(ready,{});
    assert.match(health.deps.textContent,/Everything is ready/);
    const details=()=>descendants(health.deps).find(e=>e.tag==='button'&&/details/i.test(e.textContent));
    details().attrs.click();
    assert.match(health.deps.textContent,/the kernel can redirect traffic/);
    assert.match(health.deps.textContent,/nftables/);
    const failure={can:{},backend:'ipt',missing:['ip-full','curl'],https_code:60};
    health.renderDeps(failure,{});
    assert.match(health.deps.textContent,/certificate could not be verified/);
    assert.match(health.deps.textContent,/iptables/);
    assert.match(health.deps.textContent,/ip-full curl/);
    for(const [code,message] of [[5,/proxy hostname/],[6,/router DNS/],[7,/could not connect/],[22,/HTTP error/],[28,/timed out/],[35,/TLS handshake/],[77,/CA certificate file/],[127,/curl is unavailable/],[99,/does not establish/]]) {
        health.renderDeps({...failure,backend:'',https_code:code},{});
        assert.match(health.deps.textContent,message);
    }
    const install=()=>descendants(health.deps).find(e=>e.dataset.key==='deps');
    health.respond({error:'No storage'});
    await install().attrs.click();
    assert.deepEqual(health.calls.at(-1),['action','deps_install','']);
    assert.match(health.noteFor('deps').textContent,/No storage/);
    health.respond(new Error('RPC failed'));
    await health.checkUpdate('app')();
    assert.match(health.noteFor('app').textContent,/RPC failed/);
    assert.equal(health.working({}),0);
    health.respond({});
    await health.checkUpdate('all-cores')();
    assert.deepEqual(health.calls.at(-1),['action','cores_latest','all-cores']);
    assert.ok(health.checking({},'core:openvpn'));
    assert.ok(!health.checking({},'app'));
    health.advance(6000);assert.ok(!health.working({}));
    health.render(data({deps:ready,deps_result:'ok'}));
    assert.match(health.deps.textContent,/Package installation finished/);
    health.render(data({deps:ready,deps_result:'error unavailable',self:'error room 1024 256',core_result:'openvpn room 0 128'}));
    assert.match(health.deps.textContent,/Dependency installation failed.*unavailable/);
    assert.match(notes(health,'app'),/1024 needed, 256 free/);
    assert.match(notes(health,'core:openvpn'),/128 free/);
    const protectedCore={name:'sing-box',installed:true,ours:false,arch_ok:true,version:'1.0'};
    const unsupportedCore={name:'aether',arch_ok:false};
    health.render(data({},[protectedCore,unsupportedCore]));
    assert.match(health.row('core:sing-box').textContent,/installed by another package/);
    assert.equal(health.button('core:sing-box','trash'),undefined);
    assert.match(health.row('core:aether').textContent,/no build for this router/);
    assert.equal(actions(health.row('core:aether')).length,0);
    const selected=health.cores.children[0];
    health.document.activeElement={classList:{contains:c=>c==='pwp-vsel'}};
    health.render(data());
    assert.equal(health.cores.children[0],selected);
    health.document.activeElement=null;
    health.render(data());
    assert.notEqual(health.cores.children[0],selected);
    assert.equal(health.downloadProgress({job:'Installing xray',progress:120}),100);
    assert.equal(health.downloadProgress({job:'Installing xray',progress:'25'}),-1);
    console.log('Updater dependency capabilities, HTTPS failures, protected cores and batch checking passed');

	console.log('Updater rows: single version badge and install button, exact release selection, in-button progress, and failure messages passed');
}

test().catch(error => { console.error(error); process.exitCode = 1; });
