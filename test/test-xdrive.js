/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 */
'use strict';
const assert = require('node:assert/strict');
const { capture } = require('./luci-helpers.cjs');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { spawn, execFile } = require('node:child_process');
const { promisify } = require('node:util');
const net = require('node:net');
const http = require('node:http');
const root = path.join(__dirname, '..');
const resources = path.join(root, 'package/luci-app-zirgozar/root/www/luci-static/resources');
const read = file => fs.readFileSync(path.join(resources, file), 'utf8');
const nodeSource = read('view/zirgozar/node.js');
const api = capture(nodeSource, ["parseLink","buildLink"], { view: { extend: value => value }, rpc: { declare: () => () => Promise.resolve({}) }, i18n: { tr: value => value } });
const links = new Function('baseclass', 'i18n', read('zirgozar/nodelink.js'))({ extend: v => v }, { tr: v => v });
const id = '11111111-2222-3333-4444-555555555555';
const encryption = 'mlkem768x25519plus.native.0rtt.apQiS2-cDV2HqW1e13TSG6p4v9NCRVDln8RCeA3kDmM';
const decryption = 'mlkem768x25519plus.native.600s.iGNJoyV9gKt7Xbn8ypzLqxEiXtt2v61Wh_fLzj6UUWk';
for (const flow of ['xtls-rprx-vision','xtls-rprx-vision-udp443','previous-custom-value']) {
	const node=api.parseLink('vless://'+id+'@example.com:443?security=tls&type=tcp&flow='+flow);
	node.flow='';
	const saved=api.buildLink(node,'disabled');
	assert.ok(!new URL(saved).searchParams.has('flow'),'Disabled must remove even an imported custom flow');
	assert.equal(api.parseLink(saved).flow,'');
}
const drive = {
	service: 'google-drive', remoteFolder: 'folder-id', secrets: ['client', 'secret', 'token'],
	xmux: { maxConnections: 2, hMaxReusableSecs: '1800-3000' }, segmentBytes: 65536
};
const template = {
	service: 'template', remoteFolder: 'folder', xmux: { maxConcurrency: '1-2' },
	template: {
		put: { url: 'https://example.com/upload?path={name}', hrefPath: 'href', hrefMethod: 'PUT' },
		get: { url: 'https://example.com/download?path={name}', hrefPath: 'href' },
		delete: { method: 'DELETE', url: 'https://example.com/files/{name}' },
		list: { url: 'https://example.com/list', namesPath: 'files', namePath: 'name' }
	}
};
const s3 = { service:'s3', remoteFolder:'xdrive/session', secrets:['access-key','secret-key'],
	s3:{endpoint:'https://storage.example.com',region:'us-east-1',bucket:'tunnel',pathStyle:true} };
const s3Variants = [s3,
	{...s3, secrets:[...s3.secrets,'session-token'], s3:{...s3.s3,pathStyle:false}},
	{...s3, remoteFolder:'xdrive/', s3:{endpoint:'http://127.0.0.1:9000/storage',bucket:'tunnel'}}];
const modernS3 = [
	{service:'s3', endpoint:'https://storage.example.com/tunnel',
		secrets:['access-key','secret-key'],
		s3:{prefix:'xdrive/session',region:'us-east-1'}},
	{service:'s3', endpoint:'https://tunnel.storage.example.com',
		secrets:['access-key','secret-key','session-token'],
		s3:{prefix:'xdrive/'}},
	{service:'s3', endpoint:'http://127.0.0.1:9000/storage/tunnel',
		secrets:['access-key','secret-key']}
];
for (const settings of [drive, template, ...s3Variants, ...modernS3, {service:'local', remoteFolder:'/tmp/xdrive-test'}])
	assert.equal(links.validateXdrive(JSON.stringify(settings)), true);
for (const settings of [
	{...s3,s3:null}, {...s3,secrets:['access']}, {...s3,secrets:['access','']},
	{...s3,secrets:['access','secret','token','extra']}, {...s3,secrets:['access','secret\r\ninjected']},
	{...s3,secrets:['access/key','secret']},
	...[ '/absolute', 'x/../y', 'x/./y', 'x//y', 'x\\y', 'x\ny' ].map(remoteFolder=>({...s3,remoteFolder})),
	...[ 'ftp://storage.example.com', 'https://user:pass@storage.example.com', 'https://storage.example.com/?x=1', 'https://storage.example.com/#x' ].map(endpoint=>({...s3,s3:{...s3.s3,endpoint}})),
	{...s3,s3:{...s3.s3,bucket:'bad/name'}}, {...s3,s3:{...s3.s3,bucket:'..'}},
	{...s3,s3:{...s3.s3,region:'bad/region'}}, {...s3,s3:{...s3.s3,pathStyle:'false'}},
	{...s3,s3:{...s3.s3,pathStyle:false,bucket:'Bad_bucket'}},
	{...s3,s3:{...s3.s3,pathStyle:false,endpoint:'https://127.0.0.1'}}
]) assert.notEqual(links.validateXdrive(JSON.stringify(settings)), true, 'invalid S3 configuration must be rejected');
for (const settings of [null, [], {}, {service:'unknown', remoteFolder:'x'},
	{service:'google-drive', remoteFolder:'x', secrets:['one']},
	{service:'template', remoteFolder:'x', template:[]},
	{service:'local', remoteFolder:'x', xmux:[]},
	{service:'local', remoteFolder:'x', xmux:{maxConnections:1,maxConcurrency:1}}])
	assert.notEqual(links.validateXdrive(JSON.stringify(settings)), true);
