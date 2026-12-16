/* SPDX-License-Identifier: AGPL-3.0-or-later */
'use strict';
const assert=require('node:assert/strict');
const {read,element,descendants,find,text,settle}=require('./view-fixture.cjs');
const {capture}=require('./luci-helpers.cjs');

async function main(){
    let now=1000,modal,reply={},inuse={},confirm=true,reloads=0,selection=[],cells=[],uploadOK=true;
    const calls=[],notes=[],timers=[],uploads=[];
    const tr=s=>/%[sd]/.test(s)?{format:(...args)=>s.replace(/%[sd]/g,()=>String(args.shift()))}:s;
    function E(tag,attrs={},children=[]){
        const n=element(tag,attrs,children);
        n.children.forEach(c=>{if(c&&typeof c==='object')c.parentNode=n;});
        n.appendChild=function(c){if(c&&typeof c==='object')c.parentNode=this;this.children.push(c);};
        n.textContent=text(n);n.checked=false;n.dataset={};
        const classes=new Set((attrs.class||'').split(' '));
        n.classList={contains:x=>classes.has(x),add:x=>classes.add(x)};
        n.closest=s=>s==='[hidden]'&&n.hidden?n:null;
        n.querySelector=s=>descendants(n).find(c=>s==='span:last-child'?c.tag==='span':c.classList.contains(s.slice(1)))||null;
        n.click=()=>{n.clicked=true;};n.submit=()=>{n.submitted=true;};
        return n;
    }
    const body=E('body'),depBox=E('div'),noteBox=E('div');
    const pui={
        note:(target,message,tone)=>notes.push({target,message,tone}),ms:n=>n+' ms',bytes:n=>n+' B',
        btn:(label,style,fn,icon)=>E('button',{click:fn,class:style,icon},E('span',{},label)),
        navigate:url=>calls.push(['navigate',url])
    };
    const deps={
        view:{extend:v=>v},nodelink:{},i18n:{tr,get:()=> 'en',dir:()=> 'ltr'},
        rpc:{getSessionID:()=> 'fixture-session',declare:({method})=>async(...args)=>{
            calls.push([method,...args]);
            if(method==='inuse'){if(inuse instanceof Error)throw inuse;return inuse;}
            if(reply instanceof Error)throw reply;return reply;
        }},
        ui:{showModal:(title,body)=>{modal=E('div',{title},body);},hideModal:()=>{modal=null;},createHandlerFn:(context,fn)=>fn.bind(context)},
        uci:{sections:(pkg,type)=>{assert.equal(pkg,'zirgozar');assert.equal(type,'node');return [{group:'Office'},{group:'Office'},{group:'Lab'},{}];}},
        document:{body,getElementById:id=>id==='zgz-deps'?depBox:null,querySelector:s=>s.startsWith('[data-note=')?noteBox:null,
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
    const nodes=captureView('nodes',['testCell','testControl','renderTests','isPending','toolbar','legacyApprovalButton'],{Date:{now:()=>now}});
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
    console.log('Node maintenance and backup: probe cancellation, protected deletion, compatibility approvals and confirmed restore passed');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
