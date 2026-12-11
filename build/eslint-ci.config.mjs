/* SPDX-License-Identifier: AGPL-3.0-or-later */
const readonly = names => Object.fromEntries(names.split(/\s+/).filter(Boolean).map(name => [name, 'readonly']));
const browser = readonly('window document navigator location console URL URLSearchParams XMLHttpRequest fetch Headers Request Response AbortController FormData Blob File FileReader TextEncoder TextDecoder Uint8Array ArrayBuffer localStorage sessionStorage setTimeout clearTimeout setInterval clearInterval queueMicrotask requestAnimationFrame cancelAnimationFrame atob btoa alert confirm prompt performance crypto Event CustomEvent HTMLElement Node CSS MutationObserver ResizeObserver IntersectionObserver');
const luci = readonly('L E _ N_ view form rpc uci ui fs network firewall validation dom poll request baseclass tools widgets session xray transport status i18n presets clients nodelink navigation connectionchecks aetherscan qr toml logfa');
const node = readonly('require module exports __dirname __filename process Buffer console setTimeout clearTimeout setInterval clearInterval setImmediate clearImmediate global URL URLSearchParams TextEncoder TextDecoder fetch performance');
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
				...browser, ...luci,
			},
		},
	},
	{
		files: ['test/**/*.js', 'test/**/*.cjs'],
		languageOptions: { sourceType: 'commonjs', globals: { ...browser, ...luci, ...node } },
	},
];
