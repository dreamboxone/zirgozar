// SPDX-License-Identifier: AGPL-3.0-or-later
// usage:
//   test-aether-diag.js diag <out.json> [--owner=combo] [--state=valid] [--kind=combo]
//   test-aether-diag.js health <out.json> --exit=N --status=S [--exits=name:status[:persistence],...] [--failures=name:N]
//   test-aether-diag.js preflight <out.json> --exit=N --status=S
// Checks the --json form of zgz-aether: it is one valid JSON object, it says which
// command made it and what it exited with, and the per-exit array carries the
// status, latency, reason, role, persistence and failure count of every exit.
const assert = require('assert');
const [, , mode, file, ...rest] = process.argv;
const opts = {};
for (const a of rest) { const m = /^--(\w+)=(.*)$/.exec(a); if (m) opts[m[1]] = m[2]; }
const text = require('fs').readFileSync(file, 'utf8');
assert.strictEqual(text.trim().split('\n').length, 1, 'one line, one object');
const j = JSON.parse(text);
assert.strictEqual(j.schema, 1, 'schema');
assert.strictEqual(j.command, mode, 'command');
assert.strictEqual(typeof j.exit, 'number', 'exit is a number');
assert(j.fields && typeof j.fields === 'object', 'fields');
assert(Array.isArray(j.exits), 'exits is an array');
if (opts.exit !== undefined) assert.strictEqual(j.exit, Number(opts.exit), 'exit code');
if (opts.status !== undefined) assert.strictEqual(j.status, opts.status, 'status');
if (mode === 'diag') {
  if (opts.owner) assert.strictEqual(j.fields.probe.owner, opts.owner, 'probe owner');
  if (opts.state) assert.strictEqual(j.fields.probe.state, opts.state, 'probe state');
  if (opts.kind) assert.strictEqual(j.fields.combo.kind, opts.kind, 'combo kind');
  assert.strictEqual(typeof j.fields.tcp, 'object', 'tcp section');
  assert.strictEqual(typeof j.fields.udp, 'object', 'udp section');
  assert.strictEqual(typeof j.fields.remediation, 'object', 'remediation section');
  assert.strictEqual(j.fields.remediation.count, Object.keys(j.fields.remediation).filter(k => /^(psiphon|lyrebird|fallback|reverse|probe|ports|state|state\.restart|port\..*)$/.test(k)).length, 'remediation.count equals the hints listed');
  assert(!('none' in j.fields.remediation) || j.fields.remediation.count === 0, 'remediation.none only when there is no hint');
}
if (mode === 'health' && opts.exits) {
  const want = opts.exits.split(',').map(x => x.split(':'));
  assert.strictEqual(j.exits.length, want.length, 'number of exits: ' + j.exits.map(e => e.name));
  for (const [name, status, pers] of want) {
    const e = j.exits.find(x => x.name === name);
    assert(e, 'exit ' + name);
    assert.strictEqual(e.status, status, name + ' status');
    if (pers) assert.strictEqual(e.persistence, pers, name + ' persistence');
    if (status === 'ok') { assert.strictEqual(typeof e.latency_ms, 'number', name + ' latency'); assert.strictEqual(e.reason, '', name + ' no reason'); }
    else if (status === 'listening') { assert.strictEqual(e.latency_ms, null, name + ' is not measured'); assert.strictEqual(e.reason, '', name + ' has nothing to explain'); }
    else { assert.strictEqual(e.latency_ms, null, name + ' no latency'); assert(e.reason.length > 0, name + ' has a reason'); }
  }
}
if (mode === 'health' && opts.failures) {
  for (const f of opts.failures.split(',')) { const [n, c] = f.split(':'); assert.strictEqual(j.exits.find(x => x.name === n).failures, Number(c), n + ' failures'); }
}
process.exit(0);
