/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { read } = require('./view-fixture.cjs');
const { capture } = require('./luci-helpers.cjs');

const source = read('zirgozar/nodelink.js');
const deps = { baseclass: { extend: value => value }, i18n: { tr: value => value } };
if (process.argv[2] === 'raw') {
    new Function(...Object.keys(deps), source)(...Object.values(deps));
} else if (process.argv[2] === 'capture') {
    const helpers = capture(source, ['nameFromLink'], deps);
    assert.equal(typeof helpers.nameFromLink, 'function');
} else if (process.argv[2] === 'called') {
    const helpers = capture(source, ['nameFromLink'], deps);
    assert.equal(helpers.nameFromLink('vless://id@example.com:443#Fixture'), 'Fixture');
    assert.throws(() => capture(source + '\n', ['nameFromLink'], deps), /exact LuCI module/);
} else {
    const work = fs.mkdtempSync(path.join(os.tmpdir(), 'zgz-capture-test-'));
    try {
        function report(mode) {
            const directory = path.join(work, mode);
            fs.mkdirSync(directory);
            const child = spawnSync(process.execPath, ['--require', path.join(__dirname, 'coverage-luci.cjs'), __filename, mode], {
                encoding: 'utf8',
                env: { ...process.env, ZGZ_LUCI_STATEMENTS: directory, NODE_V8_COVERAGE: '' }
            });
            assert.equal(child.status, 0, child.stderr || child.stdout);
            const files = fs.readdirSync(directory).filter(name => /^statements-\d+\.json$/.test(name));
            assert.equal(files.length, 1);
            const data = JSON.parse(fs.readFileSync(path.join(directory, files[0]), 'utf8'));
            assert.deepEqual(Object.keys(data), ['zirgozar/nodelink.js']);
            return data['zirgozar/nodelink.js'];
        }
        const raw = report('raw'), unused = report('capture'), called = report('called');
        for (const key of ['statementMap', 'branchMap', 'fnMap']) {
            assert.deepEqual(raw[key], unused[key], key);
            assert.deepEqual(raw[key], called[key], key);
        }
        for (const key of ['s', 'b', 'f']) assert.deepEqual(raw[key], unused[key], key + ' capture alone');
        const covered = data => Object.values(data.s).filter(count => count > 0).length;
        assert.ok(covered(called) > covered(raw), 'calling the actual helper must execute new statements');
        assert.equal(Object.keys(raw.s).length, Object.keys(called.s).length);
        console.log('Full-source capture integrity: identical counters before helper invocation, unchanged maps, real execution only');
    } finally { fs.rmSync(work, { recursive: true, force: true }); }
}