const inputs = [];
for (const protocol of ['vless']) {
	const f = {proto:protocol, address:'example.com', port:'443', uuid:id, password:'pass', user:'user',
		type:'xdrive', security:protocol === 'socks' || protocol === 'http' ? 'none' : 'tls', alpn:'h3',
		encryption, xdrive_settings:JSON.stringify(drive, null, 2), rest:{future:'kept'}};
	const link = api.buildLink(f, protocol);
	const parsed = api.parseLink(link);
	assert.equal(parsed.type, 'xdrive');
	assert.deepEqual(JSON.parse(parsed.xdrive_settings), drive);
	assert.equal(parsed.rest.future, 'kept');
	assert.deepEqual(JSON.parse(api.parseLink(api.buildLink(parsed, protocol)).xdrive_settings), drive);
	inputs.push(link);
}
for (const settings of [...s3Variants, ...modernS3]) {
	const link=api.buildLink({proto:'vless',address:'example.com',port:'443',uuid:id,type:'xdrive',security:'none',encryption,xdrive_settings:JSON.stringify(settings)},'s3');
	assert.deepEqual(JSON.parse(api.parseLink(link).xdrive_settings),settings);
}
for (const settings of [
	{...modernS3[0], endpoint:'https://user:pass@storage.example.com/tunnel'},
	{...modernS3[0], endpoint:'https://storage.example.com/tunnel?query=1'},
	{...modernS3[0], endpoint:'https://storage.example.com/tunnel#fragment'},
	{...modernS3[0], endpoint:'https://storage.example.com/a/../b'},
	{...modernS3[0], endpoint:'https://storage.example.com/a/%2Fb'},
	{...modernS3[0], s3:{prefix:'a/../b'}},
	{...modernS3[0], s3:{prefix:42}},
	{...modernS3[0], s3:{...modernS3[0].s3,bucket:'legacy'}}
]) assert.notEqual(links.validateXdrive(JSON.stringify(settings)), true);
console.log('XDRIVE forms: S3 validation, nested settings, XMUX, two-step templates and client share links passed');

if (process.platform === 'win32') {
	console.log('XDRIVE shell checks: run this suite on Linux or WSL');
	return;
}
const work = fs.mkdtempSync(path.join(os.tmpdir(),'zgz-xdrive-'));
const parser = path.join(root,'package/zirgozar/files/zgz-parse');
// The executable is the CI-installed fixture, never an arbitrary environment path.
const core = process.env.RIG_XDRIVE_LIVE === '1' ? path.join(root,'.test-tools','xdrive','xray') : null;
if (core) fs.accessSync(core, fs.constants.X_OK);
let liveJob;
function command(binary,args,input) {
	const result = spawnSync(binary,args,{input,encoding:'utf8',shell:false,env:{...process.env,LC_ALL:'C'}});
	assert.equal(result.status,0,result.stderr || result.stdout);
	return result.stdout;
}
function adaptXdrive(config) {
	return JSON.parse(command('awk',
		['-v','XDRIVE_SCHEMA=1','-f',parser],
		JSON.stringify(config)));
}
const coreVersion = core ? command(core,['version']).match(/^Xray (\d+)\.(\d+)\.(\d+)/) : null;
const modernCore = coreVersion &&
	(+coreVersion[1]*10000 + +coreVersion[2]*100 + +coreVersion[3] >= 261231);

