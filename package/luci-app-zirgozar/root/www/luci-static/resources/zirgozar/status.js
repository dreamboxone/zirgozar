/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
 *
 * What is shown at the top of the Basic Settings page, and this
 * program's first page shows the same way: a row of tiles - the core and
 * whether it is running, and three sites to press for a connection check -
 * then what the tunnel is doing and through which node. Consumption stays in
 * the compact card beside the site checks.
 *
 * There is no switch here. The main switch is the one in the form below,
 * saved and applied's is; two switches for one thing is one
 * too many.
 */

'use strict';
'require baseclass';
'require rpc';
'require poll';
'require ui';
'require uci';
'require zirgozar.i18n as i18n';
'require zirgozar.ui as pui';
'require zirgozar.connectionchecks as checksites';

var _ = i18n.tr;

var callState   = rpc.declare({ object: 'luci.zirgozar', method: 'state',   expect: { '': {} } });
var callTraffic = rpc.declare({ object: 'luci.zirgozar', method: 'traffic', expect: { '': {} } });
var callCheck   = rpc.declare({ object: 'luci.zirgozar', method: 'check',
                                params: [ 'url' ], expect: { '': {} } });
var callAction  = rpc.declare({ object: 'luci.zirgozar', method: 'action',
                                params: [ 'name', 'arg' ], expect: { '': {} } });


/* The one message the reader has already read and put away. Kept for as long
   as the page is open, which is exactly as long as it needs to be: a reload
   is a fresh look at the router and the message ought to be shown again. */
var dismissed = '';
var stateRequest = 0;
var mainSwitch = null, lastState = null;

var STATE_CACHE_KEY = 'zirgozar.dashboard.state.v1';
var STATE_FIELDS = ['enabled', 'running', 'connected', 'connectivity', 'status', 'server', 'protocol', 'host', 'fixed_node',
	'core_name', 'core_version', 'core_running', 'exit_cc', 'exit_ip', 'latency_ms',
	'route_ir', 'geo_ready', 'stats_enabled', 'version'];

function cachedState() {
	try {
		var saved = JSON.parse(window.sessionStorage.getItem(STATE_CACHE_KEY) || 'null');
		if (saved && saved.state && saved.state.enabled != null && Date.now() - saved.time < 86400000)
			return Object.assign({}, saved.state, { stale: true });
	} catch (e) {}
	return null;
}

function rememberState(st) {
	if (!st || st.enabled == null) return;
	var snapshot = {};
	STATE_FIELDS.forEach(function(key) {
		if (['string', 'number', 'boolean'].indexOf(typeof st[key]) >= 0) snapshot[key] = st[key];
	});
	try { window.sessionStorage.setItem(STATE_CACHE_KEY, JSON.stringify({time: Date.now(), state: snapshot})); } catch (e) {}
}

function switchOn(value) {
	return value === true || value === 1 || /^(1|on|true|yes|enabled)$/.test(String(value));
}

function bindMainSwitch(option, section) {
	var saved = lastState && lastState.enabled != null ? switchOn(lastState.enabled) : switchOn(uci.get('zirgozar', section, 'enabled'));
	mainSwitch = { option: option, section: section, saved: saved, intent: saved, edited: false };
}

function mainSwitchChanged(value) {
	if (!mainSwitch) return;
	mainSwitch.intent = switchOn(value);
	mainSwitch.edited = mainSwitch.intent !== mainSwitch.saved;
	if (lastState) setNode('pwp-state', badge(lastState));
}

function syncMainSwitch(st) {
	lastState = st;
	if (!mainSwitch || st.enabled == null) return;
	var saved = switchOn(st.enabled), binding = mainSwitch;
	if (binding.edited && saved === binding.intent) binding.edited = false;
	binding.saved = saved;
	if (binding.edited) return;
	binding.intent = saved;
	var field, value;
	try {
		field = binding.option.getUIElement(binding.section);
		value = binding.option.formvalue(binding.section);
	} catch (e) { return; }
	if (field && value != null && switchOn(value) !== saved) field.setValue(saved ? '1' : '0');
}
var refreshListeners = false;
function savedUsagePeriod() {
	try { var p = window.localStorage.getItem('zirgozar.usage.period'); return ['today', 'week', 'month'].indexOf(p) >= 0 ? p : 'today'; } catch (e) { return 'today'; }
}
function chooseUsagePeriod(period) {
	usagePeriod = period;
	try { window.localStorage.setItem('zirgozar.usage.period', period); } catch (e) {}
	renderUsage();
}
var usagePeriod = 'today', usageData = null, usageEnabled = true;

function usageTotals(data, period) {
	if (!data) return null;
	if (period !== 'month') return data[period] || null;
	var days = data.days || [], end = Math.max.apply(null, days.map(function(d) { return Date.parse(d.d + 'T00:00:00Z') || 0; }));
	if (!(end > 0)) return null;
	return days.reduce(function(total, d) {
		var date = Date.parse(d.d + 'T00:00:00Z');
		if (date >= end - 29 * 86400000 && date <= end) {
			total.up += Math.max(0, Number(d.up) || 0);
			total.down += Math.max(0, Number(d.down) || 0);
		}
		return total;
	}, { up: 0, down: 0 });
}

