/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const assert = require('node:assert/strict');
const { read, element: E, descendants, settle } = require('./view-fixture.cjs');
function fixture(language, translator, disabled = false) {
    let next = { text: 'first\nsecond\n', core: 'core first\ncore second' };
    let poll, timer, reloads = 0;
    const calls = [], requests = [], storage = new Map(), copies = [];
    const api = new Function('view', 'rpc', 'poll', 'uci', 'i18n', 'pui', 'logfa', 'E', 'window', 'L', 'fetch', 'location', read('view/zirgozar/log.js'))(
        { extend: v => v },
        { declare: ({ method }) => async (...args) => {
            calls.push([method, ...args]);
            if (method === 'action') return {};
            if (next instanceof Error) throw next;
            return next;
        } },
        { add: (fn, seconds) => { assert.equal(seconds, 5); poll = fn; } },
        { load: async () => { throw new Error('offline'); }, get: (pkg, section, key) => {
            assert.equal(pkg, 'zirgozar');
            assert.equal(section, 'config');
            return key === 'lang' ? language : disabled ? '0' : '1';
        } },
        { get: () => language, setLang: value => assert.equal(value, language), tr: value => value },
        { mount() {}, page: cards => E('main', {}, cards), card: (title, icon, color, body) => E('section', { title, icon, color }, body),
            btn: (label, style, click) => E('button', { label, style, click }),
            copyBtn: fn => { copies.push(fn); return E('button'); } },
        translator, E,
        { setTimeout: fn => { timer = fn; }, sessionStorage: { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value) } },
        { env: { resource_version: '1', base_url: '/resources' } },
        async (...args) => { requests.push(args); }, { reload: () => { reloads++; } }
    );
    return { api, calls, requests, copies, set: value => { next = value; },
        poll: () => poll(), start: () => timer(), reloads: () => reloads };
}
async function main() {
    const f = fixture('en', {});
    assert.deepEqual(await f.api.load(), [{}, null]);
    f.api.__init__();
    const page = f.api.render();
    const [runtime, core] = descendants(page).filter(n => n.tag === 'pre');
    assert.equal(runtime.attrs.dir, 'ltr');
    runtime.scrollTop = 42;
    f.start(); await settle();
    assert.equal(runtime.textContent, 'second\nfirst');
    assert.equal(runtime.scrollTop, 42);
    assert.equal(core.textContent, 'core second\ncore first');
    assert.equal(f.copies[0](), runtime.textContent);
    f.set({});
    const buttons = descendants(page).filter(n => n.attrs.label === 'Delete');
    await buttons[0].attrs.click();
    assert.deepEqual(f.calls.slice(-2), [['action', 'clear_log', ''], ['log']]);
    assert.equal(runtime.textContent, 'Nothing has been logged yet.');
    await buttons[1].attrs.click();
    assert.deepEqual(f.calls.slice(-2), [['action', 'clear_core_log', ''], ['log']]);
    f.set(new Error('offline')); await f.poll();
    assert.equal(runtime.textContent, 'Nothing has been logged yet.');
    const fa = fixture('fa', { text: value => 'FA:' + value, core: () => { throw new Error('old translation'); } });
    const [fr, fc] = descendants(fa.api.render()).filter(n => n.tag === 'pre');
    await fa.poll();
    assert.equal(fr.attrs.dir, 'rtl');
    assert.equal(fr.textContent, 'second\nFA:first');
    assert.equal(fc.textContent, 'core second\ncore first');
    const old = fixture('fa', {}, true);
    const [, emptyCore] = descendants(old.api.render()).filter(n => n.tag === 'pre');
    old.set(null); await old.poll(); await old.poll(); await settle();
    assert.equal(old.requests.length, 1);
    assert.deepEqual(old.requests[0], ['/resources/zirgozar/logfa.js?v=1', { cache: 'reload' }]);
    assert.equal(old.reloads(), 1);
    assert.match(emptyCore.textContent, /switched off/);
    console.log('Runtime logs: refresh, newest-first order, copy, deletion, Persian fallback and error handling passed');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
