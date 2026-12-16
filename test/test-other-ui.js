/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname,
    '../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/other.js'), 'utf8');

function fixture(lan, config, savedLan, action) {
    const sections = [];
    const collapsed = [];
    const notes = [];
    const calls = [];
    const mapEl = {};
    let lang;
    let mounted = false;
    let sorted = false;
    const rpc = { declare: ({ method }) => {
        if (method === 'lan') return lan;
        assert.equal(method, 'action');
        return async (...args) => {
            calls.push(args);
            return action(...args);
        };
    } };
    const uci = {
        load: name => {
            assert.equal(name, 'zirgozar');
            return config();
        },
        get: (pkg, section, key) => {
            assert.equal(pkg, 'zirgozar');
            assert.equal(section, 'config');
            return key === 'lang' ? 'fa' : savedLan;
        }
    };
    const form = {
        Map: class {
            constructor(pkg, title) {
                assert.equal(pkg, 'zirgozar');
                assert.equal(title, 'Other Settings');
            }
            section(type, name) {
                const section = {
                    type, name, fields: new Map(),
                    option(kind, key) {
                        assert.ok(!this.fields.has(key), key);
                        const field = {
                            kind, values: [], dependencies: [],
                            value(...args) { this.values.push(args); },
                            depends(...args) { this.dependencies.push(args); }
                        };
                        this.fields.set(key, field);
                        return field;
                    }
                };
                sections.push(section);
                return section;
            }
            async render() { return mapEl; }
        }
    };
    for (const name of ['NamedSection', 'GridSection', 'Flag', 'ListValue', 'Value',
        'DummyValue', 'DynamicList', 'TextValue']) form[name] = name;
    const pui = {
        mount: () => { mounted = true; },
        loadInfo: (name, read) => {
            assert.equal(name, 'lan');
            return read();
        },
        collapseSection: (section, name) => {
            assert.ok(sections.includes(section));
            collapsed.push(name);
        },
        btn: (label, style, click, icon) => ({ label, style, click, icon }),
        note: (button, message, status) => notes.push({ button, message, status }),
        card: (title, icon, color, body) => ({ title, icon, color, body }),
        sortable: (element, pkg) => {
            assert.equal(element, mapEl);
            assert.equal(pkg, 'zirgozar');
            sorted = true;
        },
        page: elements => elements
    };
    const i18n = {
        tr: text => text === 'Expecting: %s' ? { format: value => 'Expecting: ' + value } : text,
        setLang: value => { lang = value; }
    };
    const E = (tag, attrs, children) => ({ tag, attrs, children });
    const api = new Function('view', 'form', 'rpc', 'uci', 'pui', 'i18n', 'E', source)(
        { extend: definition => definition }, form, rpc, uci, pui, i18n, E
    );
    return {
        api, sections, collapsed, notes, calls, mapEl,
        state: () => ({ lang, mounted, sorted }),
        field: key => {
            const matches = sections.filter(section => section.fields.has(key));
            assert.equal(matches.length, 1, key);
            return matches[0].fields.get(key);
        }
    };
}

function checkValidation(field, valid, invalid) {
    for (const value of valid) assert.equal(field.validate('config', value), true, value);
    for (const value of invalid) assert.notEqual(field.validate('config', value), true, value);
}

