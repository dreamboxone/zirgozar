/* SPDX-License-Identifier: AGPL-3.0-or-later */
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const source = fs.readFileSync(path.join(__dirname,
	'../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/other.js'), 'utf8');

function loadView(lan, config) {
	const rpc = { declare: ({ method }) => method === 'lan' ? lan : assert.fail };
	const uci = { load: name => {
		assert.equal(name, 'zirgozar');
		return config();
	} };
	const pui = { loadInfo: (name, read) => {
		assert.equal(name, 'lan');
		return read();
	} };
	return new Function('view', 'rpc', 'uci', 'pui', 'i18n', source)(
		{ extend: definition => definition }, rpc, uci, pui, { tr: text => text }
	).load();
}

async function main() {
	const interfaces = { lan: ['br-lan'] };
	const readLan = async () => interfaces;
	const readConfig = async () => 'zirgozar';
	const unavailable = async () => { throw new Error('unavailable'); };

	assert.deepEqual(await loadView(readLan, readConfig), [interfaces, 'zirgozar']);
	assert.deepEqual(await loadView(unavailable, readConfig), [{}, 'zirgozar']);
	assert.deepEqual(await loadView(readLan, unavailable), [interfaces, null]);
}

main().catch(error => {
	console.error(error);
	process.exitCode = 1;
});
