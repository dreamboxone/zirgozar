/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
 *
 * Rule Manage, the page of that name: the routing data - where it
 * comes from, where it is kept, when it is updated, and going back to the
 * copy before - and the Sing-Box/Xray Shunt Rule list: the rules by
 * group, added by name here and each edited on a page of its own. Where each
 * rule goes is in the Shunt Rule tab of Basic Settings, beside the rule.
 *
 * Under them, this program's own: Iranian traffic direct, the blocks, the
 * sites dnsmasq should stop refusing, and the names that never go through
 * the tunnel.
 */

'use strict';
'require view';
'require form';
'require fs';
'require rpc';
'require poll';
'require uci';
'require zirgozar.i18n as i18n';
'require zirgozar.ui as pui';

/* Our own strings, in the language the setting names. */
var _ = i18n.tr;

var callAction = rpc.declare({ object: 'luci.zirgozar', method: 'action',
                               params: [ 'name', 'arg' ], expect: { '': {} } });
var callGeo    = rpc.declare({ object: 'luci.zirgozar', method: 'geo', expect: { '': {} } });

/* The week as it runs in Iran, from Saturday. The numbers are cron's. */
var WEEK = [
	[ '7', 'Every day' ], [ '6', 'Every Saturday' ], [ '0', 'Every Sunday' ],
	[ '1', 'Every Monday' ], [ '2', 'Every Tuesday' ], [ '3', 'Every Wednesday' ],
	[ '4', 'Every Thursday' ], [ '5', 'Every Friday' ]
];

/* List the Iranian defaults and their lite editions first. */
function sources(what) {
	var f = what + '.dat', lite = what + '-lite.dat';
	return [
		[ 'https://raw.githubusercontent.com/FDeghy/Iran-v2ray-rules/release/' + f, 'FDeghy/' + what + ' (IR)' ],
		[ 'https://raw.githubusercontent.com/FDeghy/Iran-v2ray-rules/release/' + lite, 'FDeghy/' + what + '-lite (IR)' ],
		[ 'https://github.com/FDeghy/Iran-v2ray-rules/releases/latest/download/' + f, 'FDeghy/' + what + ' (IR, release)' ],
		[ 'https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/' + f, 'Loyalsoldier/' + what ],
		[ 'https://cdn.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release/' + f, 'Loyalsoldier/' + what + ' (CDN)' ],
		[ 'https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/' + f, 'MetaCubeX/' + what ],
		[ 'https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/' + f, 'MetaCubeX/' + what + ' (CDN)' ],
		[ 'https://github.com/runetfreedom/russia-v2ray-rules-dat/releases/latest/download/' + f, 'runetfreedom/' + what + ' (RU)' ]
	];
}

/* An address typed in stays in the list as an entry of its own, and LuCI's
   list has no way to take it out again. A Remove button beside the field, for
   as long as what it holds is not one of the addresses above: it goes back to
   the first of them, and the typed one leaves the list. */
function removableCustom(o, list) {
	var known = {};
	list.forEach(function(v) { known[v[0]] = true; });
	o.renderWidget = function(section_id, option_index, cfgvalue) {
		var self = this;
		var w = form.Value.prototype.renderWidget.apply(this, [ section_id, option_index, cfgvalue ]);
		var rm = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-remove',
			'click': function(ev) {
				ev.preventDefault();
				var el = self.getUIElement(section_id);
				if (el) el.setValue(list[0][0]);
				var sb = w.querySelector('.cbi-dropdown') || w;
				sb.querySelectorAll('ul > li[data-value]').forEach(function(li) {
					if (!known[li.getAttribute('data-value')]) li.parentNode.removeChild(li);
				});
				show();
			}
		}, _('Remove'));
		function show() {
			var el = self.getUIElement(section_id);
			var v = el ? el.getValue() : cfgvalue;
			rm.hidden = !v || !!known[v];
		}
		w.addEventListener('cbi-dropdown-change', function() { window.setTimeout(show, 0); });
		window.setTimeout(show, 0);
		rm.hidden = !cfgvalue || !!known[cfgvalue];
		return E('div', { 'class': 'zgz-geo-source' }, [ w, rm ]);
	};
}

