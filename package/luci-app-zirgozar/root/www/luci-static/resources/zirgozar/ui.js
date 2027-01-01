/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
 *
 * The frame every page is drawn in, built the way Makhzan builds its own -
 * the same author's other LuCI application - out of Makhzan's stylesheet and
 * Makhzan's pieces: the banner with the logo and the version, a collapsible sidebar, cards, metrics, buttons, and the footer with the Telegram group. Light
 * and dark follow the LuCI theme until the reader picks one.
 */

'use strict';
'require baseclass';
'require rpc';
'require ui';
'require uci';
'require zirgozar.i18n as i18n';
'require zirgozar.navigation as navigation';

var _ = i18n.tr;

/* Put on the stylesheet's and the logo's addresses, so a browser holding the
   previous release's copies fetches these. Kept in step with PKG_VERSION. */
var BUILD = '5.10.11-r1';

var callAction = rpc.declare({ object: 'luci.zirgozar', method: 'action',
                               params: [ 'name', 'arg' ], expect: { '': {} } });
var callState = rpc.declare({ object: 'luci.zirgozar', method: 'state', expect: { '': {} } });

/* Makhzan's icon set, and the few this program needs besides. */
var ICONS = {
	menu:     '<path d="M4 6h16M4 12h16M4 18h16"/>',
	pin:      '<path d="m15 4 5 5-3 1-3 3v4l-3-3-5 5 5-5-3-3h4l3-3z"/>',
	close:    '<path d="m6 6 12 12M18 6 6 18"/>',
	home:     '<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
	server:   '<rect x="3" y="3" width="18" height="7" rx="2"/><rect x="3" y="14" width="18" height="7" rx="2"/><path d="M7 6.5h.01M7 17.5h.01M11 6.5h6M11 17.5h6"/>',
	shield:   '<path d="M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z"/><path d="M9 12l2 2 4-4"/>',
	lock:     '<rect x="5" y="10" width="14" height="11" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3m-4 4v3"/>',
	users:    '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18.5 20a6 6 0 0 0-3-5.2"/>',
	wrench:   '<path d="M14.5 4.5a4.5 4.5 0 0 0 5 6.2L11 19.2a2.1 2.1 0 0 1-3-3l8.5-8.5a4.5 4.5 0 0 1-2-3.2z"/>',
	/* Settings as three sliders: it stays legible at small sizes,
	   where the wrench's thin diagonal broke up into a smudge. */
	sliders:  '<path d="M4 21v-7M4 10V3M12 21v-9M12 8V3M20 21v-5M20 12V3M1 14h6M9 8h6M17 16h6"/>',
	grid:     '<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/>',
	download: '<g class="mk-download-arrow"><path d="M12 3v12M7 10l5 5 5-5"/></g><path d="M4 17v4h16v-4"/>',
	openCorner: '<path d="M20 4H4v16M9 9l11 11m-7 0h7v-7"/>',
	book:     '<path d="M4 5a2 2 0 0 1 2-2h13v16H6a2 2 0 0 0-2 2z"/><path d="M4 19V5M9 7h6"/>',
	power:    '<path d="M12 3v9"/><path d="M6.4 6.4a8 8 0 1 0 11.2 0"/>',
	cpu:      '<rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/>',
	globe:    '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>',
	search:   '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 4 4"/>',
	send:     '<path d="M21 3 3 10.5l7 2.5 2.5 7z"/><path d="M10 13 21 3"/>',
	sun:      '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
	moon:     '<path d="M21 13A9 9 0 1 1 11 3a7 7 0 0 0 10 10z"/>',
	monitor:  '<rect x="3" y="4" width="18" height="13" rx="2"/><path d="M12 17v4M8 21h8"/>',
	refresh:  '<path d="M20 11a8 8 0 0 0-14.9-3M4 4v4h4M4 13a8 8 0 0 0 14.9 3M20 20v-4h-4"/>',
	rocket:   '<path d="M12 16 8 12c2-6 6-9 13-9 0 7-3 11-9 13Z"/><circle cx="16" cy="8" r="2"/><path d="m8 12-5 1 4-6 5-1M12 16l-1 5 6-4 1-5M7 17c-1 0-3 1-4 4 3-1 4-3 4-4Z"/>',
	trash:    '<path d="M4 7h16M10 11v6M14 11v6M5 7l1 13h12l1-13M9 7V4h6v3"/>',
	pencil:   '<path d="m4 16-1 5 5-1L20 8l-4-4L4 16zm10-10 4 4"/>',
	check:    '<path d="M5 12l5 5 9-10"/>',
	alert:    '<path d="M12 3 2 21h20z"/><path d="M12 10v5M12 18h.01"/>',
	pulse:    '<path d="M3 12h4l3-8 4 16 3-8h4"/>',
	plus:     '<path d="M12 5v14M5 12h14"/>',
	link:     '<path d="M10 14a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1"/><path d="M14 10a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1"/>',
	code:     '<path d="M8 6l-6 6 6 6M16 6l6 6-6 6"/>',
	'file-plus': '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6M12 12v6M9 15h6"/>',
	chart:    '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
	layers:   '<path d="M12 3l9 5-9 5-9-5z"/><path d="M3 12.5l9 5 9-5M3 16.5l9 5 9-5"/>',
	clock:    '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
	list:     '<path d="M9 6h11M9 12h11M9 18h11"/><circle cx="4.5" cy="6" r="1.2"/><circle cx="4.5" cy="12" r="1.2"/><circle cx="4.5" cy="18" r="1.2"/>',
	rss:      '<path d="M5 11a8 8 0 0 1 8 8M5 5a14 14 0 0 1 14 14"/><circle cx="6" cy="18" r="1.5"/>',
	cloud:    '<path d="M7 18h10.5a4 4 0 0 0 .6-8A6 6 0 0 0 6.6 9 4.5 4.5 0 0 0 7 18z"/>',
	copy:     '<rect x="9" y="9" width="11" height="11" rx="2.5"/><path d="M15 9V6.5A2.5 2.5 0 0 0 12.5 4h-6A2.5 2.5 0 0 0 4 6.5v6A2.5 2.5 0 0 0 6.5 15H9"/>',
	'chevron-down': '<path d="M6 9l6 6 6-6"/>',
	'chevron-up':   '<path d="M6 15l6-6 6 6"/>',
	eye:      '<path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>',
	'eye-off': '<path d="M3 3l18 18"/><path d="M10.6 5.1A10.4 10.4 0 0 1 12 5c6.4 0 10 7 10 7a17 17 0 0 1-3.2 4.1M6.6 6.6A17 17 0 0 0 2 12s3.6 7 10 7a9.6 9.6 0 0 0 5.4-1.6"/><path d="M9.9 9.9a3 3 0 0 0 4.2 4.2"/>'
};

function icon(name, cls) {
	var s = E('span', { 'class': 'mk-ico ' + (name == 'download' ? 'mk-download ' : '') + (cls || ''), 'aria-hidden': 'true' });
	s.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" ' +
		'stroke-linecap="round" stroke-linejoin="round">' + (ICONS[name] || '') + '</svg>';
	return s;
}

function iconPaint() {
	var paint = E('span', { 'class': 'zgz-icon-paint', 'aria-hidden': 'true' });
	/* Use viewBox coordinates so the reflection aligns across separate paths. */
	paint.innerHTML = '<svg width="0" height="0" focusable="false" xmlns="http://www.w3.org/2000/svg"><defs>' +
		'<linearGradient id="zgz-icon-cobalt" gradientUnits="userSpaceOnUse" x1="3" y1="1" x2="20" y2="23">' +
			'<stop offset="0" class="zgz-icon-light"/><stop offset=".32" class="zgz-icon-mid"/>' +
			'<stop offset=".41" class="zgz-icon-glint"/><stop offset=".64" class="zgz-icon-mid"/>' +
			'<stop offset="1" class="zgz-icon-deep"/>' +
		'</linearGradient>' +
		'<linearGradient id="zgz-icon-ice" gradientUnits="userSpaceOnUse" x1="3" y1="1" x2="20" y2="23">' +
			'<stop offset="0" stop-color="#fff"/><stop offset=".5" stop-color="#f0f7ff"/>' +
			'<stop offset="1" stop-color="#90ddff"/>' +
		'</linearGradient>' +
	'</defs></svg>';
	return paint;
}

