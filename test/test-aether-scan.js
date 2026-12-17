/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const parser = path.join(__dirname, '../package/zirgozar/files/zgz-aether-scan-result');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'zgz-scan-result-'));
try {
 const cases = [
  ['masque', 'selected MASQUE gateway 162.159.198.201:443', {endpoint: '162.159.198.201:443'}],
  ['wg', 'selected WireGuard endpoint [2606:4700::1]:2408', {endpoint: '[2606:4700::1]:2408'}],
  ['gool', 'using cloudflare edge 162.159.192.1:2408 (outer) and 188.114.96.1:2408 (inner)', {outer: '162.159.192.1:2408', inner: '188.114.96.1:2408'}],
  ['mim', 'masque-in-masque ready: 162.159.198.1:443 (outer) and 162.159.199.2:443 (inner)', {outer: '162.159.198.1:443', inner: '162.159.199.2:443'}],
  ['wg-over-masque', 'gool ready: masque 162.159.198.2:443 carries wireguard 162.159.192.1:2408', {outer: '162.159.198.2:443'}]
 ];
 for (const [protocol, line, expected] of cases) {
  fs.writeFileSync(path.join(dir,'protocol'),protocol); fs.writeFileSync(path.join(dir,'aether.log'),line+'\nsocks5 server listening on 127.0.0.1:24923\n');
  const result=spawnSync('ucode',[parser,dir,'endpoints'],{encoding:'utf8'});
  assert.equal(result.status,0,result.stderr); assert.deepEqual(JSON.parse(result.stdout),expected);
 }
 fs.writeFileSync(path.join(dir,'protocol'),'masque');
 fs.writeFileSync(path.join(dir,'aether.log'),'selected MASQUE gateway invalid:port\n');
 assert.notEqual(spawnSync('ucode',[parser,dir,'endpoints']).status,0);
 const ready = 'socks5 server listening on 127.0.0.1:24923\n';
 const named = 'selected MASQUE gateway 192.0.2.1:443\n';
 const run = (log) => {
  fs.writeFileSync(path.join(dir,'aether.log'),log);
  return spawnSync('ucode',[parser,dir,'endpoints'],{encoding:'utf8'});
 };
 assert.notEqual(run(named).status,0,'candidate alone is not ready');
 assert.notEqual(run(named+'socks5 server listening on 127.0.0.1:24925\n').status,0,'auxiliary port is not the base scan listener');
 assert.notEqual(run(named+'exit location IR rejected (exit must be in DE)\n'+ready).status,0);
 assert.notEqual(run(named+ready+'MASQUE tunnel ended: test; reconnecting\n').status,0);
 assert.deepEqual(JSON.parse(run(named+'exit location IR rejected\nusing cloudflare edge 192.0.2.2:443\n'+ready).stdout),{endpoint:'192.0.2.2:443'});
 assert.deepEqual(JSON.parse(run('the scan reached gateways only with the server name example.net; switching to it\n'+named+ready).stdout),{endpoint:'192.0.2.1:443',sni:'example.net'});
 assert.deepEqual(JSON.parse(run('selected MASQUE gateway 2001:db8::1:443\n'+ready).stdout),{endpoint:'[2001:db8::1]:443'});
 assert.notEqual(run('selected MASQUE gateway 192.0.2.1:65536\n'+ready).status,0);
 assert.notEqual(run('selected MASQUE gateway 999.0.2.1:443\n'+ready).status,0);
 fs.mkdirSync(path.join(dir,'work'));
 for (const protocol of ['wg','masque','gool','mim','wg-over-masque']) {
  for (const [tor,psiphon] of [['off','off'],['chain','off'],['off','chain'],['reverse','chain'],['chain','reverse']]) {
   const original={type:'aether',id:'fixture',protocol,tor,psiphon,exit_loc:'DE',endpoint:'192.0.2.1:443',outer:'192.0.2.2:443',inner:'192.0.2.3:443',sni:'example.net',quick_reconnect:'1'};
   const payload=JSON.stringify(original);
   fs.writeFileSync(path.join(dir,'work/payload.json'),payload);
   const prep=spawnSync('ucode',[parser,dir,'prepare'],{encoding:'utf8'});
   assert.equal(prep.status,0,prep.stderr);
   const derived=JSON.parse(fs.readFileSync(path.join(dir,'work/scan.json'),'utf8'));
   assert.deepEqual(derived,{...original,tor:tor==='chain'?'off':tor,psiphon:psiphon==='chain'?'off':psiphon,endpoint:'',outer:'',inner:protocol==='wg-over-masque'?original.inner:'',quick_reconnect:'0',log_level:'info',data_check:'1'});
   assert.equal(fs.readFileSync(path.join(dir,'work/payload.json'),'utf8'),payload);
  }
 }
 for (const [tor,psiphon] of [['only','off'],['off','only']]) {
  fs.writeFileSync(path.join(dir,'work/payload.json'),JSON.stringify({type:'aether',protocol:'masque',tor,psiphon}));
  assert.notEqual(spawnSync('ucode',[parser,dir,'prepare']).status,0);
 }
 fs.writeFileSync(path.join(dir,'state'),'cancelled');
 const cancelled=JSON.parse(spawnSync('ucode',[parser,dir],{encoding:'utf8'}).stdout);
 assert.equal(cancelled.running,false); assert.equal(cancelled.state,'cancelled');
 console.log('All Aether scan protocol results, IPv6, invalid endpoints and cancellation state passed');
} finally { fs.rmSync(dir,{recursive:true,force:true}); }