function when(t) {
	return t ? new Date(t * 1000).toLocaleString(i18n.get() === 'fa' ? 'fa-IR' : i18n.get()) : _('date unknown');
}

/* The size and update time of each routing data file. */
function renderGeo(g) {
	var box = document.getElementById('pwp-geo-status');
	if (!box) return;
	g = g || {};
	while (box.firstChild) box.removeChild(box.firstChild);
	[ [ 'geoip', 'GeoIP' ], [ 'geosite', 'Geosite' ] ].forEach(function(p) {
		var f = g[p[0]] || {};
		box.appendChild(E('div', { 'style': 'display:flex;gap:10px;align-items:center;flex-wrap:wrap;padding:4px 0' }, [
			E('span', { 'style': 'font-weight:700;min-width:70px' }, p[1]),
			f.present
				? E('span', { 'class': 'mk-chip ok' }, pui.bytes(f.bytes))
				: E('span', { 'class': 'mk-chip' }, _('not downloaded')),
			f.present ? E('span', { 'style': 'font-size:12px;color:var(--muted)' }, _('updated %s').format(when(f.updated))) : ''
		]));
	});
	box.appendChild(E('div', { 'style': 'font-size:12px;color:var(--muted);padding-top:4px' },
		_('Free space') + ': ' + pui.bytes(g.free) + (g.dir ? '  ·  ' + g.dir : '')));
	/* How the last update went, when it did not: said here, beside the
	   files, rather than on the Status card. */
	if (g.message)
		box.appendChild(E('div', { 'class': 'pwp-note error', 'style': 'display:block;margin-top:6px' }, _(g.message)));
}

/* Once per page load, however many times the page is saved. The rebind list
   belongs to dnsmasq, and dnsmasq's configuration is not ours to have LuCI
   write: the router brings it in step with this list itself, once the list
   has actually been applied. */
var listening = false;

/* The Sing-Box/Xray Shunt Rule list. A tab for each group, "default"
   first; in each, the rules in the order they are tried, and under them a
   name and Add. The name is the rule's ID, and Add opens the
   new rule's own page. Delete, Add and Edit keep what has been done here
   among the unsaved changes - - and the order, moved with
   To Top or by dragging, is saved with the page. */
var shuntGroup = null;

function shuntPage(sid) {
	return L.url('admin', 'services', 'zirgozar', 'shunt_rule') + '?sid=' + encodeURIComponent(sid);
}

function shuntGroupOf(r) {
	var g = String(r.group || '');
	return (g == '' || g.toLowerCase() == 'default') ? 'default' : g;
}