function renderUsage() {
	var totals = usageEnabled ? usageTotals(usageData, usagePeriod) : null;
	var card = byId('pwp-usage-card');
	if (card) card.setAttribute('data-enabled', String(usageEnabled));
	['up', 'down', 'total'].forEach(function(key) {
		var value = totals ? (key === 'total' ? (Number(totals.up) || 0) + (Number(totals.down) || 0) : Number(totals[key]) || 0) : null;
		setNode('pwp-usage-' + key, !usageEnabled ? _('Disabled') : value == null ? '—' : (Math.max(0, value) / 1000000000).toFixed(2));
	});
	['today', 'week', 'month'].forEach(function(period) {
		var button = byId('pwp-period-' + period);
		if (button) {
			button.disabled = !usageEnabled;
			button.setAttribute('aria-selected', String(period === usagePeriod));
			button.setAttribute('tabindex', period === usagePeriod ? '0' : '-1');
		}
	});
	var panel = byId('pwp-usage-panel');
	if (panel) panel.setAttribute('aria-labelledby', 'pwp-period-' + usagePeriod);
}

function shortcut(page, label, anchor, inline) {
	return E('a', { 'class': 'pwp-check-settings-link' + (inline ? ' pwp-shortcut-inline' : ''),
		'href': L.url('admin', 'services', 'zirgozar', page) + (anchor ? '#' + anchor : ''),
		'title': label, 'aria-label': label }, pui.icon('openCorner'));
}

function usageCard() {
	var fa = i18n.get() === 'fa';
	return E('section', { 'id': 'pwp-usage-card', 'class': 'mk-card pwp-usage-card pwp-shortcut-card', 'aria-label': _('Usage (GB)') }, [
		shortcut('other', _('Traffic statistics'), 'cbi-zirgozar-config-stats_enabled'),
		E('div', { 'class': 'pwp-usage-title' }, [E('span', { 'class': 'mk-metric-ico', 'style': '--accent:#3b82f6' }, pui.icon('chart')), E('span', {}, _('Usage (GB)'))]),
		E('div', { 'class': 'pwp-usage-body' }, [
			E('div', { 'id': 'pwp-usage-panel', 'role': 'tabpanel', 'aria-labelledby': 'pwp-period-' + usagePeriod, 'class': 'pwp-usage-values', 'aria-live': 'polite' }, ['up', 'down', 'total'].map(function(key) {
				return E('div', { 'class': 'pwp-usage-value pwp-usage-' + key }, [ E('span', {}, _({ up: 'Upload', down: 'Download', total: 'Total' }[key])), E('strong', { 'id': 'pwp-usage-' + key, 'dir': 'ltr' }, '—') ]);
			})),
			E('div', { 'class': 'pwp-usage-periods', 'role': 'tablist', 'aria-orientation': 'vertical', 'aria-label': _('Period') }, ['today', 'week', 'month'].map(function(period, index) {
				return E('button', { 'id': 'pwp-period-' + period, 'type': 'button', 'role': 'tab', 'aria-controls': 'pwp-usage-panel', 'aria-selected': String(period === usagePeriod), 'tabindex': period === usagePeriod ? '0' : '-1', 'title': _(['Today', 'Last 7 days', 'Last 30 days'][index]), 'click': function() { chooseUsagePeriod(period); }, 'keydown': function(event) {
					var periods = ['today', 'week', 'month'], next;
					if (event.key === 'ArrowDown') next = (index + 1) % 3;
					else if (event.key === 'ArrowUp') next = (index + 2) % 3;
					else if (event.key === 'Home') next = 0;
					else if (event.key === 'End') next = 2;
					else return;
					event.preventDefault(); chooseUsagePeriod(periods[next]);
					var target = byId('pwp-period-' + usagePeriod); if (target) target.focus();
				} }, (fa ? ['۱ر', '۷ر', '۳۰ر'] : [_('1d'), _('1w'), _('1m')])[index]);
			}))
		])
	]);
}

function socialCheck(id, name, mark, colour, url, icon) {
	return E('button', { 'type': 'button', 'id': id, 'class': 'pwp-social-check', 'style': '--site-colour:' + colour, 'click': function() { return check(id, url); } }, [
		E('span', { 'class': 'pwp-social-icon' }, icon ? E('img', { 'src': '/luci-static/resources/zirgozar/' + icon, 'alt': '', 'aria-hidden': 'true' }) : brand(mark)), E('span', { 'class': 'pwp-social-name' }, name), E('span', { 'class': 'pwp-check-value', 'id': id + '-v' }, i18n.get() === 'fa' ? _('Connection check') : _('Check'))
	]);
}

/* The three sites' marks, drawn in one colour like every other icon on the
   page - white on the tile's own colour - rather than in their makers'. */