/* The artwork, transparent, at the height asked for - sixty on the banner, as
   Makhzan's own wordmark is. The banner is dark, so it takes the light
   version; the footer shows whichever suits the page. */
function logoImg(file, height, cls) {
	return E('img', {
		'class': 'mk-logo ' + (cls || ''),
		'src': L.resource('zirgozar/' + file) + '?v=' + BUILD,
		'alt': 'Zirgozar',
		'style': 'height:' + height + 'px'
	});
}

var PROJECT_URL = 'https://github.com/dreamboxone/zirgozar';

function projectLogo(cls, images) {
	var label = _('Download Zirgozar');
	return E('a', { 'class': 'mk-project-logo ' + (cls || ''), 'href': PROJECT_URL,
		'target': '_blank', 'rel': 'noopener noreferrer', 'aria-label': label, 'title': label }, images);
}

/* The browser keeps these files, and LuCI asks for them under its own
   version, not this program's - so after an update a browser went on running
   the old pages against the new router, asking for files the update had
   removed. When the router says another version than the one these pages
   were built for, each file is fetched again past the cache and the page
   reloaded, once. */
var OWN_FILES = [ 'zirgozar/ui', 'zirgozar/navigation', 'zirgozar/i18n', 'zirgozar/lang_ru', 'zirgozar/lang_zh', 'zirgozar/status', 'zirgozar/connectionchecks', 'zirgozar/qr', 'zirgozar/logfa', 'zirgozar/nodelink', 'zirgozar/presets', 'zirgozar/aetherscan',
	'view/zirgozar/settings', 'view/zirgozar/nodes', 'view/zirgozar/node', 'view/zirgozar/server', 'view/zirgozar/subscribe', 'view/zirgozar/other',
	'view/zirgozar/shunt_rule', 'view/zirgozar/appearance',
	'view/zirgozar/update', 'view/zirgozar/traffic', 'view/zirgozar/geoview', 'view/zirgozar/acl',
	'view/zirgozar/log', 'zirgozar/clients', 'view/zirgozar/users/dashboard', 'view/zirgozar/users/details',
	'view/zirgozar/users/wifi', 'view/zirgozar/users/firewall', 'view/zirgozar/users/bandwidth' ];

/* The version is not enough on its own: a file replaced on the router without
   a new version - a fix put in place by hand - left the browser with the old
   one for days. So the router also gives a fingerprint of the files as they
   are, and a fingerprint this browser has not seen is a reason to fetch them
   again too.

   A known fingerprint changing also reloads once after fetching the files:
   otherwise LuCI keeps already-loaded classes from the previous patch and
   mixes them with newly loaded views. A first visit can also have cached
   modules from an earlier patch, before a fingerprint was stored. */
function freshen(installed, stamp) {
	var have = String(BUILD).replace(/-(?:r)?(\d+)$/, '-r$1');
	var want = String(installed || '').replace(/-(?:r)?(\d+)$/, '-r$1');
	var seen = null;
	try { seen = window.localStorage.getItem('zirgozar-ui'); } catch (e) {}
	var older = !!(want && have != want);
	var changed = !!(stamp && seen != stamp);
	if (!older && !changed) return;
	var key = 'zirgozar-freshened-' + want + '-' + (stamp || '');
	try {
		if (window.sessionStorage.getItem(key)) return;
		window.sessionStorage.setItem(key, '1');
		if (stamp) window.localStorage.setItem('zirgozar-ui', stamp);
	} catch (e) { return; }
	var v = L.env.resource_version ? '?v=' + L.env.resource_version : '';
	Promise.all(OWN_FILES.map(function(f) {
		return fetch(L.env.base_url + '/' + f + '.js' + v, { cache: 'reload' }).catch(function() {});
	}).concat([ fetch(L.resource('zirgozar/theme.css') + '?v=' + BUILD, { cache: 'reload' }).catch(function() {}) ])).then(function() {
		if (older || changed) location.reload();
	});
}

/* Not ui.createHandlerFn: that marks a busy button with LuCI's own spinner,
   a second circle turning beside the label. Here a busy button turns its own
   icon instead, and is not pressed twice. A job it starts on the router keeps
   it turning past this - see spinWhileBusy, which owns the button meanwhile. */
function btn(text, tone, fn, ico) {
	return E('button', {
		'type': 'button',
		'class': 'mk-btn ' + (tone || 'primary'),
		'click': function(ev) {
			var b = ev.currentTarget;
			if (b.disabled) return;
			var r;
			try { r = fn(ev); } catch (e) { return; }
			if (!r || typeof r.then != 'function') return;
			b.classList.add('mk-running');
			b.disabled = true;
			var end = function() {
				if (b.zgzBusy) return;
				b.classList.remove('mk-running');
				b.disabled = false;
			};
			r.then(end, end);
		}
	}, [ ico ? icon(ico) : '', E('span', {}, text) ]);
}

/* Text onto the clipboard. The clipboard API is only there on https, and a
   router is mostly opened over http, so otherwise the text goes through a
   hidden box and the browser's own copy. */
function copyText(text) {
	text = String(text || '');
	var byHand = function() {
		var box = E('textarea', { 'readonly': 'readonly',
			'style': 'position:fixed;top:0;left:0;width:1px;height:1px;opacity:0' }, text);
		document.body.appendChild(box);
		box.select();
		var ok = false;
		try { ok = document.execCommand('copy'); } catch (e) {}
		document.body.removeChild(box);
		return ok ? Promise.resolve() : Promise.reject();
	};
	if (navigator.clipboard && window.isSecureContext)
		return navigator.clipboard.writeText(text).catch(byHand);
	return byHand();
}

/* A small button with the copy mark, for text the reader may want to take
   away - a log, a link. What it copies is asked for when it is pressed, so it
   is always what is on the page then. A tick for a moment says it worked. */
function copyBtn(get, title) {
	var b = E('button', { 'type': 'button', 'class': 'mk-icobtn', 'title': title || _('Copy'),
	                      'aria-label': title || _('Copy') }, icon('copy'));
	b.addEventListener('click', function(ev) {
		ev.preventDefault();
		ev.stopPropagation();
		copyText(typeof get == 'function' ? get() : get).then(function() {
			b.replaceChild(icon('check'), b.firstChild);
			b.classList.add('done');
			window.clearTimeout(b.zgzTimer);
			b.zgzTimer = window.setTimeout(function() {
				b.replaceChild(icon('copy'), b.firstChild);
				b.classList.remove('done');
			}, 1500);
		}, function() {
			note(b, _('Select the text and copy it by hand.'), 'warn');
		});
	});
	return b;
}

/* Makhzan's card: a coloured bar along the top, an icon and a title. */
function card(title, ico, colour, body) {
	return E('section', { 'class': 'mk-card', 'style': '--accent:' + (colour || '#3b82f6') }, [
		title ? E('h3', { 'class': 'mk-card-title' }, [
			ico ? E('span', { 'class': 'mk-badge-ico' }, icon(ico)) : '',
			E('span', {}, title)
		]) : '',
		body
	]);
}

function detailsToggle(panel) {
	panel.hidden = true;
	var details = btn(_('Details'), 'soft-blue mk-small', function() {
		panel.hidden = !panel.hidden;
		details.setAttribute('aria-expanded', String(!panel.hidden));
		details.lastElementChild.textContent = panel.hidden ? _('Details') : _('Hide details');
		details.replaceChild(icon(panel.hidden ? 'chevron-down' : 'chevron-up'), details.firstElementChild);
	}, 'chevron-down');
	details.setAttribute('aria-expanded', 'false');
	details.setAttribute('aria-controls', panel.id);
	return E('div', { 'class': 'zgz-details-toggle' }, details);
}

