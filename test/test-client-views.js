/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const assert = require('node:assert/strict');
const { read, element: E, text, find, descendants, tr, settle } = require('./view-fixture.cjs');
const macA = 'AA:BB:CC:DD:EE:01', macB = 'AA:BB:CC:DD:EE:02';
const clients = [
    { mac: macB, hostname: 'Wired', ip: '192.0.2.10', interface: 'lan', expires: 0 },
    { mac: macA, hostname: 'Wireless', ip: '192.0.2.2', ip6: '2001:db8::2',
        wireless: true, interface: 'wlan0', ssid: 'Lab', signal: -55, expires: 1600000000 },
    { mac: 'AA:BB:CC:DD:EE:03', ip6: '2001:db8::3', wireless: true, interface: 'phy2', signal: 0 },
    { mac: 'AA:BB:CC:DD:EE:04', ip: '192.0.2.3', connected: false, interface: 'wan' }
];
function harness() {
    const notifications = [], calls = [], timers = new Map(), cleared = [];
    let reloads = 0, page, lang, seq = 0, fail = false, changeResult = { success: true };
    const data = {
        getClients: clients,
        getFirewallRules: [{ src_mac: macA.toLowerCase(), target: 'REJECT' }, {}],
        getBandwidth: [{ ip: '192.0.2.2', tx: 1024, rx: 2048 }, { ip: '2001:db8::2', tx: 512, rx: 1024 }, {}],
        getSpeedLimits: [{ mac: macA.toLowerCase(), download_val: '2', download_unit: 'Mbps' }]
    };
    const window = {
        location: { reload() { reloads++; } },
        setInterval(fn, ms) { timers.set(++seq, { fn, ms }); return seq; },
        clearInterval(id) { cleared.push(id); timers.delete(id); }
    };
    const document = { getElementById: id => page && descendants(page).find(n => n.attrs.id === id) };
    const dom = { content(node, contents) { node.children = Array.isArray(contents) ? contents : [contents]; } };
    const rpc = { declare: ({ method }) => async (...args) => {
        calls.push([method, ...args]);
        if (method === 'setFirewallRule') return changeResult;
        if (fail) throw new Error('offline');
        return data[method];
    } };
    const clientUI = new Function('view', 'baseclass', 'uci', 'ui', 'i18n', 'frame', 'L', 'E', read('zirgozar/clients.js'))(
        { extend: v => v }, { extend: v => v },
        { load: async () => {}, get: () => 'fa' },
        { addNotification: (target, message, level) => notifications.push({ target, message, level }) },
        { tr, setLang: value => { lang = value; } },
        { page: elements => E('main', {}, elements) }, { url: (...parts) => '/' + parts.join('/') }, E
    );
    function view(name) {
        return new Function('clientUI', 'rpc', 'dom', 'E', 'window', 'document', read('view/zirgozar/users/' + name + '.js'))(
            clientUI, rpc, dom, E, window, document
        );
    }
    function render(api, input) { page = api.render(input); return page; }
    return { clientUI, data, view, render, window, calls, notifications, timers, cleared,
        state: () => ({ reloads, lang }), setFail: value => { fail = value; },
        setResult: value => { changeResult = value; }, detach: () => { page = null; } };
}
async function main() {
    const h = harness();
    assert.equal(h.clientUI.url('dashboard'), '/admin/services/zirgozar/users');
    assert.equal(h.clientUI.url('details'), '/admin/services/zirgozar/users/details');
    assert.throws(() => h.clientUI.checkResult(null), /Could not apply/);
    const reason = 'Disable hardware flow offloading before applying client policies.';
    let error;
    try { h.clientUI.checkResult({ success: false, error: reason }); } catch (e) { error = e; }
    assert.equal(error.firewallSettings, true);
    h.clientUI.showError(error);
    assert.equal(find(h.notifications.at(-1).message, n => n.tag === 'a').attrs.href, '/admin/network/firewall');
    const dashboard = h.view('dashboard');
    const page = h.render(dashboard, await dashboard.load());
    assert.equal(h.state().lang, 'fa');
    assert.equal(find(page, n => n.attrs['aria-current'] === 'page').attrs.href, '/admin/services/zirgozar/users');
    const body = find(page, n => n.attrs.id === 'cm-client-tbody');
    assert.deepEqual(body.children.map(r => r.attrs['data-mac']), [macA, clients.find(c => c.ip === '192.0.2.3').mac, macB, clients.find(c => !c.ip).mac]);
    assert.match(text(body.children[0]), /Wireless.*192\.0\.2\.2.*2001:db8::2.*Blocked/);
    assert.equal(find(body.children[0], n => n.attrs['data-level'] === 3).attrs['aria-label'], '-55 dBm');
    const search = find(page, n => n.attrs.id === 'cm-search');
    const filter = id => find(page, n => n.attrs.id === id);
    const visible = () => body.children.filter(r => r.style.display !== 'none').map(r => r.attrs['data-mac']);
    search.value = ' wireless '; search.events.input();
    assert.deepEqual(visible(), [macA]);
    search.value = ''; search.events.input();
    const ip = filter('cm-ip-filter');
    ip.value = 'v6'; ip.attrs.change(); assert.equal(visible().length, 2);
    assert.ok(!text(body.children[0]).includes('192.0.2.2'));
    ip.value = 'v4'; ip.attrs.change(); assert.equal(visible().length, 3);
    ip.value = 'all'; ip.attrs.change();
    const iface = filter('cm-iface-filter');
    assert.ok(!iface.children.some(n => n.attrs.value === 'wan'));
    iface.value = 'wired'; iface.attrs.change(); assert.equal(visible().length, 2);
    iface.value = 'wireless'; iface.attrs.change(); assert.equal(visible().length, 2);
    iface.value = 'wlan0'; iface.attrs.change(); assert.deepEqual(visible(), [macA]);
    iface.value = 'all'; iface.attrs.change();
    const lease = filter('cm-lease-filter');
    lease.value = 'dynamic'; lease.attrs.change(); assert.deepEqual(visible(), [macA]);
    lease.value = 'static'; lease.attrs.change(); assert.equal(visible().length, 3);
    lease.value = 'all'; lease.attrs.change();
    const status = filter('cm-status-filter');
    status.value = 'blocked'; status.attrs.change(); assert.deepEqual(visible(), [macA]);
    status.value = 'online'; status.attrs.change(); assert.equal(visible().length, 3);
    body.children[0].attrs.click({ target: { closest: () => null } });
    assert.match(h.window.location.href, /details\?mac=AA%3ABB/);
    assert.match(text(h.render(dashboard, [[], []])), /No connected clients/);

    const firewall = h.view('firewall');
    const firewallPage = h.render(firewall, await firewall.load());
    const blocked = find(firewallPage, n => n.tag === 'button' && n.attrs['data-mac'] === macA);
    const allowed = find(firewallPage, n => n.tag === 'button' && n.attrs['data-mac'] === macB);
    assert.equal(text(blocked), 'Unblock');
    assert.equal(text(allowed), 'Block');
    blocked.attrs.click(); await settle();
    assert.deepEqual(h.calls.at(-1), ['setFirewallRule', macA, 'unblock']);
    assert.equal(h.state().reloads, 1);
    h.setResult({ success: false, error: 'Rejected' });
    allowed.attrs.click(); await settle();
    assert.deepEqual(h.calls.at(-1), ['setFirewallRule', macB, 'block']);
    assert.equal(h.state().reloads, 1);
    assert.equal(text(h.notifications.at(-1).message), 'Rejected');

    const bandwidth = h.view('bandwidth');
    const bw = h.render(bandwidth, await bandwidth.load());
    const bwBody = find(bw, n => n.attrs.id === 'cm-bw-tbody');
    assert.equal(bwBody.children.length, 2);
    assert.match(text(bwBody.children[0]), /Wireless.*1\.5 KB.*3\.0 KB.*4\.5 KB.*2 Mbps/);
    assert.match(text(bwBody.children[1]), /Wired.*0 B.*Unlimited/);
    assert.equal([...h.timers.values()][0].ms, 5000);
    const interval = find(bw, n => n.attrs.id === 'cm-bw-interval');
    interval.attrs.change({ target: { value: '1000' } });
    assert.equal([...h.timers.values()][0].ms, 1000);
    h.data.getClients = [];
    [...h.timers.values()][0].fn(); await settle();
    assert.match(text(bwBody), /No active connected clients/);
    h.data.getClients = clients;
    find(bw, n => n.tag === 'button' && text(n).includes('Refresh')).attrs.click(); await settle();
    assert.equal(bwBody.children.length, 2);
    h.setFail(true);
    assert.deepEqual(await bandwidth.load(), [[], [], []]);
    [...h.timers.values()][0].fn(); await settle();
    assert.match(text(bwBody), /No active connected clients/);
    h.detach();
    [...h.timers.values()][0].fn();
    assert.equal(h.timers.size, 0);
    assert.ok(h.cleared.length >= 2);
    assert.match(text(h.render(bandwidth, [[], [], []])), /No active connected clients/);
    console.log('Client management: shared errors/navigation, dashboard filters, firewall actions and bandwidth refresh passed');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