var BRANDS = {
	telegram: '<path d="M21.5 3.5 18 20c-.3 1.2-1 1.5-2 .9l-5.3-3.9-2.6 2.5c-.3.3-.5.5-1 .5l.4-5.4 9.8-8.8c.4-.4-.1-.6-.6-.2L4.6 13.2l-5-1.6c-1.1-.3-1.1-1.1.2-1.6L20 2.2c.9-.3 1.7.2 1.5 1.3Z"/>',
	youtube: '<rect x="2" y="5" width="20" height="14" rx="4"/><path d="M10 9l6 3-6 3z" fill="var(--panel,#fff)"/>',
	instagram:  '<path fill-rule="evenodd" d="M7 2h10a5 5 0 0 1 5 5v10a5 5 0 0 1-5 5H7a5 5 0 0 1-5-5V7a5 5 0 0 1 5-5zm0 2a3 3 0 0 0-3 3v10a3 3 0 0 0 3 3h10a3 3 0 0 0 3-3V7a3 3 0 0 0-3-3H7zm5 3.5a4.5 4.5 0 1 1 0 9 4.5 4.5 0 0 1 0-9zm0 2a2.5 2.5 0 1 0 0 5 2.5 2.5 0 0 0 0-5z"/>' +
	            '<circle cx="17.5" cy="6.5" r="1.2"/>',
	reddit:     '<path fill-rule="evenodd" d="M4 14.5a8 5.5 0 1 0 16 0a8 5.5 0 1 0-16 0zm3.7-1a1.4 1.4 0 1 0 2.8 0a1.4 1.4 0 1 0-2.8 0zm5.8 0a1.4 1.4 0 1 0 2.8 0a1.4 1.4 0 1 0-2.8 0zM8.8 16.6q3.2 2.2 6.4 0q-3.2 1.1-6.4 0z"/>' +
	            '<circle cx="4.6" cy="10.6" r="1.9"/><circle cx="19.4" cy="10.6" r="1.9"/><circle cx="18.6" cy="4.4" r="1.7"/>' +
	            '<path d="M12 9l1.3-5.2 4 .9" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/>',
	x:          '<path d="M18.901 1.153h3.68l-8.04 9.19L24 22.846h-7.406l-5.8-7.584-6.638 7.584H.474l8.6-9.83L0 1.154h7.594l5.243 6.932ZM17.61 20.644h2.039L6.486 3.24H4.298Z"/>'
};

function brand(name) {
	var s = E('span', { 'class': 'mk-ico', 'aria-hidden': 'true' });
	s.innerHTML = '<svg viewBox="0 0 24 24" fill="currentColor" stroke="none">' + (BRANDS[name] || '') + '</svg>';
	return s;
}

function badge(st) {
	var text, cls;
	/* The switch is the intent. Off with the core still going is a tunnel on
	   its way down; off and still is simply off, whatever the last attempt
	   ended as - a failed measurement from before is not news with the switch
	   off. */
	if (st.stale || st.enabled == null)             { text = _('Status unavailable'); cls = 'warn'; }
	else if (mainSwitch && mainSwitch.edited && mainSwitch.intent !== switchOn(st.enabled))
	                                   { text = mainSwitch.intent ? _('Switch on pending apply') : _('Switch off pending apply'); cls = 'warn'; }
	else if (!switchOn(st.enabled) && (st.running || st.connected))
	                                   { text = _('Disconnecting…'); cls = 'warn'; }
	else if (st.connected)             { text = _('Connected');    cls = 'ok'; }
	else if (st.status == 'selecting') { text = _('Finding a node…'); cls = 'warn'; }
	else if (st.status == 'starting')  { text = _('Starting…');    cls = 'warn'; }
	else if (!switchOn(st.enabled))    { text = _('Main switch is off'); cls = ''; }
	else if (st.status == 'failed')    { text = _('Could not connect'); cls = 'error'; }
	else if (st.running && st.status == 'ready')
	                                   { text = _('Tunnel running'); cls = ''; }
	else if (st.running)               { text = _('Connecting…');  cls = 'warn'; }
	else                               { text = _('Disconnected'); cls = ''; }

	return E('span', { 'class': 'mk-chip ' + cls, 'style': 'font-size:13px;padding:5px 14px' }, text);
}

/* The server's address beside its protocol, blurred until the pointer is on
   it (or, on a touch screen, until it is tapped) - a screenshot of this page
   is the usual way a server's address gets passed around, and nobody means to. */
function protoLine() {
	return line(_('Protocol'), 'pwp-proto');
}

function countryName(cc) {
	try {
		var dn = new Intl.DisplayNames([ i18n.get() ], { type: 'region' });
		return dn.of(cc) || cc;
	} catch (e) {
		return cc;
	}
}

var lastExitCountry = '';
var EXIT_COUNTRY_KEY = 'zirgozar.dashboard.country.v1';

function retainedExitCountry(cc) {
	if (/^[A-Z]{2}$/.test(cc || '')) {
		lastExitCountry = cc;
		try { window.localStorage.setItem(EXIT_COUNTRY_KEY, cc); } catch (e) {}
	} else if (!lastExitCountry) {
		try { lastExitCountry = window.localStorage.getItem(EXIT_COUNTRY_KEY) || ''; } catch (e) {}
		if (!/^[A-Z]{2}$/.test(lastExitCountry)) lastExitCountry = '';
	}
	return lastExitCountry;
}

function renderExit(st) {
	var globe = byId('pwp-country-orb');
	if (!globe) return;
	var cc = retainedExitCountry(st.exit_cc);
	if (!cc) return;
	if (globe.getAttribute('data-cc') === cc) {
		globe.setAttribute('data-pending-cc', '');
		return;
	}
	if (globe.getAttribute('data-pending-cc') === cc) return;
	globe.setAttribute('data-pending-cc', cc);
	/* Keep the previous flag until its replacement has actually loaded. */
	E('img', {
		'src': 'https://flagcdn.com/w320/' + cc.toLowerCase() + '.png',
		'alt': countryName(cc),
		'load': function(ev) {
			if (globe.getAttribute('data-pending-cc') !== cc) return;
			while (globe.firstChild) globe.removeChild(globe.firstChild);
			globe.appendChild(ev.target);
			globe.setAttribute('data-cc', cc);
			globe.setAttribute('data-pending-cc', '');
			globe.setAttribute('aria-label', countryName(cc));
		},
		'error': function() {
			if (globe.getAttribute('data-pending-cc') === cc) globe.setAttribute('data-pending-cc', '');
		}
	});
}

