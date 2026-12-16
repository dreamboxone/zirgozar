/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Zirgozar contributors
 */
'use strict';
const assert=require('node:assert/strict');
const {read,element,find,descendants,text,settle}=require('./view-fixture.cjs');

async function main(){
    let value='',reply={ok:true},saved=0;
    const calls=[];
    function E(tag,attrs={},children=[]){
        const n=element(tag,attrs,children);
        Object.defineProperty(n,'textContent',{get:()=>text(n),set:v=>{n.children=v?[v]:[];}});
        if(tag==='textarea'&&typeof children==='string')n.value=children;
        n.dispatchEvent=ev=>{if(n.events[ev.type])n.events[ev.type](ev);};
        return n;
    }
    const textarea=E('textarea'),box=E('div',{},textarea);
    box.querySelector=selector=>selector==='textarea'?textarea:null;
    const presets=new Function('baseclass','i18n','form','rpc','E','window',read('zirgozar/presets.js'))(
        {extend:x=>x},{tr:x=>x},{TextValue:{prototype:{renderWidget:()=>box}}},
        {declare:()=>async(...args)=>{calls.push(args);return reply;}},E,{confirm:()=>true});
    const option=presets.withFinalMask({option:'aether_exit_finalmask',isActive:()=>true,formvalue:()=>value,
        getUIElement:()=>({getValue:()=>value,setValue:v=>{value=v;}}),parse:async()=>{saved++;}});
    const screen=option.renderWidget('fixture',0,value);
    const readJSON=()=>JSON.parse(value||'{}');
    const group=label=>find(screen,n=>n.tag==='details'&&n.children[0]?.tag==='summary'&&text(n.children[0])===label);
    const button=(parent,label)=>find(parent,n=>n.tag==='button'&&text(n)===label);
    const click=(parent,label)=>button(parent,label).attrs.click();
    const set=(parent,label,v)=>{const input=find(parent,n=>n.attrs['aria-label']===label);input.value=v;input.events.change();};
    const tcp=()=>group('TCP masks'),udp=()=>group('UDP masks'),quic=()=>group('QUIC settings');
    click(tcp(),'Add mask');assert.equal(readJSON().tcp[0].type,'fragment');
    set(tcp(),'Fragment lengths','30, 40');assert.deepEqual(readJSON().tcp[0].settings.lengths,['30','40']);
    set(tcp(),'Mask type','xmc');assert.equal(readJSON().tcp[0].type,'xmc');
    set(tcp(),'Disable XMC padding','true');assert.equal(readJSON().tcp[0].settings.noPadding,true);
    set(tcp(),'Disable XMC padding','');assert.equal(readJSON().tcp[0].settings.noPadding,undefined);
    click(tcp(),'Add padding turn');assert.deepEqual(readJSON().tcp[0].settings.paddings,[{direction:'c2s'}]);
    set(tcp(),'Padding length','16-32');assert.equal(readJSON().tcp[0].settings.paddings[0].length,'16-32');
    click(tcp(),'Add Yggdrasil login');set(tcp(),'Username','fixture');assert.equal(readJSON().tcp[0].settings.yggdrasil.username,'fixture');
    click(tcp(),'Remove Yggdrasil login');assert.equal(readJSON().tcp[0].settings.yggdrasil,undefined);
    click(tcp(),'Use default XMC padding');assert.equal(readJSON().tcp[0].settings.paddings,undefined);
    click(group('TCP IPv4 masks'),'Add mask');assert.equal(readJSON().tcp4,undefined);
    click(udp(),'Add mask');assert.equal(readJSON().udp[0].type,'noise');
    click(udp(),'Add noise packet');assert.equal(readJSON().udp[0].settings.noise.length,2);
    set(udp(),'Noise reset','25');assert.equal(readJSON().udp[0].settings.reset,'25');
    set(udp(),'Random packet length','32-64');assert.equal(readJSON().udp[0].settings.noise[0].rand,'32-64');
    set(udp(),'Packet encoding','hex');assert.equal(readJSON().udp[0].settings.noise[0].type,'hex');
    set(udp(),'Packet encoding','');assert.equal(readJSON().udp[0].settings.noise[0].type,undefined);
    const noiseRemove=descendants(udp()).filter(n=>n.tag==='button'&&text(n)==='Remove')[1];
    noiseRemove.attrs.click();assert.equal(readJSON().udp[0].settings.noise.length,1);
    set(udp(),'Mask type','xdns');click(udp(),'Add XDNS domain');set(udp(),'Domain names','one.example, two.example');
    assert.deepEqual(readJSON().udp[0].settings.domains[0].names,['one.example','two.example']);
    set(udp(),'XDNS alphabet','bad');assert.notEqual(option.validate('fixture',value),true);
    set(udp(),'XDNS alphabet','abcdefghijklmnopqrstuvwxyz234567');assert.equal(option.validate('fixture',value),true);
    const domainRemove=descendants(udp()).filter(n=>n.tag==='button'&&text(n)==='Remove')[1];domainRemove.attrs.click();
    assert.deepEqual(readJSON().udp[0].settings.domains,[]);
    const raw=find(tcp(),n=>n.attrs['aria-label']==='Additional mask settings');
    raw.value='[]';raw.events.change();assert.notEqual(option.validate('fixture',value),true);
    raw.value='{"custom":"keep"}';raw.events.change();assert.deepEqual(readJSON().tcp[0].settings,{custom:'keep'});
    set(quic(),'Disable GSO','true');assert.equal(readJSON().quicParams.disableGSO,true);
    set(quic(),'Disable GSO','');assert.equal(readJSON().quicParams,undefined);
    set(quic(),'Idle timeout (seconds)','4.5');assert.notEqual(option.validate('fixture',value),true);
    set(quic(),'Idle timeout (seconds)','30');assert.equal(option.validate('fixture',value),true);
    reply={ok:false,error:'Incompatible',detail:'Fixture diagnostic'};
    await assert.rejects(option.parse('fixture'),/Incompatible/);assert.equal(saved,0);
    const diagnostic=find(screen,n=>n.tag==='details'&&n.children[0]?.tag==='summary'&&text(n.children[0])==='Core diagnostics');
    assert.equal(diagnostic.hidden,false);assert.match(text(diagnostic),/Fixture diagnostic/);
    reply={ok:true};await option.parse('fixture');assert.equal(saved,1);assert.equal(diagnostic.hidden,true);
    assert.equal(JSON.parse(calls.at(-1)[1]).patterniha,true);
    click(tcp(),'Remove');assert.equal(readJSON().tcp,undefined);
    click(udp(),'Remove');assert.equal(readJSON().udp,undefined);
    set(quic(),'Idle timeout (seconds)','');assert.equal(value,'');
    await option.parse('fixture');assert.equal(saved,2);
    value='{broken';box.events.input();assert.match(text(screen),/Correct the JSON/);
    value='{"quicParams":[]}';box.events.input();assert.match(text(screen),/Expected a JSON object/);
    await assert.rejects(presets.coreCheck('[]'),/Expected a JSON object/);
    assert.equal(presets.validDialMode('ttl.1,10'),true);
    assert.equal(presets.validDialMode('ttl.0,10'),false);
    assert.equal(presets.validDialMode('ttl.1;ttl4.2'),false);
    assert.equal(presets.validDialMode('a'.repeat(257)),false);
    await settle();
    console.log('FinalMask editor: structured add/remove, validation, diagnostics, save gate and clearing passed');
}
main().catch(error=>{console.error(error);process.exitCode=1;});