function checkCore(config,name) {
	if (!core) return;
	const file = path.join(work,name+'.json');
	fs.writeFileSync(file,JSON.stringify(modernCore ? adaptXdrive(config) : config));
	command(core,['run','-test','-config',file]);
}
function parse(input,decorate=false) {
	return command('awk',decorate?['-v','DECORATE=1','-f',parser]:['-f',parser],input+'\n')
		.trim().split('\n').filter(Boolean).map(line=>JSON.parse(line.split('\t').at(-1)));
}
async function liveChecks() {
	const children=[];
	const logs={};
	const site=http.createServer((_req,res)=>res.end('xdrive-ok'));
	const listen=server=>new Promise(resolve=>server.listen(0,'127.0.0.1',()=>resolve(server.address().port)));
	async function unusedPort() { const socket=net.createServer(); const port=await listen(socket); await new Promise(resolve=>socket.close(resolve)); return port; }
	async function start(config,name) {
		config.log={loglevel:'info'};
		const file=path.join(work,name+'.json'); fs.writeFileSync(file,JSON.stringify(config));
		const child=spawn(core,['run','-config',file],{stdio:['ignore','pipe','pipe']}); children.push(child);
		await new Promise((resolve,reject)=>{
			let output=''; const timeout=setTimeout(()=>reject(new Error('Core startup timed out: '+output)),7000);
			function ready(data) { output+=data; logs[name]=output.slice(-12000); if (/Xray .* started/.test(output)) {clearTimeout(timeout);resolve();} }
			child.stdout.on('data',ready); child.stderr.on('data',ready);
			child.once('error',error=>{clearTimeout(timeout);reject(error);});
			child.once('exit',code=>{clearTimeout(timeout);reject(new Error('Core exited '+code+': '+output));});
		});
	}
	try {
		const targetPort=await listen(site), socksPort=await unusedPort();
		const local={service:'local',remoteFolder:path.join(work,'storage'),pollIntervalMs:10,maxPollIntervalMs:20};
		const server={inbounds:[{port:23456,protocol:'vless',settings:{clients:[{id}],decryption},
			streamSettings:{network:'xdrive',security:'none',xdriveSettings:local}}],
			outbounds:[{protocol:'freedom', settings:{finalRules:[{action:'allow',ip:['127.0.0.1'],port:String(targetPort)}]}}]};
		await start(server,'live-server');
		const link=api.buildLink({proto:'vless',uuid:id,encryption,address:'unused.invalid',port:'443',type:'xdrive',security:'none',xdrive_settings:JSON.stringify(local)},'local');
		await start({inbounds:[{listen:'127.0.0.1',port:socksPort,protocol:'socks',settings:{auth:'noauth'}}],outbounds:parse(link)},'live-client');
		const response=await promisify(execFile)('curl',['--silent','--show-error','--max-time','15','--noproxy','','--proxy',`socks5h://127.0.0.1:${socksPort}`,`http://127.0.0.1:${targetPort}/`],{timeout:17000})
			.catch(error=>{error.message+='\n'+JSON.stringify(logs,null,2);throw error;});
		assert.equal(response.stdout,'xdrive-ok');
		console.log('Live XDRIVE client transfer passed');
	} finally {
		for (const child of children) child.kill();
		await Promise.all(children.map(child=>child.exitCode!==null?Promise.resolve():new Promise(resolve=>child.once('exit',resolve))));
		await new Promise(resolve=>site.close(resolve));
	}
}
try {
	const outbounds = parse(inputs.join('\n'));
	assert.equal(outbounds.length,inputs.length);
	for (let i=0;i<outbounds.length;i++) {
		assert.equal(outbounds[i].streamSettings.network,'xdrive');
		assert.deepEqual(outbounds[i].streamSettings.xdriveSettings,i<1?drive:template);
		assert.deepEqual(outbounds[i].mux,{enabled:true,concurrency:8,xudpConcurrency:8});
		checkCore({outbounds:[outbounds[i]]},'link-'+i);
	}
	const followed = parse(inputs[0]+'\nvless://'+id+'@example.com:443?type=xdrive&security=none#missing');
	assert.deepEqual(followed[1].streamSettings.xdriveSettings,{},'settings must not leak between links');
	const native = {protocol:'vless',settings:{vnext:[{address:'example.com',port:443,users:[{id,encryption}]}]},
		streamSettings:{network:'xdrive',security:'tls',tlsSettings:{alpn:['h3']},xdriveSettings:template}};
	assert.deepEqual(parse(JSON.stringify({outbounds:[native]}))[0].streamSettings.xdriveSettings,template);
	const previousMux=process.env.MUX; process.env.MUX='{"enabled":true,"concurrency":8}';
	const decorated=parse(JSON.stringify(native),true)[0];
	assert.deepEqual(decorated.mux,{enabled:true,concurrency:8,xudpConcurrency:8},'XDRIVE must get the required client Mux');
	if (previousMux==null) delete process.env.MUX; else process.env.MUX=previousMux;
	const probe=fs.readFileSync(path.join(root,'package/zirgozar/files/zgz-probe'),'utf8');
	const shellFunction=name=>probe.match(new RegExp('^'+name+'\\(\\) \\{[\\s\\S]*?^\\}', 'm'))[0];
	const candidates=path.join(work,'candidates.tsv'),alive=path.join(work,'alive.tsv');
	fs.writeFileSync(candidates,'drive\tdrive\tvless\tunused.invalid\t443\t'+JSON.stringify(native)+'\nraw\traw\tvless\tunused.invalid\t443\t{}\n');
	const sift=shellFunction('sift_one')+'\n'+shellFunction('cmd_sift')+'\n'+
		'count() { wc -l < "$1"; }\nprogress() { :; }\nlog() { :; }\nwarn() { :; }\ndirect_dns() { :; }\n'+
		'global_preproxy() { return 1; }\nfirst_hop_is_chained() { return 1; }\ntcp_ms() { echo 0; }\n'+
		'ZGZ_CANDIDATES="$1"\nALIVE="$2"\nATTEMPTS="$3"\nSIFT_PARALLEL=1\nPREFILTER=tcp\ncmd_sift\n';
	// Run the checked-in fixture functions from a private script, with paths as argv.
	const siftHarness=path.join(work,'sift-fixture.sh');
	fs.writeFileSync(siftHarness,sift,{mode:0o600});
	const siftResult=spawnSync('/bin/sh',[siftHarness,candidates,alive,path.join(work,'attempts')],{encoding:'utf8',shell:false,env:{...process.env,LC_ALL:'C'}});
	assert.equal(siftResult.status,0,siftResult.stderr || siftResult.stdout);
	assert.match(fs.readFileSync(alive,'utf8'),/9000\tdrive/);
	assert.ok(!fs.readFileSync(alive,'utf8').includes('raw'),'the TCP prefilter must still reject unreachable raw nodes');
	for (const fp of ['chrome','hellochrome_155']) {
		const outbound=parse('vless://'+id+'@example.com:443?security=tls&type=tcp&fp='+fp)[0];
		assert.equal(outbound.streamSettings.tlsSettings.fingerprint,fp);
		checkCore({outbounds:[outbound]},'fingerprint-'+fp);
	}
	assert.equal(parse('vless://'+id+'@example.com:443?security=tls&fp=hellochrome_999')[0].streamSettings.tlsSettings.fingerprint,undefined);
	for (const [index, settings] of s3Variants.entries()) {
		const link=api.buildLink({proto:'vless',address:'unused.invalid',port:'443',uuid:id,type:'xdrive',security:'none',encryption,xdrive_settings:JSON.stringify(settings)},'s3');
		const outbound=parse(link)[0];
		assert.deepEqual(outbound.streamSettings.xdriveSettings,settings);
		assert.deepEqual(parse(JSON.stringify({outbounds:[{...native,streamSettings:{...native.streamSettings,xdriveSettings:settings}}]}))[0].streamSettings.xdriveSettings,settings);
		const modern = adaptXdrive({outbounds:[outbound]}).outbounds[0].streamSettings.xdriveSettings;
		assert.equal(modern.endpoint, [
			'https://storage.example.com/tunnel',
			'https://tunnel.storage.example.com',
			'http://127.0.0.1:9000/storage/tunnel'
		][index]);
		assert.equal(modern.s3.prefix, settings.remoteFolder);
		assert.equal(modern.remoteFolder, undefined);
		assert.equal(modern.s3.bucket, undefined);
		assert.equal(modern.s3.endpoint, undefined);
		assert.equal(modern.s3.pathStyle, undefined);
		assert.deepEqual(modern.secrets, settings.secrets);
		assert.deepEqual(outbound.streamSettings.xdriveSettings, settings);
		assert.deepEqual(adaptXdrive({outbounds:[{...outbound,streamSettings:{...outbound.streamSettings,xdriveSettings:modern}}]}).outbounds[0].streamSettings.xdriveSettings, modern);
		checkCore({outbounds:[outbound]},'s3-client-'+index);
	}
	for (const [index, settings] of modernS3.entries()) {
		const link=api.buildLink({
			proto:'vless',address:'unused.invalid',port:'443',uuid:id,
			type:'xdrive',security:'none',encryption,
			xdrive_settings:JSON.stringify(settings)
		},'s3-modern');
		const outbound=parse(link)[0];
		assert.deepEqual(outbound.streamSettings.xdriveSettings,settings);
		assert.deepEqual(adaptXdrive({outbounds:[outbound]}).outbounds[0].streamSettings.xdriveSettings,settings);
		if (modernCore) checkCore({outbounds:[outbound]},'s3-modern-'+index);
	}
	console.log('XDRIVE backend: link/JSON imports, global Mux exclusion and TLS fingerprints passed');
	if (core) console.log('Generated XDRIVE client configurations accepted by '+command(core,['version']).split('\n')[0]);
	if (core) liveJob=liveChecks();
} finally {
	if (liveJob) liveJob.catch(error=>{console.error(error);process.exitCode=1;}).finally(()=>fs.rmSync(work,{recursive:true,force:true}));
	else fs.rmSync(work,{recursive:true,force:true});
}