function line(label, id, link) {
	var ticker = E('span', { 'class': 'pwp-ticker' + (id === 'pwp-host' ? ' pwp-host-ticker' : ''), 'style': 'flex:1 1 auto;font-weight:600' }, [
		E('span', { 'class': 'pwp-ticker-track' }, [ E('span', { 'id': id, 'dir': id === 'pwp-node' ? 'auto' : null }, '-') ])
	]);
	if (id === 'pwp-node') {
		ticker = E('span', { 'class': 'pwp-node-value', 'dir': 'ltr' }, [ticker, link]);
		link = null;
	}
	return E('div', { 'class': 'pwp-detail-row', 'style': 'display:flex;gap:10px;padding:4px 0;align-items:baseline' }, [
		E('span', { 'style': 'flex:0 0 130px;color:var(--muted);font-size:13px' }, label),
		ticker,
		link || ''
	]);
}

/* The page's pieces while they are still being built and not yet in the
   document, so the first values can go straight in rather than waiting for
   the first poll; afterwards, the document. */
var scope = null;

function byId(id) {
	if (scope)
		for (var i = 0; i < scope.length; i++) {
			if (scope[i].id == id) return scope[i];
			var f = scope[i].querySelector('#' + id);
			if (f) return f;
		}
	return document.getElementById(id);
}

function setNode(id, content) {
	var n = byId(id);
	if (!n) return;
	while (n.firstChild) n.removeChild(n.firstChild);
	if (content == null) return;
	n.appendChild(content instanceof Node ? content
		: document.createTextNode(content === '' ? '-' : String(content)));
}

/* One of the row of tiles, drawn as Makhzan's metric card, with the
   icon given as an element so a brand mark can stand in for a line icon. */
function tile(id, ico, colour, title, value, onclick) {
	return E('div', {
		'class': 'mk-metric' + (onclick ? ' mk-click' : ''),
		'style': '--accent:' + colour,
		'id': id,
		'click': onclick || null
	}, [
		E('span', { 'class': 'mk-metric-ico' }, ico),
		E('div', { 'class': 'mk-metric-title', 'id': id + '-t' }, title),
		E('div', { 'class': 'mk-big', 'id': id + '-v' }, value)
	]);
}

function coreName(n, path) {
	n = String(n || 'xray');
	if (n === 'xray' && /(?:^|\/)xray-patterniha$/.test(path || ''))
		return _('Xray (patterniha)');
	if (n === 'openvpn') return 'OpenVPN';
	if (n === 'zgz-ikev2') return 'ikev2';
	return n == 'xray' ? 'Xray' : n;
}

var IRANIAN_ISPS = [
	[/\b(?:mobile communication company of iran|mci|hamrah[ -]?e?[ -]?aval)\b/i, 'همراه اول'],
	[/\b(?:mtn[ -]?)?irancell\b/i, 'ایرانسل'],
	[/\brightel\b|\brigh[ -]?tel\b|\btamin telecom\b/i, 'رایتل'],
	[/\bshatel[ -]?mobile\b/i, 'شاتل موبایل'],
	[/\b(?:aptel|amin pardaz mobile)\b/i, 'آپتل'],
	[/\b(?:saman tel|samantel|kish cell pars)\b/i, 'سامانتل'],
	[/\bazartel\b/i, 'آذرتل'],
	[/\b(?:lotus tel|lotustel)\b/i, 'لوتوس‌تل'],
	[/\biran telecommunication(?:s)? company\b|\btelecommunication(?:s)? company of iran\b|\btci\b/i, 'مخابرات ایران'],
	[/\biranian net\b|\biranian[ -]?net\b/i, 'ایرانیان‌نت'],
	[/\b(?:iranian telecommunication infrastructure|telecommunication infrastructure company|iran infrastructure communication)\b/i, 'شرکت ارتباطات زیرساخت'],
	[/\b(?:mobin[ -]?net|mobin net communication)\b/i, 'مبین‌نت'],
	[/\b(?:shatel|aria(?:ya)? tadbir resaneh|arya rasaneh tadbir)\b/i, 'شاتل'],
	[/\b(?:asia[ -]?tech|asia[ -]?tak)\b/i, 'آسیاتک'],
	[/\b(?:hi[ -]?web|dadeh gostar asr(?:e)? novin)\b/i, 'های‌وب'],
	[/\bpars[ -]?online\b|\bparsan lin ertebatat\b/i, 'پارس‌آنلاین'],
	[/\b(?:saba[ -]?net|saba gostar|neda gostar saba)\b/i, 'صبانت'],
	[/\bpishgaman\b/i, 'پیشگامان'],
	[/\b(?:fan[ -]?ava|fanava group)\b/i, 'فن‌آوا'],
	[/\bafra[ -]?net\b/i, 'افرانت'],
	[/\brespina\b/i, 'رسپینا'],
	[/\b(?:mabna telecom|gostaresh ertebatat mabna)\b/i, 'گسترش ارتباطات مبنا'],
	[/\b(?:halma gostar|aria shabakeh)\b/i, 'حلما گستر خاورمیانه'],
	[/\b(?:resaneh mehr vatan|mehr vatan)\b/i, 'رسانه مهر وطن'],
	[/\b(?:fanap telecom|pasargad arian|fanap tel)\b/i, 'فناپ تلکام'],
	[/\b(?:d[ao]tak|d[ao]tec)\b/i, 'داتک'],
	[/\b(?:l[ai]zer|laser telecommunication)\b/i, 'لایزر'],
	[/\basr(?:e)? enteqal dadeh\b|\basr(?:e)? entegal dadeh\b/i, 'عصر انتقال داده‌ها'],
	[/\bkara amin\b/i, 'کارا امین'],
	[/\b(?:aria samaneh|arya samaneh)\b/i, 'آریا سامانه'],
	[/\bertebat gostar amin kousha\b/i, 'ارتباط گستر امین کوشا'],
	[/\b(?:khalij fars online|persian gulf online)\b/i, 'خلیج فارس آنلاین'],
	[/\b(?:net[ -]?mihan|mihan[ -]?net)\b/i, 'نت میهن'],
	[/\b(?:parsonline kish|pars kish)\b/i, 'پارس کیش'],
	[/\b(?:sabanet kish|saba kish)\b/i, 'صبا کیش'],
	[/\b(?:mehran[ -]?net)\b/i, 'مهران‌نت'],
	[/\b(?:zitel|farabord dadeh)\b/i, 'زی‌تل'],
	[/\b(?:arvan[ -]?cloud|abr arvan)\b/i, 'ابر آروان'],
	[/\b(?:abr[ -]?baran|baran telecom)\b/i, 'باران تلکام'],
	[/\b(?:abr[ -]?amad|abramad)\b/i, 'ابرامد']
];

