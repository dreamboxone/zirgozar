/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert=require('node:assert/strict');
const {read,element,find,text,settle}=require('./view-fixture.cjs');
const {capture}=require('./luci-helpers.cjs');

async function accounts(){
 const calls=[],notes=[],timers=new Map(),cleared=[];
 let sequence=0,confirm=false,reply={},account={info:{core:false}};
 const E=(tag,attrs,children)=>element(tag,attrs,children);
 const api=capture(read('view/zirgozar/node.js'),['warpAccount'],{
  view:{extend:x=>x},i18n:{tr:s=>s.includes('%s')?{format:v=>s.replace('%s',v)}:s},E,
  ui:{createHandlerFn:(context,fn)=>fn.bind(context)},
  pui:{installNotice:(message,cores,packages)=>E('p',{cores,packages},message),note:(target,message,tone)=>notes.push({target,message,tone})},
  rpc:{declare:({method})=>async(...args)=>{calls.push([method,...args]);if(method==='warp'){if(account instanceof Error)throw account;return account;}return reply;}},
  window:{confirm:()=>confirm,clearTimeout:id=>{cleared.push(id);timers.delete(id);},setTimeout:(fn,delay)=>{assert.equal(delay,3000);timers.set(++sequence,fn);return sequence;}}
 });
 const page=api.warpAccount('node');await settle();
 assert.match(text(page),/warp-plus is not installed/);assert.equal(find(page,n=>n.tag==='button').attrs.disabled,'');
 account={info:{core:true}};const fresh=api.warpAccount('node');await settle();
 const reg=()=>find(fresh,n=>n.tag==='button');
 assert.equal(text(reg()),'Register');assert.equal(reg().attrs.disabled,null);
 reply={error:'Unavailable'};await reg().attrs.click({currentTarget:reg()});assert.equal(notes.at(-1).message,'Unavailable');
 account={info:{core:true,registered:true,plus:true,mode:'gool',type:'fixture',address:'192.0.2.1',license:'test-license',premium:1073741824}};
 reply={};await reg().attrs.click({currentTarget:reg()});await settle();
 assert.match(text(fresh),/WARP\+.*fixture.*192\.0\.2\.1.*test-license.*second account/);
 assert.match(text(fresh),/1\.0 GB/);assert.equal(text(reg()),'New account');
 const count=calls.length;await reg().attrs.click({currentTarget:reg()});assert.equal(calls.length,count);
 confirm=true;account={info:{core:true,registered:true,mode:'masque'},job:'Registering a WARP account'};
 await reg().attrs.click({currentTarget:reg()});await settle();
 assert.deepEqual(calls.slice(-3),[['action','warp_forget','node'],['action','warp_register','node'],['warp','node']]);
 assert.match(text(fresh),/MASQUE account.*Registering/);assert.equal(reg().attrs.disabled,'');assert.equal(timers.size,1);
 const [id,poll]=timers.entries().next().value;timers.delete(id);
 account={info:{core:true,registered:true},message:'Cloudflare unavailable'};
 await poll();assert.match(text(fresh),/Free account.*Cloudflare unavailable/);assert.equal(reg().attrs.disabled,null);
 assert.equal(timers.size,0);
 account=new Error('Router offline');await reg().attrs.click({currentTarget:reg()});await settle();
 assert.match(text(fresh),/Free account/);
 const offline=api.warpAccount('other');await settle();assert.match(text(offline),/Waiting for the router/);
 assert.match(text(page),/No account yet/);assert.equal(cleared.length,1);
}
async function profiles(){
 const notes=[],events=[],writes=[],readers=[];
 let value='',fail=false;
 const textarea=element('textarea');textarea.dispatchEvent=e=>events.push(e.type);
 const box=element('div',{},textarea);box.querySelector=s=>s==='textarea'?textarea:null;
 const E=(tag,attrs,children)=>{const n=Array.isArray(tag)?element('fragment',{},tag):element(tag,attrs,children);n.click=()=>{n.clicked=true;};return n;};
 const toml=new Function('baseclass',read('zirgozar/toml.js'))({extend:x=>x});
 class Reader {
  readAsArrayBuffer(file){readers.push(this);this.result=file.bytes;return fail?this.onerror():this.onload();}
 }
 const api=new Function('baseclass','i18n','form','pui','E','FileReader','L',read('zirgozar/nodelink.js'))(
  {extend:x=>x},{tr:x=>x},{TextValue:{prototype:{renderWidget:()=>box}}},{note:(target,message,tone)=>notes.push({target,message,tone})},E,Reader,{require:async name=>{assert.equal(name,'zirgozar.toml');return toml;}});
 for(const [input,expected] of [
  ['',''],['unrelated text',''],['vless://fixture@vpn.example:443#First+server','First server'],
  ['vless://fixture@vpn.example:443#bad%ZZ','bad%ZZ'],['vless://fixture@vpn.example:443#A%00B%0AC','A B C'],
  ['vless://fixture@vpn.example:443#First node ss://next','First node'],
  ['vless://fixture@vpn.example:443\nss://fixture@vpn.example:443#Second','Second'],
  ['# Home\n[Interface]\n[Peer]','Home'],['[Peer]\nEndpoint = vpn.example:51820','vpn.example'],['[Interface]',''],
  ['; Office\nclient\nremote vpn.example','Office'],['client\nremote vpn.example','vpn.example'],['client',''],
  ['vmess://invalid!',''],['vmess://'+btoa('{"remarks":"Fallback"}'),'Fallback']
 ])assert.equal(api.nameFromLink(input),expected,input);
 const option=()=>({map:{config:'zirgozar',data:{set:(...args)=>writes.push(args)}},getUIElement:()=>({setValue:v=>{value=v;}})});
 const picker=rendered=>find(rendered,n=>n.attrs.type==='file');
 const choose=async(rendered,name,bytes)=>{const input=picker(rendered);input.files=[{name,bytes}];input.value='chosen';input.attrs.change({target:input});await settle();assert.equal(input.value,'');};
 const rendered=api.withBrowse(option(),'Profile').renderWidget('fixture',0,'');
 find(rendered,n=>n.tag==='button').attrs.click({preventDefault(){}});assert.equal(picker(rendered).clicked,true);
 picker(rendered).attrs.change({target:{files:[]}});assert.equal(readers.length,0);
 await choose(rendered,'profile.json',new TextEncoder().encode(' {"outbounds":[]} '));
 assert.equal(value,'{"outbounds":[]}');assert.deepEqual(writes.at(-1),['zirgozar','fixture','profile_format','']);
 assert.deepEqual(events,['input','keyup','change','blur']);
 await choose(rendered,'profile.toml',new TextEncoder().encode('[[outbounds]]\ntype="direct"'));
 assert.deepEqual(JSON.parse(value),{outbounds:[{type:'direct'}]});assert.equal(writes.at(-1)[3],'toml');assert.equal(notes.at(-1).tone,'info');
 const original=value;await choose(rendered,'bad.toml',new TextEncoder().encode('[[bad]'));assert.equal(value,original);assert.equal(notes.at(-1).tone,'error');
 fail=true;await choose(rendered,'profile.json',new Uint8Array());assert.match(notes.at(-1).message,/could not be read/);fail=false;
 const certificate=api.withBrowse(option(),'Certificate',{certificate:true,accept:'.pem,.der'}).renderWidget('fixture',0,'');
 assert.equal(picker(certificate).attrs.accept,'.pem,.der');
 const count=writes.length;
 // Synthetic DER bytes test only encoding, not cryptographic certificate validity.
 const pem='-----BEGIN CERTIFICATE-----\nMAA=\n-----END CERTIFICATE-----';
 await choose(certificate,'certificate.pem',new TextEncoder().encode(pem));assert.equal(value,pem);
 await choose(certificate,'certificate.der',new Uint8Array([0x30,0]));assert.equal(value,pem);
 await choose(certificate,'bad.der',new Uint8Array([0x31,0]));assert.equal(value,pem);assert.equal(notes.at(-1).tone,'error');assert.equal(writes.length,count);

 const rec=(protocol,config)=>['tag','Fixture',protocol,'2001:db8::1','443',JSON.stringify(config)].join('\t');
 assert.equal(api.recordLink(''),'');assert.equal(api.recordLink(rec('unsupported',{})),'');
 const reality={settings:{vnext:[{users:[{id:'fixture',flow:'xtls-rprx-vision'}]}]},streamSettings:{security:'reality',network:'xhttp',realitySettings:{serverName:'cdn.example',publicKey:'key',shortId:'abcd',spiderX:'/test',mldsa65Verify:'proof'},xhttpSettings:{path:'/test',extra:{sample:true}}}};
 const link=api.recordLink(rec('vless',reality));
 assert.match(link,/^vless:\/\/fixture@\[2001:db8::1\]:443\?/);assert.match(link,/pbk=key/);assert.match(link,/pqv=proof/);assert.match(link,/extra=%7B%22sample%22%3Atrue%7D/);
 for(const [protocol,config,prefix] of [
  ['trojan',{settings:{servers:[{password:'a:b'}]}},'trojan://a%3Ab@'],
  ['shadowsocks',{settings:{servers:[{method:'aes-128-gcm',password:'fixture'}]}},'ss://'+btoa('aes-128-gcm:fixture')+'@'],
  ['socks',{settings:{user:'fixture',pass:'a:b'}},'socks://fixture:a%3Ab@'],
  ['http',{settings:{}},'http://['],
  ['wireguard',{settings:{secretKey:'fixture',address:['192.0.2.2/32'],peers:[{publicKey:'peer',keepAlive:25}]}},'wireguard://fixture@'],
  ['masque',{streamSettings:{network:'h3',h3Settings:{warp:{privateKey:'fixture',address:['192.0.2.2/32']},headers:{Host:'cdn.example'}}}},'masque://fixture@'],
  ['hysteria2',{password:'fixture',obfs:{type:'salamander',password:'token'},ports:'4000-4010'},'hysteria2://fixture@'],
  ['tuic',{uuid:'fixture',password:'token'},'tuic://fixture:token@'],
  ['l2tp',{username:'fixture',password:'token',ipsec:true,psk:'test'},'l2tp://fixture:token@'],
  ['naive',{user:'fixture',password:'token'},'naive+https://fixture:token@']
 ])assert.ok(api.recordLink(rec(protocol,config)).startsWith(prefix),protocol);
}
(async()=>{await accounts();await profiles();console.log('Account management and profile import: confirmations, polling, file errors, certificate encoding and record export passed');})().catch(error=>{console.error(error);process.exitCode=1;});
