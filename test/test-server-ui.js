/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/server.js'), 'utf8');
const makeKey = n => Buffer.alloc(32, n).toString('base64');

async function check(fileMode) {
    const values = {
        global: { key_source: fileMode ? 'file' : 'inline', public_key: makeKey(9), port: '51820' },
        client: { address: '10.7.0.2', name: 'Test client' }
    };
    const uci = {
        get: (pkg, section, key) => pkg === 'zirgozar_server' ? values[section]?.[key] : undefined,
        load: () => Promise.resolve()
    };
    const rpc = { declare: () => () => Promise.resolve({}) };
    const fields = {};
    const form = {
        Map: class {
            section() {
                return { option: (...args) => {
                    const choices = {};
                    return fields[args[1]] = { choices, value: (key, label) => { choices[key] = label; } };
                } };
            }
            render() {
                return Promise.resolve({ querySelector: () => ({}) });
            }
        }
    };
    const poll = { add: () => {} };
    const i18n = { tr: s => s, setLang: () => {} };
    const pui = { page: elements => elements };
    const window = { location: { hostname: 'router.example' } };
    const view = { extend: v => v };
    const api = new Function('view', 'form', 'rpc', 'poll', 'ui', 'uci', 'i18n', 'pui', 'window', 'E', source)(
        view, form, rpc, poll, {}, uci, i18n, pui, window, (tag, attrs, children) => ({ tag, attrs, children })
    );
    await api.load();
    await api.render([{ enabled: false }]);
    assert.ok(fields._status.cfgvalue().includes('role="status"'));
    assert.equal(fields.outbound.default, 'tunnel');
    assert.equal(fields.outbound.rmempty, false);
    assert.deepEqual(fields.outbound.choices, { tunnel: 'Zirgozar Tunnel', direct: 'Direct' });
    assert.equal(fields.public_key.validate('global', makeKey(9)), true);
    assert.notEqual(fields.public_key.validate('global', makeKey(0)), true);
    assert.notEqual(fields.public_key.validate('global', 'invalid'), true);
    if (fileMode) {
        assert.equal(fields.private_key, undefined);
        assert.equal(fields._generate, undefined);
        assert.ok(fields._key_file.cfgvalue().includes('/etc/zirgozar/secrets/server-wireguard.key'));
    } else {
        assert.equal(fields.private_key.password, true);
        assert.equal(fields.private_key.validate('global', makeKey(7)), true);
        assert.ok(fields._generate);
    }
    const button = fields._client.textvalue('client');
    assert.equal(button.tag, 'button');
    assert.equal(button.attrs.type, 'button');
    assert.equal(button.attrs['aria-label'], 'Client configuration: Test client');
}
check(false).then(() => check(true)).then(() => {
    console.log('WireGuard server UI: outbound choices, private file mode, legacy key editing and accessible status passed');
}).catch(error => {
    console.error(error);
    process.exitCode = 1;
});