async function main() {
    const interfaces = { interfaces: [
        null, {}, { dev: 'br-lan', net: 'lan' }, { dev: 'br-lan', net: 'duplicate' },
        { dev: 'guest' }
    ] };
    const readLan = async () => interfaces;
    const readConfig = async () => 'zirgozar';
    const unavailable = async () => { throw new Error('unavailable'); };
    const f = fixture(readLan, readConfig, 'old-lan', async name => ({ already: name === 'set_clock' }));
    assert.deepEqual(await f.api.load(), [interfaces, 'zirgozar']);
    assert.deepEqual(await fixture(unavailable, readConfig).api.load(), [{}, 'zirgozar']);
    assert.deepEqual(await fixture(readLan, unavailable).api.load(), [interfaces, null]);
    assert.deepEqual(await fixture(unavailable, unavailable).api.load(), [{}, null]);
    f.api.__init__();
    const page = await f.api.render([interfaces]);
    assert.deepEqual(f.state(), { lang: 'fa', mounted: true, sorted: true });
    assert.equal(page[0], f.mapEl);
    assert.deepEqual(f.collapsed, ['delay', 'forwarding', 'singbox-lx', 'xray']);

    const field = f.field;
    assert.equal(field('health_interval').default, '3');
    assert.deepEqual(field('health_interval').values.map(v => v[0]), ['1', '2', '3', '5', '10', '15', '30']);
    assert.equal(field('health_slow_ms').datatype, 'range(500,30000)');
    assert.deepEqual(field('health_slow_ms').dependencies, [[{ start_daemon: '1', health_switch_slow: '1' }]]);
    assert.equal(field('start_time_mode').values.length, 24);
    assert.equal(field('start_week_mode').values.some(v => v[0] === '8'), false);
    assert.equal(field('restart_week_mode').values.some(v => v[0] === '8'), true);
    assert.equal(field('restart_interval_mode').values.length, 24);
    assert.deepEqual(field('restart_interval_mode').dependencies, [['restart_week_mode', '8']]);

    for (const key of ['tcp_no_redir_ports', 'udp_no_redir_ports', 'tcp_redir_ports', 'udp_redir_ports'])
        checkValidation(field(key), ['', '80', '80, 443', '1000:2000', '1000-2000'], ['abc', '80,,443', '80;443', '80:']);
    assert.match(field('_ports_tip').cfgvalue(), /1000:2000/);
    assert.deepEqual(field('lan_zone').values, [['', 'All'], ['br-lan', 'br-lan (lan)'],
        ['guest', 'guest ()'], ['old-lan', 'old-lan']]);
    assert.deepEqual(field('accept_icmpv6').dependencies, [['ipv6', 'proxy']]);
    assert.deepEqual(field('ipv6').values.map(v => v[0]), ['off', 'block', 'proxy']);

    checkValidation(field('lx_decoy_outbound'), ['', 'masque', 'wireguard'], ['selector', 'MASQUE', 'xray']);
    checkValidation(field('lx_decoy_detour'), ['', 'vless', 'my-relay'], ['selector', 'urltest', 'chain', '1relay']);
    for (const key of ['lx_masque_idle', 'lx_trusttunnel_idle'])
        checkValidation(field(key), ['', '0', '30s', '1.5m', '1h30m'], ['-1s', '20', '1day']);
    checkValidation(field('singbox_lx_options'), ['', '{}', '{"wg":{}}', '{"mtu":1400}'],
        ['[1]', 'null', 'true', '{bad}', '{"awg_masquerade":false}', '{"wg":{"idle":1}}']);
    checkValidation(field('freedom_close'), ['', '{}', '{"rewriteHost":"example.com"}'], ['[]', 'null', 'false', '{bad}']);
    checkValidation(field('freedom_firewall'), ['', ' ', '[]', '[{}]'], ['{}', '[null]', '[[]]', '[1]', '{bad}']);
    assert.deepEqual(field('fragment_lengths').dependencies, [['fragment', '1']]);
    assert.deepEqual(field('mux_concurrency').dependencies, [['mux', '1']]);

    checkValidation(field('console_user'), ['', 'admin-1._', 'a'.repeat(64)], ['a b', 'a'.repeat(65), 'admin:root']);
    checkValidation(field('console_password_hash'), ['', '$2b$12$' + 'a'.repeat(53)],
        ['plain-password', '$2b$11$' + 'a'.repeat(53), '$2b$15$' + 'a'.repeat(53), '$2b$12$short']);
    checkValidation(field('lbss'), ['example.com:443', '[2001:db8::1]:443'], ['', 'example.com', 'a b:443', 'host:abc']);
    assert.equal(field('stats_flush_minutes').default, '5');
    assert.equal(field('stats_flush_minutes').rmempty, false);

    const reset = field('_forget').render().children[0];
    const clock = page[1].body.children[1];
    const button = {};
    await reset.click({ currentTarget: button });
    await clock.click({ currentTarget: button });
    assert.deepEqual(f.calls, [['stats_reset', ''], ['set_clock', '']]);
    assert.deepEqual(f.notes.map(n => [n.message, n.status]), [
        ['Traffic history cleared.', 'ok'], ['The router clock was already set.', 'ok']
    ]);
    assert.ok(f.notes.every(n => n.button === button));

    const second = fixture(readLan, readConfig, 'br-lan', async () => ({}));
    const secondPage = await second.api.render([interfaces]);
    assert.equal(second.field('lan_zone').values.filter(v => v[0] === 'br-lan').length, 1);
    await secondPage[1].body.children[1].click({ currentTarget: button });
    assert.equal(second.notes[0].message, 'Router clock set: Tehran time, with the Iranian time servers.');
    const empty = fixture(readLan, readConfig, '', async () => { throw new Error('RPC failed'); });
    const emptyPage = await empty.api.render(null);
    assert.deepEqual(empty.field('lan_zone').values, [['', 'All']]);
    await assert.rejects(emptyPage[1].body.children[1].click({ currentTarget: button }), /RPC failed/);
    await assert.rejects(empty.field('_forget').render().children[0].click({ currentTarget: button }), /RPC failed/);
    assert.deepEqual(empty.notes, []);
    console.log('Other Settings: full view, scheduling, validators, interfaces and RPC outcomes passed');
}
main().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
