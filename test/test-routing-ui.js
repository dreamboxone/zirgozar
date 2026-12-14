/* SPDX-License-Identifier: AGPL-3.0-or-later */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname,'../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/traffic.js'),'utf8');
function E(tag,attrs={},children=[]) {
 const node={tag,attrs,children:[],value:attrs.value || '',checked:false,hidden:false,
  appendChild(child){this.children.push(child);return child;},
  removeChild(child){this.children.splice(this.children.indexOf(child),1);},
  focus(){},
  setAttribute(key,value){this.attrs[key]=value;},getAttribute(key){return this.attrs[key];},
  addEventListener(key,fn){this.attrs[key]=fn;},
  querySelectorAll(selector){const tags=selector.split(',').map(v=>v.trim());return this.children.flatMap(child=>typeof child==='object'?[...(tags.includes(child.tag)?[child]:[]),...child.querySelectorAll(selector)]:[]);}
 };
 Object.defineProperty(node,'firstChild',{get(){return this.children[0];}});
 Object.defineProperty(node,'textContent',{get(){return this.children.map(child=>typeof child==='string'?child:child.textContent).join('');},set(value){this.children=[String(value)];}});
 node.classList={toggle(){}};
 if (Array.isArray(children)) node.children=children.filter(Boolean);else node.textContent=children;
 return node;
}
const calls=[],config={route_ir:'1',route_ru:'0',route_cn:'0',route_games:'0',block_ads:'0',block_quic:'auto'};
let rejectNext=false;
const helpers=source.slice(source.indexOf('var routingSaved ='),source.indexOf('return view.extend({'));
const rebindHelpers=source.slice(source.indexOf('function hostname('),source.indexOf('var routingSaved ='));
const renderRebindDomains=new Function('E','pui','_',rebindHelpers+';return renderRebindDomains;')(
 E,{btn:(label,tone,click,icon)=>E('button',{tone,click,icon},label)},text=>text
);
const rebindOption={map:{readonly:false}};
const rebind=renderRebindDomains(rebindOption,['gov.ir','ttac.ir'],['Gov.IR.','local.example']);
const [rebindSelect]=rebind.querySelectorAll('select');
const [rebindInput]=rebind.querySelectorAll('input');
const [rebindRemove,rebindAdd]=rebind.querySelectorAll('button');
assert.deepEqual(rebindOption.formvalue(),['local.example'],'legacy built-ins are recognized and kept out of custom values');
assert.equal(rebindRemove.hidden,true,'the closed dropdown initially has no removal action');
rebindSelect.value='ttac.ir';rebindSelect.attrs.change();
assert.equal(rebindRemove.hidden,true,'built-ins cannot be removed');
rebindRemove.attrs.click();
assert.deepEqual(rebindOption.formvalue(),['local.example']);
rebindInput.value='https://invalid.example/path';rebindAdd.attrs.click();
assert.deepEqual(rebindOption.formvalue(),['local.example'],'invalid inputs are never saved');
rebindInput.value='TTAC.IR.';rebindAdd.attrs.click();
assert.deepEqual(rebindOption.formvalue(),['local.example'],'adding a built-in does not duplicate it');
rebindInput.value='New.Example.';rebindAdd.attrs.click();
assert.deepEqual(rebindOption.formvalue(),['local.example','new.example']);
assert.equal(rebindSelect.value,'new.example');
assert.equal(rebindRemove.hidden,false);
assert.equal(rebindRemove.attrs.icon,'trash');
assert.match(rebindRemove.attrs.tone,/danger/);
rebindRemove.attrs.click();
rebindRemove.attrs.click();
assert.deepEqual(rebindOption.formvalue(),[],'removing the final custom entry leaves the built-ins');
assert.deepEqual(rebindSelect.querySelectorAll('option').map(node=>node.value),['','gov.ir','ttac.ir']);
assert.equal(rebindRemove.hidden,true);

const {routingManager}=new Function('uci','E','pui','_','callAction',helpers+';return {routingManager};')(
 {get:(...args)=>config[args[2]]}, E,
 {btn:(label,tone,fn)=>E('button',{tone,click:fn},label)},text=>text,
 async (action,arg)=>{assert.equal(action,'routing_set');const change=JSON.parse(arg);calls.push(change);if(rejectNext){rejectNext=false;return {error:'Could not save settings.'};}return {ok:true};}
);
(async()=>{
 const panel=routingManager();
 const toggles=panel.querySelectorAll('input').filter(node=>node.attrs.type==='checkbox');
 assert.equal(toggles.length,7);
 assert.equal(toggles[0].checked,true,'existing Iran choice is preserved');
 assert.equal(toggles[1].checked,false,'Russia defaults off');
 assert.equal(toggles[2].checked,false,'China defaults off');
 for (const [index,key] of [[1,'route_ru'],[2,'route_cn']]) {
  toggles[index].checked=true;await toggles[index].attrs.change();
  assert.deepEqual(calls.at(-1),{key,value:'1'});
 }
 assert.ok(toggles.slice(0,3).every(node=>node.checked),'all countries can be enabled together');
 toggles[0].checked=false;await toggles[0].attrs.change();
 assert.deepEqual(calls.at(-1),{key:'route_ir',value:'0'});
 assert.ok(toggles[1].checked && toggles[2].checked,'disabling Iran keeps Russia and China enabled');
 assert.equal(toggles[4].checked,false,'porn site blocking defaults off');
 toggles[4].checked=true;await toggles[4].attrs.change();
 assert.deepEqual(calls.at(-1),{key:'block_porn',value:'1'});
 toggles[6].checked=true;await toggles[6].attrs.change();
 assert.deepEqual(calls.at(-1),{key:'route_games',value:'1'});
 rejectNext=true;toggles[0].checked=true;await toggles[0].attrs.change();
 assert.equal(toggles[0].checked,false,'failed immediate save restores switch');
 const input=panel.querySelectorAll('input').find(node=>node.attrs.type==='text');
 const add=panel.querySelectorAll('button').find(node=>node.textContent==='Add');
 input.value='Games.Example.';await add.attrs.click();
 assert.deepEqual(calls.at(-1),{key:'game_domain',value:['geosite:category-games','games.example']});
 const before=calls.length;input.value='https://invalid.example/path';await add.attrs.click();assert.equal(calls.length,before,'invalid domain is not sent');
 const remove=panel.querySelectorAll('button').find(node=>node.textContent==='Remove');
 await remove.attrs.click();
 assert.deepEqual(calls.at(-1).value,['games.example'],'default category can be removed');
 await panel.querySelectorAll('button').find(node=>node.textContent==='Remove').attrs.click();
 assert.deepEqual(calls.at(-1).value,[],'last domain deletion is saved');
 const returned=routingManager();
 assert.equal(returned.querySelectorAll('input').filter(node=>node.attrs.type==='checkbox')[6].checked,true,'returning to page uses saved value despite stale UCI cache');
 assert.equal(returned.querySelectorAll('button').filter(node=>node.textContent==='Remove').length,0,'empty saved list survives navigation');
 assert.equal(panel.children[0].tag,'h3');
 assert.equal(panel.children[0].textContent,'Traffic management');
 assert.ok(!source.includes('routingTabs('),'no extra routing tabs');
 console.log('Routing management: section heading, immediate toggles, failure rollback, domain add/remove and validation passed');
})().catch(error=>{console.error(error);process.exitCode=1;});