function ispName(name, lang) {
	if (!name || lang !== 'fa') return name;
	for (var i = 0; i < IRANIAN_ISPS.length; i++)
		if (IRANIAN_ISPS[i][0].test(name)) return IRANIAN_ISPS[i][1];
	return name;
}

function renderIsp(st) {
	var button = byId('pwp-isp-toggle');
	var visible = button && button.getAttribute('aria-expanded') === 'true';
	setNode('pwp-isp', visible && st && !st.stale ? ispName(st.wan_isp, i18n.get()) || '' : '');
}

function ispToggle() {
	var button = E('button', {
		'id': 'pwp-isp-toggle',
		'class': 'pwp-isp-toggle',
		'type': 'button',
		'aria-label': _('Internet'),
		'aria-controls': 'pwp-isp',
		'aria-expanded': 'false',
		'click': function() {
			var visible = button.getAttribute('aria-expanded') !== 'true';
			button.setAttribute('aria-expanded', String(visible));
			button.textContent = '';
			button.appendChild(pui.icon(visible ? 'eye' : 'eye-off'));
			renderIsp(lastState);
			window.requestAnimationFrame(updateTickers);
		}
	}, [pui.icon('eye-off')]);
	return button;
}

function coreDetails(label, name, version) {
	var details = E('div', {}, [
		E('div', { 'class': 'pwp-core-role' }, label),
		E('div', { 'class': 'pwp-core-name' }, [ E('bdi', {}, name) ])
	]);
	if (version) details.appendChild(E('div', { 'class': 'pwp-core-version' }, [ E('bdi', { dir: 'ltr' }, version) ]));
	return details;
}

function coreCard() {
	return E('div', { 'id': 'pwp-core', 'class': 'mk-metric pwp-shortcut-card' }, [
		E('div', { 'class': 'pwp-usage-title' }, [
			E('span', { 'class': 'mk-metric-ico', 'style': '--accent:#3b82f6' }, pui.icon('cpu')),
			E('span', {}, _('Core'))
		]),
		E('div', { 'id': 'pwp-core-details' }),
		E('div', { 'id': 'pwp-core-v', 'class': 'mk-big' }, '-'),
		shortcut('update', _('Go to core installation'), 'pwp-cores')
	]);
}

function coreTile(name, version, running, tunnel) {
	var details = byId('pwp-core-details'), v = byId('pwp-core-v'), box = byId('pwp-core');
	if (details) {
		details.textContent = '';
		details.appendChild(coreDetails(_('Traffic routing core'), name, version));
		details.appendChild(coreDetails(_('VPN core'), tunnel ? coreName(tunnel.bridge) : (running ? name : '-'),
			tunnel ? tunnel.bridge_version : (running ? version : '')));
	}
	if (box) box.setAttribute('title', _('Core') + ' ' + name + (version ? ' (' + version + ')' : ''));
	if (v) {
		v.className = 'mk-big ' + (running == null ? '' : (running ? 'mk-on' : 'mk-bad'));
		v.textContent = running == null ? _('Status unavailable') : (running ? _('RUNNING') : _('NOT RUNNING'));
	}
}

function statusMessage(st) {
	var message = String(st.message || '').trim();
	var listMessages = [
		'Nothing in the list could be read as a node',
		'No enabled manual configs are available. Add or enable a config on the Configs page.',
		'No configs are available from the enabled subscriptions. Update them or select manual configs.',
		'No enabled configs are available. Add or enable a manual config or a subscription.'
	];
	if (st.connected && (listMessages.indexOf(message) >= 0 || message.indexOf('There is no node list yet:') === 0))
		return '';
	return message ? _(message) : '';
}

