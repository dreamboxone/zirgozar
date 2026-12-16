/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const base=path.join(__dirname,'../package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar');
const tomlSource=fs.readFileSync(path.join(base,'toml.js'),'utf8');
const toml=new Function('baseclass',tomlSource)({extend:value=>value});
const source=fs.readFileSync(path.join(base,'nodelink.js'),'utf8');
let requested=0;
const { readProfileFile } = new Function('baseclass', 'i18n', 'L', source)(
 { extend: value => value }, { tr: text => text },
 { require: async name => { assert.equal(name, 'zirgozar.toml'); requested++; return toml; } }
);
const fixture=`# A profile represented as TOML
[dns]
final = "local-dns"
[[dns.servers]]
type = "local"
tag = "local-dns"
[[outbounds]]
type = "vless"
tag = "تست"
server = "example.com"
server_port = 443
uuid = "11111111-2222-3333-4444-555555555555"
[outbounds.tls]
enabled = true
server_name = "example.com"
[[outbounds]]
type = "direct"
tag = "direct"
[route]
final = "تست"
`;
(async()=>{
 await readProfileFile(Buffer.from('{}'),'file.json');assert.equal(requested,0,'JSON does not load the TOML parser');
 const result=await readProfileFile(Buffer.from(fixture),'profile.TOML');
 const config=JSON.parse(result.text);
 assert.equal(result.toml,true);assert.equal(result.repaired,true);
 assert.equal(config.outbounds[0].tag,'تست');assert.equal(config.outbounds[0].tls.enabled,true);
 assert.equal(config.outbounds[0].server_port,443);assert.equal(config.route.default_domain_resolver.server,'local-dns');
 const clash=await readProfileFile(Buffer.from('[[proxies]]\nname="server"\ntype="ss"\nserver="example.com"\nport=443\ncipher="aes-128-gcm"\npassword="fixture"'),'clash.toml');
 assert.equal(JSON.parse(clash.text).proxies[0].type,'ss');
 const special=toml.parse('"escaped.key" = "value"\nstr = \"\"\"line1\nline2\"\"\"\nlist = [1, 2, 3]\ninline = { flag = true }');
 assert.equal(special['escaped.key'],'value');assert.equal(special.str,'line1\nline2');assert.equal(special.inline.flag,true);
 assert.throws(()=>toml.parse('a=1\na=2'));
 assert.throws(()=>toml.parse('a.b=1\n[a]\nb=2'));
 await assert.rejects(readProfileFile(Buffer.from('[[outbounds]'),'invalid.toml'),/Invalid TOML/);
 await assert.rejects(readProfileFile(Buffer.from('title="unrelated settings"'),'unrelated.toml'),/does not contain supported/);
 await assert.rejects(readProfileFile(Buffer.alloc(8*1024*1024+1),'huge.toml'),/too large/);
 const before=Object.prototype.polluted;toml.parse('[__proto__]\npolluted=true');assert.equal(Object.prototype.polluted,before);

 // Public parser regressions for imported profiles.
 const primitives=toml.parse([
  'hex=0xDE_AD','oct=0o755','bin=0b1010_0101','neg=-12','pos=+3',
  'decimal=1_000.25','exponent=2.5e-2','zero=0.0','scientific=0e+2',
  'large=9007199254740991','truth=true','falsehood=false','infinity=+inf','negative=-inf','nan=nan',
  'literal= '+ "'C:\\Users\\test'",
  'escaped="\\b\\t\\n\\f\\r\\e\\"\\\\\\u0041\\U0001F600\\x42"',
  'multi="""first\\','  second"""',"literalMulti='''","first","second'''",
  'nested=[1, # comment',' 2, { a.b=3, c=false }, ]','empty=[]','emptyTable={}'
 ].join('\n'));
 assert.equal(primitives.hex,57005);assert.equal(primitives.oct,493);assert.equal(primitives.bin,165);
 assert.equal(primitives.neg,-12);assert.equal(primitives.pos,3);assert.equal(primitives.decimal,1000.25);
 assert.equal(primitives.exponent,.025);assert.equal(primitives.zero,0);assert.equal(primitives.scientific,0);
 assert.equal(primitives.large,Number.MAX_SAFE_INTEGER);assert.equal(primitives.truth,true);assert.equal(primitives.falsehood,false);
 assert.equal(primitives.infinity,Infinity);assert.equal(primitives.negative,-Infinity);assert.ok(Number.isNaN(primitives.nan));
 assert.equal(primitives.literal,'C:\\Users\\test');assert.equal(primitives.escaped,'\b\t\n\f\r\x1b"\\A😀B');
 assert.equal(primitives.multi,'firstsecond');assert.equal(primitives.literalMulti,'first\nsecond');
 assert.equal(primitives.nested[2].a.b,3);assert.equal(primitives.nested[2].c,false);
 assert.deepEqual(primitives.empty,[]);assert.equal(Object.keys(primitives.emptyTable).length,0);
 const dates=toml.parse('utc=2026-12-16T08:30:01Z\nlocal=2026-12-16 08:30:01.123\nplus=2026-12-16T08:30:01+02:30\nminus=2026-12-16T08:30:01-03:30\nday=2026-12-16\ntime=08:30:01.5');
 assert.equal(dates.utc.toISOString(),'2026-12-16T08:30:01.000Z');assert.equal(dates.utc.isDateTime(),true);
 assert.equal(dates.local.toISOString(),'2026-12-16T08:30:01.123');assert.equal(dates.local.isLocal(),true);
 assert.equal(dates.plus.toISOString(),'2026-12-16T08:30:01.000+02:30');assert.equal(dates.minus.toISOString(),'2026-12-16T08:30:01.000-03:30');
 assert.equal(dates.day.toISOString(),'2026-12-16');assert.equal(dates.day.isDate(),true);
 assert.equal(dates.time.toISOString(),'08:30:01.500');assert.equal(dates.time.isTime(),true);
 assert.equal(toml.parse('a=9007199254740993',{integersAsBigInt:true}).a,9007199254740993n);
 assert.equal(toml.parse('a=0x1000000000000000',{integersAsBigInt:true}).a,1152921504606846976n);
 assert.equal(toml.parse('a=0\nb=2',{integersAsBigInt:true}).b,2n);
 assert.equal(toml.parse('\ufeff# header\r\n"a.b" . c = 1\r\n')['a.b'].c,1);
 const invalid=[
  'a=01','a=1__2','a=1_','a=1.','a=1e+','a=0x','a=0b2','a=0o8',
  'a=0x_1','a=0xA_','a=+0x1','a=9007199254740993','a=tru','a=fals','a=in','a=na',
  'a="\\uZZZZ"','a="\\uD800"','a="\\U00110000"','a="\\q"','a="unfinished',
  'a="line\nbreak"','a="\x7f"','a="""line\\ x"""','# invalid\x01',
  'a=[1 2]','a=[1,','a={b=1 c=2}','a={b=1,','a={b=1,b=2}',
  'a={b=1,b.c=2}','a..b=1','a b=1','"a"""=1','a','a=1 b=2',
  '[a]\n[a]','[[a]','a=1\n[a]','a={b=1}\na.c=2','a=25:00:00',
  'a=2026-12-16T25:00:00Z','a=2026-99-99','a=2026-12-16T080000'
 ];
 for(const value of invalid)assert.throws(()=>toml.parse(value),/Invalid TOML document/,value);
 assert.throws(()=>toml.parse('a=[[[1]]]',{maxDepth:2}),/excessively nested/);
 for(const value of ['__proto__.polluted=true','constructor.polluted=true','a={__proto__=1}','[__proto__]\npolluted=true']){
  assert.throws(()=>toml.parse(value,{unsafeKeyBehaviour:'throw'}),/unsafe property/);
 }
 const dropped=toml.parse('constructor=1\n[__proto__]\npolluted=true\n[safe]\nx=2',{unsafeKeyBehaviour:'drop'});
 assert.equal(Object.hasOwn(dropped,'constructor'),false);assert.equal(Object.hasOwn(dropped,'__proto__'),false);assert.equal(dropped.safe.x,2);
 const table=toml.parse('[a.b]\nx=1\n[a]\ny=2\n[[items]]\nname="one"\n[items.meta]\nflag=true\n[[items]]\nname="two"');
 assert.equal(table.a.b.x,1);assert.equal(table.a.y,2);assert.equal(table.items[0].meta.flag,true);assert.equal(table.items[1].name,'two');
 console.log('TOML extended numeric, date, escaping, structural limits and unsafe-key regressions passed');

 var output=result.text;
 if(process.env.RIG_TOML_FILE) {
  const actual=await readProfileFile(fs.readFileSync(process.env.RIG_TOML_FILE),'profile.toml');
  const parsed=JSON.parse(actual.text);
  const count=(parsed.outbounds||parsed.proxies||[]).filter(o=>!['direct','block','dns','selector','urltest'].includes(o.type)).length;
  console.log('Provided TOML profile: '+count+' servers; resolver repaired='+actual.repaired);
  output=actual.text;
 }
 if(process.env.RIG_TOML_OUTPUT)fs.writeFileSync(process.env.RIG_TOML_OUTPUT,output);
 console.log('TOML: lazy loading, nested tables, arrays of tables, Unicode, Clash, multiline strings, duplicate keys, invalid input and pollution protection passed');
})().catch(error=>{console.error(error);process.exitCode=1;});
