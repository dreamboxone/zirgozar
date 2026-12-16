/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert=require('node:assert/strict');
const {read,element,descendants,settle}=require('./view-fixture.cjs');
const {capture}=require('./luci-helpers.cjs');

async function main(){
 let now=0, timerId=0, lang='en', secure=true, clipboardFails=false, copyWorks=true, copied='', fallback=0;
 const timers=new Map(), actions=[], states=[], moves=[];
 let actionResult={ok:true}, body;
 const window={get isSecureContext(){return secure;},
  setTimeout(fn,delay){const id=++timerId;timers.set(id,{fn,at:now+delay});return id;},
  clearTimeout(id){timers.delete(id);}
 };
 async function advance(ms){
  const end=now+ms;
  while(true){
   const next=[...timers].filter(([,t])=>t.at<=end).sort((a,b)=>a[1].at-b[1].at)[0];
   if(!next)break;
   now=next[1].at;timers.delete(next[0]);await next[1].fn();await settle();
  }
  now=end;await settle();
 }
 function E(tag,attrs={},children=[]){
  const n=element(tag,attrs,children);
  const classes=new Set((attrs.class||'').split(' ').filter(Boolean));
  n.classList={add:(...names)=>names.forEach(x=>classes.add(x)),remove:(...names)=>names.forEach(x=>classes.delete(x)),contains:x=>classes.has(x)};
  Object.defineProperties(n,{
   className:{get:()=>[...classes].join(' '),set:v=>{classes.clear();String(v).split(' ').filter(Boolean).forEach(x=>classes.add(x));}},
   nextSibling:{get:()=>n.parentNode?.children[n.parentNode.children.indexOf(n)+1]},
   nextElementSibling:{get:()=>n.nextSibling},
   firstElementChild:{get:()=>n.firstChild},
   lastElementChild:{get:()=>n.children.at(-1)}
  });
  n.id=attrs.id;n.textContent=typeof children==='string'?children:'';
  n.appendChild=function(child){if(child&&typeof child==='object'){if(child.parentNode)child.parentNode.removeChild(child);child.parentNode=this;}this.children.push(child);};
  n.removeChild=function(child){const i=this.children.indexOf(child);assert.ok(i>=0);this.children.splice(i,1);if(child&&typeof child==='object')child.parentNode=null;};
  n.insertBefore=function(child,before){if(child.parentNode)child.parentNode.removeChild(child);const i=this.children.indexOf(before);this.children.splice(i<0?this.children.length:i,0,child);child.parentNode=this;};
  n.replaceChild=function(child,old){const i=this.children.indexOf(old);assert.ok(i>=0);this.children[i]=child;child.parentNode=this;};
  n.children.forEach(child=>{if(child&&typeof child==='object')child.parentNode=n;});
  n.removeEventListener=(name,fn)=>{assert.equal(n.events[name],fn);delete n.events[name];};
  n.select=()=>{fallback++;copied=n.textContent;};
  n.querySelectorAll=selector=>descendants(n).filter(child=>selector.split(',').some(s=>s.trim().startsWith('.')&&child.classList?.contains(s.trim().slice(1))));
  n.querySelector=selector=>n.querySelectorAll(selector)[0]||null;
  return n;
 }
 body=E('body');
 const document={body,execCommand:cmd=>{assert.equal(cmd,'copy');return copyWorks;}};
 const navigator={clipboard:{writeText:async value=>{if(clipboardFails)throw Error('offline');copied=value;}}};
 const tr=s=>s.includes('%s')?{format:(...args)=>s.replace(/%s/g,()=>String(args.shift()))}:s;
 const deps={baseclass:{extend:v=>v},navigation:{mount(){},navigate(){}},i18n:{tr,get:()=>lang},E,L:{resource:p=>'/resources/'+p},
  rpc:{declare:({method})=>async(...args)=>{if(method==='action'){actions.push(args);if(actionResult instanceof Error)throw actionResult;return actionResult;}
   assert.equal(method,'state');const state=states.shift();if(state instanceof Error)throw state;return state||{};}},
  Date:{now:()=>now},window,document,navigator,uci:{move:(...args)=>moves.push(args)},
  MutationObserver:class{constructor(fn){this.fn=fn;}observe(root,opts){assert.equal(opts.subtree,true);assert.ok(root);this.fn();}}
 };
 const api=capture(read('zirgozar/ui.js'),['btn','copyText','copyBtn','note','spinWhileBusy','installJob','installButtons','installsIn','needsText','sortable','detailsToggle','versionText','bytes','iconPaint','logoImg','projectLogo','metric','card'],deps);
 const event=button=>({currentTarget:button,preventDefault(){},stopPropagation(){}});
 let hits=0,resolve;
 const busy=api.btn('Run',null,()=>{hits++;return new Promise(r=>{resolve=r;});},'download');
 busy.attrs.click(event(busy));assert.equal(busy.disabled,true);assert.ok(busy.classList.contains('mk-running'));
 busy.attrs.click(event(busy));assert.equal(hits,1);resolve();await settle();assert.equal(busy.disabled,false);
 const thrown=api.btn('Fail','primary',()=>{throw Error('fixture');});thrown.attrs.click(event(thrown));assert.ok(!thrown.disabled);
 const rejected=api.btn('Fail','primary',()=>Promise.reject(Error('fixture')));rejected.attrs.click(event(rejected));await settle();assert.equal(rejected.disabled,false);

 await api.copyText('secure');assert.equal(copied,'secure');assert.equal(fallback,0);
 clipboardFails=true;await api.copyText('fallback');assert.equal(copied,'fallback');assert.equal(fallback,1);assert.equal(body.children.length,0);
 secure=false;await api.copyText('plain');assert.equal(copied,'plain');assert.equal(fallback,2);
 copyWorks=false;await assert.rejects(api.copyText('failure'));assert.equal(body.children.length,0);
 copyWorks=true;
 let value='first';const copy=api.copyBtn(()=>value);body.appendChild(copy);value='latest';
 copy.events.click(event(copy));await settle();assert.equal(copied,'latest');assert.ok(copy.classList.contains('done'));
 await advance(1500);assert.ok(!copy.classList.contains('done'));
 copyWorks=false;copy.events.click(event(copy));await settle();assert.equal(copy.nextElementSibling.className,'pwp-note warn');
 assert.match(copy.nextElementSibling.textContent,/copy it by hand/);
 api.note(copy,'Saved','ok');assert.equal(copy.nextElementSibling.textContent,'Saved');await advance(10000);assert.equal(copy.nextElementSibling.style.display,'none');
 api.note(copy,'Error','error');await advance(10000);assert.equal(copy.nextElementSibling.style.display,'');
 api.note(copy,'');assert.equal(copy.nextElementSibling.style.display,'none');api.note(null,'ignored');

 const panel=E('div',{id:'details'}), details=api.detailsToggle(panel).firstChild;
 assert.equal(panel.hidden,true);assert.equal(details.attrs['aria-controls'],'details');
 details.attrs.click(event(details));assert.equal(panel.hidden,false);assert.equal(details.attrs['aria-expanded'],'true');
 details.attrs.click(event(details));assert.equal(panel.hidden,true);
 assert.equal(api.bytes(1099511627776),'1.00 TB');assert.equal(api.bytes(1073741824),'1.00 GB');
 assert.equal(api.bytes(1048576),'1.0 MB');assert.equal(api.bytes(1024),'1 KB');assert.equal(api.bytes(null),'0 B');
 assert.equal(api.versionText('5.9.23-r3'),'v5.9.23-r3');lang='fa';assert.equal(api.versionText('5.9.23-r3'),'Version 5.9.23, revision 3');
 assert.equal(api.versionText('5.9.23'),'Version 5.9.23, revision 1');assert.equal(api.versionText(''),'');
 assert.match(api.logoImg('logo.png',60).attrs.src,/\/resources\/zirgozar\/logo\.png\?v=/);
 assert.equal(api.projectLogo('',[]).attrs.rel,'noopener noreferrer');assert.match(api.iconPaint().innerHTML,/zgz-icon-cobalt/);
 let activated=0,keyPrevented=0;
 const tile=api.metric('speed','download','#fff','Speed','1',()=>{activated++;});
 tile.click=()=>tile.attrs.click();
 assert.equal(tile.attrs.class,'mk-metric mk-click');
 assert.equal(tile.attrs.role,'button');assert.equal(tile.attrs.tabindex,'0');
 for(const key of ['Enter',' ','Escape'])tile.attrs.keydown({key,currentTarget:tile,preventDefault(){keyPrevented++;}});
 assert.equal(activated,2);assert.equal(keyPrevented,2);
 const passive=api.metric('plain','download','#fff','Speed','1');
 assert.equal(passive.attrs.role,null);assert.equal(passive.attrs.tabindex,null);assert.equal(passive.attrs.keydown,null);
 assert.equal(api.card('Title','download',null,E('p')).attrs.style,'--accent:#3b82f6');

 const output=E('div'), other=E('div');
 actionResult={ok:true};states.push({job:'install'},new Error('temporary'),{});
 const install=api.installJob('core_install','xray',output);
 await settle();await api.installJob('deps_install','',other);
 assert.match(other.textContent,/Another install/);
 await advance(8000);await install;assert.equal(output.className,'pwp-note ok');
 assert.deepEqual(actions.at(-1),['core_install','xray']);
 actionResult={error:'Unavailable'};await api.installJob('core_install','xray',output);assert.equal(output.textContent,'Unavailable');
 actionResult=new Error('RPC offline');await api.installJob('deps_install','',output);assert.equal(output.textContent,'RPC offline');
 actionResult={ok:true};states.push({job:'install'},{message:'Restart required'});
 const warn=api.installJob('deps_install','',output);await settle();await advance(5000);await warn;assert.equal(output.className,'pwp-note warn');
 assert.equal(api.installButtons(['unknown'],[]),null);
 assert.ok(api.installButtons(['sing-box'],['router']));
 assert.equal(api.installsIn('No action'),null);
 assert.deepEqual(api.installsIn('Install sing-box-lx. Router requirements'),{cores:['sing-box-lx'],packages:['router']});
 assert.match(api.needsText(['xray'],['curl']),/xray.*curl/);assert.match(api.needsText([],['curl']),/curl/);
 let done=0;states.push(new Error('offline'),{job:'download'},{});
 api.spinWhileBusy(busy,()=>{done++;});assert.equal(busy.disabled,true);
 await advance(6000);assert.equal(done,1);assert.equal(busy.disabled,false);
 states.push({}, {}, {}, {}, {});
 api.spinWhileBusy(busy);await advance(8000);assert.equal(busy.disabled,false);

 const table=E('tbody'), first=E('tr',{'data-sid':'first',class:'cbi-section-table-row'}), second=E('tr',{'data-sid':'second',class:'cbi-section-table-row'}),handle=E('span',{class:'drag-handle'});
 first.appendChild(handle);table.appendChild(first);table.appendChild(second);
 const root=E('div',{},table);
 handle.closest=selector=>selector==='.drag-handle'?handle:selector==='tr.cbi-section-table-row'?first:null;
 second.getBoundingClientRect=()=>({top:20,bottom:40,height:20});
 handle.setPointerCapture=()=>{};
 api.sortable(root,'zirgozar');assert.equal(handle.attrs.draggable,'false');assert.equal(handle.style.touchAction,'none');
 let prevented=0;const down={target:handle,button:0,pointerId:1,preventDefault:()=>{prevented++;}};
 root.events.pointerdown({...down,button:2});assert.equal(prevented,0);
 root.events.pointerdown(down);assert.equal(first.style.opacity,'0.45');handle.events.pointermove({clientY:35});
 assert.ok(second.classList.contains('drag-over-below'));handle.events.pointerup();
 assert.deepEqual(moves,[['zirgozar','first','second',true]]);assert.deepEqual(table.children.map(n=>n.attrs['data-sid']),['second','first']);assert.equal(first.style.opacity,'');
 root.events.pointerdown(down);handle.events.pointermove({clientY:100});handle.events.pointercancel();assert.equal(moves.length,1);
 handle.focus=()=>{handle.focused=true;};
 assert.equal(handle.attrs.role,'button');assert.equal(handle.attrs.tabindex,'0');
 assert.match(handle.attrs['aria-label'],/arrow keys/);
 const keyboard=key=>root.events.keydown({target:handle,key,preventDefault(){}});
 keyboard('ArrowUp');assert.deepEqual(table.children.map(n=>n.attrs['data-sid']),['first','second']);assert.equal(handle.focused,true);
 keyboard('ArrowUp');assert.equal(moves.length,2,'first row cannot move above the boundary');
 keyboard('ArrowDown');assert.deepEqual(moves.at(-1),['zirgozar','first','second',true]);
 keyboard('ArrowDown');assert.equal(moves.length,3,'last row cannot move below the boundary');
 keyboard('ArrowUp');keyboard('Enter');assert.equal(moves.length,5,'Enter activates the handle');
 keyboard('ArrowUp');keyboard(' ');assert.equal(moves.length,7,'Space activates the handle');
 keyboard('Escape');assert.equal(moves.length,7,'unrelated keys do not reorder');
 console.log('Shared UI actions: button locks, clipboard fallback, notices, install polling, job recovery and pointer reordering passed');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