function collapseSection(section, id) {
	var render = section.render;
	section.render = function() {
		return Promise.resolve(render.apply(this, arguments)).then(function(node) {
			var fields = node.querySelector(':scope > .cbi-section-node');
			if (!fields) return node;
			var description = node.querySelector(':scope > .cbi-section-descr');
			var panel = E('div', { 'id': 'zgz-details-' + id });
			node.insertBefore(detailsToggle(panel), description || fields);
			node.insertBefore(panel, description || fields);
			if (description) panel.appendChild(description);
			panel.appendChild(fields);
			return node;
		});
	};
}

/* Makhzan's metric: an icon tile, a title, and a big value under it. */
function metric(id, ico, colour, title, value, onclick) {
	return E('div', {
		'class': 'mk-metric' + (onclick ? ' mk-click' : ''),
		'style': '--accent:' + colour,
		'id': id,
		'role': onclick ? 'button' : null,
		'tabindex': onclick ? '0' : null,
		'keydown': onclick ? function(ev) {
			if (ev.key === 'Enter' || ev.key === ' ') {
				ev.preventDefault();
				ev.currentTarget.click();
			}
		} : null,
		'click': onclick || null
	}, [
		E('span', { 'class': 'mk-metric-ico' }, icon(ico)),
		E('div', { 'class': 'mk-metric-title' }, title),
		E('div', { 'class': 'mk-big', 'id': id + '-v' }, value)
	]);
}

/* A size, or a time in milliseconds, with its unit in the page's language:
   15.8 MB, or 15.8 مگابایت. */
function bytes(n) {
	n = Number(n) || 0;
	if (n >= 1099511627776) return (n / 1099511627776).toFixed(2) + ' ' + _('TB');
	if (n >= 1073741824) return (n / 1073741824).toFixed(2) + ' ' + _('GB');
	if (n >= 1048576) return (n / 1048576).toFixed(1) + ' ' + _('MB');
	if (n >= 1024) return Math.round(n / 1024) + ' ' + _('KB');
	return n + ' ' + _('B');
}

/* A message where the thing it is about is - beside the button that was
   pressed, or under the option - and never at the top of the page, where it
   is read as being about the page. Warnings and failures in red, and they
   stay until the next press; anything else fades after a few seconds.

   note(anchor, text, kind): kind is 'ok', 'info', 'warn' or 'error'; an
   empty text takes the message away. */
function note(anchor, text, kind) {
	if (!anchor || !anchor.parentNode) return;
	var row = anchor.closest && anchor.closest('.cbi-section-actions') && anchor.closest('tr');
	var messageRow = row && row.nextElementSibling;
	if (row && (!messageRow || !messageRow.classList.contains('pwp-node-message'))) {
		messageRow = E('tr', {'class':'tr pwp-node-message', 'dir':i18n.get() === 'fa' ? 'rtl' : 'ltr'}, [
			E('td', {'class':'td', 'colspan':row.children.length}, [
				E('span', {'class':'pwp-note', 'role':'status'})
			])
		]);
		row.parentNode.insertBefore(messageRow, row.nextSibling);
	}
	var n = row ? messageRow.querySelector('.pwp-note') : anchor.nextElementSibling;
	if (!n || !n.classList.contains('pwp-note')) {
		n = E('span', { 'class': 'pwp-note', 'role': 'status' });
		anchor.parentNode.insertBefore(n, anchor.nextSibling);
	}
	kind = kind || 'info';
	n.className = 'pwp-note ' + kind;
	if (messageRow && row) messageRow.hidden = !text;
	n.textContent = text || '';
	n.style.display = text ? '' : 'none';
	window.clearTimeout(n.pwpTimer);
	if (text && kind != 'warn' && kind != 'error')
		n.pwpTimer = window.setTimeout(function() { n.style.display = 'none'; }, 10000);
}

/* Dragging rows by their ☰ handle, with pointer events.

   LuCI makes the handle a draggable <button> and relies on the browser's own
   drag and drop, which some browsers never start from a button, and which it
   swaps for a touch-only scheme on any device that has a touch screen - where
   a mouse then cannot drag at all. This does the same job with pointer
   events, which every browser sends for a mouse, a pen and a finger alike:
   the row follows the pointer's place in the table, and where it is let go
   the move is staged in the configuration exactly as LuCI's own would be,
   and saved with Save & Apply.

   Delegated from the page, so tables drawn again after a save keep it. */
function sortable(root, config) {
	root.addEventListener('keydown', function(ev) {
		var h = ev.target.closest && ev.target.closest('.drag-handle');
		if (!h || ['ArrowUp', 'ArrowDown', 'Enter', ' '].indexOf(ev.key) < 0) return;
		var row = h.closest('tr.cbi-section-table-row');
		if (!row || !row.getAttribute('data-sid')) return;
		ev.preventDefault();
		var body = row.parentNode;
		var rows = Array.prototype.filter.call(body.children, function(tr) { return tr.getAttribute('data-sid'); });
		var below = ev.key !== 'ArrowUp';
		var target = rows[rows.indexOf(row) + (below ? 1 : -1)];
		if (!target) return;
		uci.move(config, row.getAttribute('data-sid'), target.getAttribute('data-sid'), below);
		body.insertBefore(row, below ? target.nextSibling : target);
		h.focus();
	});
	root.addEventListener('pointerdown', function(ev) {
		var h = ev.target.closest && ev.target.closest('.drag-handle');
		if (!h || ev.button > 0) return;
		var row = h.closest('tr.cbi-section-table-row');
		if (!row || !row.getAttribute('data-sid')) return;
		ev.preventDefault();
		var body = row.parentNode, target = null, below = false;
		row.style.opacity = '0.45';
		try { h.setPointerCapture(ev.pointerId); } catch (e) {}

		function clear() {
			var marked = body.querySelectorAll('.drag-over-above,.drag-over-below');
			for (var i = 0; i < marked.length; i++)
				marked[i].classList.remove('drag-over-above', 'drag-over-below');
		}
		/* The row the pointer is over, by height alone: whatever is drawn on
		   top of it - the row being dragged, a tooltip - does not matter. */
		function move(e) {
			clear();
			target = null;
			var rows = body.children;
			for (var i = 0; i < rows.length; i++) {
				var tr = rows[i];
				if (tr === row || !tr.getAttribute('data-sid')) continue;
				var r = tr.getBoundingClientRect();
				if (e.clientY >= r.top && e.clientY <= r.bottom) {
					below = e.clientY > r.top + r.height / 2;
					target = tr;
					break;
				}
			}
			if (target)
				target.classList.add(below ? 'drag-over-below' : 'drag-over-above');
		}
		function done() {
			h.removeEventListener('pointermove', move);
			h.removeEventListener('pointerup', done);
			h.removeEventListener('pointercancel', done);
			row.style.opacity = '';
			clear();
			if (!target) return;
			uci.move(config, row.getAttribute('data-sid'), target.getAttribute('data-sid'), below);
			body.insertBefore(row, below ? target.nextSibling : target);
		}
		h.addEventListener('pointermove', move);
		h.addEventListener('pointerup', done);
		h.addEventListener('pointercancel', done);
	});

	/* The browser's own drag and drop, and LuCI's handlers for it, kept off
	   the handle: two kinds of drag at once would fight over the row. */
	function tame() {
		var hs = root.querySelectorAll('.drag-handle');
		for (var i = 0; i < hs.length; i++) {
			hs[i].setAttribute('draggable', 'false');
			hs[i].setAttribute('tabindex', '0');
			hs[i].setAttribute('role', 'button');
			hs[i].setAttribute('aria-label', _('Drag to reorder') + '. ' + _('Use arrow keys to reorder; Enter moves down'));
			hs[i].style.touchAction = 'none';
		}
	}
	tame();
	new MutationObserver(tame).observe(root, { childList: true, subtree: true });
	root.addEventListener('dragstart', function(ev) {
		if (ev.target.closest && ev.target.closest('.drag-handle')) ev.preventDefault();
	}, true);
	return root;
}

