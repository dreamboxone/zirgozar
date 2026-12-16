/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert = require('node:assert/strict');
const { read, element, descendants, find, settle } = require('./view-fixture.cjs');
const { capture } = require('./luci-helpers.cjs');

class Node {}
function E(tag, attrs, contents) {
    const node=Object.setPrototypeOf(element(tag,attrs,contents),Node.prototype);
    node.children=node.children.filter(child=>child!=='' && child!=null);
    Object.defineProperties(node,{
        id:{get:()=>node.attrs.id,set:value=>{node.attrs.id=value;}},
        textContent:{get:()=>node.children.map(child=>child instanceof Node?child.textContent:String(child)).join(''),
            set:value=>{node.children=value===''?[]:[String(value)];}},
        firstElementChild:{get:()=>node.children.find(child=>child instanceof Node)}
    });
    const matches=(child,selector)=>selector[0]==='#'?child.id===selector.slice(1):
        selector[0]==='.'?(child.attrs.class||'').split(' ').includes(selector.slice(1)):child.tag===selector;
    node.querySelectorAll=selector=>descendants(node).filter(child=>matches(child,selector));
    node.querySelector=selector=>node.querySelectorAll(selector)[0]||null;
    node.insertBefore=(child,before)=>node.children.splice(Math.max(0,node.children.indexOf(before)),0,child);
    node.replaceChildren=(...children)=>{node.children=children;};
    node.focus=()=>{node.focused=true;};
    node.select=()=>{node.selected=true;};
    const classes=new Set((node.attrs.class||'').split(' ').filter(Boolean));
    const sync=()=>{node.attrs.class=[...classes].join(' ');};
    node.classList={add(...names){names.forEach(name=>classes.add(name));sync();},
        remove(...names){names.forEach(name=>classes.delete(name));sync();},contains:name=>classes.has(name)};
    if(tag==='select') node.value=node.children.find(child=>child.attrs.selected)?.attrs.value||node.children[0]?.attrs.value||'';
    return node;
}
const extend={extend:value=>value};
function load(name,deps){return new Function(...Object.keys(deps),read(name))(...Object.values(deps));}
function setup(){
    const requests=[],notices=[],polls=[],storage=new Map(),responses={},timers=[],listeners={},documentListeners={};
    let lang='en';
    let page=E('main',{}),reloads=0,modal=null,copied='',useClipboard=true,copyOK=true;
    const window={location:{reload(){reloads++;}},isSecureContext:true,setTimeout:(fn,delay)=>timers.push({fn,delay}),clearTimeout(){},addEventListener:(name,fn)=>{listeners[name]=fn;},
        requestAnimationFrame:fn=>fn(),
        localStorage:{getItem:key=>storage.get(key),setItem:(key,value)=>storage.set(key,value)},
        sessionStorage:{getItem:key=>storage.get(key),setItem:(key,value)=>storage.set(key,value)}};
    const document={body:E('body',{}),createTextNode:value=>String(value),
        getElementById:id=>page.querySelector('#'+id),
        querySelectorAll:selector=>selector==='.pwp-status-card .pwp-ticker'?[]:page.querySelectorAll(selector),
        addEventListener:(name,fn)=>{documentListeners[name]=fn;},execCommand:command=>{assert.equal(command,'copy');return copyOK;}};
    const navigator={clipboard:{writeText:async value=>{if(!useClipboard)throw new Error('clipboard rejected');copied=value;}}};
    const i18n={tr:value=>value,get:()=>lang,setLang:value=>{lang=value;}};
    const rpc={declare:({method})=>async(...args)=>{requests.push([method,...args]);const response=responses[method];
        if(response instanceof Error)throw response;return response===undefined?{}:response;}};
    const L={url:(...parts)=>'/'+parts.join('/'),env:{requestpath:[]}};
    const uci={get:(pkg,section,key)=>{assert.equal(pkg,'zirgozar');assert.equal(section,'config');
        return key==='lang'?'en':key==='connection_check_sites'?'telegram':undefined;},load:async()=>{}};
    const ui={createHandlerFn:(context,fn)=>fn.bind(context),showModal:(title,items)=>{modal=E('div',{title},items);},
        hideModal:()=>{modal=null;},addNotification:(target,message,level)=>notices.push({target,message,level})};
    const navigation={mount(){},navigate(){}};
    const pui=load('zirgozar/ui.js',{baseclass:extend,rpc,i18n,E,L,navigation,window,document,navigator,localStorage:window.localStorage});
    const checksites=load('zirgozar/connectionchecks.js',{baseclass:extend});
    const poll={add:(fn,seconds)=>polls.push({fn,seconds})};
    const frame={...pui,page:elements=>E('main',{},elements)};
    const clientUI=load('zirgozar/clients.js',{baseclass:extend,view:extend,uci,ui,i18n,frame,L,E});
    return {window,document,i18n,rpc,L,uci,ui,pui,poll,checksites,clientUI,frame,requests,notices,polls,responses,
        timers,listeners,documentListeners,show:content=>{page=content;},get:id=>document.getElementById(id),reloads:()=>reloads,modal:()=>modal,copied:()=>copied,
        clipboard:value=>{useClipboard=value;},copyOK:value=>{copyOK=value;}};
}
async function statusAndUI(){
    const h=setup(),pui=h.pui;
    for(const [value,expected] of [[0,'0 B'],[1024,'1 KB'],[1048576,'1.0 MB'],[1073741824,'1.00 GB'],[1099511627776,'1.00 TB']])
        assert.equal(pui.bytes(value),expected);
    assert.equal(pui.uptimeText(-1),'-');
    assert.equal(pui.uptimeText(90061),'1 day 01:01:01');
    assert.equal(pui.uptimeText(172800),'2 days 00:00:00');
    assert.equal(pui.versionText('5.9.23-r3'),'v5.9.23-r3');
    assert.deepEqual(pui.installsIn('Install sing-box-lx and Router requirements'),{cores:['sing-box-lx'],packages:['router']});
    assert.equal(pui.installsIn('Connected'),null);
    pui.setMenuLayout('horizontal');assert.equal(pui.getMenuLayout(),'horizontal');
    pui.setMenuLayout('bad');assert.equal(pui.getMenuLayout(),'horizontal');
    await pui.copyText('fixture');assert.equal(h.copied(),'fixture');
    h.clipboard(false);await pui.copyText('fallback');assert.equal(h.document.body.children.length,0);
    h.copyOK(false);await assert.rejects(pui.copyText('denied'));
    const button=pui.btn('Test','primary',async()=>{});
    button.attrs.click({currentTarget:button});assert.equal(button.disabled,true);
    assert.equal(button.classList.contains('mk-running'),true);await settle();assert.equal(button.disabled,false);
    const status=load('zirgozar/status.js',{baseclass:extend,rpc:h.rpc,poll:h.poll,ui:h.ui,uci:h.uci,
        i18n:h.i18n,pui,checksites:h.checksites,window:h.window,document:h.document,E,Node,L:h.L});
    assert.deepEqual(await status.load(),[null,null]);
    const initial={enabled:true,connected:true,running:true,status:'ready',server:'Fixture',protocol:'vless',core_name:'xray',
        core_running:true,core_version:'26.12.1',stats_enabled:true};
    const cards=status.render([initial,{today:{up:1e9,down:2e9}}]);h.show(E('main',{},cards.top));
    const state=()=>h.get('pwp-state').textContent;
    assert.equal(state(),'Connected');assert.equal(h.get('pwp-node').textContent,'Fixture');
    assert.equal(h.get('pwp-usage-total').textContent,'3.00');assert.equal(h.get('pwp-core-v').textContent,'RUNNING');
    assert.deepEqual(h.polls.map(p=>p.seconds),[3,15]);
    const refresh=h.polls[0].fn;
    h.responses.state={...initial,connected:false,status:'selecting',phase:'prefilter',total:10,done:4,alive:3};
    await refresh();assert.equal(h.get('pwp-fill').style.width,'40%');assert.equal(h.get('pwp-reselect').disabled,true);
    h.responses.state={...h.responses.state,phase:'urltest',alive:4,tested:3};
    await refresh();assert.equal(h.get('pwp-fill').style.width,'75%');
    h.responses.state={...initial,connected:false,status:'failed',running:false,message:'DNS protection failed',alive:1,total:4};
    await refresh();assert.equal(state(),'Could not connect');assert.equal(h.get('pwp-msg-text').textContent,'DNS protection failed');
    find(h.get('pwp-msg'),node=>node.attrs.title==='Dismiss').attrs.click();await refresh();
    assert.equal(h.get('pwp-msg').style.display,'none');assert.ok(h.requests.some(request=>request[1]==='clear_message'));
    h.responses.state={...initial,protocol:'balancing',balancing_members:[{slot:1,protocol:'vless',status:'connected'}],stats_enabled:false};
    await refresh();assert.match(h.get('pwp-balancing-members').textContent,/#1 vless: Connected/);
    assert.equal(h.get('pwp-usage-total').textContent,'Disabled');
    h.responses.state=new Error('offline');await refresh();assert.equal(state(),'Status unavailable');
    assert.equal(h.get('pwp-core-v').textContent,'Status unavailable');
    h.responses.check={ttfb_ms:123,ms:456,http_code:200};
    const check=h.get('pwp-chk-telegram');await check.attrs.click();
    assert.equal(h.get('pwp-chk-telegram-v').textContent,'123 ms');
    h.responses.check=new Error('offline');await check.attrs.click();
    assert.equal(h.get('pwp-chk-telegram-v').textContent,'N/A');assert.equal(check.disabled,false);

    const cases=[
        [{enabled:false,running:true},'Disconnecting…'],
        [{enabled:false,running:false},'Main switch is off'],
        [{enabled:true,status:'starting'},'Starting…'],
        [{enabled:true,running:true,status:'ready'},'Tunnel running'],
        [{enabled:true,running:true,status:'connecting'},'Connecting…'],
        [{enabled:true,running:false,status:'unknown'},'Disconnected']
    ];
    for(const [values,expected] of cases){
        h.responses.state={...values,connected:false};await refresh();assert.equal(state(),expected);
    }
    h.responses.state={enabled:true,connected:false,status:'failed',alive:0,route_ir:true,geo_ready:false};
    await refresh();assert.match(h.get('pwp-pct').textContent,/No node on the list answered/);
    h.responses.state={...initial,core_name:'xray',core_path:'/usr/bin/xray-patterniha',bridge:'zgz-ikev2',bridge_version:'fixture',route_ir:true,geo_ready:true,wan_isp:'MTN Irancell',passwall:true,xray_missing:true};
    await refresh();
    assert.match(h.get('pwp-core-details').textContent,/Xray \(patterniha\).*VPN core.*ikev2.*fixture/);
    assert.equal(h.get('pwp-isp').textContent,'-');
    h.i18n.setLang('fa');h.get('pwp-isp-toggle').attrs.click();
    assert.equal(h.get('pwp-isp').textContent,'ایرانسل');
    h.responses.state={...h.responses.state,wan_isp:'Fixture ISP'};await refresh();
    assert.equal(h.get('pwp-isp').textContent,'Fixture ISP');
    h.get('pwp-isp-toggle').attrs.click();assert.equal(h.get('pwp-isp').textContent,'-');
    assert.match(h.get('pwp-msg-text').textContent,/PassWall2/);
    assert.equal(h.get('pwp-xray-setup').style.display,'flex');
    assert.equal(h.get('pwp-reselect').disabled,true);
    h.responses.state={...initial,core_name:'sslocal',country_split:false,core_running:false};await refresh();
    assert.ok(!h.get('pwp-core-details').textContent.includes('Traffic routing core'));
    assert.equal(h.get('pwp-core-v').textContent,'NOT RUNNING');
    h.responses.state={...initial,core_name:'openvpn',job:'Updating'};await refresh();
    assert.match(h.get('pwp-core-details').textContent,/OpenVPN/);
    assert.equal(h.get('pwp-reselect').disabled,true);
    h.responses.state={...initial};await refresh();await h.get('pwp-reselect').attrs.click();
    assert.deepEqual(h.requests.slice(-2),[['action','reselect',''],['state']]);
    for(const [result,expected,style] of [
        [{ms:1500,http_code:200},'1500 ms','mk-wait'],
        [{ttfb_ms:2500,ms:2600,http_code:200},'2500 ms','mk-bad'],
        [{ttfb_ms:0,ms:50,http_code:403},'HTTP 403','mk-wait'],
        [{ttfb_ms:0,ms:0},'N/A','mk-bad']
    ]){
        h.responses.check=result;await check.attrs.click();
        assert.equal(h.get('pwp-chk-telegram-v').textContent,expected);
        assert.match(h.get('pwp-chk-telegram-v').className,new RegExp(style));
    }
    check.disabled=true;const count=h.requests.length;await check.attrs.click();assert.equal(h.requests.length,count);check.disabled=false;
    h.document.hidden=true;h.documentListeners.visibilitychange();assert.equal(h.requests.length,count);
    h.document.hidden=false;h.documentListeners.visibilitychange();await settle();assert.equal(h.requests.at(-1)[0],'state');
    await h.listeners.focus();assert.equal(h.requests.at(-1)[0],'state');
    h.responses.traffic={today:{up:2e9,down:3e9}};await h.polls[1].fn();assert.equal(h.get('pwp-usage-total').textContent,'5.00');
    h.responses.state={};await refresh();assert.equal(state(),'Status unavailable');
    await h.timers.find(t=>t.delay===250).fn();await settle();assert.deepEqual(h.requests.at(-1),['action','prepare','']);
}

async function clientDetails(){
    const h=setup(),mac='AA:BB:CC:DD:EE:01';
    const api=load('view/zirgozar/users/details.js',{clientUI:h.clientUI,frame:h.frame,rpc:h.rpc,ui:h.ui,L:h.L,window:h.window,E});
    assert.match(api.render(await api.load()).textContent,/No device selected/);
    h.window.location.search='?mac='+encodeURIComponent(mac.toLowerCase());
    h.responses.getClientDetail={hostname:'Fixture',ip:'192.0.2.2',ip6:'2001:db8::2',interface:'wlan1',wireless:true,ssid:'Lab',freq:5180,signal:-50};
    h.responses.getFirewallRules=[{src_mac:mac.toLowerCase(),target:'REJECT'}];
    h.responses.getStatus={low_resource:true,mem_total_mb:64};
    h.responses.getSpeedLimits=[{mac:mac.toLowerCase(),download_val:'2',download_unit:'Mbps',upload_val:'1',upload_unit:'Kbps'}];
    const page=api.render(await api.load());h.show(page);
    assert.match(page.textContent,/Fixture.*192\.0\.2\.2.*2001:db8::2.*5\.180 GHz.*-50 dBm.*Blocked.*2 Mbps.*1 Kbps/);
    const btn=(root,label)=>find(root,n=>n.tag==='button'&&n.textContent===label);
    const block=btn(page,'🔓 Unblock Internet');
    block.attrs.click();btn(h.modal(),'Cancel').attrs.click();assert.equal(h.modal(),null);
    block.attrs.click();h.responses.setFirewallRule={success:true};
    btn(h.modal(),'Unblock').attrs.click();await settle();
    assert.deepEqual(h.requests.at(-1),['setFirewallRule',mac,'unblock']);assert.equal(h.reloads(),1);
    h.get('cm-download-limit').value=' 5 ';btn(page,'Save').attrs.click();
    assert.match(h.modal().textContent,/64 MB RAM/);
    h.responses.setSpeedLimit={success:false,error:'Rejected'};
    btn(h.modal(),'Proceed Anyway (Bypass Warning)').attrs.click();await settle();
    assert.deepEqual(h.requests.at(-1),['setSpeedLimit',mac,'192.0.2.2','5','Mbps','1','Kbps']);
    assert.equal(h.notices.at(-1).message.textContent,'Rejected');assert.equal(h.reloads(),1);
    h.responses.deleteSpeedLimit={success:true};btn(page,'Remove Limit').attrs.click();await settle();
    assert.deepEqual(h.requests.at(-1),['deleteSpeedLimit',mac]);assert.equal(h.reloads(),2);
    h.responses.getStatus=new Error('offline');h.responses.getSpeedLimits=new Error('offline');
    h.responses.getFirewallRules=[];h.responses.getClientDetail={interface:'lan'};
    const wired=api.render(await api.load());h.show(wired);assert.match(wired.textContent,/Wired Connection.*Allowed.*Unlimited/);
    h.responses.setSpeedLimit={success:true};btn(wired,'Save').attrs.click();await settle();assert.equal(h.reloads(),3);
    h.window.location.search='';h.L.env.requestpath=['details',mac.toLowerCase()];
    const count=h.requests.length;await api.load();assert.deepEqual(h.requests[count],['getClientDetail',mac]);
}
function appearanceRules(){
    const updates=[];
    const {ledRuleFields}=capture(read('view/zirgozar/appearance.js'),['ledRuleFields'],{
        view:extend,rpc:{declare:()=>()=>Promise.resolve({})},i18n:{tr:value=>value},E});
    const page=ledRuleFields('1:10:green:steady:0 invalid',true,false,value=>updates.push(value));
    const [lower,upper,rate]=page.querySelectorAll('input'),[color,mode]=page.querySelectorAll('select');
    const add=find(page,n=>n.tag==='button'&&n.textContent==='Add'),error=find(page,n=>n.attrs.role==='alert');
    add.events.click();assert.match(error.textContent,/valid ping range/);
    lower.value='5';upper.value='15';add.events.click();assert.match(error.textContent,/Select a light color/);
    color.value='red';mode.value='blink';mode.events.change();rate.value='601';
    add.events.click();assert.match(error.textContent,/1 to 600/);
    rate.value='20';add.events.click();assert.match(error.textContent,/overlaps/);
    lower.value='۱۱';upper.value='۲۰';add.events.click();
    assert.equal(updates.at(-1),'1:10:green:steady:0 11:20:red:blink:20');assert.equal(error.hidden,true);
    find(page,n=>n.tag==='button'&&n.textContent==='Remove').events.click();assert.equal(updates.at(-1),'11:20:red:blink:20');
    find(page,n=>n.tag==='button'&&n.textContent==='Remove').events.click();assert.equal(updates.at(-1),'none');
    const readonly=ledRuleFields('none',false,true,()=>assert.fail('read-only editor changed'));
    find(readonly,n=>n.tag==='button'&&n.textContent==='Add').events.click();
    assert.ok(!readonly.querySelectorAll('option').some(option=>option.attrs.value==='blink'));
}

async function statusPersistenceAndControls(){
    const h=setup(),images=[],ticker=E('span',{},E('span',{}));
    let rtl=false;
    ticker.clientWidth=100;ticker.firstElementChild.scrollWidth=300;
    ticker.classList.toggle=(name,on)=>{if(on)ticker.classList.add(name);else ticker.classList.remove(name);};
    ticker.firstElementChild.style.setProperty=(name,value)=>{ticker.firstElementChild.style[name]=value;};
    h.window.getComputedStyle=()=>({direction:rtl?'rtl':'ltr'});
    const query=h.document.querySelectorAll;
    h.document.querySelectorAll=selector=>selector==='.pwp-status-card .pwp-ticker'?[ticker]:query(selector);
    const make=(tag,attrs,children)=>{const node=E(tag,attrs,children);if(tag==='img'&&String(attrs.src).includes('flagcdn'))images.push(node);return node;};
    const status=load('zirgozar/status.js',{baseclass:extend,rpc:h.rpc,poll:h.poll,ui:h.ui,uci:h.uci,
        i18n:h.i18n,pui:h.pui,checksites:h.checksites,window:h.window,document:h.document,E:make,Node,L:h.L});
    const initial={enabled:'yes',running:true,connected:true,status:'ready',exit_cc:'FI',version:'5.9.23-r3'};
    h.responses.state=initial;h.responses.traffic={today:{up:1e9,down:2e9},week:{up:4e9,down:5e9},days:[
        {d:'2026-10-01',up:9e9,down:9e9},{d:'2026-11-15',up:2e9,down:1e9},{d:'2026-12-01',up:-1,down:4e9},{d:'invalid',up:5e9,down:5e9}]};
    // Start with an empty dashboard and deliver asynchronous RPC results after mounting.
    const cards=status.render([null,null]);h.show(E('main',{},cards.top));
    const show=h.timers.find(t=>t.delay===50);assert.ok(show);show.fn();await settle();
    const state=()=>h.get('pwp-state').textContent,total=()=>h.get('pwp-usage-total').textContent;
    assert.equal(state(),'Connected');assert.equal(total(),'3.00');
    assert.equal(images.length,1);const fi=images[0];fi.attrs.load({target:fi});
    const orb=h.get('pwp-country-orb');assert.equal(orb.attrs['data-cc'],'FI');
    assert.equal(ticker.classList.contains('pwp-ticker-moving'),true);assert.equal(ticker.firstElementChild.style['--ticker-shift'],'-200px');
    rtl=true;
    const refresh=h.polls[0].fn;h.responses.state={...initial,exit_cc:'DE'};await refresh();
    assert.equal(ticker.firstElementChild.style['--ticker-shift'],'200px');
    const de=images.at(-1);await refresh();assert.equal(images.length,2);
    de.attrs.error();await refresh();assert.equal(images.length,3);
    const retry=images.at(-1);h.responses.state={...initial,exit_cc:'FR'};await refresh();
    retry.attrs.load({target:retry});assert.equal(orb.attrs['data-cc'],'FI');
    const fr=images.at(-1);fr.attrs.load({target:fr});assert.equal(orb.attrs['data-cc'],'FR');
    h.responses.state={...initial,exit_cc:'invalid'};await refresh();assert.equal(orb.attrs['data-cc'],'FR');
    ticker.firstElementChild.scrollWidth=90;await refresh();assert.equal(ticker.classList.contains('pwp-ticker-moving'),false);
    let value='1',writes=[];
    const field={getUIElement:()=>({setValue:v=>{value=v;writes.push(v);}}),formvalue:()=>value};
    status.bindMainSwitch(field,'config');status.mainSwitchChanged('0');assert.equal(state(),'Switch off pending apply');
    await refresh();assert.equal(writes.length,0);
    h.responses.state={enabled:'0',running:false,connected:false,status:'idle'};await refresh();assert.equal(state(),'Main switch is off');assert.equal(value,'0');
    status.mainSwitchChanged('1');assert.equal(state(),'Switch on pending apply');
    h.responses.state={...initial,enabled:1};await refresh();assert.equal(value,'1');assert.equal(state(),'Connected');
    status.bindMainSwitch({getUIElement(){throw new Error('not mounted');}},'config');await refresh();assert.equal(state(),'Connected');
    const key=(period,k)=>{let prevented=false;h.get('pwp-period-'+period).attrs.keydown({key:k,preventDefault(){prevented=true;}});return prevented;};
    assert.equal(key('today','ArrowDown'),true);assert.equal(total(),'9.00');assert.equal(h.get('pwp-period-week').focused,true);
    assert.equal(key('week','End'),true);assert.equal(total(),'7.00');
    assert.equal(key('month','ArrowUp'),true);assert.equal(total(),'9.00');
    assert.equal(key('week','Home'),true);assert.equal(total(),'3.00');
    assert.equal(key('today','Tab'),false);assert.equal(total(),'3.00');
    h.get('pwp-period-month').attrs.click();assert.equal(h.window.localStorage.getItem('zirgozar.usage.period'),'month');
    h.responses.traffic={days:[]};await h.polls[1].fn();assert.equal(total(),'—');
    h.responses.traffic={days:[{d:'2026-12-01',up:0,down:'1000000000'}]};await h.polls[1].fn();assert.equal(total(),'1.00');
    h.responses.state={...initial,message:'Nothing in the list could be read as a node'};await refresh();assert.equal(h.get('pwp-msg').style.display,'none');
    h.responses.state={...initial,message:'There is no node list yet: old'};await refresh();assert.equal(h.get('pwp-msg').style.display,'none');
    h.responses.state={enabled:true,connected:false,status:'failed',fixed_node:true};await refresh();assert.equal(h.get('pwp-pct').textContent,'-');
    h.responses.state={enabled:true,connected:false,status:'selecting',phase:'urltest',alive:0};await refresh();assert.equal(h.get('pwp-fill').style.width,'0%');
    const cached=(await status.load())[0];assert.equal(cached.stale,true);assert.equal(cached.status,'selecting');
    h.window.sessionStorage.setItem('zirgozar.dashboard.state.v1','{broken');assert.equal((await status.load())[0],null);
    console.log('Dashboard: asynchronous mounting, flag replacement, main switch synchronization and accessible usage controls passed');
}

async function main(){
    const original=String.prototype.format;
    String.prototype.format=function(...args){return String(this).replace(/%[sd]/g,()=>String(args.shift()));};
    try{await statusAndUI();await statusPersistenceAndControls();await clientDetails();appearanceRules();}
    finally{if(original===undefined)delete String.prototype.format;else String.prototype.format=original;}
    console.log('Status dashboard, shared UI, client details and LED rule behavior passed');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