function drawShuntRules(box) {
	var rules = uci.sections('zirgozar', 'shunt_rules');
	var groups = { 'default': [] }, order = [ 'default' ];
	rules.forEach(function(r) {
		var g = shuntGroupOf(r);
		if (!groups[g]) { groups[g] = []; order.push(g); }
		groups[g].push(r);
	});
	if (shuntGroup == null || !groups[shuntGroup]) shuntGroup = 'default';

	var tabs = E('ul', { 'class': 'cbi-tabmenu' }, order.map(function(g) {
		return E('li', { 'class': g == shuntGroup ? 'cbi-tab' : 'cbi-tab-disabled' }, [
			E('a', {
				'href': '#',
				'click': function(ev) {
					ev.preventDefault();
					shuntGroup = g;
					drawShuntRules(box);
				}
			}, [ g == 'default' ? _('default') : g, ' | ',
				E('span', { 'style': 'color:red' }, String(groups[g].length)) ])
		]);
	}));

	var list = groups[shuntGroup];
	function moveTop(sid) {
		if (list.length && list[0]['.name'] != sid) {
			uci.move('zirgozar', sid, list[0]['.name'], false);
			drawShuntRules(box);
		}
	}
	function keepAndGo(url) {
		return uci.save().then(function() { pui.navigate(url); });
	}

	var rows = [ E('tr', { 'class': 'tr cbi-section-table-titles' }, [
		E('th', { 'class': 'th', 'style': 'width:30%;text-align:center' }, 'ID'),
		E('th', { 'class': 'th', 'style': 'width:30%;text-align:center' }, _('Remarks')),
		E('th', { 'class': 'th cbi-section-actions' }, '')
	]) ];
	list.forEach(function(r, i) {
		var sid = r['.name'];
		rows.push(E('tr', { 'class': 'tr cbi-section-table-row cbi-rowstyle-' + (i % 2 + 1), 'data-sid': sid }, [
			E('td', { 'class': 'td', 'style': 'text-align:center' }, E('b', {}, sid)),
			E('td', { 'class': 'td', 'style': 'text-align:center' }, r.remarks || ''),
			E('td', { 'class': 'td cbi-section-actions' }, E('div', {
				'style': 'display:inline-flex;gap:4px;align-items:center'
			}, [
				E('button', { 'class': 'btn cbi-button cbi-button-edit', 'click': function(ev) {
					ev.preventDefault(); moveTop(sid);
				} }, _('To Top')),
				E('button', { 'class': 'btn cbi-button cbi-button-edit', 'click': function(ev) {
					ev.preventDefault(); return keepAndGo(shuntPage(sid));
				} }, _('Edit')),
				E('button', { 'class': 'btn cbi-button cbi-button-remove', 'click': function(ev) {
					ev.preventDefault();
					uci.remove('zirgozar', sid);
					return uci.save().then(function() { drawShuntRules(box); });
				} }, _('Delete')),
				E('span', { 'class': 'drag-handle', 'title': _('Drag to reorder'),
					'style': 'cursor:grab;font-size:20px;user-select:none' }, '⠿')
			]))
		]));
	});

	/* The name is the rule's ID, when it can be one - letters,
	   digits and _ are what a section of the configuration may be called. Any
	   other name, a Persian one among them, is the rule's Remarks, and the ID
	   is made up for it. */
	var err = E('div', { 'class': 'zgz-add-err',
		'style': 'display:none;color:#ef4444;font-size:13px;margin-top:6px' });
	var name = E('input', { 'type': 'text', 'class': 'cbi-input-text',
		'style': 'flex:1 1 auto;min-width:0;margin:0',
		'input': function() { err.style.display = 'none'; } });
	function fail(msg) {
		err.textContent = msg;
		err.style.display = '';
		name.focus();
	}
	var add = E('button', { 'class': 'btn cbi-button cbi-button-add',
		'style': 'flex:0 0 auto;width:auto;min-width:110px;justify-content:center;text-align:center;margin:0',
		'click': function(ev) {
		ev.preventDefault();
		var v = name.value.trim(), id;
		if (!v) return fail(_('Please enter a name of your choice.'));
		var taken = uci.sections('zirgozar', 'shunt_rules').some(function(r) {
			return String(r.remarks || r['.name']) == v;
		});
		if (taken || uci.get('zirgozar', v) != null)
			return fail(_('This name already exists.'));
		if (/^[A-Za-z0-9_]+$/.test(v)) {
			id = v;
		} else {
			do {
				id = 'sr' + Math.floor(Math.random() * 0xffffff).toString(16).padStart(6, '0');
			} while (uci.get('zirgozar', id) != null);
		}
		uci.add('zirgozar', 'shunt_rules', id);
		uci.set('zirgozar', id, 'remarks', v);
		if (shuntGroup != 'default') uci.set('zirgozar', id, 'group', shuntGroup);
		return keepAndGo(shuntPage(id));
	} }, _('Add'));

	while (box.firstChild) box.removeChild(box.firstChild);
	box.appendChild(tabs);
	box.appendChild(E('table', { 'class': 'table cbi-section-table' }, rows));
	box.appendChild(E('div', { 'class': 'cbi-section-create zgz-shunt-add', 'style': 'display:block' }, [
		E('div', { 'style': 'display:flex;gap:10px;align-items:center;max-width:560px' }, [ name, add ]),
		err
	]));
}

