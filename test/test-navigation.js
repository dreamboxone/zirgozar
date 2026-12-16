/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const source=fs.readFileSync(path.join(__dirname,'../package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/navigation.js'),'utf8');
const events={},location={value:new URL('http://router/cgi-bin/luci/admin/services/zirgozar/nodes'),
 get href(){return this.value.href},set href(value){this.value=new URL(value,this.value)},
 get origin(){return this.value.origin},get pathname(){return this.value.pathname},get search(){return this.value.search}};
let confirms=true,unloads=0,imports=0,contentWrites=0,oldPoll=()=>{},newPoll=()=>{},reloads=0;
location.reload=()=>reloads++;
const poll={queue:[{fn:oldPoll}],remove(fn){this.queue=this.queue.filter(e=>e.fn!==fn)}};
function element(){return {parentNode:null,appendChild(child){child.parentNode=this},querySelector(){return null},remove(){}}}
let focused=0;
const content={setAttribute(name,value){assert.equal(name,'tabindex');assert.equal(value,'-1');},focus(){focused++;}};
const vp=element();vp.appendChild=function(child){child.parentNode=this};
vp.querySelector=selector=>selector==='.zgz-page-content'?content:null;
const document={getElementById:()=>vp,querySelector:()=>null,querySelectorAll:()=>[],addEventListener:(name,fn)=>events[name]=fn};
const window={location,confirm:()=>confirms,addEventListener:(name,fn)=>events[name]=fn,
 history:{pushState(state,title,value){location.href=value;this.state=state},replaceState(state,title,value){location.href=value;this.state=state},go(delta){this.delta=delta}}};
let api;
const rpcCalls=[];
let lastCallback;
const rpc={call(message,callback,nobatch){lastCallback=callback;rpcCalls.push([message.params?.[1],message.params?.[2],nobatch]);return 'rpc-result'}};
const views={};
function instance(name){return {load(){
 poll.queue.push({fn:newPoll});
 for(const [object,method] of [['uci','get'],['uci','configs'],['luci.zirgozar','status'],['luci','getHostHints'],['luci.zirgozar','action'],['uci','set']])
  assert.equal(rpc.call({method:'call',params:['session',object,method]},null,false),'rpc-result');
 return Promise.resolve(name);
},render(){return element()},addFooter(){return element()},handleSave(){return Promise.resolve('saved')}}}
const L={loaded:true,env:{},url:()=>'/cgi-bin/luci/admin/services/zirgozar',require(name){imports++;const v=views[name]||instance(name);api.mount(v);return Promise.resolve(v)}};
api=new Function('baseclass','dom','poll','rpc','uci','ui','i18n','window','document','L','E','URL',source)(
 {extend:v=>v},{content(parent,child){contentWrites++;child.parentNode=parent},append(parent,child){parent.appendChild(child)}},poll,rpc,
 {unload(){unloads++}},{hideModal(){},addNotification(){throw new Error('unexpected navigation error')}},{tr:x=>x},window,document,L,element,URL);
const route=new Function('L','window','URL',source.slice(source.indexOf('var pages ='),source.indexOf('var _ =')) + source.slice(source.indexOf('function route(value)'),source.indexOf('\nfunction markTabs('))+'\nreturn route;')(L,window,URL);
(async()=>{
 assert.equal(route('http://other/cgi-bin/luci/admin/services/zirgozar/nodes'),null);
 assert.equal(route('/cgi-bin/luci/admin/services/zirgozar/unknown'),null);
 assert.equal(route('/cgi-bin/luci/admin/services/zirgozar/node?sid=abc').page,'node');
 const initial=instance('nodes');
 await api.mount(initial);
 assert.equal(focused,0,'initial mount preserves browser focus');
 assert.equal(contentWrites,1);
 assert.deepEqual(rpcCalls,[['uci','get',true],['uci','configs',true],['luci.zirgozar','status',true],['luci','getHostHints',true],['luci.zirgozar','action',false],['uci','set',false]],'only view-loading reads bypass RPC batching');
 const callback=()=>{};
 rpc.call({method:'call',params:['session','uci','get']},callback,false);
 assert.equal(lastCallback,callback,'RPC wrapper forwards the original callback');
 assert.deepEqual(rpcCalls.at(-1),['uci','get',false],'ordinary polling retains batching');
 location.href='#menu';events.popstate({state:null});
 assert.equal(reloads,0,'mobile menu hash changes do not reload the page');
 assert.equal(contentWrites,1,'mobile menu hash changes do not remount the view');
 let prevented=false;
 const routerLink={href:'/cgi-bin/luci/admin/services/zirgozar/settings',hasAttribute:()=>false,closest:()=>null};
 events.click({button:0,target:{closest:()=>routerLink},preventDefault(){prevented=true}});
 assert.equal(prevented,false,'router theme links retain native navigation');
 await api.navigate('/cgi-bin/luci/admin/services/zirgozar/settings');
 assert.equal(focused,1,'client navigation focuses the replaced page content');
 assert.equal(imports,1);assert.equal(unloads,1);assert.equal(L.env.dispatchpath[3],'settings');
 assert.ok(poll.queue.some(e=>e.fn===oldPoll),'global polls survive');
 assert.equal(poll.queue.filter(e=>e.fn===newPoll).length,1,'old page polls are removed');
 events.input({isTrusted:true,target:{closest:selector=>selector==='#view .cbi-map'}});confirms=false;
 const before=location.href;await api.navigate('/cgi-bin/luci/admin/services/zirgozar/nodes');
 assert.equal(location.href,before,'declining navigation preserves the current form');
 confirms=true;await api.navigate('/cgi-bin/luci/admin/services/zirgozar/nodes');
 assert.equal(imports,1,'previously loaded view modules are reused');
 await api.navigate('/cgi-bin/luci/admin/services/zirgozar/settings');
 assert.equal(imports,1);assert.equal(unloads,3,'settings are refreshed on each accepted navigation');
 const appearancePath='/cgi-bin/luci/admin/services/zirgozar/appearance';
 assert.equal(route(appearancePath).page,'appearance');
 await api.navigate(appearancePath);
 assert.equal(imports,2);
 assert.equal(L.env.dispatchpath[3],'appearance');
 assert.equal(reloads,0,'appearance opens inside the shared frame');
 confirms=false;
 events.change({isTrusted:true,target:{closest:selector=>selector==='#view .cbi-map'||selector==='.pwp-check-sites'}});
 await api.navigate('/cgi-bin/luci/admin/services/zirgozar/settings');
 assert.equal(L.env.dispatchpath[3],'settings','automatically saved checkboxes do not mark the form as dirty');
 confirms=true;
 await api.navigate('/cgi-bin/luci/admin/services/zirgozar/nodes');
 events.input({isTrusted:true,target:{closest:selector=>selector==='#view .cbi-map'}});
 let blocked=false;
 const unload={preventDefault(){blocked=true}};
 events.beforeunload(unload);
 assert.equal(blocked,true,'unsaved form changes prevent accidental browser unload');
 assert.equal(unload.returnValue,'');
 assert.equal(await initial.handleSave(),'saved','save guard preserves the original result');
 blocked=false;
 events.beforeunload({preventDefault(){blocked=true}});
 assert.equal(blocked,false,'successful save clears the unsaved-form warning');
 console.log('Navigation: routes, view reuse, RPC batching, poll cleanup and unsaved-form protection passed');
})().catch(e=>{console.error(e);process.exitCode=1});
