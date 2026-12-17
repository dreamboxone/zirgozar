/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Copyright (C) 2026 Zirgozar contributors */
'use strict';

// Test private module helpers without replacing their definitions or evaluating
// extracted fragments. The original top-level module return still executes.
const hook = Symbol.for('zirgozar.test.captureCompiler');
const callback = '__zgzTestCapture';
function withCapture(source, names) {
    if (!Array.isArray(names) || !names.length || new Set(names).size !== names.length ||
        names.some(name => !/^[A-Za-z_$][A-Za-z0-9_$]*$/.test(name) || name === callback)) {
        throw new Error('Invalid LuCI helper capture names');
    }
    const positions = ['return view.extend(', 'return baseclass.extend(']
        .map(marker => source.lastIndexOf(marker)).filter(index => index >= 0);
    if (positions.length !== 1) throw new Error('Expected one LuCI module return');
    const index = positions[0];
    return source.slice(0, index) + callback + '({' + names.join(',') + '});\n' + source.slice(index);
}
function capture(source, names, dependencies) {
    if (Object.prototype.hasOwnProperty.call(dependencies, callback)) throw new Error('Reserved capture callback');
    const compile = global[hook] || withCapture;
    const body = compile(source, names);
    let result;
    new Function(...Object.keys(dependencies), callback, body)(
        ...Object.values(dependencies), value => { result = value; }
    );
    if (!result) throw new Error('LuCI module did not capture helpers');
    return result;
}
module.exports = { capture, withCapture, hook };
