/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const readonly = names => Object.fromEntries(names.split(/\s+/).filter(Boolean).map(name => [name, 'readonly']));
const browser = readonly('window document navigator location console URL URLSearchParams XMLHttpRequest fetch Headers Request Response AbortController FormData Blob File FileReader TextEncoder TextDecoder Uint8Array ArrayBuffer localStorage sessionStorage setTimeout clearTimeout setInterval clearInterval queueMicrotask requestAnimationFrame cancelAnimationFrame atob btoa alert confirm prompt performance crypto Event CustomEvent HTMLElement Node CSS MutationObserver ResizeObserver IntersectionObserver getComputedStyle DecompressionStream structuredClone Temporal');
const luci = readonly('L E _ N_ view form rpc uci ui fs network firewall validation dom poll request baseclass tools widgets session xray transport status i18n presets clients nodelink navigation connectionchecks aetherscan qr toml logfa');
const node = readonly('require module exports __dirname __filename process Buffer console setTimeout clearTimeout setInterval clearInterval setImmediate clearImmediate global URL URLSearchParams TextEncoder TextDecoder fetch performance structuredClone');
// LuCI's loader turns leading require directives into function parameters.
// Resolve them for each individual source, not a global alias allowlist.
// Read the snapshot being linted (current or trusted base), not the checkout.
function luciBindings(source) {
	const bindings = {};
	let rest = source;
	const trivia = /^(?:\s+|\/\*[\s\S]*?\*\/|\/\/[^\r\n]*(?:\r?\n|$))*/;
	const directive = /^(["'])(use[ \t]+strict|require[ \t]+[A-Za-z0-9_.-]+(?:[ \t]+as[ \t]+[A-Za-z_][A-Za-z0-9_]*)?)\1[ \t]*;/;
	for (;;) {
		rest = rest.slice(rest.match(trivia)[0].length);
		const match = rest.match(directive);
		if (!match) break;
		const words = match[2].split(/[ \t]+/);
		if (words[0] === 'require') {
			const name = words[3] || words[1].replace(/[^a-zA-Z0-9_]/g, '_');
			bindings[name] = 'readonly';
		}
		rest = rest.slice(match[0].length);
	}
	return bindings;
}
function luciSourceConfigs(directory) {
	if (!existsSync(directory)) return [];
	const configs = [];
	for (const entry of readdirSync(directory, { withFileTypes: true })) {
		const file = join(directory, entry.name);
		if (entry.isDirectory()) configs.push(...luciSourceConfigs(file));
		else if (entry.isFile() && file.endsWith('.js')) {
			configs.push({
				files: [file],
				languageOptions: { globals: luciBindings(readFileSync(file, 'utf8')) },
			});
		}
	}
	return configs;
}

export default [
	{
		files: ['**/*.js', '**/*.cjs'],
		languageOptions: { ecmaVersion: 'latest', sourceType: 'script', globals: { ...node } },
		rules: {
			'no-undef': 'warn',
			'no-unused-vars': ['warn', { args: 'all', caughtErrors: 'all' }],
			'no-unreachable': 'warn',
			'no-dupe-keys': 'warn',
			'no-dupe-args': 'warn',
			'no-duplicate-case': 'warn',
			'no-redeclare': 'warn',
			'no-func-assign': 'warn',
			'no-const-assign': 'warn',
			'no-invalid-regexp': 'warn',
			'no-self-assign': 'warn',
			'no-unsafe-finally': 'warn',
			'use-isnan': 'warn',
			'valid-typeof': 'warn',
		},
	},
	{
		files: ['package/luci-app-zirgozar/**/*.js'],
		languageOptions: {
			// LuCI evaluates the source as a function body, not an ES module.
			parserOptions: { ecmaFeatures: { globalReturn: true } },
			globals: {
				...Object.fromEntries(Object.keys(node).map(name => [name, 'off'])),
				...browser, ...readonly('L E _ N_'),
			},
		},
	},
	...luciSourceConfigs('package/luci-app-zirgozar'),
	{
		files: ['test/**/*.js', 'test/**/*.cjs'],
		languageOptions: { sourceType: 'commonjs', globals: { ...browser, ...luci, ...node } },
	},
];