function shuntRuleSection() {
	var box = E('div', {});
	drawShuntRules(box);
	return E('div', { 'class': 'cbi-section' }, [
		i18n.get() == 'fa'
			? E('h3', { 'dir': 'rtl' }, [ E('span', {}, _('Shunt Rule')), ' ', E('span', { 'dir': 'ltr' }, 'Sing-Box/Xray') ])
			: E('h3', {}, 'Sing-Box/Xray ' + _('Shunt Rule')),
		E('div', { 'class': 'cbi-section-descr' }, E('span', { 'style': 'color:red' },
			_('Please note attention to the priority, the higher the order, the higher the priority.'))),
		box
	]);
}

function hostname(v) {
	return /^[A-Za-z0-9_]([A-Za-z0-9_-]{0,62}\.)*[A-Za-z0-9_-]{1,63}\.?$/.test(v);
}

function renderRebindDomains(option, defaults, cfgvalue) {
	function normalize(domain) { return domain.trim().toLowerCase().replace(/\.$/, ''); }
	var configured = Array.isArray(cfgvalue) ? cfgvalue : (cfgvalue || '').split(/\s+/);
	var custom = Array.from(new Set(configured.map(normalize).filter(function(domain) {
		return domain && defaults.indexOf(domain) === -1;
	})));
	var readonly = option.readonly != null ? option.readonly : option.map.readonly;
	var select = E('select', { 'aria-label': _('Domains'), 'dir': 'ltr' });
	var input = E('input', { 'type': 'text', 'dir': 'ltr', 'placeholder': 'example.ir',
		'aria-label': _('Custom domains') });
	var status = E('p', { 'role': 'status', 'class': 'zgz-routing-status' });
	var remove = pui.btn(_('Remove'), 'danger mk-small', function() {
		var index = custom.indexOf(select.value);
		if (index === -1) return;
		custom.splice(index, 1);
		refresh(custom[index] || custom[index - 1] || '');
		select.focus();
	}, 'trash');
	function refresh(selected) {
		function group(label, domains) {
			return E('optgroup', { 'label': _(label) }, domains.map(function(domain) {
				return E('option', { 'value': domain }, domain);
			}));
		}
		while (select.firstChild) select.removeChild(select.firstChild);
		select.appendChild(E('option', { 'value': '' }, _('Select a domain')));
		select.appendChild(group('Built-in domains', defaults));
		if (custom.length) select.appendChild(group('Custom domains', custom));
		select.value = selected;
		showRemove();
	}
	function showRemove() { remove.hidden = readonly || custom.indexOf(select.value) === -1; }
	function addDomain() {
		var domain = normalize(input.value);
		if (!domain || domain.length > 253 || !hostname(domain)) {
			status.textContent = _('That does not look like a domain name');
			return;
		}
		if (defaults.indexOf(domain) === -1 && custom.indexOf(domain) === -1) custom.push(domain);
		input.value = '';
		status.textContent = '';
		refresh(domain);
	}
	select.addEventListener('change', showRemove);
	input.addEventListener('keydown', function(ev) {
		if (ev.key === 'Enter') { ev.preventDefault(); addDomain(); }
	});
	option.formvalue = function() { return custom.slice(); };
	refresh('');
	return E('div', { 'class': 'zgz-rebind-domains' }, [
		E('div', { 'class': 'zgz-rebind-row' }, [ select, remove ]),
		readonly ? null : E('div', { 'class': 'zgz-rebind-row' }, [
			input, pui.btn(_('Add'), 'primary mk-small', addDomain, 'plus')
		]),
		status
	]);
}

var routingSaved = {};

