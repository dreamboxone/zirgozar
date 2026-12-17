/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
 *
 * The Node List: which nodes are used and how they are measured, the
 * nodes added by hand, and every node the router has, with what the last
 * measurement made of each. The subscriptions are on Node Subscribe.
 */

'use strict';
'require view';
'require form';
'require rpc';
'require poll';
'require ui';
'require uci';
'require zirgozar.i18n as i18n';
'require zirgozar.ui as pui';
'require zirgozar.nodelink as nodelink';

/* Our own strings, in the language the setting names. The global _()
   is shadowed for this file only: LuCI translates through .lmo
   catalogues built by a tool this package's build does not have. */
var _ = i18n.tr;

/* Shared with the Node Config page, which adds nodes the same way. */
var nameFromLink = nodelink.nameFromLink;
var withBrowse = nodelink.withBrowse;


var callProbeLimits = rpc.declare({ object: 'luci.zirgozar', method: 'probelimits', expect: { '': {} } });
var callNodes  = rpc.declare({ object: 'luci.zirgozar', method: 'nodes', expect: { '': {} } });
var callTests  = rpc.declare({ object: 'luci.zirgozar', method: 'tests', expect: { '': {} } });
var callInuse  = rpc.declare({ object: 'luci.zirgozar', method: 'inuse', expect: { '': {} } });
var callAction = rpc.declare({ object: 'luci.zirgozar', method: 'action',
                               params: [ 'name', 'arg' ], expect: { '': {} } });


/* Approval is bound to the exact backend payload, never the display name. */
function legacyConsent(kind, ref) {
	return callAction('legacy_status', kind + '|' + ref).then(function(r) {
		if (!r || r.error) throw new Error(_(r && r.error || 'Could not check the configuration.'));
		if (r.allowed) return true;
		if (r.policy === 'strict') {
			ui.showModal(_('Security warning'), [
				E('p', {}, _(r.reason)),
				E('p', {}, _('Strict policy does not allow compatibility approvals. Change the cryptography policy in Basic Settings to use this configuration.')),
				E('div', { 'class': 'right' }, [ E('button', { 'class': 'btn', 'click': function() { ui.hideModal(); } }, _('Close')) ])
			]);
			return false;
		}
		return new Promise(function(resolve, reject) {
			var remember = E('input', { type: 'checkbox' });
			ui.showModal(_('Security warning'), [
				E('p', {}, _(r.reason)),
				E('p', {}, _('Using this configuration may expose your traffic or credentials. Prefer a modern secure configuration.')),
				E('label', {}, [ remember, ' ', _('Do not show again for this exact configuration') ]),
				E('p', {}, _('Without remembering, approval lasts until the router reboots. Changes to the configuration require a new approval.')),
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'btn', 'click': function() { ui.hideModal(); resolve(false); } }, _('Cancel')),
					E('button', { 'class': 'btn cbi-button-negative', 'click': function(ev) {
						ev.currentTarget.disabled = true;
						callAction('legacy_approve', kind + '|' + ref + '|' + r.digest + '|' + (remember.checked ? '1' : '0')).then(function(a) {
							if (!a || a.error || !a.allowed) throw new Error(_(a && a.error || 'Could not save settings.'));
							ui.hideModal(); resolve(true);
						}).catch(function(err) { ui.hideModal(); reject(err); });
					} }, _('Accept risk and continue'))
				])
			]);
		});
	});
}
function legacyApprovalButton(kind, ref) {
	return E('button', { 'class': 'btn cbi-button cbi-button-neutral', 'type': 'button',
		'click': function(ev) {
			var b = ev.currentTarget;
			b.disabled = true;
			return legacyConsent(kind, ref).then(function(allowed) {
				if (allowed) pui.note(b, _('No further legacy approval required.'), 'ok');
			}).catch(function(err) { pui.note(b, err.message || _('Could not save settings.'), 'error'); })
				.finally(function() { b.disabled = false; });
		} }, _('Security approval'));
}

function pill(text, colour) {
	return E('span', {
		'style': 'background:' + colour + ';color:#fff;border-radius:9px;padding:1px 8px;' +
		         'font-size:11px;font-weight:600;white-space:nowrap'
	}, text);
}

/* ------------------------------------------------------------- three tests

   Three columns, and they are three because they
   answer three different questions.

   Ping is ICMP and nothing more: it says how far away the address is, and
   nothing at all about the server. One behind a CDN answers at the edge
   whatever state the server is in, and plenty of working servers drop ICMP
   entirely, which shows here as no answer.

   TCPing is a handshake to the port the tunnel will actually use. It proves
   something is listening and how long the round trip takes.

   URL Test is a whole HTTP request carried by the node. It is the only one of
   the three that proves the node works, and the slowest, which is why it is
   not what the first pass uses on a hundred nodes.

   Each cell says "Test" until it is pressed. The measurement happens on the
   router and takes seconds, so pressing one only asks for it; the answer
   arrives with the next poll. */
var TESTS = [ 'ping', 'tcp', 'url' ];
var results = {};
var aetherStages = {};
var cancellingTests = {};
var aetherStageLabels = {
	preparing: 'Preparing Aether test',
	active: 'Testing through the active Aether tunnel',
	starting: 'Waiting for the Aether tunnel',
	request: 'Aether tunnel ready. Testing the URL',
	startup_failed: 'Aether tunnel did not become ready',
	request_failed: 'Aether test URL did not respond',
	tls_failed: 'Aether certificate pin verification failed during the test.',
	registration_failed: 'Aether account registration did not complete.',
	carrier_failed: 'The Aether entry carrier did not become ready.',
	country_failed: 'Aether endpoints were found, but the requested exit country was not accepted.',
	cancelled: 'Aether test cancelled'
};

function aetherTestStage(key) {
	var stage = aetherStages[key];
	var label = aetherStageLabels[stage];
	return { running: /^(preparing|active|starting|request)$/.test(stage), label: label && _(label) };
}

/* Tests asked for and not answered yet, by cell: what the cell said when it
   was pressed, and when. The list of every node is drawn again every few
   seconds, and without this a pressed cell went back to its old value at the
   next drawing - before the router had answered - and looked as if pressing
   it had done nothing. Answered means a value other than the one it had and
   other than "running"; a minute is long enough to stop waiting. */
var pending = {};

function isPending(key) {
	var p = pending[key];
	if (!p) return false;
	var v = results[key];
	if (v == -1) p.ran = true;
	/* Seen running and now finished counts too: a second test can come back
	   with the very number the first one did. */
	if ((v !== p.prev && v != -1) || (p.ran && v != -1) || Date.now() - p.at > 60000) {
		delete pending[key];
		return false;
	}
	return true;
}

function testTitle(kind) {
	return kind == 'ping' ? _('Ping') : kind == 'tcp' ? _('TCPing') : _('URL Test');
}

function testHint(kind) {
	return kind == 'ping' ? _('ICMP round trip to the address. Says nothing about the server behind it, which may not answer pings at all.')
	     : kind == 'tcp'  ? _('A handshake to the port the tunnel will use. For L2TP, PPTP and SSTP, a TCP connection through the tunnel to the test URL.')
	     :                  _('One whole request carried by this node. The only one that proves it works.');
}

/* undefined never asked, -1 asked for and still running, -2 cannot be asked
   of this node, 0 no answer, anything else milliseconds. */
function testText(v) {
	if (v === undefined) return _('Test');
	if (v == -1) return '…';
	if (v == -2) return '—';
	if (v == 0)  return '✕';
	return pui.ms(v);
}

function testColour(v) {
	if (v === undefined || v == -1) return '';
	if (v == -2) return 'opacity:.5';
	if (v == 0)  return 'color:#ef4444';
	return 'color:#10b981;font-weight:600';
}