function renderState(st) {
	if (st && st.stats_enabled != null) {
		usageEnabled = st.stats_enabled !== false;
		renderUsage();
	}
	window.requestAnimationFrame(updateTickers);
	st = st || {};
	syncMainSwitch(st);
	if (st.version) {
		var versionNode = byId('pwp-version'), versionLabel = pui.versionText(st.version);
		if (versionNode && versionNode.textContent !== versionLabel) versionNode.textContent = versionLabel;
	}
	setNode('pwp-state', badge(st));
	var statusCard = byId('pwp-status-card');
	if (statusCard) statusCard.setAttribute('data-connected', String(!!st.connected));
	setNode('pwp-node', st.server || '-');
	setNode('pwp-proto', st.protocol ? st.protocol : '-');
	var members = byId('pwp-balancing-members');
	if (members) {
		members.style.display = st.protocol === 'balancing' && (st.balancing_members || []).length ? 'block' : 'none';
		setNode('pwp-balancing-members', (st.balancing_members || []).map(function(member) {
			var labels = { connected: _('Connected'), disconnected: _('Disconnected'), failed: _('Disconnected'),
				starting: _('Starting…'), retrying: _('Retry'), stopped: _('Disconnected') };
			return '#' + member.slot + ' ' + member.protocol + ': ' + (labels[member.status] || member.status);
		}).join(' · '));
	}
	setNode('pwp-host', st.host ? st.host : '');
	renderIsp(st);
	renderExit(st);
	setNode('pwp-latency', st.latency_ms > 0 ? pui.ms(st.latency_ms) : '-');
	setNode('pwp-route', st.route_ir
		? (st.geo_ready ? _('Iran is Direct')
		                : _('Iran split is on, but the routing data is missing'))
		: _('Everything goes through the tunnel'));

	coreTile(st.stale ? '-' : coreName(st.core_name, st.core_running ? st.core_path : ''),
		st.stale ? '' : st.core_version, st.stale ? null : st.core_running, !st.stale && st.bridge ? st : null);

	/* Anything the user has to act on - and only that. The cross puts it away:
	   a stored message is cleared, and one worked out fresh each time is
	   remembered as dismissed so it does not come straight back. */
	var missingXray = !st.stale && st.xray_missing === true;
	var setup = byId('pwp-xray-setup');
	if (setup) setup.style.display = missingXray ? 'flex' : 'none';
	var msg = byId('pwp-msg');
	if (msg) {
		var text = statusMessage(st);
		if (!text && st.passwall)
			text = _('PassWall2 is also redirecting traffic — turn one of them off.');
		if (text && text === dismissed) text = '';
		msg.style.display = text ? 'flex' : 'none';
		msg.setAttribute('data-text', text);
		setNode('pwp-msg-text', text);
		/* A message that asks for something to be installed has the button
		   that installs it beside it. Drawn when the message changes, not on
		   every refresh, so that an install under way keeps its button. */
		var act = byId('pwp-msg-act');
		if (act && act.getAttribute('data-for') !== (st.message || '')) {
			act.setAttribute('data-for', st.message || '');
			while (act.firstChild) act.removeChild(act.firstChild);
			var want = pui.installsIn(st.message);
			var b = want && pui.installButtons(want.cores, want.packages);
			if (b) act.appendChild(b);
		}
	}

	/* The card is about the tunnel. A job of another page - routing data
	   downloading, a core or this program installing, the servers being
	   checked or the subscriptions read - is shown on that page, not here;
	   it only holds back Choose the fastest, which would run into it. */
	var busy = (st.status == 'selecting' || st.status == 'starting');
	var reselect = byId('pwp-reselect');
	if (reselect) reselect.disabled = missingXray || busy || !!st.job;

	/* Two passes, and they measure different things, so one bar that silently
	   changes meaning half way through would be a lie told twice. */
	var ok  = (st.connected || st.status == 'idle' || st.status == 'ready');
	/* With the switch off, how the last attempt ended is not news. */
	var bad = (st.status == 'failed') && !!st.enabled;
	var pct = 0, label = '';

	if (!st.fixed_node && st.phase == 'prefilter' && st.total > 0) {
		pct = Math.min(100, Math.round((st.done || 0) * 100 / st.total));
		label = _('Checking which of %d nodes answer at all — %d so far').format(st.total, st.alive || 0);
	} else if (!st.fixed_node && st.phase == 'urltest') {
		pct = st.alive > 0 ? Math.min(100, Math.round((st.tested || 0) * 100 / st.alive)) : 0;
		label = _('Measuring the %d that answered, best first — %d done').format(st.alive || 0, st.tested || 0);
	} else if (bad) {
		pct = 100;
		if (!st.fixed_node)
			label = st.alive > 0
				? _('%d of %d nodes answered, but none completed a request').format(st.alive, st.total || 0)
				: _('No node on the list answered at all');
	} else if (ok) {
		pct = 100;
		label = '';
	}

	var bar = byId('pwp-bar');
	var fill = byId('pwp-fill');
	if (bar) bar.style.display = (busy || bad) ? 'block' : 'none';
	if (fill) {
		fill.style.width = pct + '%';
		fill.style.background = bad ? '#ef4444' : (ok ? '#10b981' : '#3b82f6');
	}
	setNode('pwp-pct', label);
}

