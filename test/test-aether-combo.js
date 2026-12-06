// SPDX-License-Identifier: AGPL-3.0-or-later
// usage: test-aether-combo.js config <xray.json> <member>...   (WARP is always a member)
const assert = require('assert');
const [, , mode, file, ...members] = process.argv;
if (mode !== 'config') process.exit(2);
const c = JSON.parse(require('fs').readFileSync(file, 'utf8'));
const inbound = c.inbounds.find(i => i.tag === 'aether-combo');
assert(inbound && inbound.port === 10808 && inbound.listen === '127.0.0.1', 'combo door is the bridge port');
const bal = (c.routing.balancers || []).find(b => b.tag === 'aether-combo-bal');
assert(bal, 'balancer exists');
const want = ['combo-warp', ...members.map(m => 'combo-' + m)].sort();
assert.deepStrictEqual([...bal.selector].sort(), want, 'selector');
assert.strictEqual(bal.fallbackTag, 'combo-warp');
assert(['leastPing', 'random', 'roundRobin'].includes(bal.strategy.type));
const ports = { 'combo-warp': 10810, 'combo-tor': 10811, 'combo-psiphon': 10812 };
for (const tag of want) {
  const o = c.outbounds.find(x => x.tag === tag);
  assert(o && o.protocol === 'socks', tag + ' outbound');
  assert.strictEqual(o.settings.servers[0].port, ports[tag], tag + ' port');
}
for (const tag of Object.keys(ports)) if (!want.includes(tag)) assert(!c.outbounds.some(x => x.tag === tag), tag + ' must not exist');
const at = c.routing.rules.findIndex(r => r.balancerTag === 'aether-combo-bal');
assert(at >= 0, 'rule to the balancer');
assert.deepStrictEqual(c.routing.rules[at].inboundTag, ['aether-combo']);
// everything ahead of it must be tied to some other inbound, or it could swallow this traffic
for (const r of c.routing.rules.slice(0, at)) assert(r.inboundTag && !r.inboundTag.includes('aether-combo'), 'an earlier rule is not tied to its own inbound');
assert(c.observatory && c.observatory.subjectSelector.includes('combo-'), 'observatory probes the exits');
