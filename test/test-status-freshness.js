/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/status.js'), 'utf8');
const pending = [], rendered = [], saved = new Map();
const api = new Function('rpc', 'i18n', 'window', 'capture',
 source.slice(0, source.indexOf('\nreturn baseclass.extend(')) + `
 renderState = function(st) { lastState = st; capture(st); };
 return { refreshState, cachedState };
 `)(
 {declare: () => () => new Promise((resolve,reject) => pending.push({resolve,reject}))},
 {tr: s => s}, {sessionStorage:{getItem:k=>saved.get(k), setItem:(k,v)=>saved.set(k,v)}}, st=>rendered.push(st));
(async () => {
 let request = api.refreshState();
 pending.shift().resolve({enabled:true,connected:true,core_running:true,status:'ready'});
 await request;
 assert.equal(rendered.at(-1).connected,true);
 assert.equal(api.cachedState().stale,true);
 request = api.refreshState();
 pending.shift().reject(new Error('RPC unavailable'));
 await request;
 assert.equal(rendered.at(-1).stale,true);
 assert.equal(rendered.at(-1).connected,false);
 request = api.refreshState();
 pending.shift().resolve({});
 await request;
 assert.equal(rendered.at(-1).stale,true);
 const old = api.refreshState(), newer = api.refreshState();
 const oldReply=pending.shift(), newReply=pending.shift();
 newReply.resolve({enabled:true,connected:true,core_running:true,status:'ready'});
 await newer;
 oldReply.reject(new Error('late failure'));
 await old;
 assert.equal(rendered.at(-1).connected,true);
 assert.equal(rendered.at(-1).stale,undefined);
 console.log('Status freshness: RPC failures, malformed replies, cached data, recovery and response races passed');
})().catch(error => { console.error(error); process.exitCode=1; });

const completeStorage = new Map();
const complete = new Function('baseclass', 'rpc', 'i18n', 'window', source)(
 {extend: value => value}, {declare: () => () => Promise.resolve({})}, {tr: value => value},
 {sessionStorage: {getItem: key => completeStorage.get(key), setItem: (key, value) => completeStorage.set(key, value)}});
(async () => {
 const key = 'zirgozar.dashboard.state.v1';
 completeStorage.set(key, JSON.stringify({time: Date.now(), state: {enabled:true, connected:true}}));
 const [cached, traffic] = await complete.load();
 assert.equal(cached.stale, true);
 assert.equal(traffic, null);
 completeStorage.set(key, JSON.stringify({time: Date.now() - 86400001, state: {enabled:true}}));
 assert.deepEqual(await complete.load(), [null, null]);
 completeStorage.set(key, 'invalid');
 assert.deepEqual(await complete.load(), [null, null]);
 completeStorage.delete(key);
 console.log('Complete status module rejects expired and invalid saved state');
})().catch(error => { console.error(error); process.exitCode = 1; });