function updateTickers() {
	document.querySelectorAll('.pwp-status-card .pwp-ticker').forEach(function(box) {
		var track = box.firstElementChild;
		if (!track) return;
		var distance = Math.max(0, track.scrollWidth - box.clientWidth);
		var moving = distance > 2;
		box.classList.toggle('pwp-ticker-moving', moving);
		if (moving) {
			var shift = (window.getComputedStyle(box).direction == 'rtl' ? 1 : -1) * distance;
			track.style.setProperty('--ticker-shift', shift + 'px');
			track.style.setProperty('--ticker-duration', Math.max(8, distance / 22 + 4) + 's');
		}
	});
}

function renderTraffic(t) {
	usageData = t || {};
	renderUsage();
}

function renderUnavailable() {
	renderState(Object.assign({}, lastState || {}, { stale: true, connected: false, status: 'unknown' }));
}

function refreshState() {
	var request = ++stateRequest;
	return callState().then(function(st) {
		if (request !== stateRequest) return;
		if (st && st.enabled != null) { rememberState(st); renderState(st); }
		else renderUnavailable();
	}).catch(function() { if (request === stateRequest) renderUnavailable(); });
}

/* The connection check: press the tile, one request, timed. */
function check(id, url) {
	var button = byId(id);
	if (button && button.disabled) return Promise.resolve();
	if (button) button.disabled = true;
	var v = byId(id + '-v');
	if (v) {
		v.className = 'pwp-check-value mk-wait';
		v.textContent = _('Checking…');
		v.title = '';
	}
	return callCheck(url).then(function(r) {
		var firstByte = Number(r && r.ttfb_ms) || 0;
		var total = Number(r && r.ms) || 0;
		var ms = firstByte || (r && r.ttfb_ms == null ? total : 0);
		if (!v) return;
		v.className = 'pwp-check-value ' + (ms > 0 ? (ms < 1000 ? 'mk-on' : ms < 2000 ? 'mk-wait' : 'mk-bad') : 'mk-bad');
		if (r && Number(r.http_code) >= 400) v.className = 'pwp-check-value mk-wait';
		v.textContent = ms > 0 ? pui.ms(ms) : r && /^[45][0-9]{2}$/.test(String(r.http_code)) ? 'HTTP ' + r.http_code : _('N/A');
		var details = [];
		if (total > 0) details.push(_('Total request time: %s').replace('%s', pui.ms(total)));
		if (r && r.http_code) details.push('HTTP ' + r.http_code);
		v.title = details.join('\n');
	}).catch(function() {
		if (v) { v.className = 'pwp-check-value mk-bad'; v.textContent = _('N/A'); v.title = ''; }
	}).then(function() { if (button) button.disabled = false; });
}