function ms(n) {
	return n + ' ' + _('ms');
}

/* "1.1.0-r1" as the banner shows it: v1.1.0-r1 in English, and in Persian
   words - نسخه 1.1.0 ویرایش 1. */
function versionText(v) {
	if (!v) return '';
	if (i18n.get() !== 'fa') return 'v' + v;
	var m = String(v).match(/^(.*?)-r(\d+)$/);
	return m ? _('Version %s, revision %s').format(m[1], m[2]) : _('Version %s, revision %s').format(v, '1');
}

function themeMode() {
	var saved = null;
	try { saved = localStorage.getItem('zirgozar-theme'); } catch (e) {}
	return saved === 'dark' || saved === 'light' ? saved : 'auto';
}

/* Sample native LuCI widgets outside our styled subtree. This also supports
   themes that predate CSS custom properties. Never change the host theme. */
function followTheme(root) {
	var attached = false;
	function sync() {
		if (!root.isConnected) {
			if (attached) {
				secondTimer.remove(sync);
				if (!document.querySelector('.mk')) {
					['pwp-active', 'pwp-follow', 'pwp-dark', 'pwp-fa'].forEach(function(name) { document.body.classList.remove(name); });
				}
			}
			return;
		}
		attached = true;
		if (root.zgzSyncHeader) root.zgzSyncHeader();
		var automatic = themeMode() === 'auto';
		root.classList.toggle('mk-follow', automatic);
		document.body.classList.toggle('pwp-follow', automatic);
		if (!automatic) return;
		var probe = E('div', { 'class': 'cbi-section', 'style': 'position:absolute;visibility:hidden;pointer-events:none' });
		var button = E('button', { 'class': 'cbi-button cbi-button-apply', 'type': 'button' });
		var input = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'tabindex': '-1' });
		probe.appendChild(button);
		probe.appendChild(input);
		(root.parentElement || document.body).appendChild(probe);
		function opaque(color) {
			return color && color !== 'transparent' && !/rgba\([^)]*,\s*0\s*\)/.test(color);
		}
		var host = root.parentElement, background;
		while (host && !opaque(background = getComputedStyle(host).backgroundColor)) host = host.parentElement;
		background = opaque(background) ? background : 'rgb(255, 255, 255)';
		var style = getComputedStyle(probe), panel = style.backgroundColor;
		var control = getComputedStyle(input), action = getComputedStyle(button);
		var text = style.color, accent = action.backgroundColor;
		/* Some themes use tonal buttons for Apply. Resolve their primary and
		   surface tokens separately so selected tabs retain enough contrast. */
		var swatch = E('span', { 'style': 'background:var(--brand,var(--primary-color-high,var(--primary,' + accent + ')));color:var(--on-brand,var(--on-primary-color,var(--on-primary,' + action.color + ')))' });
		probe.appendChild(swatch);
		var primary = getComputedStyle(swatch);
		var surface = E('span', { 'style': 'background:var(--material3-card-background,' + panel + ');color:var(--on-surface,' + text + ')' });
		probe.appendChild(surface);
		var surfaceStyle = getComputedStyle(surface);
		panel = surfaceStyle.backgroundColor;
		text = surfaceStyle.color;
		accent = primary.backgroundColor;
		function pixels(color) {
			var match = color.match(/^rgba?\(([^)]+)\)/);
			if (match) return match[1].match(/[\d.]+/g).slice(0, 3).map(Number);
			/* Resolve lab()/oklch() through the browser's colour engine. */
			var canvas = document.createElement('canvas');
			canvas.width = canvas.height = 1;
			var context = canvas.getContext('2d', { willReadFrequently: true });
			if (!context) return null;
			context.fillStyle = color;
			context.fillRect(0, 0, 1, 1);
			return Array.prototype.slice.call(context.getImageData(0, 0, 1, 1).data, 0, 3);
		}
		function contrast(a, b) {
			function luminance(rgb) {
				return rgb.reduce(function(sum, value, index) {
					value /= 255;
					return sum + [0.2126, 0.7152, 0.0722][index] * (value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4));
				}, 0);
			}
			var x = luminance(a), y = luminance(b);
			return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
		}
		var panelPixels = pixels(opaque(panel) ? panel : background);
		var accentPixels = pixels(opaque(accent) ? accent : '#5e72e4');
		var onAccent = primary.color, onPixels = pixels(onAccent);
		/* Older themes use white buttons with coloured text. Their text is
		   the accent; treating the white surface as primary hides our tabs. */
		if (panelPixels && accentPixels && onPixels && contrast(accentPixels, panelPixels) < 1.6 && contrast(onPixels, panelPixels) >= 3) {
			var oldAccent = accent, oldPixels = accentPixels;
			accent = onAccent; onAccent = oldAccent;
			accentPixels = onPixels;
			onPixels = oldPixels;
		}
		if (accentPixels && onPixels && contrast(accentPixels, onPixels) < 4.5) {
			onAccent = contrast(accentPixels, [0, 0, 0]) > contrast(accentPixels, [255, 255, 255]) ? '#000' : '#fff';
		}
		var ink = accentPixels && accentPixels.slice(), textPixels = pixels(text);
		if (ink && panelPixels && textPixels) {
			var tonalPixels = panelPixels.map(function(value, index) { return value * 0.88 + accentPixels[index] * 0.12; });
			for (var step = 0; step < 20 && Math.min(contrast(ink, panelPixels), contrast(ink, tonalPixels)) < 4.6; step++) {
				ink = ink.map(function(value, index) { return value * 0.85 + textPixels[index] * 0.15; });
			}
		}
		var values = { bg: background, panel: opaque(panel) ? panel : background,
			text: text, line: style.borderTopColor, soft: opaque(panel) ? panel : background,
			accent: opaque(accent) ? accent : '#5e72e4', 'on-accent': onAccent,
			'accent-ink': ink ? 'rgb(' + ink.map(Math.round).join(', ') + ')' : text,
			'card-radius': style.borderRadius, 'card-padding': parseFloat(style.padding) > 0 ? style.padding : '20px',
			'card-shadow': style.boxShadow, 'button-radius': action.borderRadius,
			'button-padding': action.padding, 'button-size': action.fontSize,
			'button-weight': action.fontWeight, 'control-radius': control.borderRadius,
			'control-bg': opaque(control.backgroundColor) ? control.backgroundColor : background,
			'control-line': control.borderTopColor, 'font': style.fontFamily,
			'font-size': style.fontSize };
		Object.keys(values).forEach(function(key) {
			var name = '--zgz-' + key;
			if (root.style.getPropertyValue(name) !== values[key]) {
				root.style.setProperty(name, values[key]);
				document.body.style.setProperty(name, values[key]);
			}
		});
		probe.remove();
		var rgb = panelPixels;
		var dark = rgb ? (0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2]) < 128 : false;
		root.classList.toggle('mk-dark', dark);
		document.body.classList.toggle('pwp-dark', dark);
		if (root.zgzPaintTheme) root.zgzPaintTheme();
		if (root.zgzSyncHeader) root.zgzSyncHeader();
	}
	secondTimer.add(sync);
	return sync;
}

function uptimeText(seconds) {
	if (seconds == null || !isFinite(Number(seconds)) || Number(seconds) < 0) return '-';
	var total = Math.floor(Number(seconds)), days = Math.floor(total / 86400);
	var pad = function(n) { return ('0' + n).slice(-2); };
	return (days ? days + ' ' + _(days === 1 ? 'day' : 'days') + ' ' : '') +
		pad(Math.floor(total / 3600) % 24) + ':' + pad(Math.floor(total / 60) % 60) + ':' + pad(total % 60);
}

