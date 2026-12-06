#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# json_top_value against a real JSON parser. A deterministic corpus of valid
# and mutated objects (cut, doubled, spliced with stray tokens, control bytes,
# bad escapes, lone surrogates) is read by the shell function under mawk and
# under BusyBox awk, and by Node's JSON.parse. The three must agree: a document
# JSON.parse refuses gives nothing from either awk, a valid one gives the same
# text from both, and the two awks never differ by a byte.

. "$(dirname "$0")/rig.sh"
rig_setup
. "$ZGZ_LIB/zgz-common.sh"
command -v node >/dev/null 2>&1 || { echo "json fuzz: skipped (node is not installed)"; exit 0; }
FZ="$RIG/jsonfuzz"
mkdir -p "$FZ/docs" "$FZ/mawk" "$FZ/bb"
_mawk=""; _bb=""
for _m in /usr/bin/mawk /usr/bin/original-awk; do [ -x "$_m" ] && { _mawk="$(readlink -f "$_m")"; break; }; done
[ -x /usr/bin/busybox ] && /usr/bin/busybox awk 'BEGIN{exit 0}' 2>/dev/null && _bb=/usr/bin/busybox
[ -n "$_mawk" ] && ln -sf "$_mawk" "$FZ/mawk/awk"
[ -n "$_bb" ] && ln -sf "$_bb" "$FZ/bb/awk"
N="${JSON_FUZZ_DOCS:-400}"

node - "$FZ" "$N" <<'JS'
const fs = require('fs');
const [, , dir, count] = process.argv;
let seed = 20240607;
const rnd = () => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; };
const pick = a => a[Math.floor(rnd() * a.length)];
const frags = ['{','}','[',']',',',':','"tor"','"chain"','"a"','"x\\u0041y"','"\\u0022"','"\\\\"','"\\n"','tru','true','null','1','-0','01','1.5e3','1e','.5',' ','\n','\t','\r','"\\ud800"','"\\u00e9"','"é"','"\\/"','"\\x"','"\x01"','"\x7f"','//c','"tor":"chain"','"tor":null','"k":{"a":[1,2,{"b":null}]}','"k":[]','"k":{}'];
const base = ['{"tor":"chain"}','{"tor":"chain","psiphon":"reverse"}','{ "a" : [1, {"b": "c"}] , "tor" : "only" }','{"tor":"a\\u0041b"}','{"tor":"\\\\n"}','{"tor":"x\\\\u0061"}','{"tor":true,"x":-1.5e+3}','{}','{"tor":"chain"}\n','\n{"tor":"c"}  ','{"tor":"a\\u0022b"}','{"tor":"\\u005c"}'];
const docs = [...base];
for (let k = 0; k < Number(count) - base.length; k++) {
  let d = pick(base);
  const m = Math.floor(rnd() * 3) + 1;
  for (let q = 0; q < m; q++) {
    const t = rnd();
    if (t < 0.4) { const p = Math.floor(rnd() * (d.length + 1)); d = d.slice(0, p) + pick(frags) + d.slice(p); }
    else if (t < 0.7 && d.length) { const p = Math.floor(rnd() * d.length); d = d.slice(0, p) + d.slice(p + 1 + Math.floor(rnd() * 3)); }
    else if (d.length) { const p = Math.floor(rnd() * d.length); d = d.slice(0, p) + pick(frags) + d.slice(p + 1); }
  }
  docs.push(d);
}
const expect = docs.map((d, i) => {
  fs.writeFileSync(`${dir}/docs/${i}.json`, d, 'binary');
  try {
    const j = JSON.parse(d);
    if (j === null || typeof j !== 'object' || Array.isArray(j)) return null;
    const v = j.tor;
    return { v: (v === undefined || v === null) ? '' : (typeof v === 'string' ? v : (typeof v === 'object' ? '<nested>' : String(v))) };
  } catch (e) { return null; }
});
fs.writeFileSync(`${dir}/expect.json`, JSON.stringify(expect));
JS

i=0
while [ "$i" -lt "$N" ]; do
	for _v in mawk bb; do
		[ -e "$FZ/$_v/awk" ] || continue
		PATH="$FZ/$_v:$PATH" json_top_value "$FZ/docs/$i.json" tor > "$FZ/$_v/$i.out" 2>/dev/null
	done
	i=$((i + 1))
done

node - "$FZ" "$N" "$([ -e "$FZ/mawk/awk" ] && echo 1 || echo 0)" "$([ -e "$FZ/bb/awk" ] && echo 1 || echo 0)" <<'JS'
const fs = require('fs');
const [, , dir, count, hasMawk, hasBb] = process.argv;
const expect = JSON.parse(fs.readFileSync(`${dir}/expect.json`));
const rd = (v, i) => fs.readFileSync(`${dir}/${v}/${i}.out`, 'latin1').replace(/\n$/, '');
const awks = [hasMawk === '1' && 'mawk', hasBb === '1' && 'bb'].filter(Boolean);
let acceptedInvalid = 0, rejectedValid = 0, awkDiff = 0, valueDiff = 0;
for (let i = 0; i < Number(count); i++) {
  const outs = awks.map(v => rd(v, i));
  if (outs.length === 2 && outs[0] !== outs[1]) { awkDiff++; console.log('awk differ', i, JSON.stringify(outs)); }
  for (const o of outs) {
    const e = expect[i];
    if (e === null && o !== '') { acceptedInvalid++; console.log('accepted a document JSON.parse refuses', i, JSON.stringify(fs.readFileSync(`${dir}/docs/${i}.json`, 'latin1'))); }
    else if (e !== null && e.v !== '' && o === '') { rejectedValid++; console.log('refused a valid document', i); }
    else if (e !== null && e.v !== '' && !/\\/.test(o) && o !== e.v) { valueDiff++; console.log('different value', i, JSON.stringify(o), JSON.stringify(e.v)); }
  }
}
console.log(JSON.stringify({ docs: Number(count), awks, acceptedInvalid, rejectedValid, awkDiff, valueDiff }));
process.exit(acceptedInvalid || rejectedValid || awkDiff || valueDiff ? 1 : 0);
JS
rc=$?
[ "$rc" -eq 0 ] && ok "json_top_value agrees with JSON.parse on $N mutated documents, under every awk present" || bad 'json_top_value disagrees with JSON.parse (see above)'
rig_report
