/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname,
	'../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/geoview.js'), 'utf8');

async function main() {
	const inputs = [], buttons = [], notes = [], requests = [];
	let result, output;
	const element = tag => {
		const node = { value: '', addEventListener(event, handler) { this[event] = handler; } };
		if (tag === 'input') inputs.push(node);
		if (tag === 'textarea') output = node;
		return node;
	};
	const view = new Function('view', 'rpc', 'uci', 'i18n', 'pui', 'E', source)(
		{ extend: definition => definition },
		{ declare: ({ method }) => async (...args) => {
			requests.push([method, ...args]);
			if (result instanceof Error) throw result;
			return result;
		} },
		{ get: () => 'en', load: async () => { throw new Error('UCI unavailable'); } },
		{ tr: text => text, setLang: language => assert.equal(language, 'en') },
		{
			btn: (label, style, run) => {
				const button = { label, style, click: () => run({ currentTarget: button }) };
				buttons.push(button);
				return button;
			},
			note: (button, text, level) => notes.push({ button, text, level }),
			page: cards => cards,
			card: (label, icon, color, body) => ({ label, icon, color, body })
		},
		element
	);
	assert.equal(await view.load(), null);
	view.render();
	const [lookup, extract, install] = buttons;
	await lookup.click();
	assert.equal(requests.length, 0);
	assert.equal(notes.at(-1).level, 'warn');

	inputs[0].value = ' example.org ';
	result = { result: 'geosite:example ', rules: 'example-rule' };
	await lookup.click();
	assert.deepEqual(requests.at(-1), ['geoview', 'lookup', 'example.org']);
	assert.match(output.value, /^geosite:example\n.*\nRules containing this value:\nexample-rule$/);

	inputs[1].value = 'geosite:example';
	for (const [value, level] of [[{ error: 'nogeoview' }, 'warn'],
		[{ error: 'nogeo' }, 'warn'], [{ error: 'invalid' }, 'error'], [new Error('RPC failed'), 'error']]) {
		result = value;
		await extract.click();
		assert.equal(notes.at(-1).level, level);
		assert.equal(output.value, '');
	}
	result = null;
	await extract.click();
	assert.match(output.value, /No results/);
	await install.click();
	assert.deepEqual(requests.at(-1), ['action', 'core_install', 'geoview']);
	assert.equal(notes.at(-1).level, 'info');
}

main().catch(error => {
	console.error(error);
	process.exitCode = 1;
});
