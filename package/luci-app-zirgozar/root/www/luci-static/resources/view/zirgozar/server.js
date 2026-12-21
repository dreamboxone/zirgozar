/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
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

var _ = i18n.tr;
var CONF = 'zirgozar_server';
var callServer = rpc.declare({ object: 'luci.zirgozar', method: 'server', expect: { '': {} } });
var callAction = rpc.declare({ object: 'luci.zirgozar', method: 'action',
	params: [ 'name', 'arg' ], expect: { '': {} } });

function keyValid(_section, value) {
	return /^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$/.test(value) &&
		value !== 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' ||
		_('Enter a WireGuard key in Base64 format.');
}

function endpointHost() {
	var host = uci.get(CONF, 'global', 'endpoint') || window.location.hostname;
	return host.includes(':') && host[0] !== '[' ? '[' + host + ']' : host;
}

function clientTemplate(section) {
	var publicKey = uci.get(CONF, 'global', 'public_key');
	var address = uci.get(CONF, section, 'address');
	if (!publicKey || !address)
		return '';
	return [
		'[Interface]',
		'PrivateKey = <client-private-key>',
		'Address = ' + address + '/32',
		'DNS = 1.1.1.1',
		'',
		'[Peer]',
		'PublicKey = ' + publicKey,
		'Endpoint = ' + endpointHost() + ':' + (uci.get(CONF, 'global', 'port') || '51820'),
		'AllowedIPs = 0.0.0.0/0',
		'PersistentKeepalive = 25',
		''
	].join('\n');
}

function renderStatus(data, status) {
	status = status || document.getElementById('zgz-server-status');
	if (!status) return;
	if (!data || !data.enabled)
		status.textContent = _('Server Mode is off.');
	else if (data.singbox_error)
		status.textContent = _(data.singbox_error);
	else if (data.singbox)
		status.textContent = _('Running (%s), listening on %s.').format('WireGuard', 'UDP ' + data.ports);
	else
		status.textContent = _('No server is running. Add one below and press Save & Apply.');
}

return view.extend({
	__init__: function() { return pui.mount(this); },
	load: function() {
		return Promise.all([ callServer(), uci.load('zirgozar'), uci.load(CONF) ]);
	},

	render: function(data) {
		i18n.setLang(uci.get('zirgozar', 'config', 'lang'));
		var m = new form.Map(CONF);
		var s = m.section(form.NamedSection, 'global', 'global', 'WireGuard');

		var o = s.option(form.DummyValue, '_status', _('Status'));
		o.rawhtml = true;
		o.cfgvalue = function() { return '<span id="zgz-server-status" role="status"></span>'; };

		o = s.option(form.Flag, 'enable', _('Enable server'));
		o.rmempty = false;

		o = s.option(form.Value, 'port', _('Port'));
		o.datatype = 'port';
		o.default = '51820';
		o.rmempty = false;

		o = s.option(form.Value, 'address', _('Server tunnel address'), _('Use a private IPv4 subnet, for example 10.7.0.1/24.'));
		o.datatype = 'cidr4';
		o.default = '10.7.0.1/24';
		o.rmempty = false;

		o = s.option(form.Value, 'endpoint', _('Public address'));
		o.datatype = 'host';
		o.placeholder = window.location.hostname;

		o = s.option(form.ListValue, 'outbound', _('Traffic Outbound'),
			_('Tunnel uses the active Zirgozar routing policy through the Node SOCKS port. If the port is unavailable, Internet traffic cannot fall back to Direct.'));
		o.value('tunnel', _('Zirgozar Tunnel'));
		o.value('direct', _('Direct'));
		o.default = 'tunnel';
		o.rmempty = false;

		o = s.option(form.Flag, 'accept_lan', _('Allow access to private networks'));
		o.rmempty = false;

		var fileKey = uci.get(CONF, 'global', 'key_source') === 'file';
		if (fileKey) {
			o = s.option(form.DummyValue, '_key_file', _('Private Key'));
			o.cfgvalue = function() { return _('Stored in a separate administrator-managed file: /etc/zirgozar/secrets/server-wireguard.key'); };
		} else {
			o = s.option(form.Value, 'private_key', _('Private Key'));
			o.password = true;
			o.validate = keyValid;
		}

		o = s.option(form.Value, 'public_key', _('Public Key'));
		o.validate = keyValid;

		if (!fileKey) {
			o = s.option(form.Button, '_generate', _('Router key'));
			o.inputtitle = _('Generate');
			o.inputstyle = 'apply';
			o.onclick = function(e, section) {
				var button = e.currentTarget;
				return callAction('server_keys', 'wg').then(function(result) {
					if (!result || !result.ok) {
						pui.note(button, _('Install sing-box to run the WireGuard server.'), 'error');
						return;
					}
					s.getUIElement(section, 'private_key').setValue(result.private);
					s.getUIElement(section, 'public_key').setValue(result.public);
					pui.note(button, _('A new key pair. Save & Apply to use it.'), 'ok');
				});
			};
		}

		var peers = m.section(form.GridSection, 'peer', _('Users Manager'),
			_('Generate the key pair on the client and enter only its public key here.'));
		peers.anonymous = true;
		peers.addremove = true;

		o = peers.option(form.Value, 'name', _('Name'));
		o.rmempty = false;
		o = peers.option(form.Flag, 'enable', _('Enable'));
		o.default = '1';
		o.rmempty = false;
		o = peers.option(form.Value, 'address', _('Client tunnel address'));
		o.datatype = 'ip4addr(1)';
		o.placeholder = '10.7.0.2';
		o.rmempty = false;
		o = peers.option(form.Value, 'public_key', _('Public Key'));
		o.modalonly = true;
		o.rmempty = false;
		o.validate = keyValid;

		o = peers.option(form.DummyValue, '_client', _('Client configuration'));
		o.textvalue = function(section) {
			var template = clientTemplate(section);
			if (!template) return '—';
			return E('button', {
				'class': 'btn cbi-button',
				'type': 'button',
				'aria-label': _('Client configuration') + ': ' + (uci.get(CONF, section, 'name') || uci.get(CONF, section, 'address') || section),
				'click': function() {
					ui.showModal(_('Client configuration'), [
						E('p', _('Replace the private key placeholder on the client. Keep that key on the client.')),
						E('textarea', { 'class': 'cbi-input-textarea', 'rows': 10, 'readonly': 'readonly' }, [template]),
						E('div', { 'class': 'right' }, [
							E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
						])
					]);
				}
			}, _('Client configuration'));
		};

		return m.render().then(function(element) {
			var status = element.querySelector('#zgz-server-status');
			renderStatus(data[0], status);
			poll.add(function() {
				return callServer().then(function(result) { renderStatus(result); }).catch(function() {});
			}, 5);
			return pui.page([element]);
		});
	}
});