function routingManager() {
 function saved(key) {
  return Object.prototype.hasOwnProperty.call(routingSaved,key) ? routingSaved[key] : uci.get('zirgozar','config',key);
 }
 var domains = saved('game_domain');
 domains = domains == null ? ['geosite:category-games'] : (Array.isArray(domains) ? domains : String(domains).split(/\s+/));
 domains = domains.filter(function(domain) { return domain && domain !== 'none'; });
 var busy = false, panel, list, status;
 function save(key, value) {
  if (busy) return Promise.reject(new Error(_('Routing settings are busy. Try again.')));
  busy = true;
  panel.querySelectorAll('input, select, button').forEach(function(control) { control.disabled = true; });
  status.textContent = _('Saving and applying…');
  return callAction('routing_set', JSON.stringify({key:key, value:value})).then(function(result) {
   if (!result || !result.ok || result.error) throw new Error(_(result && result.error || 'Could not save settings.'));
   routingSaved[key] = value;
   status.textContent = _('Saved. Routing changes are being applied.');
  }).catch(function(error) {
   status.textContent = error.message || _('Could not save settings.');
   throw error;
  }).finally(function() {
   busy = false;
   panel.querySelectorAll('input, select, button').forEach(function(control) { control.disabled = false; });
  });
 }
 function toggle(key, label, description, extra) {
  var input = E('input', {type:'checkbox', 'change':function() {
   var enabled = input.checked;
   return save(key, enabled ? '1' : '0').catch(function() { input.checked = !enabled; });
  }});
  input.checked = /^(1|on|true|yes|enabled)$/.test(String(saved(key) || '0'));
  return E('div', {'class':'zgz-routing-control'}, [
   E('label', {}, [E('strong', {'class':'zgz-routing-title'}, _(label)), input]),
   E('p', {'class':'cbi-value-description'}, [_(description), extra ? ' ' + _(extra) : ''])
  ]);
 }
 function renderDomains() {
  while (list.firstChild) list.removeChild(list.firstChild);
  domains.forEach(function(domain, index) {
   list.appendChild(E('div', {'class':'zgz-game-domain'}, [
    E('code', {}, domain), pui.btn(_('Remove'), 'danger mk-small', function() {
     var next = domains.filter(function(_, i) { return i !== index; });
     return save('game_domain', next).then(function() { domains = next; renderDomains(); }).catch(function() {});
    }, 'trash')
   ]));
  });
  if (!domains.length) list.appendChild(E('p', {}, _('No game domains have been selected.')));
 }
 var domainInput = E('input', {type:'text', dir:'ltr', placeholder:'example.com', 'aria-label':_('Game domain')});
 function addDomain() {
  if (busy) return;
  var domain = domainInput.value.trim().toLowerCase().replace(/\.$/, '');
  if (domain.length > 253 || !/^(geosite:[a-z0-9][a-z0-9-]*|([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)$/.test(domain)) {
   status.textContent = _('That does not look like a domain name'); return;
  }
  if (domains.indexOf(domain) >= 0) { domainInput.value = ''; return; }
  if (domains.length >= 500) { status.textContent = _('Select up to 500 game domains.'); return; }
  var next = domains.concat([domain]);
  return save('game_domain', next).then(function() { domains = next; domainInput.value = ''; renderDomains(); }).catch(function() {});
 }
 domainInput.addEventListener('keydown', function(event) { if (event.key === 'Enter') { event.preventDefault(); addDomain(); } });
 var quic = E('select', {'aria-label':_('Refuse QUIC'), change:function() {
  var previous = quic.getAttribute('data-saved');
  return save('block_quic',quic.value).then(function() { quic.setAttribute('data-saved',quic.value); }).catch(function() { quic.value = previous; });
 }}, [['auto','Auto'],['1','Always'],['0','Never']].map(function(option) { return E('option', {value:option[0]}, _(option[1])); }));
 quic.value = saved('block_quic') || 'auto';
 quic.setAttribute('data-saved',quic.value);
 list = E('div', {'class':'zgz-game-domains'});
 status = E('p', {'role':'status','aria-live':'polite','class':'zgz-routing-status'}, '');
 panel = E('section', {'class':'cbi-section zgz-routing-manager','aria-labelledby':'zgz-routing-heading'}, [
  E('h3', {id:'zgz-routing-heading'}, _('Traffic management')),
  E('p', {}, _('Changes here are saved and applied automatically.')),
  E('h3', {}, _('Direct traffic bypass')),
  E('p', {'class':'cbi-value-description zgz-section-help'}, _('Choose countries independently: one, two, or all three. Sites and destination IPs listed for enabled countries connect directly, using your normal internet connection. Requires routing data containing those countries; custom shunt and device rules take priority.')),
  toggle('route_ir','Iran','Send Iranian sites and destination IPs directly. Turn off to use the normal routing policy.'),
  toggle('route_ru','Russia','Send Russian sites and destination IPs directly. Turn off to use the normal routing policy.'),
  toggle('route_cn','China','Send Chinese sites and destination IPs directly. Turn off to use the normal routing policy.'),
  E('h3', {}, _('Block')),
  toggle('block_ads','Block advertising','Block advertising for every device. Requires the routing data.'),
  toggle('block_porn','Block porn sites','Block domains listed as porn sites. Requires the routing data.'),
  toggle('block_torrent','Block BitTorrent','Block BitTorrent traffic for every device.'),
  E('div', {'class':'zgz-routing-control'}, [E('label',{},[E('strong',{'class':'zgz-routing-title'},_('Refuse QUIC')),quic]), E('p',{'class':'cbi-value-description'},_('Makes browsers fall back to TCP. Automatic follows the active tunnel transport.'))]),
  E('h3', {}, _('Games')),
  toggle('route_games','Direct game sites','Send the selected game domains directly, outside the tunnel.',
   'geosite:category-games includes the full games category. Remove it to use only your own domains. A domain also includes its subdomains.'),
  list,
  E('div', {'class':'zgz-game-domain-add'}, [domainInput,pui.btn(_('Add'),'primary mk-small',addDomain,'plus')]),
  status
 ]);
 renderDomains();
 return panel;
}

return view.extend({
	__init__: function() { return pui.mount(this); },
	load: function() {
		return Promise.all([
			uci.load('zirgozar').catch(function() { return null; }),
			fs.read('/usr/share/zirgozar/rebind-domains').then(function(content) {
				return content.trim().split(/\s+/).filter(Boolean);
			}).catch(function() { return []; })
		]);
	},

	render: function(data) {
		i18n.setLang(uci.get('zirgozar', 'config', 'lang'));

		if (!listening) {
			listening = true;
			document.addEventListener('uci-applied', function() {
				callAction('rebind_apply', '').catch(function() {});
			});
		}

		var m, s, o, i;

		/* No title over the page: the tab bar already says where this is. */
		m = new form.Map('zirgozar');

		/* ----------------------------------------------------- rule status
		   option for option. */
		s = m.section(form.NamedSection, 'config', 'zirgozar', _('Rule status'));
		s.anonymous = true;

		o = s.option(form.Value, 'geoip_url', _('GeoIP Update URL'));
		sources('geoip').forEach(function(v) { o.value(v[0], v[1]); });
		o.default = sources('geoip')[0][0];
		o.rmempty = false;
		removableCustom(o, sources('geoip'));

		o = s.option(form.Value, 'geosite_url', _('Geosite Update URL'));
		sources('geosite').forEach(function(v) { o.value(v[0], v[1]); });
		o.default = sources('geosite')[0][0];
		o.rmempty = false;
		removableCustom(o, sources('geosite'));

		o = s.option(form.Value, 'geo_dir', _('Location of Geo rule files'),
			_('This variable specifies a directory where geoip.dat and geosite.dat files are. The full files are about 17 MB and 8 MB; on a router short of flash, point this at USB storage or choose the lite files above.'));
		o.placeholder = '/etc/zirgozar/geo';
		o.default = '/etc/zirgozar/geo';

		o = s.option(form.ListValue, 'geo_update_week_mode', _('Auto Update Mode'),
			_('The files ticked below are downloaded again at this time, and the tunnel, if it is running, restarted to read them.'));
		o.value('', _('Disable'));
		o.value('8', _('Loop Mode'));
		WEEK.forEach(function(d) { o.value(d[0], _(d[1])); });

		o = s.option(form.Value, 'geo_update_time_mode', _('Update Time'));
		for (i = 0; i < 24; i++)
			o.value(i + ':00');
		o.default = '0:00';
		o.datatype = 'timehhmm';
		WEEK.forEach(function(d) { o.depends('geo_update_week_mode', d[0]); });

		o = s.option(form.ListValue, 'geo_update_interval_mode', _('Update Interval(hour)'));
		for (i = 1; i <= 24; i++)
			o.value(String(i), i + ' ' + _('Hour'));
		o.default = '2';
		o.depends('geo_update_week_mode', '8');

		o = s.option(form.Flag, 'geoip_update', 'GeoIP', _('Updated by the button below and by the automatic update.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'geosite_update', 'Geosite', _('Updated by the button below and by the automatic update.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.DummyValue, '_geo_update', _('Rule version'));
		o.render = function() {
			var map = this.map;
			function ticked(name) {
				var opt = map.lookupOption(name, 'config');
				return opt && opt[0] ? opt[0].formvalue('config') == '1' : true;
			}
			/* The address as the field shows it, and whether that is still
			   only on the page. */
			function shown(name) {
				var opt = map.lookupOption(name, 'config');
				return opt && opt[0] ? String(opt[0].formvalue('config') || '').trim() : '';
			}
			function unsaved(name) {
				var opt = map.lookupOption(name, 'config');
				return !!(opt && opt[0] && shown(name) != String(opt[0].cfgvalue('config') || '').trim());
			}
			return E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, _('Rule version')),
				E('div', { 'class': 'cbi-value-field' }, [
					E('div', { 'id': 'pwp-geo-status' }, []),
					E('div', { 'style': 'display:flex;gap:10px;flex-wrap:wrap;align-items:center;margin-top:10px' }, [
						pui.btn(_('Update'), 'primary mk-small', function(ev) {
							var b = ev.currentTarget;
							var ip = ticked('geoip_update'), site = ticked('geosite_update');
							if (!ip && !site) {
								pui.note(b, _('Tick GeoIP, Geosite or both first.'), 'warn');
								return;
							}
							/* The addresses on screen go with it: the router still
							   has the saved ones until Save & Apply. */
							var arg = (ip && site ? 'all' : ip ? 'geoip' : 'geosite') + ';' +
								shown('geoip_url') + ';' + shown('geosite_url');
							var later = unsaved('geoip_url') || unsaved('geosite_url');
							return callAction('geo_update', arg).then(function(r) {
								if (r && r.error) pui.note(b, _(r.error), 'error');
								else if (later) pui.note(b, _('Downloading from the addresses shown. Press Save & Apply as well, or the automatic update will go back to the saved ones.'), 'info');
								else pui.note(b, _('Downloading. The page will show the new size when it is done.'), 'info');
							});
						}, 'download')
					])
				])
			]);
		};

		/* ------------------------------------------------------ rebind */
		s = m.section(form.NamedSection, 'config', 'zirgozar', _('Sites with a rebind weakness'));
		pui.collapseSection(s, 'rebind');
		s.anonymous = true;

		var rebindDefaults = data[1];
		o = s.option(rebindDefaults.length ? form.DynamicList : form.DummyValue, 'rebind_domain', _('Domains'));
		o.description = _('Some sites answer with a private address — Iranian banks and government services among them, which resolve to 10.x addresses inside the country. The router’s DNS protection against rebind attacks refuses those answers, and the site simply does not open. Every name listed here is excused from that protection, together with everything under it.');
		o.renderWidget = function(section_id, option_index, cfgvalue) {
			return rebindDefaults.length ? renderRebindDomains(this, rebindDefaults, cfgvalue) :
				E('p', { 'role': 'status' }, _('Could not load settings. Reload this page to retry.'));
		};

		/* --------------------------------------------------- direct names */
		s = m.section(form.NamedSection, 'config', 'zirgozar', _('Direct addresses and domains'));
		s.anonymous = true;

		o = s.option(form.DynamicList, 'direct_ip', _('Direct IP List'),
			E('span', { 'style': 'color:#ef4444' },
				_('These had been joined ip addresses will connect directly (not entering the core).')));
		o.validate = function(section_id, value) {
			if (!value) return true;
			value = value.trim();
			if (/^geoip:!?[a-zA-Z0-9_-]+$/.test(value) || /^ext:[a-zA-Z0-9_.-]+:[a-zA-Z0-9_!@-]+$/.test(value)) return true;
			var parts = value.split('/'), octets = parts[0].split('.');
			var mask = parts[1] && parts[1].split('.');
			var dottedMask = mask && mask.length === 4 && mask.every(function(v) { return /^\d{1,3}$/.test(v) && Number(v) <= 255; });
			if (parts.length <= 2 && octets.length === 4 && octets.every(function(v) { return /^\d{1,3}$/.test(v) && Number(v) <= 255; }) &&
				(parts.length === 1 || dottedMask || /^\d{1,2}$/.test(parts[1]) && Number(parts[1]) <= 32)) return true;
			return _('Invalid value.');
		};
		o.write = function(section_id, value) { uci.set('zirgozar', section_id, this.option, (value || []).map(function(v) { return v.trim(); })); };
		o.placeholder = '1.2.3.4 or ext:geoip_IR.dat:ir';
		o.description = _('Use regexp:, geosite: or ext:geosite_IR.dat:ir for domains; use geoip: or ext:geoip_IR.dat:ir for IP rules. External .dat files must exist in the configured geo directory and contain the requested tag.');

		o = s.option(form.DynamicList, 'direct_domain', _('Domains'));
		o.description = _('These sites always go straight out, never through the tunnel. A name covers everything under it: example.com also covers www.example.com. Xray’s own forms — full:, regexp:, keyword: — are accepted as written.') + ' ' + _('Use regexp:, geosite: or ext:geosite_IR.dat:ir for domains; use geoip: or ext:geoip_IR.dat:ir for IP rules. External .dat files must exist in the configured geo directory and contain the requested tag.');
		o.placeholder = 'example.com';
		o.validate = function(section_id, value) {
			if (!value) return true;
			value = value.trim();
			if (/^geosite:[a-zA-Z0-9_@!-]+$/.test(value) || /^geoip:!?[a-zA-Z0-9_-]+$/.test(value) || /^ext:[a-zA-Z0-9_.-]+:[a-zA-Z0-9_!@-]+$/.test(value)) return true;
			if (/^(domain|full):/.test(value)) value = value.replace(/^[a-z]+:/, '');
			else if (/^(regexp|keyword):./.test(value)) return true;
			if (hostname(value.replace(/^\./, ''))) return true;
			return _('That does not look like a domain name');
		};
		o.write = function(section_id, value) { uci.set('zirgozar', section_id, this.option, (value || []).map(function(v) { return v.trim(); })); };

		return m.render().then(function(el) {
			/* Under the rule status. */
			var first = el.querySelector('.cbi-section');
			var shunt = shuntRuleSection();
			if (first && first.parentNode) first.parentNode.insertBefore(shunt, first.nextSibling);
			else el.appendChild(shunt);
			/* Filled in once it is in the document, then kept current - a
			   download takes a while, and this is where it shows. */
			window.setTimeout(function() { callGeo().then(renderGeo).catch(function() {}); }, 0);
			poll.add(function() {
				return callGeo().then(renderGeo).catch(function() {});
			}, 5);
			pui.sortable(el, 'zirgozar');
			return pui.page([ routingManager(), el ]);
		});
	}
});