return baseclass.extend({
	bindMainSwitch: bindMainSwitch,
	mainSwitchChanged: mainSwitchChanged,
	/* A measurement started as the page opens, so that by the time the
	   reader has turned the switch on the answer is there. The state and the
	   traffic are not waited for: the page is drawn at once and they are
	   filled in the moment they arrive - asking the router for its state takes
	   most of a second on a small one, and a page that sat blank for that long
	   on every visit felt slow for no reason of its own. */
	load: function() {
		return Promise.resolve([ cachedState(), null ]);
	},

	/* Everything for the top of the page, and the traffic for its foot. */
	render: function(data) {
		mainSwitch = null; lastState = null;
		window.setTimeout(function() { callAction('prepare', '').catch(function() {}); }, 250);
		usagePeriod = savedUsagePeriod(); usageData = null;
		var st = (data && data[0]) || null;
		var tr = (data && data[1]) || null;
		usageEnabled = st ? st.stats_enabled !== false : uci.get('zirgozar', 'config', 'stats_enabled') != '0';

		var selectedChecks = checksites.selected(uci.get('zirgozar', 'config', 'connection_check_sites'),
			uci.get('zirgozar', 'config', 'connection_check_custom_title'), uci.get('zirgozar', 'config', 'connection_check_custom_url'));
		var checkSettings = L.url('admin/services/zirgozar/appearance') + '#zgz-connection-check-settings';
		var tiles = E('div', { 'class': 'mk-grid mk-metrics pwp-status-row', 'style': 'margin-bottom:18px' }, [
			coreCard(),
			E('section', { 'class': 'mk-card pwp-social-card', 'aria-label': _('Connection check') }, [
				E('div', { 'class': 'pwp-usage-title' }, [E('span', { 'class': 'mk-metric-ico', 'style': '--accent:#3b82f6' }, pui.icon('globe')), E('span', {}, _('Connection check'))]),
				shortcut('appearance', _('Connection check settings'), 'zgz-connection-check-settings'),
			].concat(selectedChecks.length ? selectedChecks.map(function(site) {
				var custom = site.id === 'custom';
				var icon = custom ? 'logo.png' :
					'site-icons/' + (site.icon || site.id + (site.id === 'arvancloud' ? '.svg' : '.ico'));
				return socialCheck('pwp-chk-' + site.id, custom ? site.name : _(site.name), site.mark, site.colour, site.url,
					site.mark ? null : icon);
			}) : [E('a', { 'href': checkSettings }, _('Select test sites in Apearance.'))])),
			usageCard()
		]);

		var status = pui.card(_('Status'), 'pulse', '#10b981', E('div', {}, [
			E('div', { 'id': 'pwp-xray-setup', 'class': 'mk-alert', 'role': 'status', 'style': 'display:none' }, [
				E('span', { 'style': 'flex:1 1 200px' }, _('Install Xray to start the Zirgozar tunnel.')),
				E('a', { 'class': 'mk-btn soft-blue', 'href': L.url('admin', 'services', 'zirgozar', 'update') + '#pwp-cores' }, _('Go to core installation'))
			]),
			E('div', { 'id': 'pwp-msg', 'class': 'mk-alert', 'style': 'display:none' }, [
				E('span', { 'id': 'pwp-msg-text', 'style': 'flex:1 1 200px' }, ''),
				E('div', { 'id': 'pwp-msg-act', 'style': 'flex:1 1 100%;order:3' }),
				E('button', {
					'type': 'button',
					'title': _('Dismiss'),
					'style': 'border:0;background:none;cursor:pointer;font-size:18px;line-height:1;opacity:.6;padding:0 2px;color:inherit',
					'click': function() {
						var box = byId('pwp-msg');
						dismissed = (box && box.getAttribute('data-text')) || '';
						if (box) box.style.display = 'none';
						callAction('clear_message', '').catch(function() {});
					}
				}, '×')
			]),
			E('div', { 'id': 'pwp-bar', 'style': 'display:none;margin:0 0 14px 0' }, [
				E('div', { 'style': 'height:8px;border-radius:6px;overflow:hidden;background:var(--line)' }, [
					E('div', {
						'id': 'pwp-fill',
						'style': 'height:100%;width:0%;background:#3b82f6;border-radius:6px;' +
						         'transition:width .45s ease,background .45s ease'
					}, '')
				]),
				E('div', { 'id': 'pwp-pct', 'style': 'margin-top:5px;font-size:12px;color:var(--muted)' }, '')
			]),
			line(_('Node name'), 'pwp-node', shortcut('settings', _('Choose node'), 'cbi-zirgozar-config-node', true)),
			protoLine(),
			E('div', { 'id': 'pwp-balancing-members', 'style': 'display:none;font-size:12px;margin:8px 0' }, ''),
			line(_('Server'), 'pwp-host'),
			line(_('Internet'), 'pwp-isp', ispToggle()),
			E('div', { 'class': 'mk-row', 'style': 'margin-top:14px' }, [
				E('button', {
					'id': 'pwp-reselect',
					'type': 'button',
					'class': 'mk-btn soft-blue',
					'click': ui.createHandlerFn(null, function() {
						return callAction('reselect', '').then(refreshState);
					})
				}, [ pui.icon('rocket'), E('span', {}, _('Choose fastest')) ])
			])
		]));

		status.classList.add('pwp-status-card', 'zgz-connection-card', 'pwp-shortcut-card');
		status.appendChild(shortcut('log', _('Runtime Logs')));
		status.id = 'pwp-status-card';
		var serverAddress = status.querySelector('#pwp-host');
		serverAddress.classList.add('pwp-ip');
		serverAddress.setAttribute('dir', 'ltr');
		serverAddress.setAttribute('tabindex', '0');
		var artwork = E('div', { 'class': 'zgz-connection-art', 'aria-hidden': 'true' }, [
			E('div', { 'class': 'zgz-orbit zgz-orbit-one' }), E('div', { 'class': 'zgz-orbit zgz-orbit-two' }),
			E('div', { 'id': 'pwp-country-orb', 'class': 'zgz-country-orb' }, [pui.icon('globe')])
		]);
		status.appendChild(artwork);
		status.querySelector('.mk-card-title').appendChild(E('span', { 'id': 'pwp-state', 'style': 'font-size:13px;white-space:nowrap' }, '-'));
		tiles.insertBefore(status, tiles.firstChild);

		poll.add(refreshState, 3);
		if (!refreshListeners) {
			refreshListeners = true;
			window.addEventListener('focus', refreshState);
			document.addEventListener('visibilitychange', function() {
				if (!document.hidden) refreshState();
			});
		}
		/* Traffic moves in five-minute steps. */
		var statsOn = usageEnabled;
		if (statsOn) poll.add(function() {
			return callTraffic().then(renderTraffic).catch(function() {});
		}, 15);

		/* Filled in now, in the pieces themselves. */
		if (st) {
			scope = [ tiles, status ];
			renderState(st);
			renderTraffic(tr || {});
			scope = null;
			window.setTimeout(refreshState, 0);
			if (statsOn) window.setTimeout(function() { callTraffic().then(renderTraffic).catch(function() {}); }, 0);
		} else {
			/* Asked for now; drawn once the pieces are in the document, where
			   these find them - LuCI puts the page there a moment after this
			   returns. */
			var gotState = callState().catch(function() { return {}; });
			var gotTraffic = statsOn ? callTraffic().catch(function() { return {}; }) : null;
			var tries = 0;
			(function whenShown() {
				if (!byId('pwp-state') && tries++ < 100) { window.setTimeout(whenShown, 50); return; }
				gotState.then(function(fresh) {
					if (fresh && fresh.enabled != null) { rememberState(fresh); renderState(fresh); }
					else renderUnavailable();
				});
				if (gotTraffic) gotTraffic.then(renderTraffic);
			})();
		}

		return { top: [ tiles ], bottom: [], version: st ? st.version : null };
	}
});
