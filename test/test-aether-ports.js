// SPDX-License-Identifier: AGPL-3.0-or-later
// Part of Zirgozar - https://github.com/dreamboxone/zirgozar
//
// Helpers for test-aether-ports.sh. Every check reads the generated document
// with a real JSON parser, never with a pattern.
//
//   node test-aether-ports.js ports FILE tag=port ...        listeners are exactly these integers
//   node test-aether-ports.js literals FILE                  no number in the text has a leading zero
//   node test-aether-ports.js failclosed XRAY FILE VARIANT   with every exit dead, a request on the combo door
//                                                            is dropped (VARIANT generated) - or, as the
//                                                            control, leaks when the fallbackTag is removed
//                                                            (VARIANT nofallback). Needs a real Xray.
const fs = require('fs');
const assert = require('assert/strict');
const cp = require('child_process');
const http = require('http');
const net = require('net');

const [mode, ...args] = process.argv.slice(2);
const load = f => JSON.parse(fs.readFileSync(f, 'utf8'));

if (mode === 'ports') {
  const [file, ...pairs] = args;
  const cfg = load(file);
  for (const pair of pairs) {
    const [tag, want] = pair.split('=');
    const inb = (cfg.inbounds || []).find(i => i.tag === tag);
    assert(inb, `inbound ${tag} is missing`);
    assert(Number.isInteger(inb.port), `inbound ${tag} port is not an integer: ${inb.port}`);
    assert.equal(inb.port, Number(want), `inbound ${tag}`);
  }
  // Every port anywhere in the document that is a plain number is a real port.
  (function walk(o, path) {
    if (Array.isArray(o)) return o.forEach((v, i) => walk(v, `${path}[${i}]`));
    if (o && typeof o === 'object') {
      for (const [k, v] of Object.entries(o)) {
        if (k === 'port' && typeof v === 'number') assert(Number.isInteger(v) && v >= 1 && v <= 65535, `${path}.port out of range: ${v}`);
        walk(v, `${path}.${k}`);
      }
    }
  })(cfg, '$');
  process.exit(0);
}

if (mode === 'literals') {
  const bare = fs.readFileSync(args[0], 'utf8').replace(/"(\\.|[^"\\])*"/g, '""');
  assert(!/[:\[,]\s*-?0\d/.test(bare), 'a numeric literal has a leading zero');
  process.exit(0);
}

if (mode === 'failclosed') {
  const [xray, genFile, variant] = args;
  const gen = load(genFile);
  const bal = gen.routing.balancers.find(b => b.tag === 'aether-combo-bal');
  assert(bal, 'no combo balancer in the generated configuration');
  const door = 20000 + Math.floor(Math.random() * 20000), site = door + 1;
  let leaked = false;
  const srv = http.createServer((q, r) => { if (q.url === '/leak') leaked = true; r.end('ok'); });
  srv.listen(site, '127.0.0.1', () => {
    const cfg = {
      log: { loglevel: 'warning' },
      inbounds: [{ tag: 'aether-combo', listen: '127.0.0.1', port: door, protocol: 'socks', settings: { udp: true } }],
      // The first outbound is Xray's default one, the place a connection goes
      // when the balancer names nothing. It stands for the router's "proxy"
      // (which dials this door again) and here it can be seen being reached.
      outbounds: [{ tag: 'proxy', protocol: 'freedom', settings: {} }]
        .concat(gen.outbounds.filter(o => /^combo-/.test(o.tag || '')).map(o => {
          o = JSON.parse(JSON.stringify(o)); o.settings.servers[0].port = 1; return o; // nothing listens: dead
        }))
        .concat(gen.outbounds.filter(o => o.tag === 'block')),
      observatory: { subjectSelector: ['combo-'], probeUrl: `http://127.0.0.1:${site}/probe`, probeInterval: '1s', enableConcurrency: true },
      routing: { rules: [{ type: 'field', inboundTag: ['aether-combo'], balancerTag: 'aether-combo-bal' }], balancers: [JSON.parse(JSON.stringify(bal))] },
    };
    if (variant === 'nofallback') delete cfg.routing.balancers[0].fallbackTag;
    const cfgFile = `/tmp/zgz-failclosed-${process.pid}.json`;
    fs.writeFileSync(cfgFile, JSON.stringify(cfg));
    const x = cp.spawn(xray, ['run', '-c', cfgFile], { stdio: 'ignore' });
    const finish = (code, msg) => { x.kill('SIGKILL'); srv.close(); try { fs.unlinkSync(cfgFile); } catch (e) { /* gone */ } if (msg) console.error(msg); process.exit(code); };
    const request = () => {
      const c = cp.spawn('curl', ['-s', '-o', '/dev/null', '--max-time', '6', '-x', `socks5h://127.0.0.1:${door}`, `http://127.0.0.1:${site}/leak`], { stdio: 'ignore' });
      c.on('exit', () => {
        if (variant === 'nofallback') return leaked ? finish(0) : finish(3, 'control: the unprotected balancer did not leak, so this test cannot see a leak');
        return leaked ? finish(1, 'a dead exit was handed to the default outbound') : finish(0);
      });
    };
    const wait = n => {
      const s = net.connect(door, '127.0.0.1');
      s.on('connect', () => { s.destroy(); setTimeout(request, 4500); }); // the observatory marks every exit dead
      s.on('error', () => n > 0 ? setTimeout(() => wait(n - 1), 300) : finish(2, 'Xray never listened'));
    };
    wait(30);
  });
  return;
}

console.error('usage: see the header of this file');
process.exit(2);