/* A one-second timer of its own, not LuCI's poll: the poll can be paused
   from the LuCI header and is not running on every page, and the clock in
   the header has to keep going wherever it is shown. */
var secondTimer = {
	ids: [],
	add: function(fn) { this.ids.push([ fn, window.setInterval(fn, 1000) ]); },
	remove: function(fn) {
		this.ids = this.ids.filter(function(e) {
			if (e[0] !== fn) return true;
			window.clearInterval(e[1]);
			return false;
		});
	}
};

/* The router's uptime, counted on in the page every second and asked of the
   router again once a minute - so it runs on every page, by itself, and a
   reboot shows within the minute. */
function uptimeTicker(node, read, clock, scheduler) {
	var seconds = null, sampled = 0, synced = clock(), attached = false, pending = false;
	function sync(value) {
		if (value == null || !isFinite(Number(value)) || Number(value) < 0) return;
		seconds = Number(value); sampled = clock(); synced = sampled;
		node.textContent = uptimeText(seconds);
	}
	function tick() {
		if (!node.isConnected) {
			if (attached) scheduler.remove(tick);
			return;
		}
		attached = true;
		var now = clock();
		if (seconds != null) node.textContent = uptimeText(seconds + (now - sampled) / 1000);
		if (pending || now - synced < 60000) return;
		pending = true; synced = now;
		return read().then(function(st) { if (st) sync(st.uptime); }).catch(function() {}).then(function() { pending = false; });
	}
	scheduler.add(tick, 1);
	return sync;
}

function matchControlHeight(control, reference) {
	var height = reference.getBoundingClientRect().height;
	if (height > 0 && control.style.height !== height + 'px')
		control.style.setProperty('height', height + 'px', 'important');
}

function languagePicker() {
	var current = i18n.get();
	var names = i18n.languages();
	var codes = Object.keys(names);
	var label = _('Language');
	names.zh = '中文';

	function save(code, control) {
		if (code === current || control.disabled) return;
		control.disabled = true;
		return callAction('set_lang', code).then(function(result) {
			if (result && result.error) throw new Error(result.error);
			location.reload();
		}).catch(function(error) {
			control.disabled = false;
			if (control.tagName === 'SELECT') control.value = current;
			ui.addNotification(null, E('p', {}, error.message));
		});
	}

	if (!HTMLElement.prototype.showPopover) {
		var select = E('select', { 'class': 'mk-language', 'aria-label': label,
			'change': function(ev) { save(ev.currentTarget.value, ev.currentTarget); }
		}, codes.map(function(code) {
			return E('option', { 'value': code, 'lang': code, 'selected': current === code ? '' : null }, names[code]);
		}));
		return { trigger: select, elements: [ select ] };
	}

	var abbreviations = { en: 'EN', fa: 'فا', zh: '中', ru: 'РУ' };
	var id = 'zgz-language-menu';
	var trigger = E('button', {
		'type': 'button', 'class': 'mk-language', 'dir': 'ltr', 'popovertarget': id,
		'aria-label': label + ' (' + names[current] + ')', 'title': label
	}, [ icon('globe'), E('span', { 'lang': current }, abbreviations[current]) ]);
	var menu = E('div', { 'id': id, 'class': 'mk-language-menu', 'popover': 'auto',
		'role': 'group', 'aria-label': label
	}, codes.map(function(code) {
		return E('button', { 'type': 'button', 'class': 'mk-language-option', 'lang': code, 'dir': 'auto',
			'aria-current': current === code ? 'true' : null,
			'click': function() {
				menu.hidePopover();
				save(code, trigger);
			}
		}, names[code]);
	}));

	function position() {
		var bounds = trigger.getBoundingClientRect();
		var viewport = document.documentElement;
		var width = Math.min(250, viewport.clientWidth - 16);
		var below = viewport.clientHeight - bounds.bottom - 16;
		var above = bounds.top - 16;
		var openAbove = below < 166 && above > below;
		var start = current === 'fa' ? bounds.right - width : bounds.left;
		menu.style.width = width + 'px';
		menu.style.left = Math.max(8, Math.min(start, viewport.clientWidth - width - 8)) + 'px';
		menu.style.top = openAbove ? 'auto' : bounds.bottom + 8 + 'px';
		menu.style.bottom = openAbove ? viewport.clientHeight - bounds.top + 8 + 'px' : 'auto';
		menu.style.maxHeight = Math.max(0, openAbove ? above : below) + 'px';
	}
	menu.addEventListener('beforetoggle', function(ev) {
		if (ev.newState === 'open') {
			position();
			window.addEventListener('resize', position);
			document.addEventListener('scroll', position, true);
		} else {
			window.removeEventListener('resize', position);
			document.removeEventListener('scroll', position, true);
		}
	});
	return { trigger: trigger, elements: [ trigger, menu ] };
}

function hero(root, version) {
	function themeBtn(mode, text, ico) {
		return E('button', { 'type': 'button', 'class': 'mk-btn glass', 'aria-label': text, 'title': text, 'click': function() {
			var dark = mode === 'dark';
			try { localStorage.setItem('zirgozar-theme', mode); } catch (e) {}
			root.classList.toggle('mk-follow', mode === 'auto');
			document.body.classList.toggle('pwp-follow', mode === 'auto');
			root.classList.toggle('mk-dark', dark);
			/* The edit window is drawn outside the page and takes its
			   colours from here. */
			document.body.classList.toggle('pwp-dark', dark);
			paint();
			if (root.zgzSyncTheme) root.zgzSyncTheme();
		} }, [ icon(ico) ]);
	}
	var auto = themeBtn('auto', _('Follow LuCI theme'), 'monitor');
	var light = themeBtn('light', _('Light'), 'sun'), dark = themeBtn('dark', _('Dark'), 'moon');
	function paint() {
		[auto, light, dark].forEach(function(button, index) {
			var selected = themeMode() === ['auto', 'light', 'dark'][index];
			button.classList.toggle('mk-seg-on', selected);
			button.setAttribute('aria-pressed', String(selected));
		});
	}
	root.zgzPaintTheme = paint;
	paint();

	var language = languagePicker();

	var ver = E('span', { 'class': 'mk-version', 'id': 'pwp-version' }, versionText(version || BUILD));
	var uptime = E('span', { 'class': 'mk-uptime-value', 'id': 'pwp-uptime', 'dir': 'auto' }, '-');
	var syncUptime = uptimeTicker(uptime, callState, function() { return Date.now(); }, secondTimer);
	callState().then(function(st) {
		if (st) syncUptime(st.uptime);
		if (!st || !st.version) return;
		var installedVersion = versionText(st.version);
		if (ver.textContent !== installedVersion) ver.textContent = installedVersion;
		freshen(st.version, st.ui);
	}).catch(function() {});

	var heroLogo = projectLogo('zgz-hero-logo', [
		logoImg('logo-light.png', 60, 'zgz-logo-inverse'),
		logoImg('logo.png', 60, 'zgz-logo-normal')
	]);

	var themes = E('div', { 'class': 'mk-seg mk-theme-switch', 'role': 'group', 'aria-label': _('Display mode') }, [ auto, light, dark ]);
	root.zgzSyncHeader = function() { matchControlHeight(language.trigger, themes); };
	return E('div', { 'class': 'mk-hero' }, [
		E('div', { 'class': 'mk-brand' }, [ E('div', {}, [
			E('h2', { 'aria-label': 'Zirgozar' }, [ heroLogo, ver ]),
			E('p', {}, _('A total VPN manger for your router'))
		]) ]),
		E('div', { 'class': 'mk-row mk-hero-controls' }, [
			themes,
			E('div', { 'class': 'mk-language-column' }, language.elements.concat([
				E('div', { 'class': 'mk-uptime' }, [ E('span', {}, _('Uptime')), uptime ])
			]))
		])
	]);
}

