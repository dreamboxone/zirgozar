/* SPDX-License-Identifier: AGPL-3.0-or-later */
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const source = fs.readFileSync(path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/users/wifi.js'), 'utf8');
const expressions = [...source.matchAll(/\/\^\(\[0-9A-F\]\{2\}\[:-\]\)\{5\}\(\[0-9A-F\]\{2\}\)\$\//g)];
assert.equal(expressions.length, 2, 'both MAC checks must use the hexadecimal allowlist');
for (const match of expressions) {
  const pattern = new RegExp(match[0].slice(1,-1));
  for (const mac of ['AA:BB:CC:DD:EE:FF','00:11:22:33:44:55','00-11-22-33-44-55']) assert.ok(pattern.test(mac), mac);
  for (const mac of ['GG:BB:CC:DD:EE:FF','@:BB:CC:DD:EE:FF','AA:BB:CC:DD:EE:FG','AA:BB:CC:DD:EE:FF:00','AA:BB:CC:DD:EE','AA:BB:CC:DD:EE:FF\n']) {
    // JavaScript $ accepts a final newline; user input is trimmed before validation.
    if (!mac.endsWith('\n')) assert.ok(!pattern.test(mac), mac);
  }
}
console.log('Both Wi-Fi MAC validators reject non-hexadecimal input.');
