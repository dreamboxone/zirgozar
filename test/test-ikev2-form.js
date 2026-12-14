/* SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 */
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = '../package/luci-app-zirgozar/root/www/luci-static/resources/';
const source = fs.readFileSync(path.join(__dirname, root, 'view/zirgozar/node.js'), 'utf8');
const api = new Function('rpc', 'i18n', source.slice(0, source.indexOf('\nreturn view.extend(')) + '\nreturn { parseLink, buildLink };')(
	{ declare: () => () => Promise.resolve({}) }, { tr: s => s });
const upload = fs.readFileSync(path.join(__dirname, root, 'zirgozar/nodelink.js'), 'utf8');
const certificatePEM = new Function(upload.slice(upload.indexOf('function certificatePEM('), upload.indexOf('\nfunction withBrowse(')) + '\nreturn certificatePEM;')();
const der = Uint8Array.from([0x30, 3, 2, 1, 0]);
const pem = certificatePEM(der.buffer);
assert.deepEqual(Buffer.from(pem.split('\n')[1], 'base64'), Buffer.from(der));
assert.equal(certificatePEM(new TextEncoder().encode(pem).buffer), pem);
assert.throws(() => certificatePEM(new TextEncoder().encode('invalid file').buffer));
const form = { proto: 'ikev2', rest: {}, address: 'vpn.example.com', user: 'test', password: 'test-pass', ikev2_auth: 'eap', ikev2_ca: pem };
let parsed = api.parseLink(api.buildLink(form, 'test'));
assert.equal(parsed.ikev2_auth, 'eap');
assert.equal(parsed.ikev2_ca.trim(), pem);
form.ikev2_auth = 'psk'; form.ikev2_psk = 'shared-test-key';
parsed = api.parseLink(api.buildLink(form, 'test'));
assert.equal(parsed.ikev2_auth, 'psk');
assert.equal(parsed.ikev2_psk, form.ikev2_psk);
assert.equal(parsed.ikev2_ca, '');
form.ikev2_auth = 'file'; form.ikev2_credential_ref = 'office-1'; form.ikev2_id = 'vpn.example.com';
const fileLink = api.buildLink(form, 'test');
assert.ok(fileLink.includes('credential_ref=office-1'));
assert.ok(!fileLink.includes('test-pass') && !fileLink.includes('shared-test-key'));
parsed = api.parseLink(fileLink);
assert.equal(parsed.ikev2_auth, 'file');
assert.equal(parsed.ikev2_credential_ref, 'office-1');
assert.equal(parsed.password, '');
assert.equal(parsed.ikev2_id, 'vpn.example.com');
assert.equal(parsed.ikev2_ca.trim(), pem);
form.ikev2_auth = 'file_psk'; form.ikev2_local_id = 'router.example.com';
const pskFileLink = api.buildLink(form, 'test');
assert.ok(pskFileLink.includes('credential_kind=psk'));
assert.ok(!pskFileLink.includes('test-pass') && !pskFileLink.includes('shared-test-key'));
parsed = api.parseLink(pskFileLink);
assert.equal(parsed.ikev2_auth, 'file_psk');
assert.equal(parsed.ikev2_credential_ref, 'office-1');
assert.equal(parsed.ikev2_local_id, 'router.example.com');
assert.equal(parsed.ikev2_psk, '');
console.log('IKEv2 certificate import and EAP/PSK/local file form roundtrips passed');