/* Navigation shared by all Zirgozar pages. */
var PAGES = [
	[ 'settings',  'home',     'Home' ],
	[ 'nodes',     'layers',   'Configs' ],
	[ 'subscribe', 'rss',      'Subscriptions' ],
	[ 'other',     'grid',     'Other Settings' ],
	[ 'appearance','sliders', 'Apearance' ],
	[ 'update',    'download', 'App Update' ],
	[ 'traffic',   'shield',   'Rule Manage' ],
	[ 'geoview',   'globe',    'Geoview' ],
	[ 'server',    'server',   'Server Mode' ],
	[ 'acl',      'lock',     'Access Control' ],
	[ 'users',    'users',    'User Management' ],
	[ 'log',      'book',     'Runtime Logs' ]
];

/* Cache read-only choice lists across page navigation. Never cache UCI
   settings or action results; callers supply a configuration revision for
   lists whose contents depend on saved settings. */
var infoRequests = {};
function infoRevision(configs) {
	var text = JSON.stringify((configs || ['zirgozar']).map(function(config) { return uci.sections(config); }));
	var hash = 2166136261;
	for (var i = 0; i < text.length; i++) hash = Math.imul(hash ^ text.charCodeAt(i), 16777619);
	return String(hash >>> 0);
}
function loadInfo(key, request, revision) {
	var storageKey = 'zirgozar.info.v1.' + key;
	var identity = storageKey + ':' + (revision || '');
	if (infoRequests[identity]) return infoRequests[identity];
	try {
		var saved = JSON.parse(window.sessionStorage.getItem(storageKey) || 'null');
		if (saved && saved.revision === (revision || '') && Date.now() - saved.time >= 0 && Date.now() - saved.time < 15000)
			return Promise.resolve(saved.value);
	} catch (e) {}
	var pending = Promise.resolve().then(request).then(function(value) {
		if (value && !value.error) {
			try { window.sessionStorage.setItem(storageKey, JSON.stringify({time:Date.now(), revision:revision || '', value:value})); } catch (e) {}
		}
		return value;
	}).finally(function() { delete infoRequests[identity]; });
	infoRequests[identity] = pending;
	return pending;
}

function sidebar(root) {
	var here = (L.env.dispatchpath || [])[3] || 'settings';
	here = ({ overview: 'settings', node: 'nodes', shunt_rule: 'traffic' })[here] || here;
	var storageKey = 'zirgozar.sidebar.pinned';
	var pinned = false;
	try { pinned = window.localStorage.getItem(storageKey) === '1'; } catch (e) {}

	var pin = E('button', { 'type': 'button', 'class': 'mk-sidebar-button mk-sidebar-pin',
		'aria-label': _('Pin sidebar'), 'title': _('Pin sidebar') }, icon('pin'));
	function setPinned(value) {
		pinned = value;
		root.classList.toggle('mk-sidebar-pinned', value);
		pin.setAttribute('aria-pressed', String(value));
	}
	setPinned(pinned);
	pin.addEventListener('click', function() {
		setPinned(!pinned);
		try { window.localStorage.setItem(storageKey, pinned ? '1' : '0'); } catch (e) {}
	});

	var toggle = E('button', { 'type': 'button', 'class': 'mk-sidebar-button mk-sidebar-toggle',
		'aria-controls': 'zgz-sidebar-panel', 'aria-expanded': 'false', 'aria-label': _('Open menu') }, icon('menu'));
	var close = E('button', { 'type': 'button', 'class': 'mk-sidebar-button mk-sidebar-close',
		'aria-label': _('Close menu') }, icon('close'));
	var backdrop = E('div', { 'class': 'mk-sidebar-backdrop', 'aria-hidden': 'true' });
	var panel = E('aside', { 'id': 'zgz-sidebar-panel', 'class': 'mk-sidebar-panel' }, [
		E('div', { 'class': 'mk-sidebar-brand' }, [
			projectLogo('', [
				logoImg('logo.png', 29, 'mk-sidebar-logo-dark'),
				logoImg('logo-light.png', 29, 'mk-sidebar-logo-light')
			]),
			E('span', { 'class': 'mk-sidebar-label' }, i18n.get() === 'fa' ? 'زیرگذر' : 'Zirgozar'),
			pin, close
		]),
		E('nav', { 'class': 'mk-sidebar-links', 'aria-label': _('Zirgozar navigation') }, PAGES.map(function(p) {
			var label = _(p[2]);
			return E('a', {
				'class': 'mk-sidebar-link',
				'aria-current': p[0] === here ? 'page' : null,
				'aria-label': label,
				'title': label,
				'href': L.url('admin', 'services', 'zirgozar', p[0])
			}, [ icon(p[1]), E('span', { 'class': 'mk-sidebar-label' }, label) ]);
		}))
	]);
	root.zgzRevealMenuLink = function() {
		if (!root.classList.contains('mk-menu-horizontal')) return;
		var current = panel.querySelector('[aria-current=page]');
		if (!current) return;
		var nav = current.parentElement;
		if (nav.scrollWidth <= nav.clientWidth) return;
		var linkBox = current.getBoundingClientRect(), navBox = nav.getBoundingClientRect();
		nav.scrollLeft += Math.min(0, linkBox.left - navBox.left) + Math.max(0, linkBox.right - navBox.right);
	};
	function setOpen(open, restoreFocus) {
		if (!open && !root.classList.contains('mk-sidebar-open')) return;
		root.classList.toggle('mk-sidebar-open', open);
		toggle.setAttribute('aria-expanded', String(open));
		if (open) window.requestAnimationFrame(function() {
			if (root.classList.contains('mk-sidebar-open')) close.focus();
		});
		else if (restoreFocus) toggle.focus();
	}
	root.zgzCloseMenu = function() { setOpen(false, true); };
	toggle.addEventListener('click', function() { setOpen(true); });
	close.addEventListener('click', root.zgzCloseMenu);
	backdrop.addEventListener('click', root.zgzCloseMenu);
	panel.addEventListener('keydown', function(ev) {
		if (!root.classList.contains('mk-sidebar-open')) return;
		if (ev.key === 'Escape') {
			ev.preventDefault();
			root.zgzCloseMenu();
		}
		if (ev.key === 'Tab') {
			var lastLink = panel.querySelector('.mk-sidebar-link:last-child');
			if (ev.shiftKey && ev.target === close) {
				ev.preventDefault();
				lastLink.focus();
			}
			else if (!ev.shiftKey && ev.target === lastLink) {
				ev.preventDefault();
				close.focus();
			}
		}
	});
	return E('div', { 'class': 'mk-sidebar' }, [toggle, backdrop, panel]);
}

function footer() {
	return E('div', { 'class': 'mk-footer' }, [
		projectLogo('', [
			logoImg('logo.png', 26, 'mk-logo-dark'),
			logoImg('logo-light.png', 26, 'mk-logo-light')
		]),
		E('div', {}, 'Zirgozar · Copyright © 2026 dreamboxone · GNU AGPLv3 · ' + _('No warranty')),
		E('a', { 'href': 'https://t.me/routekernel1', 'target': '_blank', 'rel': 'noopener noreferrer', 'class': 'mk-link' },
			[ icon('send'), 'Telegram · t.me/routekernel1' ]),
		/* The AGPL asks that people using this over a network can get its
		   source. This is where it is. */
		E('a', { 'href': PROJECT_URL, 'target': '_blank', 'rel': 'noopener noreferrer', 'class': 'mk-link' },
			[ icon('code'), _('Source code') ])
	]);
}

/* page(children, { version: '1.1.0' })

   The shared shell places the sidebar next to the banner, view and footer. The right-to-left box for Persian is i18n's, inside
   this one. */
