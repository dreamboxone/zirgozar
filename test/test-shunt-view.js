/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const assert = require('node:assert/strict');
const { read, element: E, text, tr } = require('./view-fixture.cjs');
function fixture(search, language = 'en', withHeading = false) {
    const fields = {}, writes = [], checks = [];
    const heading = E('h3', {}, 'old');
    const mapEl = { querySelector: () => withHeading ? heading : null };
    const form = {
        Map: class {
            section() {
                return { option: (type, key) => {
                    const field = { type, values: [], value(...args) { this.values.push(args); } };
                    fields[key] = field;
                    return field;
                } };
            }
            async render() { return mapEl; }
        }
    };
    for (const name of ['NamedSection','Value','MultiValue','ListValue','DynamicList','TextValue','Flag']) form[name] = name;
    const uci = {
        load: async () => { throw new Error('offline'); },
        get: (pkg, sid, key) => {
            assert.equal(pkg, 'zirgozar');
            return key === 'lang' ? language : sid === 'current' ? 'shunt_rules' : null;
        },
        sections: () => [{ '.name': 'current', remarks: 'Own' }, { '.name': 'other', remarks: 'Taken', group: 'Office' }, { '.name': 'third', group: 'Home' }],
        set: (...args) => writes.push(['set', ...args]), unset: (...args) => writes.push(['unset', ...args])
    };
    const api = new Function('view','form','uci','i18n','pui','E','window','L','document',read('view/zirgozar/shunt_rule.js'))(
        { extend: v => v }, form, uci, { tr, setLang: value => assert.equal(value, language), get: () => language },
        { mount() {}, page: elements => elements, checkboxes: field => checks.push(field) },
        E, { location: { search } }, { url: (...args) => '/' + args.join('/') }, { createTextNode: value => value }
    );
    return { api, fields, writes, checks, heading, mapEl };
}
function validate(field, valid, invalid) {
    for (const value of valid) assert.equal(field.validate('current', value), true, value);
    for (const value of invalid) assert.notEqual(field.validate('current', value), true, value);
}
async function main() {
    const missing = fixture('?sid=missing');
    assert.equal(await missing.api.load(), null);
    missing.api.__init__();
    assert.match(text(missing.api.render()[0]), /not there any more/);
    const f = fixture('?sid=current', 'fa', true);
    const page = await f.api.render();
    assert.equal(page[2], f.mapEl);
    assert.equal(f.heading.attrs.dir, 'rtl');
    assert.match(text(f.heading), /Shunt Rule Sing-Box\/Xray/);
    const a = f.fields;
    validate(a.remarks, ['Own','New'], ['','  ','Taken']);
    assert.deepEqual(a.group.values, [['','default'],['Home'],['Office']]);
    a.group.write('current',' office ');
    a.group.write('current','New Group');
    a.group.write('current','Default');
    a.group.remove('current');
    assert.deepEqual(f.writes, [
        ['set','zirgozar','current','group','Office'],
        ['set','zirgozar','current','group','New Group'],
        ['unset','zirgozar','current','group'],
        ['unset','zirgozar','current','group']
    ]);
    assert.deepEqual(f.checks, [a.protocol,a.inbound]);
    validate(a.source, ['','192.0.2.0/24','geoip:ir'], ['example.com','geoip:']);
    for (const key of ['port','sourcePort'])
        validate(a[key], ['', '80, 443','1000-2000','1000:2000'], ['80,','abc','80;443']);
    validate(a.domain_list, ['', '# comment\r\n\t domain:example.com\nfull:example.net', 'geosite:ir','regexp:example','rule-set:local:/etc/rules.srs','rs:remote:https://example.com/a.srs','.example.com'],
        ['https://example.com','domain:','has space','rule-set:bad:test']);
    validate(a.ip_list, ['', '192.0.2.0/24\n2001:db8::/32\n# test','geoip:ir','ext:example','rule-set:local:/etc/rules.srs'], ['example.com','geoip:','1.2.3']);
    for (const key of ['dns_server_address','dns_search_domain'])
        validate(a[key], ['', ' ', '{"dhcp":["192.0.2.1/32"]}', '{"server":"example.net"}'],
            ['{}','null','[]','{"":[]}','{"a":[]}','{"a":[2]}','{"a":"two words"}','{bad}']);
    assert.equal(a.invert.type,'Flag');
    const en = fixture('?sid=current');
    await en.api.render();
    assert.equal(en.heading.attrs.dir, undefined);
    console.log('Shunt rules: missing rule, unique names, grouping, domain/IP/port and DNS match validation passed');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
