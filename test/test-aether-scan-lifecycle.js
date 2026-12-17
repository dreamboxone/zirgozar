/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert = require('node:assert/strict');
const { read, element, find, settle } = require('./view-fixture.cjs');

function setup(responses) {
    const calls = [], timers = new Map(), cleared = [], applied = [];
    let modal, hidden = 0, sequence = 0;
    const window = {
        setTimeout(fn, delay) { assert.equal(delay, 1500); timers.set(++sequence, fn); return sequence; },
        clearTimeout(id) { cleared.push(id); timers.delete(id); }
    };
    const rpc = { declare: () => async (...args) => {
        calls.push(args);
        assert.ok(responses.length, 'unexpected RPC: ' + args[0]);
        const response = responses.shift();
        if (response instanceof Error) throw response;
        return response;
    } };
    const E = (tag, attrs, children) => {
        const node = element(tag, attrs, children);
        node.textContent = typeof children === 'string' ? children : '';
        return node;
    };
    const api = new Function('baseclass','rpc','ui','i18n','E','window',read('zirgozar/aetherscan.js'))(
        {extend: v => v}, rpc, {showModal: (title, items) => {assert.equal(title, 'Aether endpoint scan'); modal = items[0];}, hideModal: () => {hidden++;}},
        {tr: v => v}, E, window);
    const draft = {sid:'fixture',protocol:'masque'};
    return {api, calls, timers, cleared, applied, draft, hidden: () => hidden, modal: () => modal,
        status: () => modal.children[1].textContent,
        log: () => modal.children[3].textContent,
        endpoints: () => modal.children[2].textContent,
        button: label => find(modal,n => n.tag === 'button' && n.textContent === label),
        start: (apply = (result, protocol) => applied.push({result,protocol})) => api.open(draft,apply),
        poll: async () => { const entry = timers.entries().next().value; assert.ok(entry); timers.delete(entry[0]); await entry[1](); }
    };
}
async function main() {
    const progress = {ok:true,running:true,state:'running',log:'Fixture probe'};
    const result = {endpoint:'192.0.2.1:443'};
    const found = {ok:true,running:false,state:'found',protocol:'masque',result};
    const s = setup([progress,progress,found]);
    await s.start();
    assert.deepEqual(s.calls[0],['aether_scan_start',JSON.stringify(s.draft)]);
    assert.match(s.status(),/Scanning/); assert.equal(s.log(),'Fixture probe');
    assert.equal(s.button('Cancel scan').disabled,false);
    await s.poll(); assert.equal(s.timers.size,1);
    await s.poll(); assert.equal(s.endpoints(),result.endpoint);
    assert.deepEqual(s.applied,[{result,protocol:'masque'}]); assert.equal(s.timers.size,0);
    assert.equal(s.button('Cancel scan').disabled,true);
    s.button('Close window').attrs.click(); assert.equal(s.hidden(),1); assert.equal(s.calls.length,3);

    const c = setup([progress,{}, {ok:true,running:false,state:'cancelled'}]);
    await c.start(); await c.button('Cancel scan').attrs.click();
    assert.match(c.status(),/Stopping/); assert.equal(c.button('Cancel scan').disabled,true);
    await c.poll(); assert.match(c.status(),/cancelled/);
    assert.deepEqual(c.calls[1],['aether_scan_cancel','fixture']); assert.equal(c.timers.size,0);

    const closing = setup([progress,{}]);
    await closing.start(); closing.button('Close window').attrs.click(); await settle();
    assert.equal(closing.hidden(),1); assert.equal(closing.cleared.length,1);
    assert.equal(closing.timers.size,0); assert.deepEqual(closing.calls.at(-1),['aether_scan_cancel','fixture']);
    const detached = setup([progress,{}]);
    await detached.start(); detached.modal().isConnected = false; await detached.poll();
    assert.deepEqual(detached.calls.at(-1),['aether_scan_cancel','fixture']); assert.equal(detached.timers.size,0);

    let release;
    const race = setup([new Promise(resolve => { release = resolve; }),{},{}]);
    const opening = race.start(); race.button('Close window').attrs.click(); release(progress);
    await opening; assert.equal(race.calls.filter(call => call[0] === 'aether_scan_cancel').length,2);
    assert.equal(race.timers.size,0); assert.equal(race.applied.length,0);

    for (const [responses, message] of [
        [[null], /Aether scan failed/],
        [[{ok:false,error:'Denied'}], /Denied/],
        [[new Error('RPC unavailable')], /RPC unavailable/],
        [[{ok:true,state:'error',message:'Probe failed'}], /Probe failed/]
    ]) {
        const f = setup(responses); await f.start(); assert.match(f.status(),message);
        assert.equal(f.button('Cancel scan').disabled,true); assert.equal(f.timers.size,0);
    }
    const failPoll = setup([progress,new Error('Disconnected')]);
    await failPoll.start(); await failPoll.poll(); assert.match(failPoll.status(),/Disconnected/);
    assert.equal(failPoll.timers.size,0);
    const failCancel = setup([progress,new Error('Cannot cancel')]);
    await failCancel.start(); await failCancel.button('Cancel scan').attrs.click();
    assert.match(failCancel.status(),/Cannot cancel/);
    const changed = setup([found]); await changed.start(() => { throw new Error('Protocol changed'); });
    assert.match(changed.status(),/Protocol changed/); assert.equal(changed.timers.size,0);

    const events = [], updates = [];
    const map = { lookupOption: key => key === '_aether_inner' ? null : [{getUIElement: () => ({
        setValue: value => updates.push([key,value]),
        node: {dispatchEvent: event => events.push(event.type)}
    })}] };
    const fields = {proto:'aether',aether_protocol:'gool',aether_inner:'old'};
    s.api.applyEndpoints(map,'fixture',fields,{outer:'192.0.2.3:443',inner:'192.0.2.4:443'},'gool');
    assert.equal(fields.aether_inner,'192.0.2.4:443'); assert.equal(fields.aether_outer,'192.0.2.3:443');
    assert.deepEqual(updates,[['_aether_outer','192.0.2.3:443']]); assert.deepEqual(events,['change']);
    assert.throws(() => s.api.applyEndpoints(map,'fixture',fields,result,'masque'),/protocol changed/);
    const masqueFields = {proto:'aether',aether_protocol:'masque',aether_sni:'old.example,new.example'};
    s.api.applyEndpoints(map,'fixture',masqueFields,{endpoint:'192.0.2.1:443',sni:'new.example'},'masque');
    assert.equal(masqueFields.aether_sni,'new.example,old.example');
    const pending = setup([{...progress,candidate:{endpoint:'192.0.2.1:443'}}]);
    await pending.start();
    assert.match(pending.status(),/waiting for the WARP tunnel/);
    assert.equal(pending.applied.length,0);
    const checking = setup([{...progress,candidate:result,checking_https:true}]);
    await checking.start(); assert.match(checking.status(),/checking HTTPS/);
    assert.equal(checking.applied.length,0);
    console.log('Aether scans: polling, cancellation, navigation, delayed start, RPC errors and endpoint application passed');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