function optionHelp(root) {
	var active = null, connected = false;
	function close() {
		if (!active) return;
		active.open = false;
		active.querySelector('summary').setAttribute('aria-expanded', 'false');
		active = null;
	}
	function enhance(scope) {
		scope.querySelectorAll('input.cbi-input-password, input[type="password"]').forEach(function(input) {
			if (input.hasAttribute('data-zgz-secret')) return;
			var button = input.nextElementSibling;
			if (button && (!button.matches('button.cbi-button-neutral') || !/^[*∗]$/.test(button.textContent.trim())))
				button = null;
			input.setAttribute('data-zgz-secret', '');
			input.type = 'password';
			var toggle = E('button', { 'class': 'zgz-secret-toggle', 'type': 'button' });
			function paint() {
				var visible = input.type === 'text';
				var label = visible ? _('Hide value') : _('Show value');
				toggle.title = label;
				toggle.setAttribute('aria-label', label);
				toggle.setAttribute('aria-pressed', String(visible));
				toggle.replaceChildren(icon(visible ? 'eye' : 'eye-off'));
			}
			toggle.addEventListener('click', function() {
				input.type = input.type === 'password' ? 'text' : 'password';
				paint();
			});
			paint();
			if (button) button.replaceWith(toggle);
			else {
				var group = E('span', { 'class': 'zgz-secret-group' });
				input.replaceWith(group);
				group.append(input, toggle);
			}
		});
		scope.querySelectorAll('.cbi-value-description').forEach(function(desc) {
			if (desc.closest('.zgz-help') || !desc.textContent.trim()) return;
			var row = desc.closest('.cbi-value, .zgz-routing-control');
			var label = row && row.querySelector('.cbi-value-title, .zgz-routing-title');
			if (!label && desc.classList.contains('zgz-section-help')) {
				var section = desc.closest('.cbi-section');
				label = section && section.querySelector('h3');
			}
			if (!label && desc.classList.contains('zgz-card-help')) {
				var card = desc.closest('.mk-card');
				label = card && card.querySelector('.mk-card-title > span:last-child');
			}
			var existingHelp = label && label.querySelector('.zgz-help');
			if (existingHelp) {
				existingHelp.querySelector('.zgz-help-content').appendChild(desc);
				return;
			}
			var help = E('details', { 'class': 'zgz-help' });
			var summary = E('summary', { 'aria-label': _('Option help'), 'aria-expanded': 'false' }, i18n.get() === 'fa' ? '؟' : '?');
			help.appendChild(summary);
			desc.classList.add('zgz-help-content');
			if (label) {
				var labelText = E('span', { 'class': 'zgz-help-label' });
				while (label.firstChild) labelText.appendChild(label.firstChild);
				label.appendChild(labelText);
				label.appendChild(help);
				label.classList.add('zgz-has-help');
			}
			else desc.parentNode.insertBefore(help, desc);
			help.appendChild(desc);
			summary.addEventListener('click', function(ev) {
				ev.preventDefault(); ev.stopPropagation();
				var opening = !help.open;
				close();
				if (opening) {
					help.open = true; active = help;
					summary.setAttribute('aria-expanded', 'true');
					var anchor = summary.getBoundingClientRect();
					var box = desc.getBoundingClientRect();
					desc.style.left = Math.max(16, Math.min(i18n.get() === 'fa' ? anchor.right - box.width : anchor.left, window.innerWidth - box.width - 16)) + 'px';
					desc.style.top = Math.max(16, anchor.bottom + 8 + box.height <= window.innerHeight - 16 ? anchor.bottom + 8 : anchor.top - box.height - 8) + 'px';
				}
			});
		});
	}
	function outside(ev) { if (active && !active.contains(ev.target)) close(); }
	function scroll(ev) { if (active && !active.contains(ev.target)) close(); }
	function escape(ev) {
		if (ev.key === 'Escape' && active) {
			var summary = active.querySelector('summary'); close(); summary.focus();
		}
	}
	var observer = new MutationObserver(function() {
		if (root.isConnected) connected = true;
		else if (connected) {
			close(); observer.disconnect();
			document.removeEventListener('click', outside);
			document.removeEventListener('keydown', escape);
			document.removeEventListener('scroll', scroll, true);
			window.removeEventListener('resize', close);
			return;
		}
		enhance(root);
		var modal = document.querySelector('#modal_overlay > .modal');
		if (modal) enhance(modal);
	});
	enhance(root);
	observer.observe(document.body, { childList: true, subtree: true });
	document.addEventListener('click', outside);
	document.addEventListener('keydown', escape);
	document.addEventListener('scroll', scroll, true);
	window.addEventListener('resize', close);
}

var sharedFrame = null, sharedContent = null;
var menuLayoutKey = 'zirgozar.menu.layout';
var menuLayout = 'vertical';
try {
	if (window.localStorage.getItem(menuLayoutKey) === 'horizontal') menuLayout = 'horizontal';
} catch (e) {}

function setMenuLayout(layout) {
	if (layout !== 'horizontal' && layout !== 'vertical') return;
	menuLayout = layout;
	try { window.localStorage.setItem(menuLayoutKey, layout); } catch (e) {}
	if (sharedFrame) {
		sharedFrame.zgzCloseMenu();
		sharedFrame.zgzPlaceMenu();
		sharedFrame.zgzRevealMenuLink();
	}
}

function page(children, opts) {
	function scrollToSection() {
		var id = window.location.hash.slice(1);
		if (!/^(?:zgz-connection-check-settings|cbi-zirgozar-config-(?:node|stats_enabled)|pwp-cores)$/.test(id)) return;
		window.requestAnimationFrame(function() {
			var section = document.getElementById(id);
			if (section) section.scrollIntoView({ block: 'start' });
		});
	}
	if (sharedFrame && sharedFrame.isConnected && sharedContent) {
		sharedFrame.zgzCloseMenu();
		var content = E('div', {'class':'zgz-page-content'}, i18n.page(children));
		sharedContent.replaceWith(content);
		sharedContent = content;
		optionHelp(content);
		scrollToSection();
		return sharedFrame;
	}
	opts = opts || {};
	var fa = i18n.get() === 'fa';
	/* Kept out of sight until its stylesheet has arrived. Drawn before, it is
	   a page of full-size icons and bare text for a moment, which reads as
	   broken rather than as loading. A stylesheet that never comes still lets
	   the page be seen after a second and a half. */
	var root = E('div', { 'class': 'mk mk-page-shell', 'lang': i18n.get(), 'dir': fa ? 'rtl' : 'ltr', 'style': 'visibility:hidden' });
	function show() {
		if (root.style.visibility === 'hidden') scrollToSection();
		root.style.visibility = '';
		if (root.zgzRevealMenuLink) root.zgzRevealMenuLink();
	}
	root.appendChild(E('link', {
		'rel': 'stylesheet',
		'href': L.resource('zirgozar/theme.css') + '?v=' + BUILD,
		'load': show,
		'error': show
	}));
	root.appendChild(iconPaint());
	window.setTimeout(show, 1500);
	var dark = themeMode() === 'dark';
	if (dark) root.classList.add('mk-dark');
	/* For what LuCI draws outside the page: the edit window and the Save bar
	   take the page's language, typeface and colours from these. */
	document.body.classList.toggle('pwp-dark', dark);
	document.body.classList.toggle('pwp-fa', fa);
	document.body.classList.add('pwp-active');
	sharedContent = E('div', {'class':'zgz-page-content'}, i18n.page(children));
	var menu = sidebar(root);
	var main = E('div', { 'class': 'mk-page-main' }, [hero(root, opts.version), sharedContent, footer()]);
	root.appendChild(main);
	root.zgzPlaceMenu = function() {
		var horizontal = menuLayout === 'horizontal';
		root.classList.toggle('mk-menu-horizontal', horizontal);
		if (horizontal) main.insertBefore(menu, sharedContent);
		else root.insertBefore(menu, main);
	};
	root.zgzPlaceMenu();
	root.zgzSyncTheme = followTheme(root);
	optionHelp(sharedContent);
	sharedFrame = root;
	window.setTimeout(root.zgzSyncTheme, 0);
	return root;
}

