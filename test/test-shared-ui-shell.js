/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert=require('node:assert/strict');
const {read,element,descendants,settle}=require('./view-fixture.cjs');
const {capture}=require('./luci-helpers.cjs');

async function main(){
 const store=new Map([['zirgozar-theme','dark']]),actions=[],notices=[],winEvents={},docEvents={},observers=[];
 let lang='en',reply={},reloads=0;
 function matches(n,s){
  if(s==='input[type="password"]')return n.tag==='input'&&n.type==='password';
  if(s==='input.cbi-input-password')return n.tag==='input'&&n.classList.contains('cbi-input-password');
  if(s==='button.cbi-button-neutral')return n.tag==='button'&&n.classList.contains('cbi-button-neutral');
  if(s==='[aria-current=page]')return n.attrs['aria-current']==='page';
  if(s==='.mk-sidebar-link:last-child')return n.classList.contains('mk-sidebar-link')&&n.parentNode?.lastElementChild===n;
  if(s.startsWith('.'))return n.classList.contains(s.slice(1));
  if(s.startsWith('#'))return n.id===s.slice(1);
  return n.tag===s;
 }
 function E(tag,attrs={},children=[]){
  const n=element(tag,attrs,children);
  n.children=n.children.filter(v=>v!==''&&v!=null);
  const c=new Set((attrs.class||'').split(' ').filter(Boolean));
  n.classList={contains:x=>c.has(x),add:(...xs)=>xs.forEach(x=>c.add(x)),remove:(...xs)=>xs.forEach(x=>c.delete(x)),
   toggle(x,on){if(on===undefined)on=!c.has(x);if(on)c.add(x);else c.delete(x);return on;}};
  n.style={setProperty(k,v){this[k]=v;}};
  if(attrs.style==='visibility:hidden')n.style.visibility='hidden';
  n.id=attrs.id;n.type=attrs.type;n.tagName=tag.toUpperCase();n.disabled=false;
  n.getBoundingClientRect=()=>({left:30,right:130,top:40,bottom:70,width:100,height:30});
  n.focus=()=>{n.focused=true;};n.hidePopover=()=>{n.closed=true;};
  Object.defineProperties(n,{
   parentElement:{get:()=>n.parentNode},
   lastElementChild:{get:()=>n.children.filter(x=>x&&typeof x==='object').at(-1)},
   nextElementSibling:{get:()=>n.parentNode?.children.slice(n.parentNode.children.indexOf(n)+1).find(x=>x&&typeof x==='object')},
   textContent:{get:()=>n.children.map(x=>typeof x==='object'?x.textContent:String(x)).join(''),set:x=>{n.children=x===''?[]:[String(x)];}}
  });
  n.children.forEach(x=>{if(typeof x==='object')x.parentNode=n;});
  n.appendChild=function(x){if(typeof x==='object'){if(x.parentNode)x.parentNode.removeChild(x);x.parentNode=this;}this.children.push(x);};
  n.append=(...xs)=>xs.forEach(x=>n.appendChild(x));
  n.removeChild=function(x){const i=this.children.indexOf(x);assert.ok(i>=0);this.children.splice(i,1);if(typeof x==='object')x.parentNode=null;};
  n.insertBefore=function(x,before){if(typeof x==='object'&&x.parentNode)x.parentNode.removeChild(x);const i=this.children.indexOf(before);this.children.splice(i<0?this.children.length:i,0,x);if(typeof x==='object')x.parentNode=this;};
  n.replaceWith=function(x){const p=this.parentNode;p.insertBefore(x,this);p.removeChild(this);};
  n.replaceChildren=(...xs)=>{n.children.slice().forEach(x=>n.removeChild(x));n.append(...xs);};
  n.hasAttribute=x=>Object.hasOwn(n.attrs,x);
  n.matches=s=>s.split(',').some(x=>matches(n,x.trim()));
  n.closest=s=>{for(let p=n;p;p=p.parentNode)if(p.matches(s))return p;return null;};
  n.querySelectorAll=s=>descendants(n).filter(x=>x.matches(s));
  n.querySelector=s=>n.querySelectorAll(s)[0]||null;
  n.contains=x=>x===n||descendants(n).includes(x);
  n.scrollIntoView=opts=>{n.scrolled=opts;};
  return n;
 }
 const body=E('body'),storage={getItem:k=>store.get(k),setItem:(k,v)=>store.set(k,v)};
 const window={localStorage:storage,sessionStorage:storage,innerWidth:320,innerHeight:240,location:{hash:''},
  setTimeout(){},setInterval:()=>1,clearInterval(){},requestAnimationFrame:fn=>fn(),
  addEventListener:(k,fn)=>{winEvents[k]=fn;},removeEventListener:(k,fn)=>{assert.equal(winEvents[k],fn);delete winEvents[k];}};
 const document={body,documentElement:{clientWidth:320,clientHeight:240},querySelector:s=>body.querySelector(s),getElementById:id=>body.querySelector('#'+id),
  addEventListener:(k,fn)=>{docEvents[k]=fn;},removeEventListener:(k,fn)=>{assert.equal(docEvents[k],fn);delete docEvents[k];}};
 const HTMLElement=function(){};
 const tr=s=>s.includes('%s')?{format:(...args)=>s.replace(/%s/g,()=>String(args.shift()))}:s;
 const deps={baseclass:{extend:x=>x},navigation:{mount(){},navigate(){}},i18n:{tr,get:()=>lang,languages:()=>({en:'English',fa:'Persian',ru:'Russian',zh:'Chinese'}),page:xs=>xs},
  rpc:{declare:({method})=>async(...args)=>{if(method==='state')return {uptime:60};actions.push(args);return reply;}},
  E,L:{env:{dispatchpath:['admin','services','zirgozar','node']},url:(...xs)=>'/'+xs.join('/'),resource:p=>'/resources/'+p},
  HTMLElement,document,window,localStorage:storage,location:{reload(){reloads++;}},
  ui:{addNotification:(target,message)=>{assert.equal(target,null);return notices.push(message.textContent);}},
  MutationObserver:class{constructor(fn){this.fn=fn;observers.push(this);}observe(root,opts){assert.equal(root,body);assert.equal(opts.subtree,true);}disconnect(){this.disconnected=true;}}
 };
 const api=capture(read('zirgozar/ui.js'),['languagePicker','sidebar','hero','footer','optionHelp','page','setMenuLayout'],deps);
 const ev={preventDefault(){},stopPropagation(){}};
 const fallback=api.languagePicker().trigger;
 assert.equal(fallback.tag,'select');assert.equal(fallback.children.length,4);
 fallback.value='en';fallback.attrs.change({currentTarget:fallback});await settle();assert.equal(actions.length,0);
 reply={error:'Denied'};fallback.value='fa';fallback.attrs.change({currentTarget:fallback});await settle();
 assert.equal(fallback.value,'en');assert.equal(fallback.disabled,false);assert.equal(notices.at(-1),'Denied');
 reply={};fallback.value='ru';fallback.attrs.change({currentTarget:fallback});await settle();assert.equal(reloads,1);
 HTMLElement.prototype.showPopover=function(){};
 lang='fa';const pop=api.languagePicker(),menu=pop.elements[1],trigger=pop.trigger;
 assert.equal(trigger.attrs.popovertarget,'zgz-language-menu');assert.equal(menu.children.find(x=>x.attrs.lang==='fa').attrs['aria-current'],'true');
 trigger.getBoundingClientRect=()=>({left:230,right:300,top:190,bottom:220});
 menu.events.beforetoggle({newState:'open'});assert.equal(menu.style.top,'auto');assert.equal(menu.style.bottom,'58px');assert.equal(menu.style.left,'50px');
 menu.events.beforetoggle({newState:'closed'});assert.equal(winEvents.resize,undefined);assert.equal(docEvents.scroll,undefined);
 menu.children.find(x=>x.attrs.lang==='en').attrs.click();await settle();assert.equal(menu.closed,true);assert.equal(reloads,2);
 lang='en';
 const root=E('div'),side=api.sidebar(root),panel=side.querySelector('.mk-sidebar-panel'),toggle=side.querySelector('.mk-sidebar-toggle'),close=side.querySelector('.mk-sidebar-close');
 assert.match(panel.querySelector('[aria-current=page]').attrs.href,/\/nodes$/);
 side.querySelector('.mk-sidebar-pin').events.click();assert.equal(store.get('zirgozar.sidebar.pinned'),'1');assert.ok(root.classList.contains('mk-sidebar-pinned'));
 toggle.events.click();assert.equal(toggle.attrs['aria-expanded'],'true');assert.equal(close.focused,true);
 const last=panel.querySelector('.mk-sidebar-link:last-child');
 panel.events.keydown({...ev,key:'Tab',shiftKey:true,target:close});assert.equal(last.focused,true);
 panel.events.keydown({...ev,key:'Tab',target:last});assert.equal(close.focused,true);
 panel.events.keydown({...ev,key:'Escape'});assert.equal(toggle.attrs['aria-expanded'],'false');assert.equal(toggle.focused,true);
 toggle.events.click();side.querySelector('.mk-sidebar-backdrop').events.click();assert.ok(!root.classList.contains('mk-sidebar-open'));
 root.classList.add('mk-menu-horizontal');const current=panel.querySelector('[aria-current=page]'),nav=current.parentElement;
 nav.scrollWidth=500;nav.clientWidth=100;nav.scrollLeft=0;nav.getBoundingClientRect=()=>({left:0,right:100});current.getBoundingClientRect=()=>({left:120,right:170});
 root.zgzRevealMenuLink();assert.equal(nav.scrollLeft,70);
 const banner=api.hero(root,'5.9.23-r3');await settle();assert.equal(banner.querySelector('#pwp-uptime').textContent,'00:01:00');
 const themes=banner.querySelector('.mk-theme-switch');
 themes.children[1].attrs.click();assert.equal(store.get('zirgozar-theme'),'light');assert.equal(themes.children[1].attrs['aria-pressed'],'true');
 themes.children[2].attrs.click();assert.ok(root.classList.contains('mk-dark'));
 themes.children[0].attrs.click();assert.ok(root.classList.contains('mk-follow'));
 root.zgzSyncHeader();assert.equal(banner.querySelector('.mk-language').style.height,'30px');
 assert.match(api.footer().textContent,/Source code/);
 store.set('zirgozar-theme','dark');
 const secret=E('input',{type:'password'}),old=E('button',{class:'cbi-button-neutral'},'*'),secretRow=E('div',{},[secret,old]);
 const title=E('label',{class:'cbi-value-title'},E('span',{},'Option')),desc=E('div',{class:'cbi-value-description'},'Sensitive settings');
 const row=E('div',{class:'cbi-value'},[title,desc]);
 const content=E('div',{},[secretRow,row]);content.isConnected=true;body.appendChild(content);
 api.optionHelp(content);
 const eye=secretRow.querySelector('.zgz-secret-toggle');assert.ok(eye);assert.equal(secretRow.children.includes(old),false);assert.equal(eye.attrs['aria-pressed'],'false');
 eye.events.click();assert.equal(secret.type,'text');assert.equal(eye.attrs['aria-label'],'Hide value');eye.events.click();assert.equal(secret.type,'password');
 const help=title.querySelector('.zgz-help'),summary=help.querySelector('summary');
 summary.events.click(ev);assert.equal(help.open,true);assert.equal(summary.attrs['aria-expanded'],'true');
 docEvents.keydown({key:'Escape'});assert.equal(help.open,false);assert.equal(summary.focused,true);
 summary.events.click(ev);docEvents.click({target:body});assert.equal(help.open,false);
 const observer=observers.at(-1);observer.fn();assert.equal(secretRow.querySelectorAll('.zgz-secret-toggle').length,1);
 content.isConnected=false;observer.fn();assert.equal(observer.disconnected,true);assert.equal(docEvents.keydown,undefined);
 const orphan=E('input',{type:'password'});const first=api.page([orphan],{version:'5.9.23-r3'});body.appendChild(first);first.isConnected=true;
 assert.equal(first.style.visibility,'hidden');first.querySelector('link').attrs.load();assert.equal(first.style.visibility,'');
 api.setMenuLayout('horizontal');assert.ok(first.classList.contains('mk-menu-horizontal'));
 const next=E('div',{id:'pwp-cores'},'Next');window.location.hash='#pwp-cores';
 assert.equal(api.page([next]),first);assert.deepEqual(next.scrolled,{block:'start'});assert.equal(first.querySelector('.zgz-page-content').contains(orphan),false);
 api.setMenuLayout('vertical');assert.ok(!first.classList.contains('mk-menu-horizontal'));
 console.log('Shared UI shell: language selection, keyboard navigation, theme controls, secret visibility, help cleanup and page reuse passed');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
