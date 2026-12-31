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
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'zgz scan result-'));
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
 // A probe that succeeds after reconnection must not certify the old peer.
 const snap = () => JSON.parse(spawnSync('ucode',[parser,dir,'snapshot'],{encoding:'utf8'}).stdout);
 run(named+ready); const before = snap();
 run(named+ready+'MASQUE tunnel ended: test\n'+named+ready);
 assert.notEqual(snap().generation,before.generation);
 assert.deepEqual(snap().result,before.result);
 for (const [log,expected] of [
  ["tls pin: the gateway's key abc is none of the keys aether pins\n",'tls_failed'],
  ['api: registration: upstream did not answer\n','registration_failed'],
  ['psiphon did not come up in time\n','carrier_failed'],
  ['host has no IPv6 route; IPv6 scan needs native IPv6 connectivity\n','ipv6_unavailable'],
  ['exit location IR rejected\n','country_failed']
 ]) {
  run(named+log);
  assert.equal(spawnSync('ucode',[parser,dir,'failure'],{encoding:'utf8'}).stdout.trim(),expected);
  run(named+log+named+ready);
  assert.equal(spawnSync('ucode',[parser,dir,'failure'],{encoding:'utf8'}).stdout.trim(),'startup_failed');
 }
 const source = fs.readFileSync(path.join(path.dirname(parser),'zgz-aether-scan'),'utf8');
 const functions = source.slice(source.indexOf('scan_https_ready() {'),source.indexOf('case "$MODE" in'));
 const attempt = (http,rc,change,log=named+ready) => {
  run(log); fs.rmSync(path.join(dir,'args'),{force:true});
  const script=functions+[
   '',
   'AP=$$; XP=$$; DIR=$1; ZGZ_LIB=$2; HTTP=$3; RC=$4; CHANGE=$5',
   'curl() {',
   ' printf "%s\\n" "$@" > "$DIR/args"',
   ' if [ "$CHANGE" = 1 ]; then printf "%s\\n" "MASQUE tunnel ended: test" "selected MASQUE gateway 192.0.2.1:443" "socks5 server listening on 127.0.0.1:24923" >> "$DIR/aether.log"; fi',
   ' printf "%s" "$HTTP"; return "$RC"',
   '}',
   'scan_verify_candidate'
  ].join('\n')+'\n';
  return spawnSync('sh',['-s','--',dir,path.dirname(parser),http,String(rc),String(change)],
   {input:script,encoding:'utf8'});
 };
 assert.equal(attempt('204',0,0).status,0);
 assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dir,'result.new'),'utf8')),{endpoint:'192.0.2.1:443'});
 const args=fs.readFileSync(path.join(dir,'args'),'utf8').trimEnd().split('\n');
 assert.equal(args[0],'-q');
 assert.equal(args[args.indexOf('--noproxy')+1],'');
 assert.equal(args[args.indexOf('--proxy')+1],'socks5h://127.0.0.1:24923');
 assert.equal(args[args.indexOf('--proto')+1],'=https');
 assert.equal(args[args.indexOf('--proto-redir')+1],'=https');
 assert.ok(args.includes('--tlsv1.2') && !args.includes('-k') && !args.includes('--insecure'));
 assert.equal(args.at(-1),'https://www.gstatic.com/generate_204');
 for (const [http,rc,change] of [['000',28,0],['200',0,0],['302',0,0],['204',28,0],['204',0,1]])
  assert.notEqual(attempt(http,rc,change).status,0);
 assert.equal(fs.readFileSync(path.join(dir,'probe'),'utf8'),'tunnel_changed');
 assert.notEqual(attempt('204',0,0,named).status,0);
 assert.ok(!fs.existsSync(path.join(dir,'args')),'no HTTPS request before the serving log');
 run(named+ready); fs.writeFileSync(path.join(dir,'probe'),'failed');
 assert.match(spawnSync('ucode',[parser,dir,'diagnostic'],{encoding:'utf8'}).stdout,/HTTPS probe did not return HTTP 204/);

 const diagnostic = () => spawnSync('ucode',
  [parser,dir,'diagnostic'],{encoding:'utf8'}).stdout;

 for (const [rc,state,message] of [
  [6,'dns_failed',/DNS resolution failed/],
  [60,'tls_failed',/TLS verification or negotiation failed/],
  [28,'timeout',/timed out/],
  [7,'connection_failed',/HTTPS connection through WARP failed/]
 ]) {
  assert.notEqual(attempt('000',rc,0).status,0);
  assert.equal(fs.readFileSync(path.join(dir,'probe'),'utf8'),state);
  assert.match(diagnostic(),message);
 }

 run(named+ready+'no PING response from edge within 20s; connection is stalled\n');
 assert.notEqual(spawnSync('ucode',[parser,dir,'snapshot']).status,0);
 assert.match(diagnostic(),/disconnected or changed/);

 for (const [detail,expected] of [
  ['Auto Secure Direct DNS unavailable.',/Auto Secure Direct DNS is unavailable/],
  ['Invalid Direct DNS address or port.',/DNS settings are invalid/],
  ['Invalid global pre-proxy fixture',/upstream routing configuration is invalid/],
  ['unknown private diagnostic',/^The scan configuration could not be built\.$/]
 ]) {
  fs.writeFileSync(path.join(dir,'build.log'),detail);
  const result=spawnSync('ucode',[parser,dir,'build-diagnostic'],{encoding:'utf8'});
  assert.equal(result.status,0,result.stderr);
  assert.match(result.stdout.trim(),expected);
  assert.ok(!result.stdout.includes('private diagnostic'));
 }

 const routeSource=fs.readFileSync(path.join(path.dirname(parser),'zgz-aether'),'utf8');
 const blockFn=routeSource.slice(routeSource.indexOf('aether_scan_blocks() {'),routeSource.indexOf('active_url_ms() {'));
 const routes=path.join(dir,'routes.conf');
 fs.writeFileSync(routes,'[direct]\nexample.org\n [BLOCK] \n# comment\n blocked.example \n[other]\nignored\n[block]\nport:25\n[direct]\nall.example\n');
 const blocks=spawnSync('sh',['-s','--',routes],
  {input:blockFn+'\naether_scan_blocks "$1"\n',encoding:'utf8'});
 assert.equal(blocks.status,0,blocks.stderr); assert.equal(blocks.stdout,'blocked.example\nport:25\n');
 fs.mkdirSync(path.join(dir,'work'));
 for (const protocol of ['wg','masque','gool','mim','wg-over-masque']) {
  for (const [tor,psiphon] of [['off','off'],['chain','off'],['off','chain'],['reverse','chain'],['chain','reverse']]) {
   const original={type:'aether',id:'fixture',protocol,tor,psiphon,exit_loc:'DE',endpoint:'192.0.2.1:443',outer:'192.0.2.2:443',inner:'192.0.2.3:443',h2_peer:'192.0.2.4:443',sni:'example.net',quick_reconnect:'1'};
   const payload=JSON.stringify(original);
   fs.writeFileSync(path.join(dir,'work/payload.json'),payload);
   const prep=spawnSync('ucode',[parser,dir,'prepare'],{encoding:'utf8'});
   assert.equal(prep.status,0,prep.stderr);
   const derived=JSON.parse(fs.readFileSync(path.join(dir,'work/scan.json'),'utf8'));
   assert.deepEqual(derived,{...original,tor:tor==='chain'?'off':tor,psiphon:psiphon==='chain'?'off':psiphon,endpoint:'',outer:'',inner:protocol==='wg-over-masque'?original.inner:'',h2_peer:'',quick_reconnect:'0',log_level:'info',data_check:'1'});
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