/* A button whose own arrow turns for as long as a job it started runs on the
   router, in place of a sentence saying it is running. The job is waited for
   to start - a few seconds at most - and then to end; five minutes is the
   most it waits. done() runs once it has. */
function spinWhileBusy(b, done) {
	var started = Date.now(), seen = false;
	b.zgzBusy = true;
	b.classList.add('mk-running');
	b.disabled = true;
	function stop() {
		b.zgzBusy = false;
		b.classList.remove('mk-running');
		b.disabled = false;
		if (done) return Promise.resolve(done()).catch(function() {});
	}
	function check() {
		return callState().then(function(st) {
			var busy = !!(st && st.job);
			if (busy) seen = true;
			var waited = Date.now() - started;
			if ((!busy && (seen || waited > 5000)) || waited > 300000)
				return stop();
			window.setTimeout(check, 1500);
		}, function() { window.setTimeout(check, 3000); });
	}
	window.setTimeout(check, 700);
}

/* checkboxes(option)

   A MultiValue drawn as a row of tick boxes, one for each value, as
   Protocol and Inbound Tag are drawn - rather than LuCI's drop-down,
   which some LuCI versions show as a list to Ctrl-click in. What is ticked is
   read straight from the boxes, so it works in a page and in a dialog. */
function checkboxes(o) {
	o.renderWidget = function(section_id, option_index, cfgvalue) {
		var value = L.toArray(cfgvalue != null ? cfgvalue : this.default);
		/* LuCI leaves the choice lists unset when no values were added. */
		var keys = this.keylist || [], labels = this.vallist || [];
		var box = E('div', { 'id': this.cbid(section_id), 'class': 'zgz-checks',
			'style': 'display:flex;flex-wrap:wrap;gap:8px 18px;align-items:center;padding:6px 0' });
		for (var i = 0; i < keys.length; i++) {
			var k = keys[i];
			box.appendChild(E('label', { 'style': 'display:inline-flex;align-items:center;gap:8px;cursor:pointer;margin:0' }, [
				E('input', { 'type': 'checkbox', 'class': 'zgz-tick', 'value': k,
					'checked': value.indexOf(k) >= 0 ? '' : null }),
				E('span', {}, String(labels[i] == null ? k : labels[i]))
			]));
		}
		return box;
	};
	o.formvalue = function(section_id) {
		var box = document.getElementById(this.cbid(section_id));
		if (!box) return this.cfgvalue(section_id);
		return Array.prototype.map.call(box.querySelectorAll('input[type=checkbox]:checked'),
			function(c) { return c.value; });
	};
	return o;
}

/* Older cached node views called this shared entry point. Keep them usable
   while the current view owns its picker and no longer needs a new UI API. */
function nodePicker(o) { return checkboxes(o); }

/* What a config needs that the router lacks, said with the buttons that
   install it right there, rather than "go to App Update". The core names are
   the ones the router says, mapped to what it installs them by; the router
   packages go in one press, as Router requirements does. The install is a job
   on the router: the button turns until the job is over, and then says how
   it went - the router's own message if it left one. One install at a time:
   two package managers at once wait on each other's lock. */
var CORE_IDS = { 'sing-box': 'sing-box', 'sing-box-lx': 'sing-box-lx', 'Mihomo': 'mihomo',
	'shadowsocks-rust': 'sslocal', 'Vwarp': 'vwarp', 'warp-plus': 'warp-plus',
	'Aether': 'aether', 'OpenVPN': 'openvpn' };
var installing = false;

function installJob(action, arg, out) {
	if (installing) {
		out.className = 'pwp-note warn';
		out.textContent = _('Another install is still running. Try again when it is done.');
		return Promise.resolve();
	}
	installing = true;
	out.className = 'pwp-note info';
	out.textContent = _('Installing. This needs a working connection and may take a minute.');
	var started = Date.now();
	var finish = function(text, kind) {
		installing = false;
		out.className = 'pwp-note ' + kind;
		out.textContent = text;
	};
	return callAction(action, arg || '').then(function(r) {
		if (r && r.error) return finish(_(r.error), 'error');
		return new Promise(function(resolve) {
			var look = function() {
				callState().then(function(st) {
					/* A job may not have begun by the first look. */
					if ((st && st.job) || Date.now() - started < 4000) {
						if (Date.now() - started < 900000) return window.setTimeout(look, 3000);
					}
					if (st && st.message) finish(_(st.message), 'warn');
					else finish(_('Installed.'), 'ok');
					resolve();
				}).catch(function() { window.setTimeout(look, 3000); });
			};
			window.setTimeout(look, 2000);
		});
	}).catch(function(e) {
		finish(String(e && e.message || e), 'error');
	});
}

/* installNotice(text, cores, packages): cores and packages are lists. */
function installNotice(text, cores, packages) {
	return E('div', { 'class': 'pwp-install' }, [
		E('p', { 'style': 'margin:0 0 8px' }, text),
		installButtons(cores, packages) || ''
	]);
}

/* The buttons alone, with the line under them that says how it went; null
   when there is nothing among them this page can install. */
function installButtons(cores, packages) {
	var out = E('div', { 'class': 'pwp-note', 'role': 'status', 'style': 'display:block;margin-top:8px' });
	var buttons = [];
	(cores || []).forEach(function(c) {
		if (CORE_IDS[c])
			buttons.push(btn(_('Install %s').format(c), 'primary', function() {
				return installJob('core_install', CORE_IDS[c], out);
			}, 'download'));
	});
	if (packages && packages.length)
		buttons.push(btn(_('Install router packages'), 'primary', function() {
			return installJob('deps_install', '', out);
		}, 'download'));
	if (!buttons.length) return null;
	out.style.display = 'none';
	var show = function() { out.style.display = 'block'; };
	buttons.forEach(function(b) { b.addEventListener('click', show); });
	return E('div', {}, [
		E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap' }, buttons),
		out
	]);
}

/* What a message from the router asks to have installed, for the buttons
   beside it: the router packages when it sends the reader to Router
   requirements, and any core it names in a sentence telling them to install
   it. Read from the message as the router wrote it, in English. */
function installsIn(message) {
	var m = String(message || ''), cores = [];
	if (!/install/i.test(m)) return null;
	Object.keys(CORE_IDS).forEach(function(c) {
		if (new RegExp('(^|[^-\\w])' + c.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '($|[^-\\w])').test(m)) cores.push(c);
	});
	var pkgs = /Router requirements/.test(m) ? [ 'router' ] : [];
	return (cores.length || pkgs.length) ? { cores: cores, packages: pkgs } : null;
}

/* The sentence for a config's missing cores and packages, or nothing. */
function needsText(cores, packages) {
	var parts = [];
	if (cores && cores.length)
		parts.push(_('This config needs %s, which is not installed.').format(cores.join(', ')));
	if (packages && packages.length)
		parts.push((parts.length ? _('It also needs these router packages: %s.')
			: _('This config needs these router packages, which are not installed: %s.')).format(packages.join(', ')));
	return parts.join(' ');
}

function listOf(s) {
	return String(s || '').split(',').filter(function(x) { return x; });
}

return baseclass.extend({
	mount: navigation.mount,
	navigate: navigation.navigate,
	loadInfo: loadInfo,
	infoRevision: infoRevision,
	installNotice: installNotice,
	installButtons: installButtons,
	installsIn: installsIn,
	needsText: needsText,
	listOf: listOf,
	spinWhileBusy: spinWhileBusy,
	checkboxes: checkboxes,
	nodePicker: nodePicker,
	icon: icon,
	btn: btn,
	copyBtn: copyBtn,
	copyText: copyText,
	card: card,
	detailsToggle: detailsToggle,
	collapseSection: collapseSection,
	metric: metric,
	bytes: bytes,
	ms: ms,
	versionText: versionText,
	uptimeText: uptimeText,
	uptimeTicker: uptimeTicker,
	note: note,
	sortable: sortable,
	getMenuLayout: function() { return menuLayout; },
	setMenuLayout: setMenuLayout,
	page: page
});
