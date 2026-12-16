/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
// LuCI files are evaluated through new Function in the Node test harness.
// Attach a source URL only for byte-for-byte complete application sources.
// Partial slices and synthetic test bodies must not be attributed to a file.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { withCapture, hook } = require('./luci-helpers.cjs');
const { pathToFileURL } = require('node:url');
const root = path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources');
const sources = new Map();
const statements = process.env.ZGZ_LUCI_STATEMENTS;
const instrumented = new Map();
const modules = new Map();
const coverageTools = '../.github/ci-coverage/node_modules';
const instrumenter = statements
	? require(coverageTools + '/istanbul-lib-instrument').createInstrumenter({ autoWrap: true, esModules: false })
	: null;
function collectModules(directory) {
	for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
		const file = path.join(directory, entry.name);
		if (entry.isDirectory()) collectModules(file);
		if (entry.isFile() && entry.name.endsWith('.js')) {
			const source = fs.readFileSync(file, 'utf8');
			modules.set(file, source);
			// If two files have identical content, attribution is ambiguous.
			sources.set(source, sources.has(source) ? null : file);
		}
	}
}
for (const dir of ['zirgozar', 'view/zirgozar']) collectModules(path.join(root, dir));

function moduleName(file) {
	return path.relative(root, file).split(path.sep).join('/');
}

function instrument(file, source) {
	if (!instrumented.has(file)) {
		instrumented.set(file, instrumenter.instrumentSync(source, moduleName(file)));
	}
	return instrumented.get(file);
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
	const source = instrumenter ? instrument(file, body) : body;
	return [...args.slice(0, -1), source + '\n//# sourceURL=' + url.href + '\n'];
}

function reportStatements(directory, output) {
	const { createCoverageMap } = require(coverageTools + '/istanbul-lib-coverage');
	const baseline = {};
	// Count every module in scope, including modules the fixtures never load.
	for (const [file, source] of modules) {
		const name = moduleName(file);
		instrumenter.instrumentSync(source, name);
		baseline[name] = instrumenter.lastFileCoverage();
	}
	const coverage = createCoverageMap(baseline);
	for (const file of fs.readdirSync(directory).filter(name => /^statements-\d+\.json$/.test(name))) {
		coverage.merge(JSON.parse(fs.readFileSync(path.join(directory, file), 'utf8')));
	}
	const report = coverage.files().sort().map(name => {
		const file = coverage.fileCoverageFor(name);
		const summary = file.toSummary();
		const data = file.toJSON();
		// Record original source ranges, including files with zero execution.
		const uncoveredStatements = Object.entries(data.s)
			.filter(([, count]) => count === 0)
			.map(([id]) => ({ id, ...data.statementMap[id] }));
		const uncoveredBranches = Object.entries(data.b).flatMap(([id, counts]) =>
			counts.flatMap((count, index) => count === 0
				? [{ id, index, type: data.branchMap[id].type, ...data.branchMap[id].locations[index] }]
				: []));
		return { module: name, ...summary.statements, branches: summary.branches, functions: summary.functions,
			uncoveredStatements, uncoveredBranches };
	});
	const totals = coverage.getCoverageSummary();
	const statementsTotal = totals.statements;
	if (!statementsTotal.covered) throw new Error('No LuCI statements were observed');
	fs.writeFileSync(output, JSON.stringify({ statements: statementsTotal, branches: totals.branches, functions: totals.functions, modules: report }, null, 2) + '\n');
	const summary = '## LuCI JavaScript statement coverage\n\n' +
		`Statements: ${statementsTotal.covered}/${statementsTotal.total} (${statementsTotal.pct}%).\n\n` +
		`Branches: ${totals.branches.covered}/${totals.branches.total} (${totals.branches.pct}%).\n` +
		'Scope: all LuCI view and shared JavaScript modules. Full-source helper capture instruments original bytes before inserting the test hook; extracted fragments receive no credit.\n';
	process.stdout.write(summary);
	if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, summary);
}

if (require.main === module) {
	if (!instrumenter) throw new Error('Set ZGZ_LUCI_STATEMENTS to the statement data directory');
	reportStatements(statements, process.argv[2]);
} else {
	global.Function = new Proxy(Function, {
		apply(target, receiver, args) {
			return Reflect.apply(target, receiver, nameBody(args));
		},
		construct(target, args, newTarget) {
			return Reflect.construct(target, nameBody(args), newTarget);
		}
	});
	if (instrumenter) {
		// Only exact original module bytes are eligible. Instrument first so
		// the helper hook adds no counters and cannot change the denominator.
		global[hook] = (source, names) => {
			const file = sources.get(source);
			if (!file) throw new Error('Capture requires an exact LuCI module');
			return withCapture(instrument(file, source), names);
		};
		process.once('exit', () => {
			const file = path.join(statements, `statements-${process.pid}.json`);
			fs.writeFileSync(file, JSON.stringify(global.__coverage__ || {}));
		});
	}
}