function testCell(sid, kind) {
	var key = sid + '.' + kind;
	var out = E('span', {
		'class': 'pwp-test-value',
		'data-key': key,
		'title': testHint(kind),
		'style': 'cursor:pointer;user-select:none;white-space:nowrap;' + testColour(results[key]),
		'click': function(ev) {
			ev.preventDefault();
			ev.stopPropagation();
			if (aetherTestStage(key).running) return;
			pending[key] = { prev: results[key], at: Date.now() };
			out.textContent = '…';
			out.setAttribute('style', 'cursor:pointer;user-select:none;white-space:nowrap');
			callAction('node_test', kind + ':' + sid).catch(function() {});
		}
	}, testText(results[key]));
	return out;
}

function testControl(cell, sid, kind) {
	if (kind != 'url') return cell;
	var key = sid + '.url';
	var cancel = E('button', {
		'type': 'button', 'class': 'mk-btn danger mk-small zgz-cancel-aether-test',
		'click': function() {
			cancellingTests[key] = true;
			cancel.disabled = true;
			return callAction('aether_cancel_test', sid).then(function(r) {
				if (r && r.error) throw new Error(_(r.error));
				cell.textContent = _('Cancelling Aether test');
			}).catch(function(err) {
				delete cancellingTests[key];
				cancel.disabled = false;
				pui.note(cancel, String(err), 'error');
			});
		}
	}, _('Cancel'));
	cell.setAttribute('aria-live', 'polite');
	var wrapper = E('span', {}, [cell, ' ', cancel]);
	updateAetherTestCell(cell, key, cancel, isPending(key));
	return wrapper;
}

function updateAetherTestCell(cell, key, cancel, waiting) {
	var stage = aetherTestStage(key);
	if (cancel) {
		cancel.style.display = stage.running ? '' : 'none';
		cancel.disabled = !!cancellingTests[key] || !stage.running;
	}
	if (!stage.running) delete cancellingTests[key];
	if (!stage.label || (!stage.running && (waiting || results[key] > 0 || results[key] == -1))) return false;
	cell.textContent = cancellingTests[key] ? _('Cancelling Aether test') : stage.label;
	cell.setAttribute('style', 'cursor:' + (stage.running ? 'default' : 'pointer') + ';user-select:none');
	return true;
}

function renderTests(d) {
	results = (d && d.tests) || {};
	aetherStages = (d && d.aetherStages) || {};
	var cells = document.querySelectorAll('.pwp-test-value');
	for (var i = 0; i < cells.length; i++) {
		var k = cells[i].getAttribute('data-key');
		var waiting = isPending(k);
		var cancel = cells[i].parentNode.querySelector('.zgz-cancel-aether-test');
		if (updateAetherTestCell(cells[i], k, cancel, waiting)) continue;
		/* A cell showing "…" for a test the router has not written anything
		   about yet is a request in flight, not a stale value: leave it. */
		if (!(k in results) && cells[i].textContent == '…') continue;
		if (waiting) { cells[i].textContent = '…'; continue; }
		/* On the list of every node, a cell nobody has pressed shows what the
		   last measurement found rather than "Test". */
		var v = (k in results) ? results[k] : (cells[i].getAttribute('data-measured') > 0 ? +cells[i].getAttribute('data-measured') : undefined);
		cells[i].textContent = testText(v);
		cells[i].setAttribute('style',
			'cursor:pointer;user-select:none;white-space:nowrap;' + testColour(v));
	}
}

/* ---------------------------------------------- The buttons

   The buttons above and beside the list of nodes. Each is one step
   on the router, which then has the list the page shows - so the page is
   read again afterwards's is. */
function nodeAct(b, name, arg, reload, ok) {
	return callAction(name, arg).then(function(r) {
		if (r && r.error) {
			pui.note(b, _(r.error), 'error');
			return;
		}
		if (ok) pui.note(b, ok, 'ok');
		if (reload) window.setTimeout(function() { location.reload(); }, 500);
	});
}

function selected() {
	return Array.prototype.slice.call(document.querySelectorAll('.pwp-sel:checked'))
		.filter(function(c) { return !c.closest('[hidden]'); })
		.map(function(c) { return c.getAttribute('data-sid'); });
}

