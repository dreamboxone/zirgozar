/* SPDX-License-Identifier: AGPL-3.0-or-later */
'use strict';
// LuCI files are evaluated through new Function in the Node test harness.
// Attach a source URL only for byte-for-byte complete application sources.
// Partial slices and synthetic test bodies must not be attributed to a file.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { pathToFileURL } = require('node:url');
const root = path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources');
const sources = new Map();
for (const dir of ['zirgozar', 'view/zirgozar']) {
	for (const name of fs.readdirSync(path.join(root, dir))) {
		if (!name.endsWith('.js')) continue;
		const file = path.join(root, dir, name);
		if (!fs.statSync(file).isFile()) continue;
		const source = fs.readFileSync(file, 'utf8');
		// If two files have identical content, attribution is ambiguous.
		sources.set(source, sources.has(source) ? null : file);
	}
}
function nameBody(args) {
	const body = args[args.length - 1];
	const file = sources.get(body);
	if (!file) return args;
	const url = pathToFileURL(file);
	// V8 offsets depend on the constructor's parameter list. Separate
	// variants instead of merging incompatible function ranges.
	const signature = crypto.createHash('sha256').update(JSON.stringify(args.slice(0, -1))).digest('hex');
	url.searchParams.set('zgz_coverage', signature);
	return [...args.slice(0, -1), body + '\n//# sourceURL=' + url.href + '\n'];
}
global.Function = new Proxy(Function, {
	apply(target, receiver, args) {
		return Reflect.apply(target, receiver, nameBody(args));
	},
	construct(target, args, newTarget) {
		return Reflect.construct(target, nameBody(args), newTarget);
	}
});
