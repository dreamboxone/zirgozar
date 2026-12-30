/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert = require('node:assert/strict');
const net = require('node:net');
const { read, element, text, find, descendants, settle } = require('./view-fixture.cjs');

function harness(initial, search, lang = 'en') {
    const rows = new Map(Object.entries(initial).map(([id, value]) => [id, { ...value, '.name': id }]));
    const requests = [], sections = [], notifications = [], notices = [], timers = [], polls = [], handlers = {};
    const responses = {}, navigation = [];
    let readFile = 'example.ir\n';
    let renderedPage;
    let map, saved = 0, result = {}, confirm = false, modal = null, reloads = 0;
    const uci = {
        load: async pkg => { assert.equal(pkg, 'zirgozar'); return pkg; },
        get(pkg, sid, key) {
            assert.equal(pkg, 'zirgozar');
            if (sid === 'config' && key === 'lang') return lang;
            const row = rows.get(sid);
            return key == null ? row : row?.[key];
        },
        sections(pkg, type) { assert.equal(pkg, 'zirgozar'); return [...rows.values()].filter(r => !type || r['.type'] === type); },
        add(pkg, type, id) { assert.equal(pkg, 'zirgozar'); rows.set(id, { '.name': id, '.type': type }); return id; },
        set(pkg, sid, key, value) { assert.equal(pkg, 'zirgozar'); rows.get(sid)[key] = value; },
        unset(pkg, sid, key) { assert.equal(pkg, 'zirgozar'); delete rows.get(sid)[key]; },
        save: async () => {},
        remove(pkg, sid) { assert.equal(pkg, 'zirgozar'); rows.delete(sid); },
        move(pkg, sid, before, after) {
            assert.equal(pkg, 'zirgozar'); assert.equal(after, false);
            const value = rows.get(sid);
            rows.delete(sid);
            const entries = [...rows];
            entries.splice(entries.findIndex(([id]) => id === before), 0, [sid, value]);
            rows.clear(); entries.forEach(([id, row]) => rows.set(id, row));
        }
    };
    function E(tag, attrs, contents) {
        const node = Array.isArray(tag) ? element('fragment', {}, tag) : element(tag, attrs, contents);
        node.classList = { add: (...names) => { node.attrs.class = [node.attrs.class || '', ...names].join(' '); }, toggle: (name,on) => { const classes=new Set((node.attrs.class||'').split(' '));if(on)classes.add(name);else classes.delete(name);node.attrs.class=[...classes].join(' '); } };
        node.closest = selector => { assert.equal(selector,'[hidden]'); for(let n=node;n;n=n.parentNode)if(n.hidden)return n;return null; };
        node.replaceChildren = (...children) => { node.children = children; };
        node.focus = () => { node.focused = true; };
        node.select = () => { node.selected = true; };
        node.click = () => { node.clicked=true; };
        if(tag==='textarea' && typeof contents==='string') node.value=contents;
        node.querySelectorAll = selector => {
            const names = selector.split(',').map(name => name.trim());
            return descendants(node).filter(child => names.some(name =>
                name === '.cbi-section-table-row[data-sid]' ? (child.attrs.class||'').includes('cbi-section-table-row') && 'data-sid' in child.attrs :
                name === '[role=tab]' ? child.attrs.role==='tab' :
                name === 'span:last-child' ? child.tag==='span' :
                name[0] === '.' ? (child.attrs.class || '').split(' ').includes(name.slice(1)) :
                name === 'input[type="checkbox"]' ? child.tag === 'input' && child.attrs.type === 'checkbox' :
                name === 'ul > li[data-value]' ? child.tag === 'li' && 'data-value' in child.attrs : child.tag === name));
        };
        node.querySelector = selector => node.querySelectorAll(selector)[0] || null;
        node.checked = node.attrs.checked === '';
        node.disabled = node.attrs.disabled === '';
        for (const child of node.children) if (child && typeof child === 'object') child.parentNode = node;
        node.appendChild = function(child) { if (child && typeof child === 'object') child.parentNode = this; this.children.push(child); };
        node.insertBefore = function(child, before) {
            child.parentNode = this;
            const i = this.children.indexOf(before);
            this.children.splice(i < 0 ? this.children.length : i, 0, child);
        };
        return node;
    }
    const mapEl = E('div', {});
    mapEl.querySelector = () => null;
    mapEl.querySelectorAll = () => [];
    mapEl.isConnected = false;
    class Option {
        constructor(section, key, title, description) {
            Object.assign(this, { section, option: key, title, description, map: section.map, keylist: [], vallist: [], dependencies: [] });
        }
        value(key, label) { this.keylist.push(key); this.vallist.push(label); }
        depends(...args) { this.dependencies.push(args); }
        cfgvalue(sid) { return uci.get('zirgozar', sid, this.option); }
        formvalue(sid) { return this.current === undefined ? this.cfgvalue(sid) : this.current; }
        write(sid, value) { uci.set('zirgozar', sid, this.option, value); }
        remove(sid) { uci.unset('zirgozar', sid, this.option); }
        renderWidget() { return E('div', {}); }
        getUIElement() { return { getValue: () => this.current, setValue: value => { this.current = value; }, triggerValidation() {} }; }
        load(sid) { return Promise.resolve(this.cfgvalue(sid)); }
        cbid(sid) { return 'cbid.zirgozar.' + sid + '.' + this.option; }
        getValidator(sid) { return value => this.validate(sid, value); }
        transformChoices() { return Object.fromEntries(this.keylist.map((key,i) => [key,this.vallist[i]])); }
    }
    class Section {
        constructor(owner, name, type) {
            Object.assign(this, { map: owner, name, type, fields: new Map(), tabs: [] });
            sections.push(this);
        }
        option(Type, key, ...args) {
            assert.equal(typeof Type, 'function', key);
            assert.ok(!this.fields.has(key), 'duplicate option: ' + key);
            const option = new Type(this, key, ...args);
            this.fields.set(key, option);
            return option;
        }
        tab(name) { this.tabs.push(name); }
        taboption(tab, Type, key, ...args) { assert.ok(this.tabs.includes(tab), tab); return this.option(Type, key, ...args); }
        formvalue(sid, key) { return this.fields.get(key)?.formvalue(sid); }
    }
    const form = {
        Map: class {
            constructor(pkg) { assert.equal(pkg, 'zirgozar'); map = this; this.config=pkg;this.data=uci; }
            section(Type, name, type) { assert.equal(typeof Type, 'function'); return new Section(this, name, type); }
            lookupOption(key) { const field = sections.find(s => s.fields.has(key))?.fields.get(key); return field ? [field] : null; }
            async renderContents() { return mapEl; }
            async render() { return this.renderContents(); }
            async reset() { return mapEl; }
            async parse() {}
            async save() { saved++; return 'saved'; }
        }
    };
    for (const name of ['Value','ListValue','MultiValue','TextValue','Flag','DynamicList','DummyValue','Button']) form[name] = class extends Option {};
    form.NamedSection = class {};
    form.GridSection = class {};
    form.GridSection.prototype.handleAdd = function(ev, sid) { ev.preventDefault(); return sid; };
    form.GridSection.prototype.renderRowActions = function(sid) { return E('td',{sid},E('button',{class:'cbi-button-remove'},'Delete')); };
    form.SectionValue = class extends Option {
        constructor(section, key, Type, name, title) {
            super(section, key, title);
            assert.equal(Type, form.GridSection);
            this.subsection = new Section(section.map, name, name);
        }
    };
    const rpc = { declare: ({ method }) => async (...args) => {
        requests.push([method, ...args]);
        const response = method === 'action' ? result : responses[method];
        if (response instanceof Error) throw response;
        return response || {};
    } };
    const tr = value => /%[sd]/.test(value) ? { format: (...args) => value.replace(/%[sd]/g, () => String(args.shift())) } : value;
    const i18n = { tr, get: () => lang, setLang: value => assert.equal(value, lang) };
    const pui = { mount() {}, page: values => { renderedPage = E('main', {}, values); return renderedPage; }, sortable() {}, checkboxes() {},
        navigate: async url => { navigation.push(url); }, collapseSection() {}, card: (title, icon, color, body) => E('section', { title, icon, color }, body),
        btn: (label, style, click) => E('button', { style, click }, label==='Select all'?E('span',{},label):label),
        note: (target, message, tone) => notices.push({ target, message, tone }),
        spinWhileBusy: (button, fn) => { button.busy = true; return fn(); },
        bytes: value => value + ' B', ms: value => value + ' ms',
        getMenuLayout: () => 'vertical', setMenuLayout: value => { handlers.layout = value; },
        listOf: value => String(value || '').split(',').filter(Boolean),
        installNotice: value => E('p', {}, value), needsText: (cores, packages) => cores.concat(packages).join(',') };
    const extend = { extend: value => value };
    const loadModule = (name, deps) => new Function(...Object.keys(deps), read(name))(...Object.values(deps));
    const nodelink = loadModule('zirgozar/nodelink.js', { baseclass: extend, i18n, form, pui, E });
    const presets = loadModule('zirgozar/presets.js', { baseclass: extend, i18n, form, rpc, E });
    const transport = loadModule('zirgozar/transport.js', { baseclass: extend, i18n, form, uci });
    const window = { location: { search, reload(){reloads++;} }, history: { replaceState: (state, title, url) => {
        assert.equal(state, undefined); assert.equal(title, ''); window.history.url = url;
    } }, setTimeout: fn => timers.push(fn), confirm: () => confirm };
    const ui = {
        showModal: (title, items) => { modal=E('div',{title},items); }, hideModal: () => { modal=null; },
        Hiddenfield: class { constructor(value, attrs) { this.value=value; this.attrs=attrs; } render() { return E('input',{...this.attrs,value:this.value,type:'hidden'}); } },
        Select: class {
            constructor(values, choices) {
                this.node = E('div', {}, Object.keys(choices).map(value => {
                    const input = E('input', { type:'checkbox', value }); input.checked = values.includes(value); return input;
                }));
            }
            render() { return this.node; }
            setUpdateEvents() {}
            setChangeEvents() {}
        },
        createHandlerFn: (context, fn) => fn.bind(context), addNotification: (target, message, level) => notifications.push({ target, message, level }) };
    const status = { load: async () => ({ ready: true }) };
    const document = {
        createElementNS: (namespace,tag)=>{assert.equal(namespace,'http://www.w3.org/2000/svg');return E(tag,{});},
        execCommand:command=>{assert.equal(command,'copy');return true;},
        addEventListener: (name, fn) => { handlers[name] = fn; },
        removeEventListener: (name, fn) => { assert.equal(handlers[name], fn); delete handlers[name]; },
        getElementById: id => renderedPage ? descendants(renderedPage).find(n => n.id === id || n.attrs.id === id) : null,
        querySelectorAll: selector => renderedPage ? descendants(renderedPage).filter(n =>
            selector === '.pwp-addr' ? n.attrs.class === 'pwp-addr' : selector === '.pwp-subinfo' ? n.attrs.class === 'pwp-subinfo' : selector === '.pwp-sel' ? n.attrs.class==='pwp-sel' : selector === '.pwp-sel:checked' ? n.attrs.class==='pwp-sel' && n.checked : false) : [],
        querySelector: () => null
    };
    const poll = { add: fn => polls.push(fn) };
    const widgets = { DeviceSelect: form.ListValue };
    const checksites = loadModule('zirgozar/connectionchecks.js', { baseclass: extend });
    const fs = { read: async filename => {
        assert.equal(filename, '/usr/share/zirgozar/rebind-domains');
        if (readFile instanceof Error) throw readFile;
        return readFile;
    } };
    const qr = loadModule('zirgozar/qr.js',{baseclass:extend,document});
    const deps = { qr, location:window.location, navigator:{}, view: extend, form, rpc, fs, i18n, uci, E, pui, nodelink, presets, transport, window, ui, status, document, poll, widgets, checksites, validation: { parseIPv4: value => net.isIP(value) === 4, parseIPv6: value => net.isIP(value) === 6 }, L: { url: (...parts) => '/' + parts.join('/') } };
    return { rows, requests, sections, notifications, window, notices, timers, polls, handlers, responses, deps, navigation, setRead: value => { readFile = value; },
        setResult: value => { result = value; }, setConfirm: value => { confirm = value; },
        saved: () => saved, map: () => map, mapEl, modal:()=>modal, reloads:()=>reloads,
        view: name => loadModule('view/zirgozar/' + name + '.js', deps),
        section: name => { const section = sections.find(s => s.name === name); assert.ok(section, name); return section; } };
}
function field(section, key) {
    const option = section.fields.get(key); assert.ok(option, key); return option;
}
function validate(section, key, sid, valid, invalid) {
    const option = field(section, key);
    for (const value of valid) assert.equal(option.validate(sid, value), true, key + ': ' + String(value));
    for (const value of invalid) assert.notEqual(option.validate(sid, value), true, key + ': ' + String(value));
}
async function nodeForms() {
    const link = 'vless://11111111-2222-3333-4444-555555555555@example.com:443?security=tls&type=tcp#Fixture';
    const initial = { config: { '.type': 'zirgozar' }, current: { '.type': 'node', link, name: 'Fixture' },
        another: { '.type': 'node', link: 'trojan://pass@example.net:443#Other', group: 'Office' },
        rule: { '.type': 'shunt_rules', remarks: 'Test' } };
    assert.match(text(await harness(initial, '?sid=missing').view('node').render([])), /not there any more/);
    const h = harness(initial, '?sid=current', 'fa');
    await h.view('node').render([{}, { nodes: [] }, { interfaces: [{ dev: 'br-lan', net: 'lan' }] }, {}, [], []]);
    const s = h.section('current');
    assert.equal(field(s, '_proto').cfgvalue('current'), 'vless');
    assert.equal(field(s, '_address').cfgvalue('current'), 'example.com');
    for (const protocol of ['ikev2','aether','wireguard']) assert.ok(field(s, '_proto').keylist.includes(protocol));
    assert.ok(field(s, 'balancing_node').keylist.includes('another'));
    assert.equal(field(s, '_password').password, true);
    assert.equal(field(s, '_wg_secret').password, true);
    const check = (key, valid, invalid) => validate(s, key, 'current', valid, invalid);
    check('_wg_credential_ref', ['local-key','A_1'], ['', '../key','a/b','a'.repeat(65)]);
    check('_ikev2_credential_ref', ['office'], ['../office','']);
    check('_ikev2_ca', ['', '-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----'], ['bad']);
    field(s, '_ikev2_auth').current = 'file_psk';
    check('_ikev2_id', ['vpn.example.com'], ['', '*', 'vpn example']);
    check('_ikev2_local_id', ['router.example.com'], ['', '*']);
    field(s, '_masque_peer').current = 'key'; check('_masque_key', ['key'], ['']);
    field(s, '_masque_peer').current = ''; check('_masque_key', [''], ['key']);
    check('_masque_headers', ['', '{}','{"X-Test":"fixture"}'], ['[]','{"X-Test":1}','{bad}']);
    check('_hy_hop', ['', '30','20-40','2m'], ['0','40-20','-1']);
    check('_tls_curves', ['', 'X25519, P-256'], ['X25519,,P-256','bad;']);
    check('_ech_outbound', ['', '{"protocol":"freedom","tag":"resolver"}'], ['{}','{"protocol":"freedom","tag":"proxy"}','{bad}']);
    check('_wg_reserved', ['', '1,2,3'], ['1,2','abc']);
    field(s, '_type').current = 'xdrive';
    check('_security', ['tls','none'], ['reality']); check('_flow', [''], ['xtls-rprx-vision']); check('_encryption', ['fixture'], ['','none']);
    field(s, '_proto').current = 'trojan'; check('_type', ['tcp'], ['xdrive']);
    field(s, '_proto').current = 'l2tp'; check('_port', ['','1701'], []); check('_address', ['vpn.example.com','2001:db8::1'], ['bad host']); check('_user', ['user'], ['']);
    field(s, '_proto').current = 'vless'; check('_port', ['443'], ['']);
    check('_pqv', ['', 'a'.repeat(2603)], ['short']);
    check('probeInterval', ['۱ دقیقه','10m'], ['0m','invalid']);
    field(s, 'probeInterval').write('current', '۲ دقیقه'); assert.equal(h.rows.get('current').probeInterval, '2m');
    field(s, '_address').write('current', 'changed.example.com'); await h.map().parse();
    assert.match(h.rows.get('current').link, /@changed\.example\.com:443/);

    const file = harness(initial, '?new=file'), page = await file.view('node').render([]);
    const added = file.sections[0], sid = added.name;
    assert.equal(file.rows.get(sid).enabled, '1');
    field(added, 'xray_full_profile').current = '1';
    validate(added, 'link', sid, ['{"protocol":"freedom"}','{"outbounds":[{"protocol":"freedom"}]}'], ['{}','{"outbounds":[]}','{bad}']);
    field(added, 'xray_profile_entry').current = 'entry';
    validate(added, 'link', sid, ['{"outbounds":[{"protocol":"freedom"}],"inbounds":[{"tag":"entry"}]}'], ['{"protocol":"freedom"}','{"outbounds":[{"protocol":"freedom"}]}']);
    field(added, 'xray_full_profile').current = '0'; validate(added, 'link', sid, [link], ['invalid profile']);
    file.rows.get(sid).link = link; file.setResult({ dup_id: 'current', dup_name: 'Fixture' });
    await assert.rejects(file.map().save(), /already in the list/); assert.equal(file.saved(), 0);
    assert.match(text(find(page, node => node.attrs.role === 'status')), /already in the list/);
    file.setResult({}); await file.map().save();
    assert.equal(file.saved(), 1); assert.equal(file.rows.get(sid).name, 'Fixture'); assert.match(file.window.history.url, /zirgozar\/nodes$/);
}
async function settingsForm() {
    const initial = { config: { '.type': 'zirgozar', core_engine: 'xray', node: 'sub:s:vless|example.com|443|stale', shunt_group: 'Office' },
        current: { '.type': 'node', name: 'Manual' }, first: { '.type': 'shunt_rules', remarks: 'First', group: 'Office' },
        second: { '.type': 'shunt_rules', remarks: 'Second', group: 'Home' } };
    const h = harness(initial, ''), view = h.view('settings'), data = await view.load();
    assert.equal(data[0], 'zirgozar');
    const nodes = [{ sub: 's', protocol: 'vless', host: 'example.com', port: 443, label: 'live', subname: 'Subscription', fp: 'abcd1234' }];
    await view.renderForm([data[0], data[1], { nodes }, { xray: true, xray_patterniha: false, singbox: true, singbox_lx: false }], { bottom: '' });
    const s = h.section('config'), socks = h.section('socks'), shunt = h.section('shunt_rules');
    assert.deepEqual(s.tabs, ['main','shunt','dns','log','maintain']);
    assert.equal(field(s, 'crypto_policy').default, 'review');
    assert.equal(field(s, 'node_socks_bind_local').default, '1');
    assert.ok(field(s, 'node').keylist.includes('current')); assert.ok(field(s, 'node').keylist.includes(initial.config.node));
    assert.ok(field(s, 'node').keylist.some(key => key.includes('#abcd1234')));
    assert.deepEqual(field(s, 'core_engine').keylist, ['xray','singbox']);
    validate(s, 'hysteria_hop_interval', 'config', ['', '30','20-40'], ['0','40-20','a']);
    validate(s, 'dns_guard_ports', 'config', [['853','5353']], [['443'], ['853','443']]);
    validate(s, 'node_dns', 'config', ['', '1.1.1.1','tcp://8.8.8.8','https://8.8.8.8/dns-query'], ['http://example.com','example.com']);
    field(socks, 'port').current = '1080'; validate(socks, 'http_port', 'config', ['', '1081'], ['1080']);
    validate(shunt, 'remarks', 'first', ['First','Unique'], ['','Second']);
    validate(shunt, 'source', 'first', ['', '192.0.2.0/24','geoip:ir'], ['invalid']);
    validate(shunt, 'port', 'first', ['', '80,443','1000-2000'], ['80,','abc']);
    field(shunt, 'node').current = 'current'; validate(shunt, 'preproxy', 'first', ['','another'], ['current']);
    await field(s, '_legacy_revoke').onclick(); assert.equal(h.requests.filter(req => req[1] === 'legacy_revoke').length, 0);
    h.setConfirm(true); await field(s, '_legacy_revoke').onclick();
    assert.deepEqual(h.requests.at(-1), ['action','legacy_revoke','']); assert.equal(h.notifications.at(-1).level, 'info');
    h.setResult({ error: 'Rejected' }); await field(s, '_legacy_revoke').onclick(); assert.equal(h.notifications.at(-1).level, 'error');
}
async function listAndSubscriptions() {
    // LuCI installs String.format; provide its HTML escaping conversion in
    // this fixture rather than changing the application formatter.
    const original = String.prototype.format;
    String.prototype.format = function(value) {
        return String(this).replace(/%h/g, () => String(value).replace(/[&<>"']/g, ch =>
            ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[ch]));
    };
    try { await exerciseLists(); }
    finally {
        if (original === undefined) delete String.prototype.format;
        else String.prototype.format = original;
    }
}
async function exerciseLists() {
    const initial = {
        config: { '.type': 'zirgozar', sources: 'both', batch_size: '40', auto_detection_time: '0' },
        manual: { '.type': 'node', name: 'Manual', group: 'Office', link: 'trojan://pass@example.com:443#Manual' },
        sub: { '.type': 'subscription', name: 'Provider', url: 'https://example.net/list', enabled: '1' },
        second: { '.type': 'subscription', name: 'Other', url: 'https://example.org/list', enabled: '1' }
    };
    const h = harness(initial, ''), view = h.view('nodes');
    h.responses.probelimits = { parallel: 4 };
    const page = await view.render(await view.load());
    const manual = h.section('node'), conf = h.sections.find(s => s.fields.has('batch_size'));
    validate(manual, 'preproxy_node', 'manual', ['','another'], ['manual']);
    validate(manual, 'to_node', 'manual', ['','another'], ['manual']);
    validate(h.section('config'), 'test_url', 'config', ['','https://example.net/test'], ['file:///tmp/test','https://two words']);
    assert.equal(field(conf, 'batch_size').cfgvalue('config'), '4');
    validate(conf, 'batch_size', 'config', ['1','4'], ['0','5']);
    validate(conf, 'sift_parallel', 'config', ['4'], ['5']);
    assert.equal(field(manual, 'ovpn_pass').password, true);
    assert.equal(field(manual, 'ovpn_keypass').password, true);

    h.responses.nodes = { groups: [{id:'manual',name:'Manual'},{id:'sub:sub',name:'Provider'}], nodes: [
        {tag:'slow', label:'Slow', host:'slow.example.net', port:443, protocol:'trojan', sources:['sub:sub'], ms:90},
        {tag:'fast', label:'Fast', host:'fast.example.net', port:443, protocol:'vless', sources:['manual'], ms:20, current:true},
        {tag:'none', label:'Untested', host:'other.example.net', port:443, protocol:'ss', sources:['sub:sub']}
    ] };
    h.responses.tests = { tests: {} };
    await h.polls[0]();
    const list = find(page, n => n.attrs.id === 'pwp-nodelist');
    const count = find(page, n => n.attrs.id === 'pwp-nodecount');
    assert.equal(count.textContent, '3 nodes');
    const labels = () => descendants(list).filter(n => n.attrs.class === 'zgz-node-label').map(text);
    assert.deepEqual(labels(), ['Fast','Slow','Untested']);
    const tabs = find(page, n => n.attrs.id === 'pwp-source-tabs');
    tabs.children[2].attrs.click();
    assert.deepEqual(labels(), ['Slow','Untested']);
    assert.equal(count.textContent, '2 nodes');
    assert.equal(tabs.children[2].attrs['aria-selected'], 'true');
    await h.polls[0]();
    assert.deepEqual(labels(), ['Slow','Untested']);
    const use = find(list, n => n.tag === 'button' && text(n) === 'Use');
    h.setResult({ error:'Rejected by the router' });
    const requestCount = h.requests.length;
    await use.attrs.click({ currentTarget:use });
    assert.deepEqual(h.requests.slice(requestCount), [['action','pick','slow']]);
    assert.equal(h.notices.at(-1).message, 'Rejected by the router');
    assert.equal(use.disabled, false);
    h.setResult({ error:'Rejected' });
    const copy = find(list, n => n.tag === 'button' && text(n) === 'Copy');
    await copy.attrs.click({ currentTarget:copy });
    assert.equal(h.notices.at(-1).message, 'Rejected');
    assert.equal(copy.disabled, false);
    const remove = find(list, n => n.tag === 'button' && text(n) === 'Delete');
    await remove.attrs.click({ currentTarget:remove });
    assert.deepEqual(h.requests.at(-1), ['action','delete_subscription_node','sub:slow']);
    assert.equal(remove.disabled, false);
    h.responses.nodes = { groups:h.responses.nodes.groups, nodes:[] };
    await h.polls[0]();
    assert.equal(count.textContent, '0 nodes');

    const sub = harness(initial, ''), sv = sub.view('subscribe');
    sub.responses.subs = { subs:[{section:'sub',count:3,rem:1024,error:'Fixture error'}] };
    await sv.render([sub.responses.subs, 'zirgozar']);
    const s = sub.section('subscription'), global = sub.section('config');
    assert.deepEqual(s.tabs, ['main','keywords','sched','chain','core']);
    validate(s, 'url', 'sub', ['','https://valid.example/list'], ['file:///tmp/test','https://example.org/list#Other']);
    validate(s, 'name', 'sub', ['Provider','Unique'], ['Other']);
    assert.equal(field(s, 'hwid').default, '0');
    assert.equal(field(s, 'update_time_mode').keylist.length, 24);
    assert.equal(field(s, 'update_interval_mode').keylist.length, 24);
    assert.ok(field(s, 'ss_type').keylist.includes('ssrust'));
    assert.ok(!field(s, 'vless_type').keylist.includes('ssrust'));
    assert.equal(field(global, 'max_nodes').default, '300');
    const enable = field(s, 'enabled');
    sub.setResult({error:'Not saved'});
    await enable.onchange({target:{}}, 'sub', '0');
    assert.equal(sub.rows.get('sub').enabled, '1');
    assert.equal(sub.notices.at(-1).message, 'Not saved');
    sub.setResult({});
    await enable.onchange({target:{}}, 'sub', '0');
    assert.equal(sub.rows.get('sub').enabled, '0');
    await sub.polls[0]();
    sub.handlers['uci-applied']();
    assert.deepEqual(sub.requests.at(-1), ['action','rebuild_nodes','']);
    const toolbar = field(global, '_all').render();
    const allDelete = find(toolbar, n => n.tag === 'button' && text(n) === 'Delete All Subscribe Node');
    const before = sub.requests.length;
    await allDelete.attrs.click({currentTarget:allDelete});
    assert.equal(sub.requests.length, before);
    sub.setConfirm(true);
    await allDelete.attrs.click({currentTarget:allDelete});
    assert.deepEqual(sub.requests.slice(-2), [['action','forget_nodes',''],['subs']]);
    assert.equal(sub.notices.at(-1).tone, 'ok');
    const allUpdate = find(toolbar, n => n.tag === 'button' && text(n) === 'Manual subscription All');
    sub.setResult({error:'Offline'});
    await allUpdate.attrs.click({currentTarget:allUpdate});
    assert.equal(sub.notices.at(-1).message, 'Offline');
    await settle();
    console.log('Node list and subscriptions: complete forms, limits, source filtering, approvals, delete and refresh outcomes passed');
}


async function routingAndAppearance() {
    const initial = {
        config: {'.type':'zirgozar', geoip_update:'1', geosite_update:'0', geoip_url:'https://example.net/ip.dat',
            geosite_url:'https://example.net/site.dat', connection_check_sites:'telegram', route_ir:'1'},
        first: {'.type':'shunt_rules', remarks:'First'},
        second: {'.type':'shunt_rules', remarks:'Second'},
        office: {'.type':'shunt_rules', remarks:'Office',group:'Office'}
    };
    const h = harness(initial, ''), view = h.view('traffic');
    const page = await view.render(await view.load());
    const config = h.section('config'), direct = h.sections.find(s => s.fields.has('direct_ip'));
    assert.equal(field(config,'geoip_url').keylist.length,8);
    assert.equal(field(config,'geo_update_time_mode').keylist.length,24);
    assert.equal(field(config,'geo_update_interval_mode').keylist.length,24);
    validate(direct,'direct_ip','config',['','192.0.2.1','192.0.2.0/24','192.0.2.0/255.255.255.0','geoip:!ir','ext:fixture.dat:ir'],['192.0.2.999','192.0.2.0/33','192.0.2.0/24/2','bad']);
    validate(direct,'direct_domain','config',['','example.net','domain:example.net','full:example.net','regexp:.*','keyword:abc','geosite:ir','ext:fixture.dat:ir'],['bad domain','regexp:','bad/host']);
    field(direct,'direct_ip').write('config',[' 192.0.2.0/24 ']);assert.deepEqual(h.rows.get('config').direct_ip,['192.0.2.0/24']);
    field(direct,'direct_domain').write('config',[' example.net ']);assert.deepEqual(h.rows.get('config').direct_domain,['example.net']);
    const event = { preventDefault() {} };
    const shunt = find(page,n=>n.tag==='ul' && n.attrs.class==='cbi-tabmenu').parentNode;
    const button = (root,label) => find(root,n=>n.tag==='button' && text(n)===label);
    const rule = id => find(shunt,n=>n.attrs['data-sid']===id);
    button(rule('second'),'To Top').attrs.click(event);
    assert.deepEqual(descendants(shunt).filter(n=>n.attrs['data-sid']).map(n=>n.attrs['data-sid']),['second','first']);
    await button(rule('first'),'Edit').attrs.click(event);assert.match(h.navigation.at(-1),/sid=first$/);
    let name = find(shunt,n=>n.tag==='input');
    await button(shunt,'Add').attrs.click(event);assert.match(find(shunt,n=>n.attrs.class==='zgz-add-err').textContent,/enter a name/);
    name.value='First';await button(shunt,'Add').attrs.click(event);assert.match(find(shunt,n=>n.attrs.class==='zgz-add-err').textContent,/already exists/);
    name.value='new_rule';await button(shunt,'Add').attrs.click(event);assert.equal(h.rows.get('new_rule').remarks,'new_rule');
    find(shunt,n=>n.tag==='a' && text(n).startsWith('Office')).attrs.click(event);
    assert.deepEqual(descendants(shunt).filter(n=>n.attrs['data-sid']).map(n=>n.attrs['data-sid']),['office']);
    name=find(shunt,n=>n.tag==='input');name.value='قانون جدید';
    await button(shunt,'Add').attrs.click(event);
    const added=[...h.rows.values()].find(r=>r.remarks==='قانون جدید');
    assert.match(added['.name'],/^sr[0-9a-f]{6}$/);assert.equal(added.group,'Office');
    await button(rule('office'),'Delete').attrs.click(event);assert.equal(h.rows.has('office'),false);

    const geoWidget=field(config,'_geo_update').render();
    const mapEl=await h.map().renderContents();mapEl.appendChild(geoWidget);
    const update=button(geoWidget,'Update');
    await update.attrs.click({currentTarget:update});assert.deepEqual(h.requests.at(-1),['action','geo_update','geoip;https://example.net/ip.dat;https://example.net/site.dat']);
    field(config,'geoip_update').current='0';await update.attrs.click({currentTarget:update});
    assert.match(h.notices.at(-1).message,/Tick GeoIP/);
    field(config,'geosite_update').current='1';field(config,'geosite_url').current='https://example.org/site.dat';
    await update.attrs.click({currentTarget:update});assert.match(h.notices.at(-1).message,/Press Save & Apply/);
    h.setResult({error:'Download failed'});await update.attrs.click({currentTarget:update});assert.equal(h.notices.at(-1).message,'Download failed');
    h.responses.geo={geoip:{present:true,bytes:1024,updated:1},free:4096,dir:'/tmp/geo',message:'Fixture error'};
    await h.polls[0]();
    const geo=find(geoWidget,n=>n.attrs.id==='pwp-geo-status');assert.match(text(geo),/1024 B.*not downloaded.*4096 B.*Fixture error/);
    h.handlers['uci-applied']();assert.deepEqual(h.requests.at(-1),['action','rebind_apply','']);
    const fail=harness(initial,'');fail.setRead(new Error('unavailable'));
    const failed=fail.view('traffic');await failed.render(await failed.load());
    const rebind=fail.sections.find(s=>s.fields.has('rebind_domain'));
    assert.match(text(field(rebind,'rebind_domain').renderWidget('config',0,[])),/Could not load settings/);

    const a=harness(initial,''), appearance=a.view('appearance');
    a.responses.led={supported:true,blink:true,outage_enabled:false};
    const screen=await appearance.render(await appearance.load());
    const main=a.section('config'), led=a.sections.find(s=>s.fields.has('led_enabled'));
    const sites=field(main,'connection_check_sites');
    await sites.load('config');assert.ok(sites.keylist.includes('telegram'));
    validate(main,'connection_check_sites','config',[[],['telegram','youtube','instagram','reddit']],[['a','b','c','d','e']]);
    assert.deepEqual(sites.cfgvalue('config'),['telegram']);
    const choices=sites.renderWidget('config',0,sites.cfgvalue('config'));
    const option=key=>find(choices,n=>n.tag==='input'&&n.value===key);
    option('youtube').checked=true;a.setResult({ok:true});
    choices.events.change();await a.map().save();
    assert.deepEqual(a.rows.get('config').connection_check_sites.split(' ').sort(),['telegram','youtube']);
    const third=sites.keylist.find(id=>id!=='telegram'&&id!=='youtube');
    assert.ok(third);
    option(third).checked=true;a.setResult({error:'Not saved'});choices.events.change();await a.map().save();
    assert.equal(option(third).checked,false);assert.equal(text(a.notifications.at(-1).message),'Not saved');
    sites.write('config',[]);assert.equal(a.rows.get('config').connection_check_sites,'none');
    sites.write('config',['telegram']);assert.equal(a.rows.get('config').connection_check_sites,'telegram');
    sites.remove('config');assert.equal(a.rows.get('config').connection_check_sites,'none');
    const toggle=field(led,'_led_outage').renderWidget('config');
    assert.equal(toggle.checked,false);toggle.checked=true;a.setResult({ok:true});toggle.events.change();await settle();
    assert.equal(toggle.checked,true);assert.equal(a.responses.led.outage_enabled,true);
    toggle.checked=false;a.setResult({error:'Rejected'});toggle.events.change();await settle();
    assert.equal(toggle.checked,true);assert.equal(toggle.disabled,false);
    assert.equal(field(led,'led_rules').default,'none');
    const layout=find(screen,n=>n.attrs.id==='zgz-menu-layout');layout.value='horizontal';layout.events.change();assert.equal(a.handlers.layout,'horizontal');
    const unsupported=harness(initial,''), av=unsupported.view('appearance');await av.render(await av.load());
    const ul=unsupported.sections.find(s=>s.fields.has('led_enabled'));assert.equal(field(ul,'led_enabled').readonly,true);
    assert.equal(ul.fields.has('led_rules'),false);assert.equal(field(ul,'_led_outage').renderWidget('config').disabled,true);
    console.log('Routing data and shunt rules, connection sites, LED settings and persistence failures passed');
}


async function subscriptionActions() {
    const initial={config:{'.type':'zirgozar'},sub:{'.type':'subscription',name:'Provider',url:'https://example.net/list',enabled:'1'},second:{'.type':'subscription',name:'Other',enabled:'1'}};
    const sub=harness(initial,'');
    sub.responses.subs={subs:[{section:'sub',count:3,rem:2048,expire:1800000000,when:Math.floor(Date.now()/1000)-120}]};
    await sub.view('subscribe').render([sub.responses.subs,'zirgozar']);
    const s=sub.section('subscription'),url=field(s,'url'),name=field(s,'name');
    url.onchange({},'sub','https://new.example/list#New%20Name');
    assert.equal(name.current,'New Name');
    url.write('sub','https://new.example/list#New%20Name');
    assert.equal(sub.rows.get('sub').url,'https://new.example/list');
    assert.equal(sub.rows.get('sub').name,'New Name');
    name.write('sub','Manual name');assert.equal(sub.rows.get('sub').name,'Manual name');
    assert.match(text(url.textvalue('sub')),/new.example/);
    sub.rows.get('sub').url='';assert.equal(url.textvalue('sub'),'-');
    sub.rows.get('sub').content='fixture';assert.equal(url.textvalue('sub'),'a file');
    const actions=s.renderRowActions('sub');assert.equal(find(actions,n=>n.tag==='button').textContent,'Delete subscription');
    assert.match(s.handleAdd({preventDefault(){}}),/^s[0-9a-f]{6}$/);
    const info=field(s,'_info').renderWidget('sub');
    assert.match(text(info),/Node num: 3.*2048 B.*2 min ago/);
    const removeWidget=field(s,'_remove').renderWidget('sub');
    const removeBtn=find(removeWidget,n=>n.tag==='button');
    sub.setResult({});await removeBtn.attrs.click({currentTarget:removeBtn});
    assert.deepEqual(sub.requests.slice(-2),[['action','forget_nodes','sub'],['subs']]);
    const updateWidget=field(s,'_update').renderWidget('sub'),updateBtn=find(updateWidget,n=>n.tag==='button');
    sub.setResult({error:'Provider offline'});await updateBtn.attrs.click({currentTarget:updateBtn});
    assert.equal(sub.notices.at(-1).message,'Provider offline');
    sub.setResult({});await updateBtn.attrs.click({currentTarget:updateBtn});
    assert.deepEqual(sub.requests.slice(-2),[['action','refresh_nodes','sub'],['subs']]);
    await field(s,'enabled').onchange({target:{}},'second','0');assert.equal(sub.rows.get('second').enabled,'0');
}
async function customCheckSite(){
    const a=harness({config:{'.type':'zirgozar',connection_check_sites:'telegram'}},'');
    a.responses.led={supported:true,blink:true,outage_enabled:false};
    const appearance=a.view('appearance');await appearance.render(await appearance.load());
    const main=a.section('config'),title=field(main,'connection_check_custom_title'),url=field(main,'connection_check_custom_url');
    const custom=field(main,'_add_check_site').renderWidget('config');
    const button=label=>find(custom,n=>n.tag==='button'&&text(n)===label);
    const add=button('Add'),remove=button('Remove custom site');
    assert.equal(remove.parentNode.hidden,true);
    title.current='';url.current='';assert.equal(title.validate('config',''),true);
    assert.equal(url.validate('config',''),true);
    add.events.click();assert.match(text(a.notifications.at(-1).message),/Enter a title/);
    title.current=' Test site ';url.current='file:///tmp/test';assert.notEqual(title.validate('config',title.current),true);
    assert.notEqual(url.validate('config',url.current),true);
    add.events.click();assert.match(text(a.notifications.at(-1).message),/valid HTTP or HTTPS/);
    url.current='https://example.net/check';assert.equal(title.validate('config',title.current),true);
    assert.equal(url.validate('config',url.current),true);
    a.setResult({ok:true});add.events.click();await a.map().save();
    assert.equal(a.rows.get('config').connection_check_custom_title,'Test site');
    assert.equal(a.rows.get('config').connection_check_custom_url,'https://example.net/check');
    assert.equal(remove.parentNode.hidden,false);
    a.setResult({error:'Rejected'});remove.events.click();await a.map().save();
    assert.equal(a.rows.get('config').connection_check_custom_title,'Test site');
    assert.equal(text(a.notifications.at(-1).message),'Rejected');
    a.setResult({ok:true,sites:'telegram'});remove.events.click();await a.map().save();
    assert.equal(a.rows.get('config').connection_check_custom_title,undefined);
    assert.equal(a.rows.get('config').connection_check_custom_url,undefined);
    assert.equal(a.rows.get('config').connection_check_sites,'telegram');
    assert.equal(title.current,'');assert.equal(url.current,'');assert.equal(remove.parentNode.hidden,true);
}


async function nodeEditorActions(){
    const initial={config:{'.type':'zirgozar'},
        current:{'.type':'node',name:'Office / node',link:'trojan://fixture@vpn.example:443#Office'},
        record:{'.type':'node',record:['n0','Record','trojan','vpn.example',443,'{"password":"fixture"}'].join('\t')},
        plain:{'.type':'node',link:'[Interface]\nPrivateKey = fixture\n[Peer]\nEndpoint = vpn.example:51820'},
        ovpn:{'.type':'node',link:'client\nremote vpn.example 1194'},
        realm:{'.type':'node',link:'hysteria2+realm://fixture@vpn.example:443'},
        disabled:{'.type':'node',enabled:'0',link:'trojan://fixture@vpn.example:443'},
        rule:{'.type':'shunt_rules',group:'Office'}};
    const h=harness(initial,'?sid=current');
    const page=await h.view('node').render([{}, {nodes:[{tag:'profile',protocol:'vless',label:'Profile'},{tag:'ignored',protocol:'balancing'},{tag:'no-origin',protocol:'trojan'}]}, {interfaces:[{}, {dev:'tun0',net:'tun0'}]}, {profile:'file1'}, [{sub:'s',protocol:'trojan',host:'vpn.example',port:443,label:'Sub',fp:'abc123'}], [{tag:'extra',label:'Extra',protocol:'wireguard'},{tag:'file1',protocol:'vless'},{tag:'nested',protocol:'_shunt'}]]);
    const s=h.section('current'),button=(root,label)=>find(root,n=>n.tag==='button'&&text(n)===label);
    const click=(root,label)=>{const b=button(root,label);return b.attrs.click({currentTarget:b});};
    const ids=field(s,'balancing_node').keylist;
    assert.ok(ids.includes('file1'));assert.ok(ids.includes('extra'));assert.ok(ids.includes('sub:s:trojan|vpn.example|443|Sub|#abc123'));
    for(const id of ['current','disabled','ignored','nested','no-origin'])assert.ok(!ids.includes(id),id);
    assert.equal(ids.filter(id=>id==='file1').length,1);
    h.rows.get('current').balancing_node='extra';assert.deepEqual(field(s,'balancing_node').cfgvalue('current'),['extra']);
    h.rows.get('current').balancing_node=['file1','extra'];assert.deepEqual(field(s,'balancing_node').cfgvalue('current'),['file1','extra']);
    assert.ok(field(s,'shunt_group').keylist.includes('Office'));assert.ok(field(s,'iface').keylist.includes('tun0'));
    assert.match(text(field(s,'_traffic_rules').render()),/Open Traffic Rules/);
    validate(s,'_ovpn_profile','current',['','client\nremote vpn.example'],['invalid']);
    await click(page,'Build Share URL');
    const share=find(h.modal(),n=>n.tag==='textarea');
    assert.match(share.value,/^trojan:\/\/fixture@vpn.example:443/);assert.equal(share.attrs.readonly,'');
    await click(h.modal(),'Copy');assert.equal(share.selected,true);assert.equal(h.notices.at(-1).message,'Copied');
    await click(h.modal(),'Close window');assert.equal(h.modal(),null);
    await click(page,'Generate QRCode');assert.equal(h.modal().attrs.title,'Generate QRCode');
    assert.ok(find(h.modal(),n=>n.tag==='svg').innerHTML.includes('<path'));await click(h.modal(),'Close window');
    h.map().parse=async()=>{throw new Error('validation');};await click(page,'Build Share URL');assert.match(h.notices.at(-1).message,/not filled in correctly/);
    h.map().parse=async()=>{};h.rows.get('current').link='';await click(page,'Generate QRCode');assert.equal(h.notices.at(-1).message,'There is no link yet.');
    h.rows.get('current').link='x'.repeat(10000);await click(page,'Generate QRCode');assert.match(h.notices.at(-1).message,/too long/);
    h.responses.nodeconfig={error:'not xray'};await click(page,'Export Config File');assert.match(h.notices.at(-1).message,/does not speak/);
    h.responses.nodeconfig={};await click(page,'Export Config File');assert.match(h.notices.at(-1).message,/could not be read/);
    await click(page,'From Share URL');
    const input=find(h.modal(),n=>n.tag==='textarea');input.value='invalid';await click(h.modal(),'Import');assert.match(h.notices.at(-1).message,/correct link/);
    input.value=' trojan://fixture@new.example:443#New%20name ';await click(h.modal(),'Import');
    assert.equal(h.rows.get('current').name,'New name');assert.equal(h.rows.get('current').link,'trojan://fixture@new.example:443#New%20name');assert.equal(h.reloads(),1);
    const raw=harness(initial,'?sid=record');await raw.view('node').render([]);
    const rs=raw.section('record'),option=field(rs,'_record');
    assert.deepEqual(JSON.parse(option.cfgvalue('record')),{protocol:'trojan',host:'vpn.example',port:443,config:{password:'fixture'}});
    const make=(values={})=>JSON.stringify({protocol:'trojan',host:'vpn.example',port:443,config:{},...values});
    validate(rs,'_record','record',[make(),make({port:0}),make({port:65535})],['{',make({protocol:'BAD'}),make({host:'bad host'}),make({host:2}),make({port:-1}),make({port:65536}),make({port:1.5}),make({config:[]}),make({config:null})]);
    option.write('record',make({host:'changed.example',port:8443,config:{password:'new'}}));assert.deepEqual(raw.rows.get('record').record.split('\t').slice(2),['trojan','changed.example','8443','{"password":"new"}']);
    for(const [sid,keys] of [['plain',['link','warpplus']],['ovpn',['link','ovpn_user','ovpn_pass','ovpn_keypass']],['realm',['link','hy_portmap']]]){
        const raw=harness(initial,'?sid='+sid);await raw.view('node').render([]);
        for(const key of keys)assert.ok(raw.section(sid).fields.has(key),sid+':'+key);
    }
    const add=harness(initial,'?new=1');await add.view('node').render([]);
    const news=add.sections[0],id=news.name;
    field(news,'_proto').write(id,'openvpn');field(news,'_ovpn_profile').write(id,'# Office VPN\nclient\nremote vpn.example');
    await add.map().parse();assert.equal(add.rows.get(id).name,'Office VPN');
    add.setResult({error:'Invalid config'});await assert.rejects(add.map().save(),/Invalid config/);assert.equal(add.saved(),0);
    add.setResult({needs:'xray',packages:'router'});await add.map().save();assert.equal(add.saved(),1);
    console.log('Node editor: share import, clipboard, QR, record validation, file modes, choices and save errors passed');
}


async function manualGroupActions(){
    const initial={config:{'.type':'zirgozar',auto_detection_time:'icmp'},one:{'.type':'node',name:'One',group:'Office',link:'trojan://fixture@one.example:443'},
        two:{'.type':'node',name:'Two',link:'[Interface]\n[Peer]\nEndpoint = two.example:51820'},
        three:{'.type':'node',name:'Three',group:'Office',enabled:'0',link:'client\nremote three.example\nport 1195'},
        four:{'.type':'node',name:'Four',link:'[Interface]\nJc = 4'},
        five:{'.type':'node',name:'Five',link:'vpn://fixture'},
        six:{'.type':'node',name:'Six',link:'vmess://'+btoa('{"add":"six.example","port":443}')},
        seven:{'.type':'node',name:'Seven',link:'ss://'+btoa('aes-128-gcm:fixture@seven.example:443')},
        eight:{'.type':'node',name:'Eight',link:'invalid'},
        nine:{'.type':'node',name:'Nine',profile_format:'toml'},
        ten:{'.type':'node',name:'Ten',xray_full_profile:'1'},
        eleven:{'.type':'node',name:'Eleven',record:'tag\tname\ttrojan\tvpn.example\t443\t{}'}};
    const h=harness(initial,''),E=h.deps.E;
    const rows=['one','two','three'].map(id=>E('tr',{'class':'cbi-section-table-row','data-sid':id},E('input',{class:'pwp-sel',type:'checkbox','data-sid':id})));
    const table=E('table',{class:'cbi-section-table'},rows),grid=E('div',{id:'cbi-zirgozar-node'},table);
    h.mapEl.appendChild(grid);h.mapEl.querySelector=selector=>selector==='#cbi-zirgozar-node'?grid:null;
    const view=h.view('nodes'),page=await view.render(await view.load()),s=h.section('node');
    const btn=(root,label)=>find(root,n=>n.tag==='button'&&text(n)===label);
    const click=(root,label)=>{const b=btn(root,label);return b.attrs.click({currentTarget:b});};
    await click(page,'Add');assert.match(h.navigation.at(-1),/\?new=1$/);
    await click(page,'Add file');assert.match(h.navigation.at(-1),/\?new=file$/);
    await click(page,'Office');assert.deepEqual(rows.map(r=>r.hidden),[false,true,false]);
    const select=btn(page,'Select all');await select.attrs.click({currentTarget:select});assert.deepEqual(rows.map(r=>r.children[0].checked),[true,false,true]);
    assert.equal(select.children[0].textContent,'DeSelect all');
    await select.attrs.click({currentTarget:select});assert.deepEqual(rows.map(r=>r.children[0].checked),[false,false,false]);
    assert.equal(select.children[0].textContent,'Select all');
    await click(page,'Reassign Group');assert.equal(h.notices.at(-1).message,'No node is selected.');
    await click(page,'Delete select nodes');assert.equal(h.notices.at(-1).tone,'warn');
    rows[0].children[0].checked=true;rows[1].children[0].checked=true;
    await click(page,'Reassign Group');
    const input=find(h.modal(),n=>n.tag==='input');input.value='bad;group';
    await click(h.modal(),'Save');assert.equal(h.notices.at(-1).tone,'error');
    input.value='دفتر';await click(h.modal(),'Save');assert.deepEqual(h.requests.at(-1),['action','group_nodes','دفتر;one']);
    assert.equal(h.reloads(),1);
    const count=h.requests.length;await click(page,'Delete select nodes');assert.equal(h.requests.length,count);
    h.setConfirm(true);h.responses.inuse={active:true,section:'one'};
    await click(page,'Delete select nodes');assert.match(h.notices.at(-1).message,/tunnel is using/);
    await click(page,'All configs');await click(page,'Delete select nodes');assert.deepEqual(h.requests.at(-1),['action','delete_nodes','two']);
    await click(page,'Office');h.setResult({error:'Probe failed'});await click(page,'Test group');assert.match(h.notices.at(-1).message,/Probe failed/);
    h.setResult({});const before=h.requests.length;await click(page,'Test group');
    assert.deepEqual(h.requests.slice(before),[['action','node_test','url:one'],['action','node_test','url:three']]);
    await click(page,'Clear all nodes');assert.deepEqual(h.requests.at(-1),['action','clear_nodes','']);
    assert.equal(field(s,'_type').textvalue('one'),'trojan');
    const original=String.prototype.format;
    String.prototype.format=function(v){return String(this).replace(/%h/g,()=>String(v).replace(/[&<>]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;'})[c]));};
    try {
        for(const [id,type,address] of [['two','wireguard','two.example:51820'],['three','openvpn','three.example:1195'],['four','amneziawg',''],['five','amneziawg',''],['six','vmess','six.example:443'],['seven','shadowsocks','seven.example:443'],['eight','-',''],['nine','TOML',''],['ten','Complete Xray profile',''],['eleven','trojan','']]){
            assert.equal(field(s,'_type').textvalue(id),type,id);
            const rendered=field(s,'name').textvalue(id);
            if(address)assert.ok(text(rendered).includes(address),id);
            else assert.equal(rendered,initial[id].name);
        }
    } finally {if(original===undefined)delete String.prototype.format;else String.prototype.format=original;}
    await s.renderMoreOptionsModal('one',{});assert.match(h.navigation.at(-1),/\?sid=one$/);
    assert.match(s.handleAdd({preventDefault(){}}),/^n[0-9a-f]{6}$/);
    const addressField=h.section('config').fields.get('show_node_info');
    addressField.onchange({},'config','1');addressField.onchange({},'config','0');
    // The automatic check excludes disabled configs. Find the zero-delay callback,
    // not the reload scheduled after a bulk action.
    const start=h.requests.length;h.timers[0]();await settle();
    const checks=h.requests.slice(start).filter(r=>r[1]==='node_test');
    assert.ok(checks.some(r=>r[2]==='ping:one'));assert.ok(!checks.some(r=>r[2]==='ping:three'));
    console.log('Manual groups: filtering, bulk selection, protected deletion, group validation and protocol labels passed');
}


async function subscriptionFileAndSettings(){
    const initial={config:{'.type':'zirgozar',node:'sub:s:vless|old.example|443|Old',shunt_group:'Office'},
        sub:{'.type':'subscription',name:'Existing',url:'https://existing.example/list'},rule:{'.type':'shunt_rules',remarks:'Rule',group:'Office'},
        other:{'.type':'shunt_rules',remarks:'Other'}};
    const sub=harness(initial,'');
    sub.deps.FileReader=class {
        readAsText(file){this.result=file.content;return file.error?this.onerror():this.onload();}
    };
    await sub.view('subscribe').render([{},'zirgozar']);
    const toolbar=field(sub.sections.find(s=>s.fields.has('_all')),'_all').render();
    const picker=find(toolbar,n=>n.tag==='input'&&n.attrs.type==='file');
    const btn=find(toolbar,n=>n.tag==='button'&&text(n)==='Import subscriptions from a file');
    btn.attrs.click({preventDefault(){}});assert.equal(picker.clicked,true);
    const choose=async(content,error=false)=>{picker.files=[{content,error}];picker.value='selected';picker.attrs.change({target:picker});await settle();assert.equal(picker.value,'');};
    picker.files=[];picker.attrs.change({target:picker});assert.equal(sub.notices.length,0);
    await choose('not a subscription');assert.match(sub.notices.at(-1).message,/No subscription address/);
    await choose('https://existing.example/list');assert.match(sub.notices.at(-1).message,/already here/);
    await choose('https://new.example/list#New%20provider');assert.equal(sub.notices.at(-1).tone,'ok');
    assert.match(sub.notices.at(-1).message,/1 subscriptions added/);
    const newRow=[...sub.rows.values()].find(r=>r.url==='https://new.example/list');assert.equal(newRow.name,'New provider');
    await choose('',true);assert.match(sub.notices.at(-1).message,/could not be read/);
    sub.deps.uci.save=async()=>{throw new Error('Save refused');};
    await choose('https://another.example/list');assert.equal(sub.notices.at(-1).message,'Save refused');

    const h=harness(initial,''),view=h.view('settings');
    const bindings=[],changes=[];
    h.deps.status.bindMainSwitch=(option,section)=>bindings.push({option,section});
    h.deps.status.mainSwitchChanged=value=>changes.push(value);
    const nodes=[{sub:'s',subname:'Provider',protocol:'vless',host:'a.example',port:443,label:'Same',fp:'aabbccdd'},
        {sub:'s',subname:'Provider',protocol:'vless',host:'a.example',port:443,label:'Same',fp:'11223344'}];
    await view.renderForm(['zirgozar',{}, {nodes}, {xray:true,xray_patterniha:true,singbox:true,singbox_lx:true}],{bottom:[]});
    const config=h.section('config'),shunt=h.section('shunt_rules'),choice=field(config,'node');
    assert.equal(bindings[0].option,field(config,'enabled'));assert.equal(bindings[0].section,'config');
    field(config,'enabled').onchange({},'config','1');assert.deepEqual(changes,['1']);
    assert.ok(choice.vallist.some(v=>String(v).includes('Same · aabb')));
    assert.ok(choice.vallist.some(v=>String(v).includes('Same · 1122')));
    assert.ok(choice.keylist.includes(initial.config.node));
    assert.equal(shunt.filter('rule'),true);assert.equal(shunt.filter('other'),false);
    assert.match(text(shunt.renderSectionPlaceholder()),/No shunt rules/);
    validate(shunt,'domain_list','rule',['','# comment\nexample.net\nfull:one.example\n.domain.example\nregexp:^abc\nkeyword:test\ngeosite:ir\nrule-set:list'],['bad domain','regexp:','bad/host']);
    validate(shunt,'ip_list','rule',['','# comment\n192.0.2.0/24\n2001:db8::/32\ngeoip:ir\next:list.dat:test\nrule-set:list'],['bad host','bad/host']);
    const reset=field(config,'factory_reset'),checkbox={checked:true};
    reset.onchange({target:checkbox},'config','1');assert.equal(checkbox.checked,false);assert.equal(reset.current,'0');assert.equal(h.handlers['uci-applied'],undefined);
    h.setConfirm(true);reset.onchange({target:checkbox},'config','1');assert.equal(typeof h.handlers['uci-applied'],'function');
    h.handlers['uci-applied']();h.timers.at(-1)();assert.equal(h.reloads(),1);
    const updates=[];
    choice.getUIElement=sid=>({addChoices:(keys,labels)=>updates.push({sid,keys:[...keys],labels})});
    h.responses.subnodes={nodes:[{sub:'s',subname:'Provider',protocol:'trojan',host:'fresh.example',port:443,label:'Fresh'}]};
    h.mapEl.isConnected=true;h.timers[0]();await settle();
    const key='sub:s:trojan|fresh.example|443|Fresh';
    assert.ok(choice.keylist.includes(key));assert.ok(updates.some(u=>u.sid==='config'&&u.keys.includes(key)&&u.labels[key]==='Provider › Fresh'));
    assert.equal(choice.keylist.filter(k=>k===key).length,1);
    console.log('Subscription file import and settings: errors, duplicate prevention, reset confirmation, rules and live choices passed');
}

async function aclChoices(){
    const initial={config:{'.type':'zirgozar'},first:{'.type':'acl_rule',interface:'old-lan',sources:['192.0.2.1','AA:BB:CC:DD:EE:FF']},
        second:{'.type':'acl_rule',interface:'br-lan'},third:{'.type':'acl_rule'},
        node:{'.type':'node',name:'Office'},unnamed:{'.type':'node'}};
    const h=harness(initial,'');
    h.deps.pui.loadInfo=(key,fn)=>{assert.ok(['lan','host-hints'].includes(key));return fn();};
    h.deps.L.toArray=value=>Array.isArray(value)?value:value?[value]:[];
    const view=h.view('acl');
    h.responses.lan={interfaces:[null,{}, {dev:'br-lan',net:'lan'},{dev:'eth1'}]};
    h.responses.getHostHints={
        '00:00:00:00:00:01':{ipaddrs:['192.0.2.100'],name:'Laptop'},
        '00:00:00:00:00:02':{ipaddrs:['192.0.2.2']},
        '00:00:00:00:00:03':{ipaddrs:['192.0.2.3']},
        '00:00:00:00:00:04':{ipaddrs:['192.0.2.2']},
        '00:00:00:00:00:05':null,invalid:{name:'bad'}};
    const original=String.prototype.format;
    String.prototype.format=function(...args){return String(this).replace(/%s/g,()=>String(args.shift()));};
    try {
        await view.render(await view.load());
        const s=h.section('acl_rule'),iface=field(s,'interface'),source=field(s,'sources');
        assert.deepEqual(iface.keylist,['','br-lan','eth1','old-lan']);
        assert.deepEqual(iface.vallist,['All','br-lan (lan)','eth1 ()','old-lan']);
        assert.equal(iface.textvalue('first'),'old-lan');assert.equal(iface.textvalue('third'),'All');
        assert.deepEqual(source.keylist,['00:00:00:00:00:05','00:00:00:00:00:02','00:00:00:00:00:04','00:00:00:00:00:03','00:00:00:00:00:01']);
        assert.match(source.vallist.at(-1),/Laptop, 192\.0\.2\.100/);
        assert.equal(source.vallist[0],'00:00:00:00:00:05 ()');
        assert.equal(text(source.textvalue('first')),'192.0.2.1AA:BB:CC:DD:EE:FF');
        assert.ok(find(source.textvalue('first'),n=>n.tag==='br'));assert.equal(source.textvalue('third'),'');
        validate(s,'sources','first',['','ipset:lan','AA:BB:CC:DD:EE:FF','192.0.2.1','192.0.2.0/32','192.0.2.1-192.0.2.20'],
            ['bad','ipset:','192.0.2.256','192.0.2.0/33','192.0.2.0/24-192.0.2.20','192.0.2.1-192.0.2.0/24','192.0.2.1-bad']);
        assert.deepEqual(field(s,'node').keylist,['node','unnamed']);assert.deepEqual(field(s,'node').vallist,['Office','unnamed']);
        assert.match(field(s,'_tips').cfgvalue(),/Separate multiple ports/);
        for(const key of ['tcp_no_redir_ports','udp_no_redir_ports','tcp_redir_ports','udp_redir_ports'])
            validate(s,key,'first',['','80, 443','1000:2000','1000-2000'],['abc','80,']);
        h.responses.lan=new Error('LAN unavailable');h.responses.getHostHints=new Error('Hints unavailable');
        h.deps.uci.load=async()=>{throw new Error('UCI unavailable');};
        assert.deepEqual(await view.load(),[{},{},null]);
    } finally {if(original===undefined)delete String.prototype.format;else String.prototype.format=original;}
    console.log('ACL: offline metadata, interface retention, host hints, rule sources and port validation passed');
}

async function main() {
    await nodeForms(); await settingsForm(); await listAndSubscriptions(); await routingAndAppearance(); await subscriptionActions(); await customCheckSite(); await nodeEditorActions(); await manualGroupActions(); await subscriptionFileAndSettings(); await aclChoices();
    console.log('Complete node and basic settings forms: real module construction, validators, save and rejection paths passed');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