/* What kind of node a link is, from the link itself. */
function linkType(link) {
	var l = String(link || '').trim();
	if (/^(vpn|amnezia):\/\//.test(l)) return 'amneziawg';
	var m = l.match(/^([a-z][a-z0-9+.-]*):\/\//i);
	if (m) {
		var t = m[1].toLowerCase();
		return { ss: 'shadowsocks', hy2: 'hysteria2', socks5: 'socks', wg: 'wireguard', 'naive+https': 'naive', 'naive+quic': 'naive' }[t] || t;
	}
	if (/^\s*\[(interface|peer)\]/i.test(l))
		return /^\s*(jc|jmin|jmax|s[1-4]|h[1-4]|i[1-5])\s*=/im.test(l) ? 'amneziawg' : 'wireguard';
	return /^\s*(client\s*$|remote\s+\S+|<ca>)/im.test(l) ? 'openvpn' : '-';
}

/* Where a node added by hand connects to, as "host:port", for the
   "Show server address and port". Read from the link here, in the browser:
   the table is drawn from the configuration file, not from the parsed list. */
function b64text(b) {
	try {
		b = String(b).replace(/-/g, '+').replace(/_/g, '/').replace(/\s+/g, '');
		while (b.length % 4) b += '=';
		var raw = atob(b), bytes = new Uint8Array(raw.length);
		for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
		return new TextDecoder('utf-8').decode(bytes);
	} catch (e) {
		return '';
	}
}

function linkAddress(link) {
	var l = String(link || '').trim(), m;
	if (/^\s*\[(interface|peer)\]/i.test(l)) {
		m = l.match(/^\s*endpoint\s*=\s*(\S+)/im);
		return m ? m[1] : '';
	}
	if (/^\s*(client\s*$|remote\s+\S+|<ca>)/im.test(l)) {
		m = l.match(/^\s*remote\s+(\S+)(?:\s+(\d+))?/im);
		if (!m) return '';
		var pm = l.match(/^\s*port\s+(\d+)/im);
		return m[1] + ':' + (m[2] || (pm && pm[1]) || '1194');
	}
	l = l.split(/\s+/)[0];
	if (/^vmess:\/\//i.test(l)) {
		try {
			var o = JSON.parse(b64text(l.replace(/^vmess:\/\//i, '').replace(/[#?].*$/, '')));
			return o.add ? o.add + ':' + o.port : '';
		} catch (e) {
			return '';
		}
	}
	m = l.match(/^[a-z][a-z0-9+.-]*:\/\/([^#?\/]*)/i);
	if (!m) return '';
	var body = m[1];
	/* An old shadowsocks link is the whole of method:password@host:port in
	   base64. */
	if (body.indexOf('@') < 0 && /^ss:\/\//i.test(l)) body = b64text(body);
	body = body.slice(body.lastIndexOf('@') + 1);
	return /:\d+$/.test(body) ? body : '';
}

function groups() {
	var g = {};
	uci.sections('zirgozar', 'node').forEach(function(n) {
		if (n.group) g[n.group] = true;
	});
	return Object.keys(g).sort();
}

function addViaLinks() {
	var box = E('textarea', {
		'rows': 8, 'wrap': 'off',
		'style': 'width:100%;direction:ltr;text-align:left;font-family:monospace',
		'placeholder': 'vless://…\nvmess://…\naether://…\nl2tp://user:password@server:1701?ipsec=0\nl2tp://user:password@server:1701?ipsec=1&psk=key\npptp://user:password@server:1723\nsstp://user:password@server:443\nikev2://user:password@server:500'
	});
	/* Where what the new configs need is said, with its install buttons; and
	   once something was added, closing shows it in the list. */
	var needsBox = E('div', {});
	var captchaBox = E('div', {}), captchaInput = null, captchaLink = '';
	var added = false;
	ui.showModal(_('Import share links'), [
		E('p', {}, _('Enter share links, one per line. Subscription links are not supported!')),
		box,
		needsBox,
		captchaBox,
		E('div', { 'class': 'right' }, [
			E('button', { 'class': 'btn cbi-button cbi-button-neutral', 'click': function() {
				ui.hideModal();
				if (added) location.reload();
			} }, _('Close window')),
			' ',
			E('button', {
				'class': 'btn cbi-button cbi-button-positive',
				'click': ui.createHandlerFn(null, function(ev) {
					var b = ev.currentTarget;
					if (!/:\/\//.test(box.value)) {
						pui.note(b, _('Please enter the correct link.'), 'error');
						return;
					}
					var solving = captchaInput && captchaLink === box.value;
					if (solving && !captchaInput.value.trim()) {
						pui.note(b, _('Enter the Amnezia verification code shown below.'), 'error');
						return;
					}
					return callAction(solving ? 'amnezia_captcha' : 'add_links', solving ? JSON.stringify({link:box.value, solution:captchaInput.value.trim()}) : box.value).then(function(r) {
						while (captchaBox.firstChild) captchaBox.removeChild(captchaBox.firstChild);
						captchaInput = null;
						if (r && r.amnezia_captcha) {
							try {
								var challenge = JSON.parse(r.amnezia_captcha), image = String(challenge.image || '');
								if (/^[A-Za-z0-9+/=\r\n]+$/.test(image)) image = 'data:image/png;base64,' + image.replace(/[\r\n]/g, '');
								if (image.length < 524288 && /^data:image\/(png|jpeg|jpg);base64,[A-Za-z0-9+/=]+$/.test(image)) {
									captchaBox.appendChild(E('img', {src:image, alt:_('Amnezia verification code'), style:'display:block;max-width:100%;margin:8px 0'}));
									captchaInput = E('input', {type:'text', autocomplete:'off', maxlength:32, placeholder:_('Verification code'), style:'direction:ltr'});
									captchaBox.appendChild(captchaInput);
									captchaLink = box.value;
								}
							} catch (error) {}
						}
						if (r && r.import_error) {
							added = added || !!r.added;
							pui.note(b, _(r.import_error), 'error');
							return;
						}
						if (r && !r.added && r.skipped) {
							pui.note(b, _('They are already in the list.'), 'warn');
							return;
						}
						if (!r || !r.added) {
							pui.note(b, _('None of those could be read as a node.'), 'error');
							return;
						}
						added = true;
						/* A core or a router package the new configs need and
						   this router lacks is said now, while the reader is
						   here, with the button that installs it - not when the
						   tunnel fails. The window stays until it is closed. */
						var cores = pui.listOf(r.needs), pkgs = pui.listOf(r.packages);
						if (cores.length || pkgs.length) {
							while (needsBox.firstChild) needsBox.removeChild(needsBox.firstChild);
							needsBox.appendChild(pui.installNotice(pui.needsText(cores, pkgs), cores, pkgs));
							return;
						}
						if (r.skipped) {
							pui.note(b, _('%d added; %d were already in the list.').format(r.added, r.skipped), 'ok');
							window.setTimeout(function() { ui.hideModal(); location.reload(); }, 2000);
							return;
						}
						ui.hideModal();
						location.reload();
					});
				})
			}, _('Add'))
		])
	]);
}

/* -------------------------------------------------------------- WARP

   A WARP node has no server of its own to paste a link for: warp-plus makes
   the account and finds the address. So it is made here from a few choices,
   as the warp:// link the rest of the program reads, and its own page has
   everything else. */
function reassign(b) {
	var ids = selected();
	if (!ids.length) {
		pui.note(b, _('No node is selected.'), 'warn');
		return;
	}
	var input = E('input', { 'type': 'text', 'list': 'pwp-groups', 'style': 'width:100%',
	                         'placeholder': _('default') });
	ui.showModal(_('Reassign Group'), [
		E('p', {}, _('The group for the %d nodes selected. Empty is the default group.').format(ids.length)),
		input,
		E('datalist', { 'id': 'pwp-groups' }, groups().map(function(g) { return E('option', { 'value': g }); })),
		E('div', { 'class': 'right' }, [
			E('button', { 'class': 'btn cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Close window')),
			' ',
			E('button', {
				'class': 'btn cbi-button cbi-button-positive',
				'click': ui.createHandlerFn(null, function(ev) {
					var g = input.value.trim();
					/* Letters of any script, Persian among them, with the
					   half-space Persian writes inside words. */
					if (/[^\p{L}\p{M}\p{N}\u200c_ .-]/u.test(g)) {
						pui.note(ev.currentTarget, _('Letters, digits, space, dot, dash and underscore only.'), 'error');
						return;
					}
					return callAction('group_nodes', g + ';' + ids.join(' ')).then(function() {
						ui.hideModal();
						location.reload();
					});
				})
			}, _('Save'))
		])
	]);
}

function toolbar() {
	var all = false;
	return E('div', { 'class': 'mk-row', 'style': 'gap:8px;flex-wrap:wrap;margin:0 0 12px' }, [
		/* The Add: the whole Node Config page, empty. Nothing is
		   written until it is saved there, so leaving it adds nothing. */
		pui.btn(_('Add'), 'success mk-small', function() {
			pui.navigate(L.url('admin', 'services', 'zirgozar', 'node') + '?new=1');
		}, 'plus'),
		pui.btn(_('Import share links'), 'primary mk-small', addViaLinks, 'link'),
		/* A WireGuard .conf, an OpenVPN .ovpn, an Xray .json or a Clash
		   .yaml, on the Node Config page as one node. */
		pui.btn(_('Add file'), 'primary mk-small', function() {
			pui.navigate(L.url('admin', 'services', 'zirgozar', 'node') + '?new=file');
		}, 'file-plus'),
		pui.btn(_('Select all'), 'soft-blue mk-small', function(ev) {
			all = !all;
			document.querySelectorAll('.pwp-sel').forEach(function(c) { if (!c.closest('[hidden]')) c.checked = all; });
			ev.currentTarget.querySelector('span:last-child').textContent = all ? _('DeSelect all') : _('Select all');
		}, 'check'),
		pui.btn(_('Delete select nodes'), 'danger mk-small', function(ev) {
			var b = ev.currentTarget, ids = selected();
			if (!ids.length) {
				pui.note(b, _('No node is selected.'), 'warn');
				return;
			}
			if (!window.confirm(_('Are you sure to delete select nodes?')))
				return;
			/* Not the node the tunnel is carrying traffic through - the same
			   care as the Delete beside each row. */
			return callInuse().catch(function() { return {}; }).then(function(d) {
				var keep = (d && d.active && d.section) ? d.section : '';
				var go = ids.filter(function(id) { return id != keep; });
				if (!go.length) {
					pui.note(b, _('This is the node the tunnel is using at the moment. Press Disconnect, or Choose fastest, before deleting it.'), 'warn');
					return;
				}
				return nodeAct(b, 'delete_nodes', go.join(' '), true);
			});
		}, 'trash'),
		pui.btn(_('Reassign Group'), 'soft-blue mk-small', function(ev) { reassign(ev.currentTarget); }, 'layers'),
		pui.btn(_('Clear all nodes'), 'danger mk-small', function(ev) {
			if (!window.confirm(_('Are you sure to clear all nodes?')))
				return;
			return nodeAct(ev.currentTarget, 'clear_nodes', '', true);
		}, 'trash')
	]);
}

/* A name of its own for a new section.
   A section without one is known by its place in the file, and loses that
   name - and every setting naming it - as soon as one ahead of it is added,
   moved or deleted. */
function sectionName(prefix) {
	var n;
	do {
		n = prefix + Math.floor(Math.random() * 0xffffff).toString(16).padStart(6, '0');
	} while (uci.get('zirgozar', n));
	return n;
}

/* The "Show server address and port". Every address is drawn, and
   shown or hidden with the switch, so that ticking it shows them at once
   rather than after Save. Shown, it is still blurred until the pointer is
   on it, as on the status card. */
var showInfo = false;

function address(text) {
	return E('div', { 'class': 'pwp-addr', 'style': showInfo ? '' : 'display:none' }, [
		E('span', {
			'class': 'pwp-ip', 'tabindex': '0',
			'style': 'font-size:11px;opacity:.55;direction:ltr;unicode-bidi:isolate;white-space:nowrap'
		}, '%h'.format(text))
	]);
}

function showAddresses(on) {
	showInfo = !!on;
	document.querySelectorAll('.pwp-addr').forEach(function(el) { el.style.display = showInfo ? '' : 'none'; });
}

/* A test cell on the list of every node: pressed, it measures that node now,
   as the cells of the nodes added by hand do; until then it shows what the
   last measurement found, or "Test" when nothing has measured it yet. */
function listTestCell(tag, kind, measured) {
	var c = testCell(tag, kind), key = tag + '.' + kind;
	if (isPending(key)) {
		c.textContent = '…';
		c.setAttribute('style', 'cursor:pointer;user-select:none;white-space:nowrap');
		return testControl(c, tag, kind);
	}
	if (!(key in results) && measured > 0) {
		c.setAttribute('data-measured', measured);
		c.textContent = testText(measured);
		c.setAttribute('style', 'cursor:pointer;user-select:none;white-space:nowrap;' + testColour(measured));
	}
	return testControl(c, tag, kind);
}

var nodeSnapshot = {}, selectedSource = '', sourceTabsSignature = '';

function nodeSourceGroups(d) {
	var nodes = (d && d.nodes) || [], groups = (d && d.groups) || [];
	if (!groups.length) return [{ id: 'all', name: _('All configs'), count: nodes.length }];
	var list = groups.filter(function(g) {
		return g.id != 'manual' || nodes.some(function(n) { return (n.sources || []).indexOf('manual') >= 0; }) || (groups.length == 1 && !nodes.length);
	}).map(function(g) {
		return { id: g.id, name: g.name || (g.id == 'manual' ? _('Manual configs') : _('All configs')),
			count: nodes.filter(function(n) { return (n.sources || []).indexOf(g.id) >= 0; }).length };
	});
	var missing = nodes.filter(function(n) { return !(n.sources || []).length; }).length;
	if (missing) list.push({ id: 'other', name: _('Other configs'), count: missing });
	list.unshift({ id: 'all', name: _('All configs'), count: nodes.length });
	return list;
}

function sourceForNode(n) {
	if (selectedSource != 'all' && selectedSource != 'other') return selectedSource;
	return (n.sources || [])[0] || 'manual';
}

function nodeRecordForm(record) {
	var r = record.split('\t'), config = JSON.parse(r.slice(5).join('\t')), readers = [];
	var labels = { name:'Node Remarks', protocol:'Type', host:'Server address', address:'Address', server:'Server address', port:'Port', server_port:'Port',
		password:'Password', username:'Username', user:'Username', pass:'Password', id:'UUID', security:'Security', network:'Transport', path:'Path',
		serverName:'SNI', server_name:'SNI', fingerprint:'Fingerprint', publicKey:'Public Key', privateKey:'Private Key', settings:'Settings', streamSettings:'Transport',
		tlsSettings:'Security', realitySettings:'Security', flow:'Flow', enabled:'Enabled' };
	var optional = { streamSettings:{tlsSettings:{},realitySettings:{},wsSettings:{},grpcSettings:{},httpupgradeSettings:{}}, tlsSettings:{serverName:'',fingerprint:'',allowInsecure:false,alpn:[]}, realitySettings:{serverName:'',fingerprint:'',publicKey:'',shortId:'',spiderX:''},
		wsSettings:{path:'',headers:{Host:''}}, grpcSettings:{serviceName:'',multiMode:false}, httpupgradeSettings:{host:'',path:''} };
	function fields(object, extras) {
		var rows = [], keys = Object.keys(object);
		Object.keys(extras || {}).forEach(function(k) { if (keys.indexOf(k)<0) keys.push(k); });
		keys.forEach(function(key) {
			var present = Object.prototype.hasOwnProperty.call(object,key), value = present ? object[key] : extras[key];
			var label = _(labels[key] || key);
			if (value && typeof value == 'object' && !Array.isArray(value)) {
				var copy = JSON.parse(JSON.stringify(value)), before = JSON.stringify(copy);
				rows.push(E('fieldset', { 'style':'border:1px solid var(--line,#dde3ed);border-radius:12px;padding:12px;margin:10px 0' }, [E('legend', {}, label), fields(copy, optional[key])]));
				readers.push(function() { if (present || JSON.stringify(copy)!=before) object[key]=copy; });
				return;
			}
			if (Array.isArray(value) && value.some(function(x) { return x && typeof x == 'object'; })) {
				rows.push(E('fieldset', {}, [E('legend', {}, label)].concat(value.map(function(item,index) { return E('div', {}, [E('strong', {}, String(index+1)), fields(item)]); }))));
				return;
			}
			var array = Array.isArray(value), boolean = typeof value == 'boolean', number = typeof value == 'number';
			var initial = array ? value.join('\n') : value == null ? '' : String(value);
			var input = E(array || initial.indexOf('\n')>=0 ? 'textarea' : 'input', {
				'type':boolean ? 'checkbox' : number ? 'number' : /password|secret|privateKey|psk/i.test(key) ? 'password' : 'text',
				'class':'cbi-input-text', 'style':'width:100%;direction:ltr;text-align:left', 'rows':array ? 3 : 5
			});
			if (boolean) input.checked=value; else input.value=initial;
			rows.push(E('div', { 'class':'cbi-value' }, [E('label', { 'class':'cbi-value-title' }, label), E('div', { 'class':'cbi-value-field' }, input)]));
			readers.push(function() {
				var current=boolean ? input.checked : input.value;
				if (current === (boolean ? value : initial)) return;
				if (number && (!isFinite(+current) || current==='')) throw new Error(_('Some fields are not filled in correctly.'));
				object[key]=boolean ? !!current : number ? +current : array ? current.split(/\r?\n/).filter(function(x) {return x!=='';}).map(function(x) {return typeof value[0]=='number' ? +x : x;}) : current;
			});
		});
		return E('div', {}, rows);
	}
	var metadata = { name:r[1], protocol:r[2], host:r[3], port:+r[4] };
	var element=E('div', { 'class':'zgz-node-editor' }, [fields(metadata), fields(config)]);
	return { element:element, read:function() {
		readers.forEach(function(read) { read(); });
		var settings=config.settings || {}, endpoint=(settings.vnext || settings.servers || [])[0] ||
			(settings.address != null ? settings : null);
		if (metadata.host != r[3] || metadata.port != +r[4]) {
			if (endpoint) {endpoint.address=metadata.host;endpoint.port=metadata.port;}
			if (config.server!=null) {config.server=metadata.host; if(config.server_port!=null) config.server_port=metadata.port; else config.port=metadata.port;}
			if (settings.peers && settings.peers[0] && settings.peers[0].endpoint) settings.peers[0].endpoint=(metadata.host.indexOf(':')>=0 ? '['+metadata.host+']' : metadata.host)+':'+metadata.port;
		} else {
			if (endpoint) {metadata.host=endpoint.address;metadata.port=endpoint.port;}
			if (config.server!=null) {metadata.host=config.server;metadata.port=config.server_port || config.port || metadata.port;}
			if (settings.peers && settings.peers[0] && settings.peers[0].endpoint) {
				var peerAddress=settings.peers[0].endpoint.match(/^\[?(.+?)\]?:(\d+)$/);
				if (peerAddress) {metadata.host=peerAddress[1];metadata.port=+peerAddress[2];}
			}
		}
		metadata.config=config;return metadata;
	} };
}

function editListNode(n) {
	var source = sourceForNode(n);
	return callAction('get_list_node', n.tag).then(function(r) {
		if (!r || r.error || !r.record) return;
		if (source == 'manual' && r.sid) {
			pui.navigate(L.url('admin', 'services', 'zirgozar', 'node') + '?sid=' + encodeURIComponent(r.sid));
			return;
		}
		var editor = nodeRecordForm(r.record);
		var note = E('div');
		ui.showModal(_('Node Config'), [editor.element, note, E('div', { 'class': 'right' }, [
			E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close window')),
			E('button', { 'class': 'btn cbi-button-positive', 'click': function(ev) {
				var value;
				try { value = editor.read(); } catch (e) { pui.note(note, String(e.message || e), 'error'); return; }
				value.source = source; value.tag = n.tag; value.original = r.record;
				var b = ev.currentTarget; b.disabled = true;
				return callAction('save_list_node', JSON.stringify(value)).then(function(result) {
					if (result && result.error) { pui.note(note, _(result.error), 'error'); return; }
					ui.hideModal(); return callNodes().then(renderNodes);
				}).finally(function() { b.disabled = false; });
			} }, _('Save'))
		])]);
	});
}

function renderSourceTabs(d) {
	var tabs = document.getElementById('pwp-source-tabs');
	if (!tabs) return (d && d.nodes) || [];
	var groups = nodeSourceGroups(d), nodes = (d && d.nodes) || [];
	if (!groups.some(function(g) { return g.id == selectedSource; })) selectedSource = groups.length ? groups[0].id : 'all';
	var signature = JSON.stringify([selectedSource, groups]);
	if (signature !== sourceTabsSignature) {
		while (tabs.firstChild) tabs.removeChild(tabs.firstChild);
		groups.forEach(function(g, index) {
			tabs.appendChild(E('button', { 'type': 'button', 'role': 'tab', 'id': 'pwp-source-tab-' + index,
				'class': 'mk-btn ' + (g.id == selectedSource ? 'primary' : 'soft-blue'),
				'aria-selected': g.id == selectedSource ? 'true' : 'false', 'aria-controls': 'pwp-nodelist',
				'click': function() { selectedSource = g.id; renderNodes(nodeSnapshot); }
			}, g.name + ' (' + g.count + ')'));
		});
		sourceTabsSignature = signature;
	}
	var clear = document.getElementById('pwp-source-clear');
	if (clear) {
		clear.style.display = selectedSource.indexOf('sub:') === 0 ? '' : 'none';
		clear.disabled = !nodes.some(function(n) { return (n.sources || []).indexOf(selectedSource) >= 0; });
	}
	var active = groups.findIndex(function(g) { return g.id == selectedSource; });
	var panel = document.getElementById('pwp-nodelist');
	if (panel && active >= 0) panel.setAttribute('aria-labelledby', 'pwp-source-tab-' + active);
	return selectedSource == 'all' ? nodes : nodes.filter(function(n) {
		return selectedSource == 'other' ? !(n.sources || []).length : (n.sources || []).indexOf(selectedSource) >= 0;
	});
}

function clearSubscriptionNodes(ev) {
	var source = selectedSource, group = nodeSourceGroups(nodeSnapshot).find(function(g) { return g.id == source; });
	if (!group || source.indexOf('sub:') !== 0) return;
	if (!window.confirm(_('Delete fetched configs for %s? They will return on the next subscription update.').format(group.name))) return;
	return callAction('forget_nodes', source.slice(4)).then(function(r) {
		if (r && r.error) { pui.note(ev.currentTarget, _(r.error), 'error'); return; }
		return callNodes().then(renderNodes);
	});
}

function renderNodes(d) {
	var box = document.getElementById('pwp-nodelist');
	if (!box) return;
	while (box.firstChild) box.removeChild(box.firstChild);

	nodeSnapshot = d || {};
	var nodes = renderSourceTabs(nodeSnapshot);
	var count = document.getElementById('pwp-nodecount');
	if (count) count.textContent = _('%d nodes').format(nodes.length);
	if (!nodes.length) {
		box.appendChild(E('div', { 'style': 'opacity:.65;font-size:13px;padding:8px 0' },
			_('Nothing read yet. Read the subscriptions on Node Subscribe, or turn on the main switch in Basic Settings.')));
		return;
	}

	/* Measured first, then merely reachable, then the rest. The order the
	   subscription happened to list them in is the least useful order there
	   is, and it is the one the reader is scrolling through. */
	nodes = nodes.slice().sort(function(a, b) {
		if (a.ms > 0 && b.ms > 0) return a.ms - b.ms;
		if (a.ms > 0) return -1;
		if (b.ms > 0) return 1;
		if (a.handshake > 0 && b.handshake > 0) return a.handshake - b.handshake;
		if (a.handshake > 0) return -1;
		if (b.handshake > 0) return 1;
		return 0;
	});

	var rows = [ E('tr', { 'class': 'tr table-titles' }, [
		E('th', { 'class': 'th' }, _('Node name')),
		E('th', { 'class': 'th' }, _('Protocol')),
		E('th', { 'class': 'th' }, _('URL Test')),
		E('th', { 'class': 'th' }, _('TCPing')),
		E('th', { 'class': 'th' }, '')
	]) ];

	nodes.forEach(function(n) {
		rows.push(E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, [
				E('div', { 'style': 'display:flex;gap:8px;align-items:center;justify-content:center;flex-wrap:wrap' }, [
					E('span', { 'class': 'zgz-node-label', 'dir': 'auto', 'title': n.label || n.host,
						'style': n.current ? 'font-weight:700' : '' }, n.label || n.host),
					n.current ? pill(_('in use'), '#10b981') : E('span')
				]),
				address(n.host + ':' + n.port)
			]),
			E('td', { 'class': 'td' }, n.protocol),
			E('td', { 'class': 'td' }, listTestCell(n.tag, 'url', n.ms)),
			E('td', { 'class': 'td' }, listTestCell(n.tag, 'tcp', n.handshake)),
			E('td', { 'class': 'td' }, E('div', { 'style': 'display:flex;gap:6px;align-items:center;justify-content:center;flex-wrap:wrap' }, [
				/* Not for the node already in use: there is nothing to switch to. */
				E('button', {
					'class': 'mk-btn success', 'type': 'button',
					'disabled': n.current ? '' : null,
					'title': n.current ? _('This is the node in use.') : null,
					'click': function(ev) {
						var b = ev.currentTarget;
						if (b.disabled) return;
						b.disabled = true;
						return legacyConsent('tag', n.tag).then(function(allowed) {
							if (!allowed) return null;
							return callAction('pick', n.tag);
						}).then(function(r) {
							if (!r) { b.disabled = false; return; }
							if (r && r.error) {
								b.disabled = false;
								pui.note(b, _(r.error), 'error');
							}
						}, function(err) { b.disabled = false; pui.note(b, err.message || _('Could not save settings.'), 'error'); });
					}
				}, _('Use')),
				legacyApprovalButton('tag', n.tag),
				E('button', { 'class': 'mk-btn soft-blue', 'type': 'button', 'click': function() { return editListNode(n); } }, _('Edit')),
				E('button', { 'class': 'mk-btn soft-blue', 'type': 'button', 'click': function(ev) {
					var b = ev.currentTarget; b.disabled = true;
					return callAction('share_list_node', n.tag).then(function(r) {
						if (r && r.error) { pui.note(b, _(r.error), 'error'); return; }
						var link = r && (r.link || nodelink.recordLink(r.record));
						if (!link) { pui.note(b, _('There is no link yet.'), 'warn'); return; }
						return pui.copyText(link);
					}).finally(function() { b.disabled = false; });
				} }, _('Copy')),
				E('button', {
					'class': 'mk-btn danger', 'type': 'button',
					'click': function(ev) {
						var b = ev.currentTarget;
						b.disabled = true;
						var source = sourceForNode(n);
						return callAction(source.indexOf('sub:') === 0 ? 'delete_subscription_node' : 'delete_manual_list_node', source.indexOf('sub:') === 0 ? source.slice(4) + ':' + n.tag : n.tag).then(function(r) {
							if (r && r.error) { pui.note(b, _(r.error), 'error'); return; }
							return callNodes().then(renderNodes);
						}).finally(function() { b.disabled = false; });
					}
				}, _('Delete'))
			]))
		]));
	});

	box.appendChild(E('table', { 'class': 'table cbi-section-table' }, rows));
}

return view.extend({
	__init__: function() { return pui.mount(this); },
	load: function() {
		return Promise.all([
			callProbeLimits().catch(function() { return {}; }),
			Promise.resolve({}),
			uci.load('zirgozar').catch(function() { return null; })
		]);
	},

	render: function(data) {
		i18n.setLang(uci.get('zirgozar', 'config', 'lang'));
		sourceTabsSignature = '';

		/* Before the form is built, not after. The cells are drawn by
		   m.render() below, and a cell can only show a number it already has
		   - anything set afterwards would find no cells in the document yet
		   and the table would sit empty until the first poll five seconds
		   later, for measurements the router had already finished. */
		results = (data[1] && data[1].tests) || {};
		aetherStages = (data[1] && data[1].aetherStages) || {};
		showInfo = uci.get('zirgozar', 'config', 'show_node_info') == '1';

		var m, s, o;

		/* No title over the page: the tab bar already says where this is. */
		m = new form.Map('zirgozar');

		/* ---------------------------------------------- added by hand */
		s = m.section(form.GridSection, 'node', _('Nodes added manually'),
			E('div', { 'class': 'cbi-value-description zgz-section-help' }, _('Manage configs you add manually here. Use Add to enter a config, or import share links and supported configuration files with the import buttons. The source selection setting determines whether manual configs, subscriptions or both are used. Click a config’s Ping, TCPing or URL Test result to run that test: Ping measures the server response, TCPing tests a TCP connection, and URL Test sends a request through the config.')));
		s.addremove = true;
		s.anonymous = true;
		s.sortable = true;
		s.handleAdd = function(ev) {
			return form.GridSection.prototype.handleAdd.apply(this, [ ev, sectionName('n') ]);
		};
		/* Add is in the row of buttons above the table, not under it. */
		s.renderSectionAdd = function() { return E([]); };
		/* Edit opens the Node Config page, with every field of the
		   link and the settings a link has no place for. A node being added
		   is not in the file yet, so it still gets the window: a link pasted
		   in there, and the page has something to take apart. */
		s.renderMoreOptionsModal = function(section_id, ev) {
			if (this.map.addedSection == section_id || !uci.get('zirgozar', section_id, 'link'))
				return form.GridSection.prototype.renderMoreOptionsModal.apply(this, [ section_id, ev ]);
			pui.navigate(L.url('admin', 'services', 'zirgozar', 'node') + '?sid=' + encodeURIComponent(section_id));
			return Promise.resolve();
		};

		/* A tick box on every row, for the buttons above the table. */
		o = s.option(form.DummyValue, '_select', ' ');
		o.modalonly = false;
		o.editable = true;
		o.renderWidget = function(section_id) {
			return E([
				E('input', { 'type': 'checkbox', 'class': 'pwp-sel', 'data-sid': section_id }),
				new ui.Hiddenfield('', { id: this.cbid(section_id) }).render()
			]);
		};

		o = s.option(form.Value, 'name', _('Name'));
		o.placeholder = 'my server';
		o.textvalue = function(section_id) {
			var name = this.cfgvalue(section_id) || '';
			var addr = linkAddress(uci.get('zirgozar', section_id, 'link'));
			if (!addr) return '%h'.format(name);
			/* One block, the address under the name: the cell lays its
			   children out side by side. */
			return E('div', { 'style': 'display:flex;flex-direction:column;align-items:center;gap:2px' }, [
				E('div', {}, '%h'.format(name)), address(addr)
			]);
		};

		/* The Type column: what the link is. */
		o = s.option(form.DummyValue, '_type', _('Type'));
		o.modalonly = false;
		o.textvalue = function(section_id) {
			var record = uci.get('zirgozar', section_id, 'record');
			var format = uci.get('zirgozar', section_id, 'profile_format');
			if (uci.get('zirgozar', section_id, 'xray_full_profile') === '1') return _('Complete Xray profile');
			if (format == 'bpf' || format == 'toml') return format.toUpperCase();
			return record ? record.split('\t')[2] : linkType(uci.get('zirgozar', section_id, 'link'));
		};

		o = s.option(form.Value, 'group', _('Group Name'));
		o.rmempty = true;
		o.placeholder = _('default');
		groups().forEach(function(g) { o.value(g); });
		o.textvalue = function(section_id) {
			return this.cfgvalue(section_id) || _('default');
		};

		/* In the edit dialog rather than in the table. The table has room for
		   one useful column beside the name, and a share link is sixty
		   characters of base64 that tells the reader nothing they did not
		   already know — whereas what they actually want to know about a node
		   they have just typed in is whether it works. */
		o = s.option(form.TextValue, 'link', _('Share link'),
			_('A share link, several of them one per line, a whole WireGuard .conf file or an OpenVPN .ovpn profile. Choose a file and its contents are put in the box for you.'));
		o.modalonly = true;
		o.rows = 6;
		withBrowse(o, _('Supported files: .bpf, .toml, .json, .yaml, .yml, .conf, .ovpn, .txt'));
		o.rmempty = false;
		o.placeholder = 'vless://…';
		o.validate = function(section, value) {
			return nodelink.validateProfileInput(value);
		};
		/* An OpenVPN profile does not always carry everything it needs: the user
		   name and password of the account, and the pass phrase of a private key
		   that is encrypted. They are kept with the node and used only by one. */
		o = s.option(form.Value, 'ovpn_user', _('OpenVPN user name'),
			_('Only for an OpenVPN profile that asks for a user name and password.'));
		o.modalonly = true;
		o.rmempty = true;
		o = s.option(form.Value, 'ovpn_pass', _('OpenVPN password'));
		o.modalonly = true;
		o.password = true;
		o.rmempty = true;
		o = s.option(form.Value, 'ovpn_keypass', _('OpenVPN key pass phrase'),
			_('Only for an OpenVPN profile whose private key is encrypted.'));
		o.modalonly = true;
		o.password = true;
		o.rmempty = true;

		/* Written after the name, which is why this can fill it in: the empty
		   name has already been removed by the time this runs. A name the
		   reader typed is left exactly as they typed it. */
		o.write = function(section_id, value) {
			var rv = form.TextValue.prototype.write.apply(this, [ section_id, value ]);
			if (!this.map.data.get(this.map.config, section_id, 'name')) {
				var got = nameFromLink(value);
				if (got)
					this.map.data.set(this.map.config, section_id, 'name', got);
			}
			return rv;
		};

		/* The Chain Proxy, with its option names. A pre-proxy node is
		   dialled first and this node through it; a landing node is where the
		   traffic goes on to after this one, and where it finally leaves from.
		   Only nodes added by hand can be named: a subscription is re-read
		   every quarter of an hour and its nodes numbered afresh. */
		var others = uci.sections('zirgozar', 'node');

		o = s.option(form.ListValue, 'chain_proxy', _('Chain Proxy'));
		o.modalonly = true;
		o.value('', _('Close'));
		o.value('1', _('Preproxy Node'));
		o.value('2', _('Landing Node'));

		o = s.option(form.ListValue, 'preproxy_node', _('Preproxy Node'),
			_('This node is reached through the one chosen here.') + ' ' + _('The pre-proxy must use a protocol Xray supports directly. L2TP and IKEv2 cannot be pre-proxies; they can be the main connection or balancing members.'));
		o.modalonly = true;
		o.depends('chain_proxy', '1');
		others.forEach(function(n) {
			o.value(n['.name'], n.name || n['.name']);
		});
		o.validate = function(section_id, value) {
			return value && value == section_id ? _('A node cannot be its own pre-proxy.') : true;
		};

		o = s.option(form.ListValue, 'to_node', _('Landing Node'),
			_('Traffic goes through this node first and leaves from the one chosen here.'));
		o.modalonly = true;
		o.depends('chain_proxy', '2');
		others.forEach(function(n) {
			o.value(n['.name'], n.name || n['.name']);
		});
		o.validate = function(section_id, value) {
			return value && value == section_id ? _('A node cannot be its own landing node.') : true;
		};

		/* One column each, and every one of them has to be marked editable.
		   A grid section renders its cells as read-only text by default and
		   never calls renderWidget at all - which is why a column of three
		   buttons came out as the word "none" in italics. The hidden field is
		   what DummyValue itself puts there: the form looks the widget up by
		   id when it saves, and finds nothing without it. */
		TESTS.forEach(function(kind) {
			var t = s.option(form.DummyValue, '_test_' + kind, testTitle(kind));
			t.modalonly = false;
			t.editable = true;
			t.renderWidget = function(section_id) {
				return E([
					testControl(testCell(section_id, kind), section_id, kind),
					new ui.Hiddenfield('', { id: this.cbid(section_id) }).render()
				]);
			};
		});

		o = s.option(form.Flag, 'enabled', _('On'));
		o.default = '1';
		o.rmempty = false;

		/* The node carrying traffic right now is not one to delete by
		   accident: the tunnel would keep running on a node that no longer
		   exists in the file, and the next refresh would drop the connection
		   with no explanation whatever. Asked afresh at the moment of the
		   press rather than remembered, because between opening this page and
		   pressing Delete the router may well have moved to another node. */
		s.handleRemove = function(section_id, ev) {
			var section = this;
			var b = ev && ev.currentTarget;
			return callInuse().catch(function() { return {}; }).then(function(d) {
				if (d && d.active && d.section && d.section == section_id) {
					pui.note(b, _('This is the node the tunnel is using at the moment. Press Disconnect, or Choose fastest, before deleting it.'), 'warn');
					return Promise.resolve();
				}
				return form.GridSection.prototype.handleRemove.apply(section, [ section_id, ev ]);
			});
		};

		s.renderRowActions = function(section_id) {
			var td = form.GridSection.prototype.renderRowActions.apply(this, [ section_id ]);
			var box = td.querySelector('div') || td;
			var edit = box.querySelector('.cbi-button-edit');
			var remove = box.querySelector('.cbi-button-remove');
			if (edit) {
				edit.setAttribute('aria-label', edit.title || _('Edit'));
				edit.replaceChildren(pui.icon('pencil'));
			}
			if (remove) {
				remove.setAttribute('aria-label', remove.title || _('Delete'));
				remove.replaceChildren(pui.icon('trash'));
			}
			var extra = [
				E('button', {
					'class': 'btn cbi-button cbi-button-neutral',
					'click': ui.createHandlerFn(this, function(ev) {
						return nodeAct(ev.currentTarget, 'top_node', section_id, true);
					})
				}, _('To Top')),
				/* Not for the node Basic Settings already names. */
				E('button', {
					'class': 'btn cbi-button cbi-button-positive',
					'disabled': uci.get('zirgozar', 'config', 'node') == section_id ? '' : null,
					'title': uci.get('zirgozar', 'config', 'node') == section_id ? _('This is the node in use.') : null,
					'click': function(ev) {
						var b = ev.currentTarget;
						if (b.disabled) return;
						if (!window.confirm(_('Are you sure set this node?')))
							return;
						b.disabled = true;
						return legacyConsent('section', section_id).then(function(allowed) {
							if (allowed) return nodeAct(b, 'use_node', section_id, false);
						}).catch(function(err) { pui.note(b, err.message || _('Could not save settings.'), 'error'); }).finally(function() { b.disabled = false; });
					}
				}, _('Use')),
				legacyApprovalButton('section', section_id),
				E('button', {
					'class': 'btn cbi-button cbi-button-neutral',
					'title': _('Copy'), 'aria-label': _('Copy'),
					'click': ui.createHandlerFn(this, function(ev) {
						return nodeAct(ev.currentTarget, 'copy_node', section_id, true);
					})
				}, pui.icon('copy'))
			];
			for (var i = extra.length - 1; i >= 0; i--)
				box.insertBefore(extra[i], box.firstChild);
			/* The handle the row is dragged by goes last, after Delete. */
			var handle = box.querySelector('.drag-handle');
			if (handle) box.appendChild(handle);
			return td;
		};


		/* ------------------------------------------ The three */
		s = m.section(form.NamedSection, 'config', 'zirgozar');
		s.anonymous = true;

		o = s.option(form.ListValue, 'sources', _('Nodes to use'),
			_('The configs chosen here are measured to find the fastest one.'));
		o.value('own', _('Only manually added configs'));
		o.value('both', _('All configs'));
		o.value('subs', _('Only the subscriptions'));
		o.default = 'own';

		o = s.option(form.ListValue, 'auto_detection_time', _('Automatic detection delay'),
			_('When this page opens, each node added by hand is measured this way, and the answer put in its column.'));
		o.value('0', _('Close'));
		o.value('icmp', 'Ping');
		o.value('tcping', 'TCP Ping');
		o.default = 'tcping';

		o = s.option(form.Flag, 'show_node_info', _('Show server address and port'));
		o.default = '0';
		o.rmempty = false;
		o.onchange = function(ev, section_id, value) { showAddresses(value == '1'); };

		o = s.option(form.Value, 'test_url', _('URL Test Address'),
			_('What a real request through a node asks for, when a node is measured and when the URL Test column is pressed.'));
		o.value('http://www.gstatic.com/generate_204', 'Gstatic (HTTP)');
		o.value('https://cp.cloudflare.com/', 'Cloudflare');
		o.value('https://www.gstatic.com/generate_204', 'Gstatic');
		o.value('https://www.google.com/generate_204', 'Google');
		o.value('https://www.youtube.com/generate_204', 'YouTube');
		o.default = 'https://www.gstatic.com/generate_204';
		o.rmempty = false;
		o.validate = function(section, value) {
			if (value && !/^https?:\/\/\S+$/.test(value))
				return _('Must start with http:// or https://');
			return true;
		};

		/* ------------------------------------------- automatic choice
		   This program's own: how the
		   fastest node is found when the node in Basic Settings is Auto. */
		/* The three numbers in this sentence are the settings below it, read as
		   they are saved and kept in step as they are typed. */
		function selectionText(batch, good, most) {
			return _('Two passes. A quick handshake to every node, then a real request through the ones that answered — %d at a time (at most %d batches), best first, stopping at the first node faster than %d ms. Connecting therefore takes seconds, not a minute. WireGuard has no TCP port and skips the first pass; hysteria2, tuic and OpenVPN are not part of the automatic choice.')
				.format(batch, most, good);
		}
		var probeLimit = Number(data[0] && data[0].parallel) || 3;
		var batchLimit = Math.min(probeLimit, 50);

		function limitProbeOption(option, limit) {
			option.description += ' ' + _('This router’s RAM allows at most %d configs at once.').format(limit);
			option.datatype = 'uinteger';
			option.default = String(Math.min(30, limit));
			option.cfgvalue = function(section) {
				var saved = form.Value.prototype.cfgvalue.call(this, section);
				return Number(saved) > limit ? String(limit) : saved;
			};
			option.validate = function(section, value) {
				if (Number(value) < 1)
					return _('positive integer value');
				return Number(value) > limit
					? _('This router’s RAM allows at most %d configs at once.').format(limit)
					: true;
			};
		}

		var selectionDescription = selectionText(Math.min(parseInt(uci.get('zirgozar', 'config', 'batch_size')) || 30, batchLimit),
				parseInt(uci.get('zirgozar', 'config', 'good_ms')) || 1000,
				parseInt(uci.get('zirgozar', 'config', 'max_batches')) || 5);
		s = m.section(form.NamedSection, 'config', 'zirgozar', _('How the fastest node is chosen'), selectionDescription);
		pui.collapseSection(s, 'fastest-node');
		s.anonymous = true;

		o = s.option(form.ListValue, 'prefilter', _('First pass'),
			_('A TCP handshake to the node’s real port is the right test. A ping is quicker and wrong often enough to matter: a node behind a CDN answers pings at the edge whatever state it is in, and plenty of working nodes drop ICMP entirely.'));
		o.value('tcp', _('TCP handshake (recommended)'));
		o.value('icmp', _('Ping'));
		o.value('both', _('Ping, then handshake'));
		o.default = 'tcp';

		o = s.option(form.Value, 'good_ms', _('Good enough (ms)'),
			_('The first node measured faster than this is the one used. Lower means a better node and a longer wait.'));
		o.datatype = 'uinteger';
		o.default = '1000';

		o = s.option(form.Value, 'batch_size', _('Measured at a time'),
			_('How many nodes are measured properly in one go.'));
		limitProbeOption(o, batchLimit);

		o = s.option(form.Value, 'max_batches', _('Batches at most'),
			_('How far down the list to keep going when nothing is fast enough.'));
		o.datatype = 'range(1,30)';
		o.default = '5';

		o = s.option(form.Value, 'sift_parallel', _('Checked at once'),
			_('How many handshakes run in parallel in the first pass.'));
		limitProbeOption(o, probeLimit);

		return m.render().then(function(mapEl) {
			mapEl.querySelectorAll('.cbi-section-descr').forEach(function(desc) {
				if (desc.textContent === selectionDescription)
					desc.classList.add('cbi-value-description', 'zgz-section-help');
			});
			/* The buttons, above the table of nodes added by hand. */
			var grid = mapEl.querySelector('#cbi-zirgozar-node');
			var table = grid && grid.querySelector('.cbi-section-table');
			if (table) {
				table.parentNode.insertBefore(toolbar(), table);
				var groupTabs = E('div', { 'class': 'zgz-source-tabs zgz-manual-groups', 'role': 'tablist' });
				var activeGroup = null;
				function filterGroup(group) {
					activeGroup = group;
					table.querySelectorAll('.cbi-section-table-row[data-sid]').forEach(function(row) {
						var name = uci.get('zirgozar', row.getAttribute('data-sid'), 'group') || '';
						row.hidden = group !== null && name !== group;
					});
					groupTabs.querySelectorAll('[role=tab]').forEach(function(button) {
						var selected = button._group === group;
						button.setAttribute('aria-selected', String(selected));
						button.classList.toggle('primary', selected);
						button.classList.toggle('soft-blue', !selected);
					});
				}
				var manualGroups = Array.from(new Set(uci.sections('zirgozar', 'node').map(function(n) { return n.group || ''; })));
				[null].concat(manualGroups).forEach(function(group) {
					var button = pui.btn(group === null ? _('All configs') : group || _('Default'), 'soft-blue', function() { filterGroup(group); });
					button._group = group; button.setAttribute('role', 'tab'); groupTabs.appendChild(button);
				});
				groupTabs.appendChild(pui.btn(_('Test group'), 'primary', function(ev) {
					var button = ev.currentTarget;
					button.disabled = true;
					var nodes = uci.sections('zirgozar', 'node').filter(function(n) { return activeGroup === null || (n.group || '') === activeGroup; });
					return nodes.reduce(function(chain, n) {
						return chain.then(function() {
							var key = n['.name'] + '.url';
							pending[key] = { prev: results[key], at: Date.now() };
							renderTests({ tests: results, aetherStages: aetherStages });
							return callAction('node_test', 'url:' + n['.name']).then(function(r) { if (r && r.error) { delete pending[key]; throw new Error(_(r.error)); } });
						});
					}, Promise.resolve()).catch(function(e) { pui.note(button, String(e), 'error'); }).then(function() { button.disabled = false; });
				}, 'refresh'));
				table.parentNode.insertBefore(groupTabs, table);
				filterGroup(null);
			}

			var list = pui.card(_('All configs list'), 'list', '#6366f1', E('div', {}, [
				E('div', { 'class': 'mk-row', 'style': 'margin:0 0 10px;align-items:center' }, [
					E('span', { 'id': 'pwp-nodecount', 'style': 'font-size:13px;color:var(--muted)' }, ''),
					E('span', { 'style': 'flex:1 1 auto' }),
					pui.btn(_('Check all'), 'soft-blue mk-small', function(ev) {
						var b = ev.currentTarget;
						return callAction('measure_all', '').then(function(r) {
							if (r && r.error) pui.note(b, _(r.error), 'error');
							else pui.spinWhileBusy(b, function() { return callNodes().then(renderNodes); });
						});
					}, 'refresh')
				]),
				E('div', { 'class': 'cbi-value-description zgz-card-help' },
					_('Check all runs the configured reachability check. Click URL Test in a row to send a request through that config.')),
				E('div', { 'class': 'zgz-source-toolbar' }, [
					E('div', { 'id': 'pwp-source-tabs', 'class': 'zgz-source-tabs', 'role': 'tablist', 'aria-label': _('Config sources') }, []),
					(function() { var b = pui.btn(_('Clear all nodes'), 'danger mk-small', clearSubscriptionNodes, 'trash');
						b.id = 'pwp-source-clear'; b.style.display = 'none'; return b; })()
				]),
				E('div', { 'id': 'pwp-nodelist', 'role': 'tabpanel' }, [])
			]));

			poll.add(function() {
				return Promise.all([
					callNodes().then(renderNodes).catch(function() {}),
					callTests().then(renderTests).catch(function() {})
				]);
			}, 5);

			/* Once LuCI has put the page in the document, where these can find
			   the boxes they fill - and then the automatic detection:
			   every node added by hand measured once, the way the setting
			   says. */
			window.setTimeout(function() {
				callNodes().then(renderNodes).catch(function() {});
				callTests().then(renderTests).catch(function() {});
				var auto = uci.get('zirgozar', 'config', 'auto_detection_time');
				if (auto == null) auto = 'tcping';
				var kind = auto == 'icmp' ? 'ping' : auto == 'tcping' ? 'tcp' : '';
				if (!kind) return;
				uci.sections('zirgozar', 'node').forEach(function(n) {
					if (n.enabled == '0') return;
					var cell = document.querySelector('.pwp-test-value[data-key="' + n['.name'] + '.' + kind + '"]');
					if (cell) cell.textContent = '…';
					callAction('node_test', kind + ':' + n['.name']).catch(function() {});
				});
			}, 0);

			pui.sortable(mapEl, 'zirgozar');
			return pui.page([ mapEl, list ]);
		});
	}
});
