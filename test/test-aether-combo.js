// SPDX-License-Identifier: AGPL-3.0-or-later
// usage:
//   test-aether-combo.js config <xray.json> [--strategy=S] [--interval=I] [--url=U] <member>...   (WARP is always a member)
//   test-aether-combo.js member <xray.json>      a balancing member's core: door, balancer and observatory survive
//   test-aether-combo.js absent <xray.json>      no combined tunnel at all
const assert = require('assert');
const [, , mode, file, ...rest] = process.argv;
const opts = {}, members = [];
for (const a of rest) { const m = /^--(\w+)=(.*)$/.exec(a); if (m) opts[m[1]] = m[2]; else members.push(a); }
const c = JSON.parse(require('fs').readFileSync(file, 'utf8'));
const rules = c.routing.rules;
const bal = (c.routing.balancers || []).find(b => b.tag === 'aether-combo-bal');
const inbound = c.inbounds.find(i => i.tag === 'aether-combo');

if (mode === 'probe') {
  assert(c.observatory, 'a combination without another owner writes one observatory');
  assert(!c.burstObservatory, 'no second probe object');
  assert(c.observatory.subjectSelector.includes('combo-'), 'the combination is a probe subject');
  assert.equal(new Set(c.observatory.subjectSelector).size, c.observatory.subjectSelector.length, 'subjects are unique');
  if (opts.interval) assert.equal(c.observatory.probeInterval, opts.interval, 'interval');
  if (opts.url) assert.equal(c.observatory.probeUrl, opts.url, 'url');
  assert.strictEqual(typeof c.observatory.enableConcurrency, 'boolean', 'concurrency is a JSON boolean');
  process.exit(0);
}
if (mode === 'absent') {
  assert(!bal, 'no balancer');
  assert(!inbound, 'no combo door');
  assert(!c.outbounds.some(o => /^combo-/.test(o.tag || '')), 'no combo outbounds');
  assert(!rules.some(r => r.balancerTag === 'aether-combo-bal'), 'no combo rule');
  assert(!rules.some(r => (r.inboundTag || []).includes('aether-combo')), 'no rule for the door');
  process.exit(0);
}
if (mode !== 'config' && mode !== 'member') process.exit(2);

const port = opts.port ? +opts.port : 10808;
assert(inbound && inbound.port === port && inbound.listen === '127.0.0.1', 'combo door is the bridge port, on loopback only');
assert(bal, 'balancer exists');
const want = ['combo-warp', ...members.map(m => 'combo-' + m)].sort();
assert.deepStrictEqual([...bal.selector].sort(), want, 'selector');
assert.strictEqual(bal.fallbackTag, 'combo-warp', 'WARP is the fallback');
assert.strictEqual(bal.strategy.type, opts.strategy || 'leastPing', 'strategy');
const ports = { 'combo-warp': 10810, 'combo-tor': 10811, 'combo-psiphon': 10812 };
for (const tag of want) {
  const o = c.outbounds.find(x => x.tag === tag);
  assert(o && o.protocol === 'socks', tag + ' outbound');
  assert.strictEqual(o.settings.servers[0].port, ports[tag], tag + ' port');
  assert.strictEqual(o.settings.servers[0].address, '127.0.0.1', tag + ' is loopback');
}
// a reverse carrier is never an exit, and no tag may exist that is not wanted
for (const tag of Object.keys(ports)) if (!want.includes(tag)) assert(!c.outbounds.some(x => x.tag === tag), tag + ' must not exist');
assert.strictEqual(new Set(c.outbounds.map(o => o.tag).filter(Boolean)).size, c.outbounds.filter(o => o.tag).length, 'outbound tags are unique');

const at = rules.findIndex(r => r.balancerTag === 'aether-combo-bal');
assert(at >= 0, 'rule to the balancer');
assert.deepStrictEqual(rules[at].inboundTag, ['aether-combo']);
assert(!rules[at].network, 'the balancer rule takes every TCP flow that is left');
// UDP cannot go through Tor or Psiphon: it is sent to WARP, ahead of the balancer
const udp = rules.findIndex(r => (r.inboundTag || []).includes('aether-combo') && r.network === 'udp');
assert(udp >= 0 && udp < at, 'UDP rule precedes the balancer rule');
assert.strictEqual(rules[udp].outboundTag, 'combo-warp', 'UDP goes to WARP');
// exactly these two rules mention the door
assert.strictEqual(rules.filter(r => (r.inboundTag || []).includes('aether-combo')).length, 2, 'only the UDP and balancer rules use the door');
if (mode === 'config') {
  // everything ahead of them must be tied to some other inbound, or it could swallow this traffic
  for (const r of rules.slice(0, udp)) assert(r.inboundTag && !r.inboundTag.includes('aether-combo'), 'an earlier rule is not tied to its own inbound');
  // and no rule may send the door's traffic back to loopback or to the door itself
  for (const r of rules) if (r.outboundTag && r.inboundTag && r.inboundTag.includes('aether-combo')) assert(r.outboundTag === 'combo-warp');
}
const obs = c.observatory;
assert(obs && obs.subjectSelector.includes('combo-'), 'observatory probes the exits');
if (opts.interval) assert.strictEqual(obs.probeInterval, opts.interval, 'probe interval');
if (opts.url) assert.strictEqual(obs.probeUrl, opts.url, 'probe url');
assert(/^[1-9][0-9]*(s|m|h)$/.test(obs.probeInterval), 'probe interval is valid');
assert(/^https?:\/\//.test(obs.probeUrl), 'probe url is valid');
assert(!(c.burstObservatory && !obs), 'leastPing/random/roundRobin need the plain observatory');
if (mode === 'member') {
  assert(c.inbounds.some(i => i.tag === 'socks-in'), 'the member keeps its SOCKS door');
  assert(c.inbounds.some(i => i.tag === 'aether-via'), 'the member keeps the exit-node entrance');
  assert(c.inbounds.every(i => ['socks-in', 'aether-via', 'aether-combo', 'ovpn-via'].includes(i.tag)), 'nothing else listens in a member');
}
