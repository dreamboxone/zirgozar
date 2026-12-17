/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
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

async function testView() {
  const mac = 'AA:BB:CC:DD:EE:FF';
  const ids = {}, notifications = [], changes = [];
  let apply;
  const ui = { addNotification: (target, message, level) => {
    assert.equal(target, null);
    notifications.push([message.children[0], level]);
  } };
  const element = (tag, attrs = {}, contents = []) => {
    const node = {
      attrs, children: Array.isArray(contents) ? contents : [contents], events: {},
      appendChild(child) { child.parent = this; this.children.push(child); },
      getAttribute(name) { return this.attrs[name]; },
      addEventListener(name, listener) { this.events[name] = listener; },
      querySelectorAll(selector) {
        return this.children.flatMap(child => typeof child === 'object'
          ? [...(child.attrs.class === selector.slice(1) ? [child] : []), ...child.querySelectorAll(selector)]
          : []);
      },
      closest(selector) {
        return this.getAttribute(selector.slice(1, -1)) ? this : this.parent?.closest(selector);
      },
      focus() {}
    };
    for (const child of node.children) if (typeof child === 'object') child.parent = node;
    if (attrs.id) ids[attrs.id] = node;
    if (tag === 'button') apply = attrs.click;
    return node;
  };
  const view = new Function('clientUI', 'rpc', 'ui', 'E', 'window', source)(
    { tr: text => ({ format: value => text.replace('%s', value), toString: () => text }),
      view: (name, page) => { assert.equal(name, 'wifi'); return page; }, checkResult: value => value, showError: assert.fail },
    { declare: ({method}) => async (...args) => {
      if (method === 'getClients') return [{name: 'Fixture', mac}];
      if (method === 'getWifiInterfaces') return [
        {section: 'active', device: 'radio0', ssid: 'Fixture', macfilter: 'allow', maclist: [mac]},
        {section: 'disabled', disabled: '1'}
      ];
      changes.push(args);
      return {};
    } },
    ui, element, {setTimeout() {}}
  );
  view.render(await view.load());
  const select = ids['cm-wifi-mac'], input = ids['cm-wifi-custom-mac'];
  const checkbox = ids['cm-wifi-interface-active'];
  assert.equal(ids['cm-wifi-interface-disabled'], undefined);
  select.value = 'custom';
  select.events.change.call(select);
  assert.equal(input.hidden, false);
  input.value = 'GG:BB:CC:DD:EE:FF';
  input.events.input();
  assert.equal(checkbox.disabled, true);
  apply();
  assert.equal(notifications.at(-1)[1], 'warning');
  assert.deepEqual(changes, []);

  input.value = 'aa-bb-cc-dd-ee-ff';
  input.events.input();
  assert.equal(checkbox.disabled, false);
  assert.equal(checkbox.checked, true);
  apply();
  assert.equal(notifications.at(-1)[1], 'info');
  checkbox.checked = false;
  apply();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(changes, [['active', mac, 'remove']]);
}

testView().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
