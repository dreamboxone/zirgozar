// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
const assert = require('assert/strict');
const { capture } = require('./luci-helpers.cjs');
const fs = require('fs');
const source = fs.readFileSync('package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/nodes.js', 'utf8');
const calls = [], notices = [], elements = [];
let modal, reply, reloads=0, hidden=0;
const timers=[];
function E(tag, attrs, children) {
 const node = {tag, attrs:attrs || {}, value:'', children:[], appendChild(n) { this.children.push(n); }, removeChild(n) { this.children.splice(this.children.indexOf(n), 1); }, get firstChild() { return this.children[0]; }};
 if (Array.isArray(children)) node.children = children;
 elements.push(node); return node;
}
const {addViaLinks:open}=capture(source,['addViaLinks'],{
 view:{extend:v=>v},E,i18n:{tr:x=>x.includes('%d')?{format:(...args)=>x.replace(/%d/g,()=>String(args.shift()))}:x},nodelink:{},
 ui:{showModal:(title, body) => {assert.equal(title,'Import share links');modal=body;}, hideModal(){hidden++;}, createHandlerFn:(context, fn) => {assert.equal(context,null);return fn;}},
 pui:{note:(target,text,kind) => {assert.equal(target.tag,'button');return notices.push({text,kind});}, listOf:v=>Array.isArray(v)?v:[],needsText:(cores,packages)=>cores.concat(packages).join(' '),installNotice:(message,cores,packages)=>({tag:'notice',attrs:{message,cores,packages}})},
 rpc:{declare:({method})=>async (name,arg)=>{assert.equal(method,'action');calls.push({name,arg});return reply;}},
 location:{reload(){reloads++;}},window:{setTimeout(fn){timers.push(fn);}}
});
(async () => {
 open();const input=elements.find(n=>n.tag==='textarea');
 assert.ok(Array.isArray(modal) && modal.includes(input), 'the share-link field belongs to the displayed modal');
 input.value='amnezia://free?country=ir';
 const submit=elements.find(n=>n.tag==='button' && n.attrs.class.includes('positive'));
 reply={added:0,import_error:'Enter the Amnezia verification code shown below.',amnezia_captcha:JSON.stringify({image:'aW1hZ2U='})};
 await submit.attrs.click({currentTarget:submit});
 assert.equal(calls[0].name,'add_links');
 const captcha=elements.find(n=>n.tag==='input');assert.ok(captcha);
 const image=elements.find(n=>n.tag==='img');assert.equal(image.attrs.src,'data:image/png;base64,aW1hZ2U=');
 captcha.value=' ';const previous=calls.length;await submit.attrs.click({currentTarget:submit});assert.equal(calls.length,previous);assert.match(notices.at(-1).text,/verification code/);
 captcha.value=' ab12 ';reply={added:1,skipped:0,needs:'',packages:''};
 await submit.attrs.click({currentTarget:submit});
 assert.equal(calls[1].name,'amnezia_captcha');assert.deepEqual(JSON.parse(calls[1].arg),{link:input.value,solution:'ab12'});
 open();const box=elements.filter(n=>n.tag==='textarea').at(-1);
 assert.ok(Array.isArray(modal) && modal.includes(box) && box !== input, 'reopening displays a fresh import field');
 box.value='amnezia://free?country=ir';
 const button=elements.filter(n=>n.tag==='button' && n.attrs.class.includes('positive')).at(-1);
 reply={added:0,import_error:'rejected',amnezia_captcha:JSON.stringify({image:'https://invalid.example/track'})};
 const before=elements.filter(n=>n.tag==='img').length;await button.attrs.click({currentTarget:button});
 assert.equal(elements.filter(n=>n.tag==='img').length,before,'remote CAPTCHA URLs must not load');

 open();
 const field=elements.filter(n=>n.tag==='textarea').at(-1);
 const add=elements.filter(n=>n.tag==='button'&&n.attrs.class.includes('positive')).at(-1);
 const close=elements.filter(n=>n.tag==='button'&&n.attrs.class.includes('neutral')).at(-1);
 field.value='not a link';const initialCalls=calls.length;
 await add.attrs.click({currentTarget:add});assert.equal(calls.length,initialCalls);assert.equal(notices.at(-1).kind,'error');
 field.value='vless://fixture@vpn.example:443';
 reply={added:0,skipped:2};await add.attrs.click({currentTarget:add});assert.equal(notices.at(-1).kind,'warn');
 reply={added:0};await add.attrs.click({currentTarget:add});assert.match(notices.at(-1).text,/None of those/);
 reply={added:1,needs:['sing-box-lx'],packages:['curl']};await add.attrs.click({currentTarget:add});
 const installed=modal.find(n=>n.children?.some(c=>c.tag==='notice'));
 assert.deepEqual(installed.children[0].attrs.cores,['sing-box-lx']);assert.deepEqual(installed.children[0].attrs.packages,['curl']);
 reply={added:1,needs:['xray'],packages:[]};await add.attrs.click({currentTarget:add});
 assert.equal(installed.children.length,1);assert.deepEqual(installed.children[0].attrs.cores,['xray']);
 const beforeClose=reloads;close.attrs.click();assert.equal(reloads,beforeClose+1);
 open();const lastField=elements.filter(n=>n.tag==='textarea').at(-1);
 const lastAdd=elements.filter(n=>n.tag==='button'&&n.attrs.class.includes('positive')).at(-1);
 lastField.value='ss://fixture@vpn.example:443';
 reply={added:1,skipped:2};await lastAdd.attrs.click({currentTarget:lastAdd});assert.match(notices.at(-1).text,/1 added; 2/);
 assert.equal(timers.length,1);const beforeTimer=hidden;timers.shift()();assert.equal(hidden,beforeTimer+1);
 console.log('Share-link imports: validation, duplicates, partial imports and dependency notices passed');
 console.log('Amnezia UI: CAPTCHA display, retry and remote-image rejection passed');
})().catch(e=>{console.error(e);process.exit(1);});
