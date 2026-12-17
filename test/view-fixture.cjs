/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const root = path.join(__dirname, '../package/luci-app-zirgozar/root/www/luci-static/resources');
function read(name) { return fs.readFileSync(path.join(root, name), 'utf8'); }
function descendants(node) {
    return node.children.flatMap(child => child && typeof child === 'object'
        ? [child, ...descendants(child)] : []);
}
function matches(node, selector) {
    if (selector.startsWith('.')) return (node.attrs.class || '').split(' ').includes(selector.slice(1));
    if (selector === 'tr[data-mac]') return node.tag === 'tr' && 'data-mac' in node.attrs;
    if (selector === 'a') return node.tag === 'a';
    throw new Error('Unsupported test selector: ' + selector);
}
function element(tag, attrs = {}, contents = []) {
    const node = {
        tag, attrs, children: [], style: {}, events: {}, value: attrs.value || '', scrollTop: 0,
        appendChild(child) { this.children.push(child); },
        removeChild(child) { this.children.splice(this.children.indexOf(child), 1); },
        get firstChild() { return this.children[0]; },
        getAttribute(name) { return this.attrs[name]; },
        setAttribute(name, value) { this.attrs[name] = value; },
        addEventListener(name, fn) { this.events[name] = fn; },
        querySelectorAll(selector) { return descendants(this).filter(child => matches(child, selector)); },
        querySelector(selector) { return this.querySelectorAll(selector)[0]; }
    };
    node.children = Array.isArray(contents) ? contents : [contents];
    return node;
}
function text(node) {
    if (node == null) return '';
    if (typeof node !== 'object') return String(node);
    return node.children.map(text).join('');
}
function find(node, predicate) {
    const found = [node, ...descendants(node)].find(predicate);
    if (!found) throw new Error('Expected element not found');
    return found;
}
function tr(value) {
    return value.includes('%s') ? { format: (...args) => value.replace(/%s/g, () => String(args.shift())) } : value;
}
const settle = () => new Promise(resolve => setImmediate(resolve));
module.exports = { read, descendants, element, text, find, tr, settle };
