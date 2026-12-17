/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert=require('node:assert/strict');
const {read,element,descendants,find,text,settle}=require('./view-fixture.cjs');
const {capture}=require('./luci-helpers.cjs');

async function main(){
    let now=1000,modal,reply={},inuse={},confirm=true,reloads=0,selection=[],cells=[],uploadOK=true;
    const calls=[],notes=[],timers=[],uploads=[],copies=[];
    const byId={};
    let listReply={};
    const tr=s=>/%[sd]/.test(s)?{format:(...args)=>s.replace(/%[sd]/g,()=>String(args.shift()))}:s;
    function E(tag,attrs={},children=[]){
        const n=element(tag,attrs,children);
        n.children.forEach(c=>{if(c&&typeof c==='object')c.parentNode=n;});
        n.appendChild=function(c){if(c&&typeof c==='object')c.parentNode=this;this.children.push(c);};
        n.textContent=text(n);n.checked=false;n.dataset={};
        const classes=new Set((attrs.class||'').split(' '));
        n.classList={contains:x=>classes.has(x),add:x=>classes.add(x)};
        n.closest=s=>s==='[hidden]'&&n.hidden?n:null;
        n.querySelectorAll=s=>descendants(n).filter(c=>s==='li[data-value]'?c.tag==='li'&&c.attrs['data-value']!==undefined:
            s==='input, .zgz-del'?c.tag==='input'||c.classList.contains('zgz-del'):
            s==='span:last-child'?c.tag==='span':s[0]==='.'?c.classList.contains(s.slice(1)):c.tag===s);
        n.querySelector=s=>n.querySelectorAll(s)[0]||null;
        n.click=()=>{n.clicked=true;};n.submit=()=>{n.submitted=true;};
        return n;
    }
    const body=E('body'),depBox=E('div'),noteBox=E('div');
    const pui={
        note:(target,message,tone)=>notes.push({target,message,tone}),ms:n=>n+' ms',bytes:n=>n+' B',
        btn:(label,style,fn,icon)=>E('button',{click:fn,class:style,icon},E('span',{},label)),
        navigate:url=>calls.push(['navigate',url]),
        copyText:async value=>{copies.push(value);}
    };
    const deps={
        view:{extend:v=>v},nodelink:{recordLink:record=>record==='fixture-record'?'vless://fixture@vpn.example:443':''},i18n:{tr,get:()=> 'en',dir:()=> 'ltr'},
        rpc:{getSessionID:()=> 'fixture-session',declare:({method})=>async(...args)=>{
            calls.push([method,...args]);
            if(method==='nodes')return listReply;
            if(method==='inuse'){if(inuse instanceof Error)throw inuse;return inuse;}
            if(reply instanceof Error)throw reply;return reply;
        }},
        ui:{showModal:(title,body)=>{modal=E('div',{title},body);},hideModal:()=>{modal=null;},createHandlerFn:(context,fn)=>fn.bind(context)},
        uci:{sections:(pkg,type)=>{assert.equal(pkg,'zirgozar');assert.equal(type,'node');return [{group:'Office'},{group:'Office'},{group:'Lab'},{}];}},
        document:{body,getElementById:id=>id==='zgz-deps'?depBox:byId[id]||null,querySelector:s=>s.startsWith('[data-note=')?noteBox:null,
            querySelectorAll:s=>s==='.pwp-test-value'?cells:s==='.pwp-sel:checked'?selection.filter(n=>n.checked):s==='.pwp-sel'?selection:[]},
        window:{confirm:()=>confirm,setTimeout:fn=>timers.push(fn)},location:{reload:()=>{reloads++;}},
        L:{env:{cgi_base:'/cgi-bin/luci'},url:(...args)=>'/'+args.join('/')},E,pui,
        FormData:class{constructor(){this.entries=[];}append(...args){this.entries.push(args);}},
        fetch:async(url,options)=>{uploads.push([url,options]);return {ok:uploadOK};}
    };
    const captureView=(name,names,extra={})=>capture(read('view/zirgozar/'+name+'.js'),names,{...deps,...extra});
    const ev=b=>({currentTarget:b,preventDefault(){},stopPropagation(){}});
    const button=(root,label)=>find(root,n=>n.tag==='button'&&text(n)===label);
    const click=(root,label)=>{const b=button(root,label);return b.attrs.click(ev(b));};
    const nodes=captureView('nodes',['testCell','testControl','renderTests','isPending','toolbar','legacyApprovalButton','renderNodes','clearSubscriptionNodes','nodeRecordForm'],{Date:{now:()=>now}});
    const cell=nodes.testCell('fixture','url'),wrapper=nodes.testControl(cell,'fixture','url'),cancel=button(wrapper,'Cancel');
    cells=[cell];assert.equal(cell.textContent,'Test');assert.equal(cancel.style.display,'none');
    cell.attrs.click(ev(cell));assert.deepEqual(calls.at(-1),['action','node_test','url:fixture']);
    nodes.renderTests({});assert.equal(cell.textContent,'…');assert.equal(nodes.isPending('fixture.url'),true);
    nodes.renderTests({tests:{'fixture.url':-1},aetherStages:{'fixture.url':'starting'}});
    assert.match(cell.textContent,/Waiting for the Aether/);assert.equal(cancel.disabled,false);
    const before=calls.length;cell.attrs.click(ev(cell));assert.equal(calls.length,before);
    reply={error:'Refused'};await cancel.attrs.click();assert.equal(cancel.disabled,false);assert.equal(notes.at(-1).tone,'error');
    reply={};await cancel.attrs.click();assert.equal(cancel.disabled,true);
    nodes.renderTests({tests:{'fixture.url':0},aetherStages:{'fixture.url':'cancelled'}});
    assert.match(cell.textContent,/cancelled/);assert.equal(cancel.style.display,'none');
    cell.attrs.click(ev(cell));nodes.renderTests({tests:{'fixture.url':0}});assert.equal(cell.textContent,'…');
    now+=61000;nodes.renderTests({tests:{'fixture.url':0}});assert.equal(cell.textContent,'✕');
    nodes.renderTests({tests:{'fixture.url':-2}});assert.equal(cell.textContent,'—');
    nodes.renderTests({tests:{'fixture.url':123}});assert.equal(cell.textContent,'123 ms');
    const ping=nodes.testCell('fixture','ping');assert.equal(nodes.testControl(ping,'fixture','ping'),ping);
    const bar=nodes.toolbar();
    await click(bar,'Add');assert.match(calls.at(-1)[1],/\?new=1$/);
    await click(bar,'Add file');assert.match(calls.at(-1)[1],/\?new=file$/);
    await click(bar,'Delete select nodes');assert.equal(notes.at(-1).message,'No node is selected.');
    const first=E('input',{'data-sid':'first'}),second=E('input',{'data-sid':'second'}),hidden=E('input',{'data-sid':'hidden'});
    hidden.hidden=true;selection=[first,second,hidden];
    await click(bar,'Select all');assert.equal(first.checked,true);assert.equal(hidden.checked,false);
    confirm=false;const count=calls.length;await click(bar,'Delete select nodes');assert.equal(calls.length,count);
    confirm=true;inuse={active:true,section:'first'};second.checked=false;
    await click(bar,'Delete select nodes');assert.match(notes.at(-1).message,/tunnel is using/);
    second.checked=true;reply={error:'Not removed'};await click(bar,'Delete select nodes');assert.deepEqual(calls.at(-1),['action','delete_nodes','second']);assert.equal(notes.at(-1).message,'Not removed');
    reply={};await click(bar,'Delete select nodes');timers.shift()();assert.equal(reloads,1);
    await click(bar,'Reassign Group');const group=find(modal,n=>n.tag==='input');
    group.value='bad;group';await click(modal,'Save');assert.equal(notes.at(-1).tone,'error');
    group.value='گروه جدید';await click(modal,'Save');assert.deepEqual(calls.at(-1),['action','group_nodes','گروه جدید;first second']);assert.equal(reloads,2);
    confirm=false;await click(bar,'Clear all nodes');assert.equal(reloads,2);
    confirm=true;await click(bar,'Clear all nodes');assert.deepEqual(calls.at(-1),['action','clear_nodes','']);timers.shift()();assert.equal(reloads,3);
    const approval=nodes.legacyApprovalButton('tag','fixture');
    reply={allowed:false,policy:'strict',reason:'Legacy'};await approval.attrs.click(ev(approval));assert.equal(approval.disabled,false);assert.match(text(modal),/Strict policy/);await click(modal,'Close');
    reply={allowed:false,policy:'compat',digest:'digest',reason:'Legacy'};
    let waiting=approval.attrs.click(ev(approval));await settle();await click(modal,'Cancel');await waiting;
    waiting=approval.attrs.click(ev(approval));await settle();find(modal,n=>n.tag==='input').checked=true;
    reply={allowed:true};await click(modal,'Accept risk and continue');await waiting;
    assert.deepEqual(calls.at(-1),['action','legacy_approve','tag|fixture|digest|1']);assert.equal(notes.at(-1).tone,'ok');
    reply={error:'Unavailable'};await approval.attrs.click(ev(approval));assert.equal(approval.disabled,false);assert.equal(notes.at(-1).message,'Unavailable');


    const originalFormat=String.prototype.format;
    String.prototype.format=function(value){return String(this).replace(/%h/g,()=>String(value).replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[ch]));};
    try {
        const list=byId['pwp-nodelist']=E('div'),tabs=byId['pwp-source-tabs']=E('div'),clear=byId['pwp-source-clear']=E('button');
        const nodeCount=byId['pwp-nodecount']=E('span');
        listReply={groups:[{id:'manual'},{id:'sub:provider',name:'Provider'}],nodes:[
            {tag:'first',label:'Manual',host:'a.example',port:443,protocol:'vless',sources:['manual'],handshake:50},
            {tag:'second',label:'Provider',host:'b.example',port:443,protocol:'trojan',sources:['sub:provider'],handshake:20},
            {tag:'third',label:'Other',host:'c.example',port:443,protocol:'ss',handshake:30},
            {tag:'fourth',label:'Fast',host:'d.example',port:443,protocol:'vless',sources:['manual'],ms:90}
        ]};
        nodes.renderNodes(listReply);
        const labels=()=>descendants(list).filter(n=>n.attrs.class==='zgz-node-label').map(text);
        assert.deepEqual(labels(),['Fast','Provider','Other','Manual']);
        assert.equal(nodeCount.textContent,'4 nodes');
        assert.equal(clear.style.display,'none');
        click(tabs,'Other configs (1)');assert.deepEqual(labels(),['Other']);
        click(tabs,'Manual configs (2)');assert.deepEqual(labels(),['Fast','Manual']);
        reply={record:'fixture-record',sid:'first'};await click(list,'Edit');
        assert.match(calls.at(-1)[1],/\?sid=first$/);
        reply={record:'fixture-record'};await click(list,'Copy');assert.equal(copies.at(-1),'vless://fixture@vpn.example:443');
        reply={};await click(list,'Copy');assert.equal(notes.at(-1).message,'There is no link yet.');
        reply={error:'Refused'};await click(list,'Delete');assert.equal(notes.at(-1).message,'Refused');
        assert.deepEqual(calls.at(-1),['action','delete_manual_list_node','fourth']);
        click(tabs,'Provider (1)');assert.deepEqual(labels(),['Provider']);assert.equal(clear.style.display,'');
        confirm=false;const callsBefore=calls.length;await nodes.clearSubscriptionNodes(ev(clear));assert.equal(calls.length,callsBefore);
        confirm=true;await nodes.clearSubscriptionNodes(ev(clear));assert.equal(notes.at(-1).message,'Refused');
        reply={};await nodes.clearSubscriptionNodes(ev(clear));assert.deepEqual(calls.slice(-2),[['action','forget_nodes','provider'],['nodes']]);
        const record=['tag','Example','trojan','b.example','443',JSON.stringify({server:'b.example',server_port:443,password:'fixture',enabled:true,settings:{peers:[{endpoint:'b.example:443'}]}})].join('\t');
        reply={record};await click(list,'Edit');
        const inputs=descendants(modal).filter(n=>n.tag==='input');
        const host=inputs.find(n=>n.value==='b.example'),port=inputs.find(n=>n.value==='443');
        const password=inputs.find(n=>n.value==='fixture');
        assert.equal(password.attrs.type,'password');password.value='changed';
        host.value='2001:db8::5';port.value='bad';await click(modal,'Save');assert.equal(notes.at(-1).tone,'error');
        port.value='8443';reply={error:'Save denied'};await click(modal,'Save');
        assert.equal(notes.at(-1).message,'Save denied');
        const value=JSON.parse(calls.at(-1)[2]);assert.equal(value.source,'sub:provider');assert.equal(value.tag,'second');
        assert.equal(value.original,record);assert.equal(value.config.server,'2001:db8::5');
        assert.equal(value.config.server_port,8443);assert.equal(value.config.password,'changed');
        assert.equal(value.config.settings.peers[0].endpoint,'[2001:db8::5]:8443');
        reply={};await click(modal,'Save');assert.equal(modal,null);
        const peerRecord=['tag','Peer','wireguard','old.example','51820',JSON.stringify({settings:{peers:[{endpoint:'[2001:db8::6]:12345'}]}})].join('\t');
        const parsed=nodes.nodeRecordForm(peerRecord).read();
        assert.equal(parsed.host,'2001:db8::6');assert.equal(parsed.port,12345);
        listReply={groups:[{id:'manual'},{id:'sub:provider'}],nodes:[]};nodes.renderNodes(listReply);
        assert.equal(nodeCount.textContent,'0 nodes');assert.equal(tabs.children.some(n=>text(n).startsWith('Manual configs')),false);
    } finally {if(originalFormat===undefined)delete String.prototype.format;else String.prototype.format=originalFormat;}

    const settings=captureView('settings',['backupDownload','backupUpload','backupRestore']);
    settings.backupDownload();const form=body.firstChild;
    assert.equal(form.submitted,true);assert.equal(form.attrs.action,'/cgi-bin/luci/cgi-download');
    assert.equal(find(form,n=>n.attrs.name==='path').attrs.value,'/tmp/zirgozar-backup.tar');
    assert.match(find(form,n=>n.attrs.name==='filename').attrs.value,/^zirgozar-backup-.*\.tar$/);
    timers.shift()();assert.equal(body.children.length,0);
    const file={name:'fixture.tar'};
    let restore=settings.backupRestore();body.firstChild.files=[];body.firstChild.events.change();assert.equal(await restore,null);
    confirm=false;restore=settings.backupRestore();body.firstChild.files=[file];body.firstChild.events.change();assert.equal(await restore,null);assert.equal(uploads.length,0);
    confirm=true;reply={ok:true};restore=settings.backupRestore();body.firstChild.files=[file];body.firstChild.events.change();
    assert.deepEqual(await restore,{ok:true});assert.deepEqual(calls.at(-1),['action','backup_restore','']);
    assert.equal(uploads.at(-1)[0],'/cgi-bin/luci/cgi-upload');
    assert.deepEqual(uploads.at(-1)[1].body.entries,[['sessionid','fixture-session'],['filename','/tmp/zirgozar-restore'],['filedata',file]]);
    uploadOK=false;await assert.rejects(settings.backupUpload(file),/could not be sent/);

    const history={custom:'192.0.2.1'},writes=[],observers=[];
    const saved=captureView('settings',['savedDns','fillNodeChoices'],{
        uci:{get:(pkg,sid,key)=>{assert.equal(pkg,'zirgozar');assert.equal(sid,'config');return history[key];},
            set:(pkg,sid,key,value)=>{assert.equal(pkg,'zirgozar');assert.equal(sid,'config');history[key]=value;},
            unset:(pkg,sid,key)=>{assert.equal(pkg,'zirgozar');assert.equal(sid,'config');delete history[key];}},
        MutationObserver:class{constructor(fn){observers.push(fn);}observe(target,options){assert.equal(options.subtree,true);assert.ok(target);}}
    });
    let renderAsync=false;
    const menu=E('ul',{},[E('li',{'data-value':'1.1.1.1'}),E('li',{'data-value':'192.0.2.1'}),E('li',{'data-value':'new',class:'create-item'})]);
    const opt={keylist:['1.1.1.1'],value(v){this.keylist.push(v);},write(sid,v){writes.push([sid,v]);},renderWidget(){return renderAsync?Promise.resolve(menu):menu;}};
    saved.savedDns(opt,'custom',['8.8.8.8']);
    assert.deepEqual(opt.keylist,['1.1.1.1','192.0.2.1']);
    opt.write('config','192.0.2.2');opt.write('config','192.0.2.2');opt.write('config','8.8.8.8');
    assert.deepEqual(history.custom,['192.0.2.1','192.0.2.2']);assert.equal(writes.length,3);
    assert.equal(opt.renderWidget('config'),menu);
    assert.equal(menu.children[0].children.length,0);
    const remove=menu.children[1].querySelector('.zgz-del');assert.ok(remove);
    observers[0]();assert.equal(menu.children[1].querySelectorAll('.zgz-del').length,1);
    remove.attrs.click(ev(remove));assert.deepEqual(history.custom,['192.0.2.2']);
    const last=E('li',{'data-value':'192.0.2.2'});menu.appendChild(last);
    renderAsync=true;assert.equal(await opt.renderWidget('config'),menu);
    last.querySelector('.zgz-del').attrs.click(ev(last));assert.equal(history.custom,undefined);
    let choices;
    saved.fillNodeChoices({addChoices:(keys,labels)=>{choices={keys,labels};}},['a','b'],['A','B']);
    assert.deepEqual(choices,{keys:['a','b'],labels:{a:'A',b:'B'}});
    const select=E('select',{},[E('option',{value:'a'},'A')]);select.tagName='SELECT';select.options=select.children;select.value='a';
    saved.fillNodeChoices({node:select},['a','b'],['A','B']);
    assert.equal(select.children.length,2);assert.equal(select.value,'a');
    saved.fillNodeChoices({node:null},['a'],['A']);
    console.log('Saved DNS: history persistence, duplicate suppression, removal and live dropdown choices passed');

    console.log('Node maintenance and backup: probe cancellation, protected deletion, compatibility approvals and confirmed restore passed');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
