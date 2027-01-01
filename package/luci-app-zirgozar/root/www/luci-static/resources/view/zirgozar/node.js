/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
 * Part of Zirgozar - https://github.com/dreamboxone/zirgozar
 *
 * One node added by hand, field by field - the Node Config page.
 *
 * A node is kept as its share link, because that is what every other part of
 * the program reads. This page takes the link apart into its fields, and on
 * save puts it back together from them. Settings without a link parameter,
 * such as TCP Fast Open and the outbound target strategy, stay beside the
 * link and zgz-parse puts them into the outbound.
 *
 * A node that is a whole file - a WireGuard or AmneziaWG .conf, an OpenVPN
 * profile - or several links pasted into one, is edited as the text it is.
 *
 * Above the fields, the four buttons: a link to replace this one, the
 * link the fields now make, that link as a QR code, and the node as a whole
 * Xray configuration to download.
 */
'use strict';
'require view';
'require form';
'require uci';
'require ui';
'require rpc';
'require zirgozar.i18n as i18n';
'require zirgozar.qr as qr';
'require zirgozar.ui as pui';
'require zirgozar.nodelink as nodelink';
'require zirgozar.presets as presets';
'require zirgozar.transport as transport';
'require zirgozar.aetherscan as aetherscan';

var _ = i18n.tr;

var callNodeConfig = rpc.declare({ object: 'luci.zirgozar', method: 'nodeconfig',
                                   params: [ 'sid' ], expect: { '': {} } });
var callNodes = rpc.declare({ object: 'luci.zirgozar', method: 'nodes', expect: { '': {} } });
var callSubNodes = rpc.declare({ object: 'luci.zirgozar', method: 'subnodes', expect: { '': {} } });
var callBalancingNodes = rpc.declare({ object: 'luci.zirgozar', method: 'balancingnodes', expect: { '': {} } });
var callLan = rpc.declare({ object: 'luci.zirgozar', method: 'lan', expect: { '': {} } });
var callNodeOrigins = rpc.declare({ object: 'luci.zirgozar', method: 'nodeorigins',
	params: [ 'tags' ], expect: { '': {} } });

/* --------------------------------------------------------- the link, apart */

var SCHEMES = {
	vless: 'vless', vmess: 'vmess', trojan: 'trojan', ss: 'shadowsocks',
	socks: 'socks', socks5: 'socks', http: 'http', https: 'http',
	hysteria2: 'hysteria2', hy2: 'hysteria2', tuic: 'tuic', warp: 'warp',
	wireguard: 'wireguard', wg: 'wireguard'
};

SCHEMES['wireguard+file'] = 'wireguard';
SCHEMES.balancing = '_balancing';
SCHEMES.shunt = '_shunt';
SCHEMES.interface = '_iface';
SCHEMES.aether = 'aether';
SCHEMES.masque = 'masque';
SCHEMES.l2tp = 'l2tp';
SCHEMES['l2tp+ipsec'] = 'l2tp';
SCHEMES.pptp = 'pptp';
SCHEMES.sstp = 'sstp';
SCHEMES.ikev2 = 'ikev2';
SCHEMES.anytls = 'anytls';
SCHEMES.snell = 'snell';
SCHEMES['naive+https'] = 'naive';
SCHEMES['naive+quic'] = 'naive';
SCHEMES.openconnect = 'openconnect';
SCHEMES.tailscale = 'tailscale';
SCHEMES.hysteria = 'hysteria';
SCHEMES.ssh = 'ssh';
SCHEMES.ssr = 'ssr';
SCHEMES.mierus = 'mieru';
SCHEMES.mieru = 'mieru';
SCHEMES.sq = 'shadowquic';
SCHEMES.shadowquic = 'shadowquic';
var OC_FLAVORS = [ [ 'anyconnect', 'Cisco AnyConnect / ocserv' ], [ 'gp', 'GlobalProtect' ], [ 'fortinet', 'Fortinet' ],
	[ 'f5', 'F5' ], [ 'pulse', 'Pulse Secure' ], [ 'nc', 'Juniper Network Connect' ] ];
/* The PPP and IKEv2 accounts, each with the port its servers listen on:
   providers hand them out with only a server name. */
var PPP_PORT = { l2tp: '1701', pptp: '1723', sstp: '443', ikev2: '500' };
var AETHER_FIELDS = 'protocol scan ip transport outer inner noize dns exit_loc fragment fragment_size fragment_delay ech ech_dns ech_domain api_address api_ech api_ech_dns fingerprint sni psiphon psiphon_mode region tor tor_bridges tor_relays bridges cdn_ips cdn_sni cdn_sets psiphon_bundled psiphon_servers'.split(' ');
var AETHER_EXTRA = 'api_host api_sni exit_loc_secs stats stats_secs quick_reconnect h2_peer handshake_via nat64 opener quic_v2 data_check validate_secs startup_secs reconnect_secs tls_verify ech_config tls_ciphers tls13_ciphers tls_groups tls_key_shares disable_grease enable_grease_sigalgs tls_sigalgs tls_cert_compression tls_alps tls_trust_anchors tls_server_padding enable_ech_grease disable_ocsp_stapling disable_sct disable_session_ticket disable_extension_permutation keepalive profile_retry tor_relay_ports tor_bridge_file psiphon_config team access_id access_secret access_token gateway route_block route_direct routes perf log_level route_sniff route_sniff_ms wg_endpoint_cooldown_secs wg_stale_secs masque_h2_keepalive_secs masque_h2_keepalive_timeout_secs ironclad_port max_clients half_close_secs tcp_keepalive_secs tcp_connect_secs reprovision'.split(' ');
AETHER_FIELDS = AETHER_FIELDS.concat(AETHER_EXTRA, [
	'psiphon_tactics', 'psiphon_ready_secs', 'tor_direct_secs', 'tor_stall_secs', 'tor_bridge_secs', 'tor_country', 'tor_log'
]);

/* Vwarp's disguises for the first packets, lightest first. */
var NOIZE = [ 'minimal', 'light', 'medium', 'heavy', 'stealth', 'gfw', 'firewall' ];

var WARP_COUNTRIES = [ 'AT', 'AU', 'BE', 'BG', 'CA', 'CH', 'CZ', 'DE', 'DK', 'EE', 'ES', 'FI', 'FR', 'GB', 'HR',
	'HU', 'IE', 'IN', 'IT', 'JP', 'LV', 'NL', 'NO', 'PL', 'PT', 'RO', 'RS', 'SE', 'SG', 'SK', 'US' ];

var callWarp = rpc.declare({ object: 'luci.zirgozar', method: 'warp',
                             params: [ 'sid' ], expect: { '': {} } });
var callAction = rpc.declare({ object: 'luci.zirgozar', method: 'action',
                               params: [ 'name', 'arg' ], expect: { '': {} } });

function b64dec(s) {
	s = String(s || '').replace(/-/g, '+').replace(/_/g, '/').replace(/\s+/g, '');
	while (s.length % 4) s += '=';
	try {
		return decodeURIComponent(Array.prototype.map.call(atob(s), function(c) {
			return '%' + ('00' + c.charCodeAt(0).toString(16)).slice(-2);
		}).join(''));
	} catch (e) {
		try { return atob(s); } catch (e2) { return null; }
	}
}

function b64enc(s) {
	return btoa(unescape(encodeURIComponent(s)));
}

function dec(s) {
	try { return decodeURIComponent(String(s || '').replace(/\+/g, '%20')); }
	catch (e) { return String(s || ''); }
}

function enc(s) {
	return encodeURIComponent(String(s == null ? '' : s));
}

/* host:port, with an IPv6 address in brackets. */
function splitHostPort(s) {
	var m = String(s || '').match(/^\[([^\]]+)\]:(\d+)$/) || String(s || '').match(/^([^:]+):(\d+)$/);
	return m ? { host: m[1], port: m[2] } : null;
}

/* The server name in what was typed for an L2TP server: no scheme, no path. */
function l2tpServer(v) {
	var host = String(v || '').trim().replace(/^[A-Za-z][A-Za-z0-9+.-]*:\/\//, '').replace(/[\/?#].*$/, '');
	return /^\[[0-9A-Fa-f:.]+\]$/.test(host) ? host.slice(1, -1) : host;
}

function joinHostPort(h, p) {
	return (String(h).indexOf(':') >= 0 ? '[' + h + ']' : h) + ':' + p;
}

function parseQuery(q) {
	var out = {};
	String(q || '').split('&').forEach(function(kv) {
		if (!kv) return;
		var i = kv.indexOf('=');
		var key = dec(i < 0 ? kv : kv.slice(0, i));
		var value = i < 0 ? '' : kv.slice(i + 1);
		if (/^(fm|cp|echOutbound|headers)$/.test(key)) value = value.replace(/\+/g, '%20');
		out[key] = dec(value);
	});
	return out;
}

function buildQuery(q) {
	return Object.keys(q).filter(function(k) { return q[k] != null && q[k] !== ''; })
		.map(function(k) { return enc(k) + '=' + enc(q[k]); }).join('&');
}

/* What one link is, as the fields of this page; null when it is not one this
   page knows. Query parameters it has no field for are kept and written back. */
function aetherExitNodes(sections, sid) {
	return sections.filter(function(n) {
		if (n['.name'] == sid || n.enabled == '0') return false;
		var link = String(n.link || '').trim();
		if (/^\[interface\]/i.test(link))
			return !/^\s*(jc|jmin|jmax|s[1-4]|h[1-4]|i[1-5])\s*=/im.test(link);
		return /^(vless|vmess|trojan|ss|shadowsocks|socks|socks5|http|https|wireguard|wg|warp|masque):\/\//i.test(link);
	}).map(function(n) {
		return { tag: n['.name'], label: n.name || n['.name'] };
	});
}

function parseLink(link) {
	var s = String(link || '').trim();
	/* Pasted Aether links may have spaces beside query separators. Keep
	   multiline input in the text editor, where it can contain several links. */
	if (/^aether:\/\//i.test(s) && !/[\r\n]/.test(s)) {
		var fragment = s.indexOf('#');
		var queryEnd = fragment < 0 ? s.length : fragment;
		s = s.slice(0, queryEnd).replace(/[ \t]*([?&=])[ \t]*/g, '$1') + s.slice(queryEnd);
	}
	if (/\s/.test(s)) return null;
	var m = s.match(/^([a-z0-9+.-]+):\/\/(.*)$/i);
	if (!m || !SCHEMES[m[1].toLowerCase()]) return null;
	var proto = SCHEMES[m[1].toLowerCase()], body = m[2], f = { proto: proto, rest: {} };
	var h = body.indexOf('#');
	if (h >= 0) { f.name = dec(body.slice(h + 1)); body = body.slice(0, h); }
	if (proto == '_balancing' || proto == '_shunt' || proto == '_iface')
		return f;

	if (proto == 'ssr') {
		/* host:port:protocol:method:obfs:base64(password)/?obfsparam=&protoparam=&remarks= */
		var sd = b64dec(body) || '', sq = {}, sp = sd.indexOf('/?');
		if (sp >= 0) { sq = parseQuery(sd.slice(sp + 2)); sd = sd.slice(0, sp); }
		var sa = sd.replace(/\/$/, '').split(':');
		if (sa.length < 6) return null;
		var sn = sa.length;
		f.address = sa.slice(0, sn - 5).join(':').replace(/^\[|\]$/g, ''); f.port = sa[sn - 5];
		f.ssr_protocol = sa[sn - 4]; f.ssr_method = sa[sn - 3]; f.ssr_obfs = sa[sn - 2];
		f.password = b64dec(sa[sn - 1]) || '';
		f.ssr_obfs_param = b64dec(sq.obfsparam || '') || ''; f.ssr_protocol_param = b64dec(sq.protoparam || '') || '';
		f.name = f.name || b64dec(sq.remarks || '') || '';
		return f;
	}

	if (proto == 'vmess') {
		var j = null;
		try { j = JSON.parse(b64dec(body) || ''); } catch (e) {}
		if (!j) return null;
		f.address = j.add; f.port = String(j.port || '');
		f.uuid = j.id; f.alter_id = String(j.aid || '0'); f.vmess_security = j.scy || 'auto';
		f.type = j.net || 'tcp'; f.header_type = j.type || '';
		f.host = j.host || ''; f.path = j.path || '';
		f.security = (j.tls == 'tls' || j.tls == 'reality') ? j.tls : 'none';
		f.sni = j.sni || ''; f.alpn = j.alpn || ''; f.fp = j.fp || '';
		f.name = f.name || j.ps || '';
		if (f.type == 'grpc') {
			f.service_name = f.path; f.grpc_mode = j.mode || (j.type == 'multi' ? 'multi' : '');
			j.authority = j.authority || f.host; f.path = ''; delete j.mode;
		}
		if (f.type == 'kcp') { f.kcp_seed = f.path; f.path = ''; }
		['v', 'ps', 'add', 'port', 'id', 'aid', 'scy', 'net', 'type', 'host', 'path', 'tls', 'sni', 'alpn', 'fp']
			.forEach(function(k) { delete j[k]; });
		f.rest = j;
		return f;
	}

	var q = {}, qi = body.indexOf('?');
	if (qi >= 0) { q = parseQuery(body.slice(qi + 1)); body = body.slice(0, qi); }
	/* host:port/?… - hysteria2's own form, and Shadowsocks' SIP002 - is the
	   same link as host:port?…, and zgz-parse reads it so. */
	body = body.replace(/\/+$/, '');
	if (proto == 'aether') {
		f.aether_endpoint = body;
		AETHER_FIELDS.forEach(function(k) { f['aether_' + k] = q[k] || ''; delete q[k]; });
		if (!f.aether_protocol || f.aether_protocol == 'warp') f.aether_protocol = 'wg';
		f.aether_scan = f.aether_scan || 'balanced';
		f.aether_ip = f.aether_ip || 'v4';
		f.aether_transport = f.aether_transport || 'h3';
		f.rest = q;
		return f;
	}

	/* warp://[licence@]endpoint-or-auto?mode=…#name - see zgz-parse. */
	if (proto == 'warp') {
		var wat = body.indexOf('@'), wq = function(k) { var v = q[k]; delete q[k]; return v == null ? '' : v; };
		f.warp_key = wat >= 0 ? dec(body.slice(0, wat)) : wq('key');
		var ep = (wat >= 0 ? body.slice(wat + 1) : body).replace(/\/+$/, '');
		f.warp_endpoint = (ep.toLowerCase() == 'auto') ? '' : ep;
		var md = wq('mode').toLowerCase();
		f.warp_mode = { '': 'warp', normal: 'warp', wiw: 'gool', 'warp-in-warp': 'gool', cfon: 'psiphon' }[md] || md;
		f.warp_country = wq('country').toUpperCase() || 'AT';
		var sc = wq('scan');
		f.warp_scan = (sc === '' || sc == '1' || sc == 'true') ? '1' : '0';
		f.warp_rtt = wq('rtt');
		f.warp_ipv = wq('ipv');
		f.warp_dns = wq('dns');
		f.warp_reserved = wq('reserved');
		/* MASQUE is disguised unless the link says off; WireGuard is not unless
		   it says how. */
		var nz = wq('noize').toLowerCase();
		f.warp_noize = NOIZE.indexOf(nz) >= 0 ? nz : (f.warp_mode == 'masque' && nz != 'off' ? 'medium' : 'off');
		f.warp_mt = wq('mt') == 'h3' ? 'h3' : 'h2';
		f.rest = q;
		return f;
	}

	if (proto == 'openconnect' || proto == 'tailscale') {
		var oat = body.lastIndexOf('@'), ocred = oat >= 0 ? body.slice(0, oat) : '', ohost = oat >= 0 ? body.slice(oat + 1) : body;
		var oq = function(k) { var v = q[k]; delete q[k]; return v == null ? '' : v; };
		var sl = ohost.indexOf('/');
		f.oc_path = sl >= 0 ? ohost.slice(sl).replace(/\/+$/, '') : '';
		ohost = sl >= 0 ? ohost.slice(0, sl) : ohost;
		var ohp = splitHostPort(ohost) || (ohost ? { host: ohost.replace(/^\[|\]$/g, ''), port: '443' } : null);
		if (proto == 'openconnect') {
			if (!ohp) return null;
			var oci = ocred.indexOf(':');
			f.user = dec(oci >= 0 ? ocred.slice(0, oci) : ocred); f.password = oci >= 0 ? dec(ocred.slice(oci + 1)) : '';
			f.address = ohp.host; f.port = ohp.port;
			f.oc_flavor = oq('flavor') || 'anyconnect'; f.oc_group = oq('group'); f.oc_fpr = oq('fingerprint');
			f.insecure = oq('insecure') == '1' ? '1' : '0';
		} else {
			f.ts_key = dec(ocred);
			f.ts_control = (!ohp || ohp.host == 'controlplane.tailscale.com') ? '' :
				(ohp.port == '443' ? ohp.host : joinHostPort(ohp.host, ohp.port));
			f.ts_exit = oq('exit_node'); f.ts_hostname = oq('hostname');
		}
		f.rest = q;
		return f;
	}

	/* mieru: the port is in the query, as port and protocol. A link with more
	   than one pair is several nodes, and is kept as text. */
	if (proto == 'mieru') {
		var mq = (s.split('?')[1] || '').split('#')[0];
		if ((mq.match(/(^|&)port=/g) || []).length != 1) return null;
		var mat = body.lastIndexOf('@');
		if (mat < 0) return null;
		var mc = body.slice(0, mat), mi = mc.indexOf(':');
		f.user = dec(mi >= 0 ? mc.slice(0, mi) : mc); f.password = mi >= 0 ? dec(mc.slice(mi + 1)) : '';
		f.address = body.slice(mat + 1).replace(/:\d+$/, '').replace(/^\[|\]$/g, '');
		var mp = String(q.port || ''); delete q.port;
		if (!/^\d+(-\d+)?$/.test(mp)) return null;
		f.port = mp.replace(/-.*/, ''); f.mieru_range = /-/.test(mp) ? mp : '';
		f.mieru_transport = String(q.protocol || 'TCP').toUpperCase() == 'UDP' ? 'UDP' : 'TCP'; delete q.protocol;
		f.mieru_mux = q.multiplexing || ''; delete q.multiplexing;
		f.mieru_handshake = q['handshake-mode'] || ''; delete q['handshake-mode'];
		if (!f.name && q.profile) f.name = q.profile;
		delete q.profile;
		f.rest = q;
		return f;
	}
	if (proto == 'shadowquic' && !/:[0-9]+$/.test(body)) body += ':443';

	var at = body.lastIndexOf('@'), cred = '', hp, authorityPorts = '';
	if (proto == 'hysteria2') {
		var authority = body.slice(at + 1);
		var portList = /:(\d+(?:-\d+)?(?:,\d+(?:-\d+)?)*)$/.exec(authority);
		if (portList && /[-,]/.test(portList[1])) {
			authorityPorts = portList[1];
			body = body.slice(0, at + 1 + portList.index + 1) + authorityPorts.split(/[-,]/)[0];
		} else if (!portList || /^\[[^\]]+\]$/.test(authority)) body += ':443';
	}
	/* L2TP, PPTP and SSTP have one port each, and providers give the
	   server without it. */
	if (PPP_PORT[proto]) {
		body = body.replace(/\/+$/, '');
		if (!/:[0-9]+$/.test(body)) body += ':' + PPP_PORT[proto];
	}
	if (at >= 0) { cred = body.slice(0, at); hp = splitHostPort(body.slice(at + 1)); }
	else if (proto == 'shadowsocks') {
		var d = b64dec(body) || '', a2 = d.lastIndexOf('@');
		if (a2 < 0) return null;
		cred = d.slice(0, a2); hp = splitHostPort(d.slice(a2 + 1));
		cred = '@plain@' + cred;
	}
	else hp = splitHostPort(body);
	if (!hp) return null;
	f.address = hp.host; f.port = hp.port;

	function take(k) { var v = q[k]; delete q[k]; return v == null ? '' : v; }
	function takeTransport() {
		f.type = take('type') || 'tcp'; f.host = take('host'); f.path = take('path');
		f.service_name = take('serviceName'); f.header_type = take('headerType');
		var mode = take('mode');
		if (f.type == 'grpc') f.grpc_mode = mode; else f.xhttp_mode = mode;
		f.extra = take('extra');
		if (f.type == 'xdrive') f.xdrive_settings = take('xdriveSettings');
		if (f.type == 'kcp') { f.kcp_seed = take('seed') || f.path; f.path = ''; }
	}
	function takeTls(defaultSecurity) {
		f.security = take('security') || defaultSecurity;
		f.sni = take('sni'); f.fp = take('fp'); f.alpn = take('alpn');
		f.pbk = take('pbk'); f.sid = take('sid'); f.spx = take('spx'); f.pqv = take('pqv');
	}

	if (proto == 'l2tp') {
		var li = cred.indexOf(':');
		if (li < 0) return null;
		f.user = dec(cred.slice(0, li)); f.password = dec(cred.slice(li + 1));
		f.l2tp_psk = take('psk');
		var lipsec = take('ipsec');
		f.l2tp_ipsec = /^l2tp\+ipsec:/i.test(link) || lipsec == '1' || (!!f.l2tp_psk && lipsec != '0') ? '1' : '0';
		f.l2tp_mtu = take('mtu') || '1400';
	} else if (proto == 'pptp' || proto == 'sstp') {
		var pi = cred.indexOf(':');
		if (pi < 0) return null;
		f.user = dec(cred.slice(0, pi)); f.password = dec(cred.slice(pi + 1));
		f.l2tp_mtu = take('mtu') || '1400';
		f.pptp_mppe = take('mppe') == '0' ? '0' : '1';
	} else if (proto == 'ikev2') {
		/* A username and password, or a shared key alone. */
		if (cred) {
			var ii = cred.indexOf(':');
			if (ii < 0) return null;
			f.user = dec(cred.slice(0, ii)); f.password = dec(cred.slice(ii + 1));
		}
		f.ikev2_psk = take('psk');
		f.ikev2_credential_ref = take('credential_ref');
		var kind = take('credential_kind');
		if (kind && (kind != 'psk' || !f.ikev2_credential_ref || f.user)) return null;
		if (!f.ikev2_psk && !f.user && kind != 'psk') return null;
		if (f.ikev2_credential_ref && (f.ikev2_psk || f.password || !/^[A-Za-z0-9_-]{1,64}$/.test(f.ikev2_credential_ref))) return null;
		f.ikev2_auth = f.ikev2_psk ? 'psk' : (kind == 'psk' ? 'file_psk' : (f.ikev2_credential_ref ? 'file' : 'eap'));
		f.ikev2_id = take('id'); f.ikev2_local_id = take('local_id');
		var ca = take('ca').replace(/ /g, '+');
		f.ikev2_ca = ca ? (b64dec(ca) || '') : '';
		f.l2tp_mtu = take('mtu') || '1400';
	} else if (proto == 'vless' || proto == 'trojan') {
		if (proto == 'vless') {
			f.uuid = dec(cred); f.encryption = take('encryption') || 'none'; f.flow = take('flow');
		} else {
			f.password = dec(cred);
		}
		takeTls(proto == 'trojan' ? 'tls' : 'none');
		takeTransport();
	} else if (proto == 'shadowsocks') {
		var c = cred.indexOf('@plain@') == 0 ? cred.slice(7) : (b64dec(cred) || dec(cred));
		if (c.indexOf(':') < 0) c = dec(cred);
		var ci = c.indexOf(':');
		f.ss_method = c.slice(0, ci); f.password = c.slice(ci + 1);
		var pl = take('plugin'), pluginSeparator = pl.indexOf(';');
		f.ss_plugin = pluginSeparator >= 0 ? pl.slice(0, pluginSeparator) : pl; f.ss_plugin_opts = pluginSeparator >= 0 ? pl.slice(pluginSeparator + 1) : '';
		if (f.ss_plugin == 'simple-obfs' || f.ss_plugin == 'obfs') f.ss_plugin = 'obfs-local';
		takeTls('none');
		takeTransport();
	} else if (proto == 'socks' || proto == 'http') {
		if (cred) {
			var u = b64dec(cred);
			if (!u || u.indexOf(':') < 0) u = dec(cred);
			var ui2 = u.indexOf(':');
			f.user = ui2 >= 0 ? u.slice(0, ui2) : u; f.password = ui2 >= 0 ? u.slice(ui2 + 1) : '';
		}
		/* This program's own query - see do_proxy in zgz-parse. */
		f.uot = take('uot') == '1' ? '1' : '0';
		f.http_version = take('httpVersion') || '';
		f.http_no_fallback = take('httpNoFallback') == '1' ? '1' : '0';
		takeTransport();
	} else if (proto == 'hysteria2' || proto == 'hysteria') {
		f.password = dec(cred);
		if (proto == 'hysteria') {
			f.password = take('auth') || f.password;
			f.sni = take('peer') || take('sni');
			f.hy1_obfs = take('obfsParam'); f.alpn = take('alpn');
		} else {
			f.sni = take('sni');
			f.hy2_obfs = take('obfs'); f.hy2_obfs_password = take('obfs-password');
		}
		f.insecure = take('insecure') == '1' ? '1' : '0';
		var queryPorts = take('mport'), legacyPorts = take('ports');
		f.hy_ports = authorityPorts || queryPorts || legacyPorts;
		f.hy_hop = String(take('hop_interval') || take('hopInterval')).replace(/s$/, '');
		f.hy_up = String(take('upmbps') || take('up')).replace(/\D.*$/, '');
		f.hy_down = String(take('downmbps') || take('down')).replace(/\D.*$/, '');
	} else if (proto == 'tuic') {
		var t = dec(cred), ti = t.indexOf(':');
		f.uuid = ti >= 0 ? t.slice(0, ti) : t; f.password = ti >= 0 ? t.slice(ti + 1) : '';
		f.sni = take('sni'); f.alpn = take('alpn'); f.cc = take('congestion_control');
		f.insecure = take('allow_insecure') == '1' ? '1' : '0';
		f.tuic_udp = take('udp_relay_mode');
		var zr = take('reduce_rtt') || take('zero_rtt');
		f.tuic_zero_rtt = (zr == '1' || zr == 'true') ? '1' : '0';
		f.tuic_heartbeat = String(take('heartbeat')).replace(/s$/, '');
	} else if (proto == 'shadowquic') {
		var qi2 = cred.indexOf(':');
		f.user = dec(qi2 >= 0 ? cred.slice(0, qi2) : cred); f.password = qi2 >= 0 ? dec(cred.slice(qi2 + 1)) : '';
		f.sni = take('sni'); f.alpn = take('alpn');
		f.sq_udp = take('udp_mode') == 'datagram' ? 'datagram' : 'stream';
		var zq = q.zero_rtt; delete q.zero_rtt;
		f.sq_zero_rtt = (zq != null && zq !== 'false' && zq !== '0') ? '1' : '0';
	} else if (proto == 'ssh') {
		var si = cred.indexOf(':');
		f.user = dec(si >= 0 ? cred.slice(0, si) : cred); f.password = si >= 0 ? dec(cred.slice(si + 1)) : '';
		var k = take('key');
		f.ssh_key = k ? (b64dec(k) || '') : '';
	} else if (proto == 'anytls') {
		f.password = dec(cred); f.sni = take('sni') || take('peer'); f.fp = take('fp'); f.alpn = take('alpn');
		f.insecure = (take('insecure') == '1' || take('allowInsecure') == '1') ? '1' : '0';
	} else if (proto == 'snell') {
		f.snell_psk = dec(cred);
		var sv = take('version') || '4';
		f.snell_version = sv == '5' ? '4' : sv;
		f.snell_obfs = take('obfs') == 'http' ? 'http' : '';
		f.snell_obfs_host = take('obfs-host'); f.snell_mode = take('mode');
	} else if (proto == 'naive') {
		var ni = cred.indexOf(':');
		f.user = dec(ni >= 0 ? cred.slice(0, ni) : cred); f.password = ni >= 0 ? dec(cred.slice(ni + 1)) : '';
		f.naive_quic = /^naive\+quic:/i.test(s) ? '1' : '0';
		f.sni = take('sni');
	} else if (proto == 'masque') {
		f.masque_key = dec(cred);
		f.masque_peer = take('publickey');
		f.masque_address = take('address');
		f.masque_dns = take('dns');
		f.masque_headers = take('headers');
		f.host = take('host'); f.path = take('path');
		f.sni = take('sni'); f.fp = take('fp'); f.alpn = take('alpn') || 'h3';
	} else if (proto == 'wireguard') {
		/* wireguard://PRIVATE-KEY@endpoint?address=…&publickey=… - see
		   do_wireguard in zgz-parse. */
		f.wg_auth = m[1].toLowerCase() == 'wireguard+file' ? 'file' : 'inline';
		f.wg_credential_ref = f.wg_auth == 'file' ? dec(cred) : '';
		f.wg_secret = f.wg_auth == 'file' ? '' : dec(cred);
		f.wg_address = take('address');
		f.wg_pubkey = take('publickey') || take('public-key');
		f.wg_psk = take('presharedkey'); f.wg_reserved = take('reserved');
		var filePsk = take('psk_file');
		if (f.wg_auth == 'file' && (!/^[A-Za-z0-9_-]{1,64}$/.test(f.wg_credential_ref) ||
		    f.wg_psk || (filePsk && filePsk != '1'))) return null;
		if (f.wg_auth != 'file' && filePsk) return null;
		f.wg_psk_file = filePsk == '1' ? '1' : '0';
		f.wg_mtu = take('mtu'); f.wg_keepalive = take('keepalive');
	}
	f.rest = q;
	return f;
}

/* The transport, as a vless link writes it. */
function transportQuery(f, q) {
	q.type = f.type;
	if (f.type == 'ws' || f.type == 'httpupgrade' || f.type == 'http' || f.type == 'xhttp' ||
	    (f.type == 'tcp' && f.header_type == 'http')) { q.host = f.host; q.path = f.path; }
	if (f.type == 'grpc') { q.serviceName = f.service_name; q.mode = f.grpc_mode; }
	if (f.type == 'xhttp') { q.mode = f.xhttp_mode; q.extra = f.extra; }
	if (f.type == 'xdrive') q.xdriveSettings = f.xdrive_settings ? JSON.stringify(JSON.parse(f.xdrive_settings)) : '';
	if (f.type == 'tcp' || f.type == 'kcp') q.headerType = f.header_type;
	if (f.type == 'kcp') q.seed = f.kcp_seed;
}

function tlsQuery(f, q) {
	q.security = f.security;
	if (f.security != 'none') { q.sni = f.sni; q.fp = f.fp; q.alpn = f.alpn; }
	if (f.security == 'reality') { q.pbk = f.pbk; q.sid = f.sid; q.spx = f.spx; q.pqv = f.pqv; }
}

/* An empty node, for Add: every field a value the page can show, whichever
   protocol is chosen first. */
function blankNode() {
	return {
		proto: 'vless', rest: {}, address: '', port: '',
		encryption: 'none', security: 'none', type: 'tcp', header_type: 'none',
		alter_id: '0', vmess_security: 'auto', ss_method: 'aes-128-gcm', uot: '0', insecure: '0',
		warp_mode: 'warp', warp_country: 'AT', warp_scan: '1', warp_noize: 'off', warp_mt: 'h2',
		aether_protocol: 'masque', aether_transport: 'h2', aether_ip: 'v4', aether_scan: 'balanced',
		aether_sni: 'chatgpt.com', aether_psiphon: 'chain', aether_exit_loc: '', aether_region: '',
		snell_version: '4', oc_flavor: 'anyconnect', naive_quic: '0'
	};
}

// LuCI may skip writing a default or empty value. Use the actual active
// country widgets before serializing the form for Save or Endpoint Scan.
function readAetherCountries(map, sid, fields) {
	if (fields.proto != 'aether') return;
	['exit_loc', 'region'].forEach(function(k) {
		var option = (map.lookupOption('_aether_' + k, sid) || [])[0];
		if (!option || !option.isActive(sid)) return;
		var value = option.formvalue(sid);
		if (typeof value == 'string') fields['aether_' + k] = value == 'auto' ? '' : value;
	});
}

/* And back together. */
function buildLink(f, name) {
	var p = f.proto, frag = name ? '#' + enc(name) : '', q = {};
	Object.keys(f.rest || {}).forEach(function(k) { q[k] = f.rest[k]; });
	if (q.fm) {
		try { q.fm = JSON.stringify(JSON.parse(q.fm)); } catch (e) {}
	}
	if (/^(vless|vmess|trojan|shadowsocks|socks|http|aether|masque)$/.test(p)) {
		q.tut = q.tut || q.tcpUserTimeout;
		delete q.tcpUserTimeout;
	}
	if (p == '_balancing') return 'balancing://config' + frag;
	if (p == '_shunt') return 'shunt://config' + frag;
	if (p == '_iface') return 'interface://config' + frag;
	if (p == 'aether') {
		AETHER_FIELDS.forEach(function(k) { q[k] = f['aether_' + k] || ''; });
		['exit_loc', 'region'].forEach(function(k) { if (q[k] == 'auto') q[k] = ''; });
		q.protocol = q.protocol || 'wg'; q.scan = q.scan || 'balanced';
		q.ip = q.ip || 'v4'; q.transport = q.transport || 'h3';
		return 'aether://' + (f.aether_endpoint || '') + '?' + buildQuery(q) + frag;
	}

	if (p == 'vmess') {
		var j = {
			v: '2', ps: name || '', add: f.address, port: f.port, id: f.uuid, aid: f.alter_id || '0',
			scy: f.vmess_security || 'auto', net: f.type || 'tcp',
			type: f.type == 'grpc' ? f.grpc_mode || 'none' : f.header_type || 'none',
			host: f.type == 'grpc' ? q.authority || '' : f.host || '',
			path: f.type == 'grpc' ? (f.service_name || '') : (f.type == 'kcp' ? (f.kcp_seed || '') : (f.path || '')),
			tls: f.security == 'none' ? '' : f.security, sni: f.sni || '', alpn: f.alpn || '', fp: f.fp || ''
		};
		if (f.type == 'grpc' && f.grpc_mode) j.mode = f.grpc_mode;
		Object.keys(q).forEach(function(k) { j[k] = q[k]; });
		return 'vmess://' + b64enc(JSON.stringify(j));
	}

	/* An OpenVPN node is its profile, kept as the file it came from. */
	if (p == 'openvpn')
		return String(f.ovpn_profile || '').trim();

	if (p == 'warp') {
		q.mode = f.warp_mode || 'warp';
		q.country = f.warp_mode == 'psiphon' ? (f.warp_country || 'AT') : '';
		/* Scanning is only for warp-plus to choose an address; a given one is
		   the one meant. */
		q.scan = f.warp_endpoint ? '' : (f.warp_scan == '0' ? '0' : '1');
		q.rtt = (!f.warp_endpoint && f.warp_scan != '0') ? f.warp_rtt : '';
		q.ipv = f.warp_ipv; q.dns = f.warp_dns; q.reserved = f.warp_reserved;
		if (f.warp_mode == 'masque') { q.scan = ''; q.rtt = ''; }
		q.noize = (f.warp_noize && f.warp_noize != 'off') ? f.warp_noize : (f.warp_mode == 'masque' ? 'off' : '');
		q.mt = (f.warp_mode == 'masque' && f.warp_mt == 'h3') ? 'h3' : '';
		var wqs = buildQuery(q);
		return 'warp://' + (f.warp_key ? enc(f.warp_key) + '@' : '') + (f.warp_endpoint || 'auto') +
			(wqs ? '?' + wqs : '') + frag;
	}

	if (p == 'tailscale') {
		q.exit_node = f.ts_exit; q.hostname = f.ts_hostname;
		return 'tailscale://' + enc(f.ts_key) + '@' + (f.ts_control || 'controlplane.tailscale.com') + '?' + buildQuery(q) + frag;
	}

	var hp = joinHostPort(f.address, f.port);
	if (p == 'masque') {
		q.type = 'masque'; q.security = 'tls'; q.alpn = f.alpn || 'h3';
		q.sni = f.sni; q.fp = f.fp; q.host = f.host; q.path = f.path;
		q.publickey = f.masque_peer; q.address = f.masque_address;
		q.dns = f.masque_dns; q.headers = f.masque_headers;
		if (q.headers) {
			try { q.headers = JSON.stringify(JSON.parse(q.headers)); } catch (e) {}
		}
		return 'masque://' + (f.masque_key ? enc(f.masque_key) + '@' : '') + hp + '?' + buildQuery(q) + frag;
	}
	if (p == 'vless' || p == 'trojan') {
		if (p == 'vless') { q.encryption = f.encryption || 'none'; q.flow = f.flow; }
		tlsQuery(f, q);
		transportQuery(f, q);
		var cred = p == 'vless' ? f.uuid : f.password;
		var qs = buildQuery(q);
		return p + '://' + enc(cred) + '@' + hp + (qs ? '?' + qs : '') + frag;
	}
	if (p == 'mieru') {
		var mq2 = { profile: name || '', port: f.mieru_range || f.port, protocol: f.mieru_transport || 'TCP',
		            multiplexing: f.mieru_mux, 'handshake-mode': f.mieru_handshake };
		Object.keys(q).forEach(function(k) { if (!(k in mq2)) mq2[k] = q[k]; });
		return 'mierus://' + enc(f.user || '') + ':' + enc(f.password || '') + '@' +
			(String(f.address).indexOf(':') >= 0 ? '[' + f.address + ']' : f.address) + '?' + buildQuery(mq2) + frag;
	}
	if (p == 'shadowquic') {
		q.sni = f.sni; q.alpn = f.alpn; q.udp_mode = f.sq_udp == 'datagram' ? 'datagram' : 'stream';
		q.zero_rtt = f.sq_zero_rtt == '1' ? 'true' : '';
		return 'sq://' + enc(f.user || '') + ':' + enc(f.password || '') + '@' + hp + '?' + buildQuery(q) + frag;
	}
	if (p == 'ssr') {
		var b6 = function(v) { return b64enc(v || '').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); };
		var sr = joinHostPort(f.address, f.port) + ':' + (f.ssr_protocol || 'origin') + ':' + (f.ssr_method || 'aes-256-cfb') + ':' +
			(f.ssr_obfs || 'plain') + ':' + b6(f.password) + '/?obfsparam=' + b6(f.ssr_obfs_param) +
			'&protoparam=' + b6(f.ssr_protocol_param) + '&remarks=' + b6(name || '');
		return 'ssr://' + b6(sr);
	}
	if (p == 'shadowsocks') {
		q.plugin = f.ss_plugin ? f.ss_plugin + (f.ss_plugin_opts ? ';' + f.ss_plugin_opts : '') : '';
		if (!f.ss_plugin) {
			if (f.security && f.security != 'none') tlsQuery(f, q);
			if ((f.type && f.type != 'tcp') || (f.header_type && f.header_type != 'none')) transportQuery(f, q);
		}
		var qs2 = buildQuery(q);
		return 'ss://' + b64enc((f.ss_method || '') + ':' + (f.password || '')).replace(/=+$/, '') + '@' + hp +
			(qs2 ? '?' + qs2 : '') + frag;
	}
	if (p == 'l2tp') {
		q.ipsec = f.l2tp_ipsec == '1' ? '1' : '0';
		q.psk = f.l2tp_ipsec == '1' ? f.l2tp_psk : '';
		q.mtu = f.l2tp_mtu || '1400';
		return 'l2tp://' + enc(f.user || '') + ':' + enc(f.password || '') + '@' + joinHostPort(f.address, f.port || '1701') + '?' + buildQuery(q) + frag;
	}
	if (p == 'pptp' || p == 'sstp') {
		q.mtu = f.l2tp_mtu || '1400';
		if (p == 'pptp') q.mppe = f.pptp_mppe == '0' ? '0' : '1';
		return p + '://' + enc(f.user || '') + ':' + enc(f.password || '') + '@' + joinHostPort(f.address, f.port || PPP_PORT[p]) + '?' + buildQuery(q) + frag;
	}
	if (p == 'ikev2') {
		var filePsk = f.ikev2_auth == 'file_psk';
		var psk = f.ikev2_auth == 'psk' || filePsk;
		var fileAuth = f.ikev2_auth == 'file' || filePsk;
		q.psk = psk && !filePsk ? f.ikev2_psk : '';
		q.credential_ref = fileAuth ? f.ikev2_credential_ref : '';
		q.credential_kind = filePsk ? 'psk' : '';
		q.id = f.ikev2_id;
		q.local_id = psk ? f.ikev2_local_id : '';
		/* URL-safe, so that a + in it is not read back as a space. */
		q.ca = !psk && String(f.ikev2_ca || '').trim()
			? b64enc(String(f.ikev2_ca).trim() + '\n').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') : '';
		q.mtu = f.l2tp_mtu || '1400';
		return 'ikev2://' + (psk ? '' : enc(f.user || '') + ':' + enc(fileAuth ? '' : (f.password || '')) + '@') +
			joinHostPort(f.address, f.port || PPP_PORT[p]) + '?' + buildQuery(q) + frag;
	}
	if (p == 'socks' || p == 'http') {
		var auth = f.user ? enc(f.user) + ':' + enc(f.password) + '@' : '';
		/* Plain TCP says nothing, so a link like any other client's comes out
		   unless something else was chosen. */
		if ((f.type || 'tcp') != 'tcp' || (f.header_type && f.header_type != 'none'))
			transportQuery(f, q);
		if (p == 'socks' && f.uot == '1') q.uot = '1';
		if (p == 'http' && /^[23]$/.test(f.http_version || '')) {
			q.httpVersion = f.http_version;
			if (f.http_no_fallback == '1') q.httpNoFallback = '1';
		}
		var qs5 = buildQuery(q);
		return p + '://' + auth + hp + (qs5 ? '?' + qs5 : '') + frag;
	}
	if (p == 'hysteria2' || p == 'hysteria') {
		if (p == 'hysteria') {
			q.auth = f.password; q.peer = f.sni; q.obfsParam = f.hy1_obfs; q.alpn = f.alpn;
		} else {
			q.sni = f.sni; q.obfs = f.hy2_obfs; q['obfs-password'] = f.hy2_obfs ? f.hy2_obfs_password : '';
		}
		q.insecure = f.insecure == '1' ? '1' : '';
		q.mport = f.hy_ports; q.hop_interval = f.hy_ports ? f.hy_hop : '';
		q.upmbps = f.hy_up; q.downmbps = f.hy_down;
		var qs3 = buildQuery(q);
		return p == 'hysteria'
			? 'hysteria://' + hp + (qs3 ? '?' + qs3 : '') + frag
			: 'hysteria2://' + enc(f.password) + '@' + hp + (qs3 ? '?' + qs3 : '') + frag;
	}
	if (p == 'ssh') {
		q.key = f.ssh_key ? b64enc(f.ssh_key).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') : '';
		var qsh = buildQuery(q);
		return 'ssh://' + enc(f.user || '') + (f.password ? ':' + enc(f.password) : '') + '@' + joinHostPort(f.address, f.port || '22') + (qsh ? '?' + qsh : '') + frag;
	}
	if (p == 'tuic') {
		q.sni = f.sni; q.alpn = f.alpn; q.congestion_control = f.cc;
		q.allow_insecure = f.insecure == '1' ? '1' : '';
		q.udp_relay_mode = f.tuic_udp; q.reduce_rtt = f.tuic_zero_rtt == '1' ? '1' : '';
		q.heartbeat = f.tuic_heartbeat ? f.tuic_heartbeat + 's' : '';
		var qs4 = buildQuery(q);
		return 'tuic://' + enc(f.uuid) + ':' + enc(f.password) + '@' + hp + (qs4 ? '?' + qs4 : '') + frag;
	}
	if (p == 'anytls') {
		q.sni = f.sni; q.fp = f.fp; q.alpn = f.alpn; q.insecure = f.insecure == '1' ? '1' : '';
		var qa = buildQuery(q);
		return 'anytls://' + enc(f.password) + '@' + hp + (qa ? '?' + qa : '') + frag;
	}
	if (p == 'snell') {
		q.version = f.snell_version || '4';
		q.obfs = q.version == '4' ? f.snell_obfs : '';
		q['obfs-host'] = q.obfs ? f.snell_obfs_host : '';
		q.mode = q.version == '6' ? f.snell_mode : '';
		return 'snell://' + enc(f.snell_psk) + '@' + hp + '?' + buildQuery(q) + frag;
	}
	if (p == 'naive') {
		q.sni = f.sni;
		var qn = buildQuery(q), na = f.user ? enc(f.user) + ':' + enc(f.password) + '@' : '';
		return (f.naive_quic == '1' ? 'naive+quic://' : 'naive+https://') + na + hp + (qn ? '?' + qn : '') + frag;
	}
	if (p == 'openconnect') {
		q.flavor = f.oc_flavor || 'anyconnect'; q.group = f.oc_group; q.fingerprint = f.oc_fpr;
		q.insecure = f.insecure == '1' ? '1' : '';
		var oa = f.user ? enc(f.user) + ':' + enc(f.password) + '@' : '';
		var opath = f.oc_path ? '/' + String(f.oc_path).replace(/^\/+/, '') : '';
		return 'openconnect://' + oa + joinHostPort(f.address, f.port || '443') + opath + '?' + buildQuery(q) + frag;
	}
	if (p == 'wireguard') {
		var localKey = f.wg_auth == 'file';
		q.address = f.wg_address; q.publickey = f.wg_pubkey; q.presharedkey = localKey ? '' : f.wg_psk;
		q.psk_file = localKey && f.wg_psk_file == '1' ? '1' : '';
		q.reserved = f.wg_reserved; q.mtu = f.wg_mtu; q.keepalive = f.wg_keepalive;
		var qs6 = buildQuery(q);
		return (localKey ? 'wireguard+file://' + enc(f.wg_credential_ref) : 'wireguard://' + enc(f.wg_secret)) +
			'@' + hp + (qs6 ? '?' + qs6 : '') + frag;
	}
	return '';
}

/* ------------------------------------------------------------ the buttons */

function closeBtn() {
	return E('button', { 'class': 'btn cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Close window'));
}

function linkBox(value, readonly) {
	return E('textarea', {
		'rows': 6, 'readonly': readonly ? '' : null,
		'style': 'width:100%;direction:ltr;text-align:left;font-family:monospace;word-break:break-all',
		'placeholder': readonly ? null : 'vless://…\nvmess://…'
	}, value || '');
}

function copyText(box, b) {
	box.select();
	var done = function() { pui.note(b, _('Copied'), 'ok'); };
	var byHand = function() {
		try { if (document.execCommand('copy')) return done(); } catch (e) {}
		pui.note(b, _('Select the text and copy it by hand.'), 'warn');
	};
	/* The clipboard API is only there on https; a router is mostly http. */
	if (navigator.clipboard && window.isSecureContext)
		navigator.clipboard.writeText(box.value).then(done, byHand);
	else
		byHand();
}

function download(name, text) {
	var url = URL.createObjectURL(new Blob([ text ], { type: 'application/json' }));
	var a = E('a', { 'href': url, 'download': name, 'style': 'display:none' });
	document.body.appendChild(a);
	a.click();
	document.body.removeChild(a);
	window.setTimeout(function() { URL.revokeObjectURL(url); }, 1000);
}

/* ------------------------------------------------------- the WARP account

   What account the node has, read from the router, with the two things that
   can be done to it. warp-plus makes one by itself the first time it starts,
   but only if Cloudflare's registration address answers from here - which is
   often exactly what does not. Register makes it now, through whatever way
   the router's own traffic goes: with another node connected and Localhost
   Proxy on, through that node. */
function warpAccount(sid) {
	var box = E('div', { 'class': 'cbi-value-field', 'style': 'display:flex;flex-direction:column;gap:8px' },
		[ E('em', {}, _('Waiting for the router…')) ]);
	var timer = null;

	function show(r) {
		var i = (r && r.info) || {}, busy = !!(r && r.job == 'Registering a WARP account'), lines = [];
		if (!i.core)
			lines.push(pui.installNotice(_('warp-plus is not installed.'), [ 'warp-plus' ], []));
		if (i.registered) {
			lines.push(E('div', {}, [
				E('strong', {}, i.mode == 'masque' ? _('MASQUE account') : (i.plus ? 'WARP+' : _('Free account'))),
				i.type ? ' · ' + i.type : '',
				i.address ? ' · ' + i.address : '',
				i.license ? ' · ' + _('licence') + ' ' + i.license : '',
				(i.mode == 'gool' && !i.second) ? ' · ' + _('the second account is made on the first connection') : ''
			]));
			if (i.plus && i.premium)
				lines.push(E('div', { 'style': 'color:var(--muted);font-size:12px' },
					_('WARP+ data left: %s').format((i.premium / 1073741824).toFixed(1) + ' GB')));
		} else {
			lines.push(E('div', {}, _('No account yet. warp-plus makes one the first time it connects, if Cloudflare answers from here; Register makes it now.')));
		}
		if (busy)
			lines.push(E('div', { 'style': 'color:var(--muted)' }, _('Registering… this can take a minute.')));
		else if (r && r.message && /WARP|Cloudflare|warp-plus/.test(r.message))
			lines.push(E('div', { 'style': 'color:#dc2626' }, _(r.message)));

		var reg = E('button', {
			'class': 'btn cbi-button cbi-button-action', 'disabled': (busy || !i.core) ? '' : null,
			'click': ui.createHandlerFn(null, function(ev) {
				var b = ev.currentTarget;
				var go = function() {
					return callAction('warp_register', sid).then(function(a) {
						if (a && a.error) { pui.note(b, _(a.error), 'error'); return; }
						refresh();
					});
				};
				if (!i.registered) return go();
				if (!window.confirm(_('A new account replaces this one, and a WARP+ licence on it has to be applied again. Go ahead?')))
					return;
				return callAction('warp_forget', sid).then(go);
			})
		}, i.registered ? _('New account') : _('Register'));

		while (box.firstChild) box.removeChild(box.firstChild);
		lines.forEach(function(l) { box.appendChild(l); });
		box.appendChild(E('div', {}, [ reg ]));
		if (busy) {
			window.clearTimeout(timer);
			timer = window.setTimeout(refresh, 3000);
		}
	}

	function refresh() {
		return callWarp(sid).then(show).catch(function() {});
	}
	refresh();

	return E('div', { 'class': 'cbi-value' }, [
		E('label', { 'class': 'cbi-value-title' }, _('WARP account')),
		box
	]);
}

/* A bounded, searchable picker for lists of nodes. Filtering only changes
   visibility: selections outside the current search remain selected. */
function nodePicker(o, nodes) {
	pui.checkboxes(o);
	o.renderWidget = function(section_id, option_index, cfgvalue) {
		var selected = L.toArray(cfgvalue != null ? cfgvalue : this.default);
		var keys = this.keylist || [], labels = this.vallist || [], metadata = {};
		(nodes || []).forEach(function(n) { metadata[n.tag] = n; });
		var box = E('details', { 'id': this.cbid(section_id), 'class': 'zgz-node-picker',
			'style': 'position:relative;width:100%;max-width:520px;min-width:0' });
		var caption = E('span', { 'style': 'flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap' });
		var summary = E('summary', { 'class': 'zgz-node-summary', 'aria-expanded': 'false',
			'style': 'display:flex;align-items:center;gap:12px;cursor:pointer;list-style:none;padding:12px 16px;border:1px solid var(--line,#dce2ec);border-radius:12px;background:var(--panel,#fff);color:var(--text,inherit)' },
			[ caption, E('span', { 'aria-hidden': 'true' }, '▾') ]);
		var panel = E('div', { 'class': 'zgz-node-menu',
			'style': 'position:absolute;inset-inline-start:0;top:calc(100% + 6px);width:100%;z-index:100;padding:12px;box-sizing:border-box;border:1px solid var(--line,#dce2ec);border-radius:12px;background:var(--panel,#fff);color:var(--text,inherit);box-shadow:0 12px 28px #0003;text-align:start' });
		var search = E('input', { 'type': 'search', 'class': 'zgz-node-search',
			'placeholder': _('Search configs by name or protocol'),
			'aria-label': _('Search configs by name or protocol'), 'autocomplete': 'off',
			'style': 'width:100%;max-width:none;box-sizing:border-box;direction:' + (i18n.get() == 'fa' ? 'rtl;text-align:right' : 'ltr;text-align:left') });
		var count = E('span', { 'class': 'zgz-node-count', 'aria-live': 'polite', 'role': 'status',
			'style': 'flex:1 0 100%;font-size:13px;color:var(--muted,#66728c)' });
		var list = E('div', { 'class': 'zgz-node-list', 'style': 'max-height:240px;overflow-y:auto;overscroll-behavior:contain' });
		var empty = E('div', { 'class': 'zgz-node-empty' }, _('No matching configs.'));
		var rows = [], choosing = false;
		function refresh() {
			if (choosing) return;
			var query = String(search.value || '').trim().toLocaleLowerCase();
			var checked = 0, visible = 0;
			rows.forEach(function(row) {
				row.visible = !query || row.text.indexOf(query) >= 0;
				row.element.hidden = !row.visible;
				row.element.style.display = row.visible ? 'grid' : 'none';
				row.element.classList.toggle('is-selected', row.input.checked);
				if (row.input.checked) checked++;
				if (row.visible) visible++;
			});
			var locale = i18n.get() == 'fa' ? 'fa-IR' : i18n.get();
			count.textContent = _('%s of %s configs selected').format(
				checked.toLocaleString(locale), rows.length.toLocaleString(locale));
			var names = rows.filter(function(row) { return row.input.checked; }).map(function(row) { return row.name; });
			caption.textContent = !checked ? _('Choose node') : (checked <= 2 ? names.join(i18n.get() == 'fa' ? '، ' : ', ') : count.textContent);
			empty.hidden = visible > 0;
			select.disabled = clear.disabled = visible == 0;
		}
		function choose(checked) {
			choosing = true;
			rows.forEach(function(row) {
				if (!row.visible || row.input.checked == checked) return;
				row.input.checked = checked;
				row.input.dispatchEvent(new Event('change', { bubbles: true }));
			});
			choosing = false;
			refresh();
		}
		var select = E('button', { 'type': 'button', 'class': 'cbi-button cbi-button-positive',
			'style': 'color:#fff!important',
			'click': function() { choose(true); } }, _('Select search results'));
		var clear = E('button', { 'type': 'button', 'class': 'cbi-button cbi-button-negative',
			'style': 'color:#fff!important',
			'click': function() { choose(false); } }, _('Deselect search results'));
		for (var i = 0; i < keys.length; i++) {
			var key = keys[i], name = String(labels[i] == null ? key : labels[i]);
			var protocol = String((metadata[key] || {}).protocol || '');
			var input = E('input', { 'type': 'checkbox', 'class': 'zgz-tick', 'value': key,
				'checked': selected.indexOf(key) >= 0 ? '' : null, 'change': refresh });
			var row = E('label', { 'class': 'zgz-node-row',
				'style': 'display:grid;grid-template-columns:20px minmax(0,1fr) auto;align-items:center;gap:12px;padding:10px;margin:0;cursor:pointer;border-bottom:1px solid var(--line,#e5e7eb)' }, [ input,
				E('span', { 'class': 'zgz-node-name', 'dir': 'auto', 'style': 'overflow-wrap:anywhere;text-align:' + (i18n.get() == 'fa' ? 'right' : 'left') }, name),
				E('span', { 'class': 'zgz-node-protocol', 'dir': 'ltr', 'style': 'font-size:11px;color:var(--muted,#66728c)' }, protocol)
			]);
			rows.push({ element: row, input: input, name: name, text: (name + ' ' + protocol).toLocaleLowerCase(), visible: true });
			list.appendChild(row);
		}
		search.addEventListener('input', refresh);
		// Search is a filter, so Enter must not submit the surrounding form.
		search.addEventListener('keydown', function(event) { if (event.key == 'Enter') event.preventDefault(); });
		function outside(event) {
			if (!box.contains(event.target)) {
				box.open = false;
				document.removeEventListener('pointerdown', outside);
			}
		}
		box.addEventListener('toggle', function() {
			summary.setAttribute('aria-expanded', String(box.open));
			if (box.open) {
				var bounds = summary.getBoundingClientRect();
				var below = window.innerHeight - bounds.bottom;
				var above = below < (panel.offsetHeight || 360) && bounds.top > below;
				panel.style.top = above ? 'auto' : 'calc(100% + 6px)';
				panel.style.bottom = above ? 'calc(100% + 6px)' : 'auto';
				document.addEventListener('pointerdown', outside);
			}
			else document.removeEventListener('pointerdown', outside);
		});
		box.addEventListener('keydown', function(event) {
			if (event.key == 'Escape') { box.open = false; summary.focus(); }
		});
		box.appendChild(summary);
		panel.appendChild(search);
		panel.appendChild(E('div', { 'class': 'zgz-node-toolbar',
			'style': 'display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:10px 0' }, [ count, select, clear ]));
		list.appendChild(empty);
		panel.appendChild(list);
		box.appendChild(panel);
		refresh();
		return box;
	};
	return o;
}

/* --------------------------------------------------------------- the page */

return view.extend({
	__init__: function() { return pui.mount(this); },
	load: function() {
		var params = new URLSearchParams(window.location.search);
		if (!params.get('sid') && params.get('new') === 'file') {
			return uci.load('zirgozar').catch(function() { return null; }).then(function(config) {
				return [config, {nodes:[]}, {interfaces:[]}, {}, [], []];
			});
		}
		return uci.load('zirgozar').catch(function() { return null; }).then(function(config) {
			var sid = params.get('sid');
			var link = sid && uci.get ? String(uci.get('zirgozar', sid, 'link') || '') : '';
			if (/^\s*[\[{]/.test(link) && !/^\s*\[(interface|peer)\]/i.test(link))
				return [config, {nodes:[]}, {interfaces:[]}, {}, [], []];
			var needsOrigins = !sid || /^balancing:\/\//i.test(link);
			return Promise.all([
			Promise.resolve(config),
			needsOrigins ? callNodes().catch(function() { return {}; }) : Promise.resolve({nodes:[]}),
			pui.loadInfo('lan', callLan).catch(function() { return {}; })
		]).then(function(data) {
			var nodes = (data[1] && data[1].nodes) || [];
			var profileOrigins = {};
			var unresolved = nodes.filter(function(n) {
				var source = (n.sources || []).find(function(s) { return /^file:[A-Za-z0-9_]+$/.test(s); });
				if (!source) return true;
				profileOrigins[n.tag] = source.slice(5);
				return false;
			});
			return Promise.all([
				unresolved.length ? callNodeOrigins(unresolved.map(function(n) { return n.tag; }).join(' ')).catch(function() { return {}; }) : Promise.resolve({origins:{}}),
				pui.loadInfo('subnodes', callSubNodes, pui.infoRevision()).catch(function() { return {}; }),
				pui.loadInfo('balancingnodes', callBalancingNodes, pui.infoRevision()).catch(function() { return {}; }),
				sid && /^aether:\/\//i.test(link) ? callAction('aether_psiphon_regions', sid).catch(function() { return {}; }) : {},
				callAction('aether_capabilities', '').catch(function() { return {}; })
			]).then(function(results) {
				data.push(Object.assign(profileOrigins, results[0].origins || {}), results[1].nodes || [], results[2].nodes || [],
					results[3].regions || [], (results[4] || {}).capabilities || []);
				return data;
			});
		});
		});
	},

	render: function(data) {
		i18n.setLang(uci.get('zirgozar', 'config', 'lang'));

		var params = new URLSearchParams(window.location.search);
		var sid = params.get('sid') || '';
		var back = L.url('admin', 'services', 'zirgozar', 'nodes');
		/* Add, and Add file: a node of this page's own, in its copy of the
		   configuration only. Save is what puts it in the file; Back leaves
		   nothing. Add fills in the fields; Add file takes a link or a whole
		   file - a WireGuard .conf, an OpenVPN .ovpn, an Xray .json, a Clash
		   .yaml - exactly as Node List's window took it. */
		var isNew = !sid && (params.get('new') == '1' || params.get('new') == 'file');
		var isFile = isNew && params.get('new') == 'file';
		if (isNew) {
			do {
				sid = 'n' + Math.floor(Math.random() * 0xffffff).toString(16).padStart(6, '0');
			} while (uci.get('zirgozar', sid));
			uci.add('zirgozar', 'node', sid);
			uci.set('zirgozar', sid, 'enabled', '1');
		}
		if (!sid || uci.get('zirgozar', sid) == null || uci.get('zirgozar', sid, '.type') != 'node') {
			return pui.page([ E('div', { 'class': 'mk-alert' }, [
				E('p', {}, _('This config is not there any more.')),
				E('a', { 'class': 'btn cbi-button', 'href': back }, _('Back to configs'))
			]) ]);
		}

		var link = uci.get('zirgozar', sid, 'link') || '';
		var fullProfile = uci.get('zirgozar', sid, 'xray_full_profile') === '1';
		var f = isFile || fullProfile ? null : (isNew ? blankNode() : parseLink(link));
		var structured = !!f;

		var m = new form.Map('zirgozar');
		var formNotice = E('div', { 'class': 'pwp-note', 'role': 'status', 'style': 'display:none;margin:12px 0' });
		function showFormNotice(content, kind) {
			formNotice.className = 'pwp-note ' + (kind || 'info');
			formNotice.textContent = '';
			formNotice.appendChild(content);
			formNotice.style.display = 'block';
		}
		var s = m.section(form.NamedSection, sid, 'node', isFile ? _('Add file') : (isNew ? _('New Config') : _('Node Config')));
		s.anonymous = true;
		s.addremove = false;

		var o;

		o = s.option(form.Value, 'name', _('Node Remarks'));
		o.placeholder = (f && f.name) || 'my server';

		o = s.option(form.Value, 'group', _('Group Name'));
		o.placeholder = _('default');
		var groups = {};
		uci.sections('zirgozar', 'node').forEach(function(n) { if (n.group) groups[n.group] = true; });
		Object.keys(groups).sort().forEach(function(g) { o.value(g); });

		if (isFile || fullProfile) {
			o = s.option(form.Flag, 'xray_full_profile', _('Run as a complete Xray profile'),
				_('Accepts a complete Xray file or a single custom outbound. The profile uses a local SOCKS entry and the router keeps its own LAN rules.'));
			o.default = '0';
			o = s.option(form.Value, 'xray_profile_entry', _('Xray inbound tag'),
				_('Optional. Selects which inbound’s routing rules apply to traffic from the router.'));
			o.depends('xray_full_profile', '1');
			o = s.option(form.TextValue, 'link', _('Share link'),
				_('A share link, several of them one per line, a whole WireGuard .conf file or an OpenVPN .ovpn profile. Choose a file and its contents are put in the box for you.'));
			o.rows = 8;
			o.monospace = true;
			o.rmempty = false;
			o.placeholder = 'vless://…';
			nodelink.withBrowse(o, _('Supported files: .bpf, .toml, .json, .yaml, .yml, .conf, .ovpn, .txt'));
			o.validate = function(section, value) {
				if (this.section.formvalue(section, 'xray_full_profile') == '1') {
					try {
						var config = JSON.parse(value);
						var tag = this.section.formvalue(section, 'xray_profile_entry');
						if (config && typeof config.protocol === 'string' && config.protocol && config.outbounds == null)
							return !tag || _('The selected Xray inbound tag does not exist in this profile.');
						if (config && config.aetherCommand == null && Array.isArray(config.outbounds) &&
						    config.outbounds.length && config.outbounds.every(function(v) {
							return v && typeof v.protocol === 'string' && v.protocol.length;
						})) {
							return !tag || (Array.isArray(config.inbounds) && config.inbounds.some(function(v) {
								return v && v.tag === tag;
							})) || _('The selected Xray inbound tag does not exist in this profile.');
						}
					} catch (e) {}
					return _('Enter an Xray JSON profile or a single outbound.');
				}
				return nodelink.validateProfileInput(value);
			};
		}

		/* A field of the link, not a setting: read from the parsed link and
		   written back to it. */
		function field(type, key, title, desc) {
			var x = s.option(type, '_' + key, title, desc);
			x.cfgvalue = function() { return f[key] == null ? '' : String(f[key]); };
			x.write = function(section_id, value) { f[key] = value; };
			x.remove = function() { f[key] = (type === form.Flag) ? '0' : ''; };
			return x;
		}

		function linkOption(option, param, legacy, alias) {
			var previous = legacy && uci.get('zirgozar', sid, legacy);
			if (previous && !f.rest[param]) f.rest[param] = previous;
			option.cfgvalue = function(section) {
				var value = legacy ? uci.get('zirgozar', section, legacy) : null;
				return value == null ? (f.rest[param] || (alias && f.rest[alias]) || '') : value;
			};
			option.write = function(section, value) {
				if (legacy) uci.unset('zirgozar', section, legacy);
				if (alias) delete f.rest[alias];
				if (value) f.rest[param] = value;
				else delete f.rest[param];
			};
			option.remove = function(section) { this.write(section, ''); };
			return option;
		}

		if (uci.get('zirgozar', sid, 'record')) {
			var storedRecord = uci.get('zirgozar', sid, 'record').split('\t');
			o = s.option(form.TextValue, '_record', _('Node Config'));
			o.rows = 20;
			o.monospace = true;
			o.cfgvalue = function() { return JSON.stringify({ protocol: storedRecord[2], host: storedRecord[3], port: +storedRecord[4], config: JSON.parse(storedRecord.slice(5).join('\t')) }, null, 2); };
			o.validate = function(section_id, value) {
				try {
					var v = JSON.parse(value);
					if (v && /^[a-z0-9-]+$/.test(v.protocol) && typeof v.host == 'string' && !/[\x00-\x20\x7f]/.test(v.host) && Number.isInteger(v.port) && v.port >= 0 && v.port <= 65535 && v.config && typeof v.config == 'object' && !Array.isArray(v.config)) return true;
				} catch (e) {}
				return _('Must be JSON text!');
			};
			o.write = function(section_id, value) {
				var v = JSON.parse(value);
				uci.set('zirgozar', section_id, 'record', ['n0', storedRecord[1], v.protocol, v.host, v.port, JSON.stringify(v.config)].join('\t'));
			};
		} else if (!structured && !isFile && !fullProfile) {
			/* A whole file, or several links: edited as text. */
			o = s.option(form.TextValue, 'link', _('Share link'),
				_('A share link, several of them one per line, a whole WireGuard .conf file or an OpenVPN .ovpn profile.'));
			o.rows = 14;
			o.rmempty = false;
			o.monospace = true;
			/* A plain WireGuard node - not AmneziaWG, which has its own
			   disguise - can be handed to warp-plus instead of Xray. */
			if ((/^\s*\[(interface|peer)\]/im.test(link) && !/^\s*(jc|jmin|jmax|s[1-4]|h[1-4]|i[1-5])\s*=/im.test(link)) ||
			    /^\s*(wireguard|wg):\/\//i.test(link)) {
				o = s.option(form.Flag, 'warpplus', _('Carry with warp-plus'),
					_('warp-plus sends junk ahead of every WireGuard handshake, which gets it past a filter that drops WireGuard on sight. It needs warp-plus, from App Update. As a pre-proxy or a landing node, the config is still carried by Xray.'));
			}
			if (/^\s*hysteria2\+realm(\+http)?:\/\//im.test(link))
				s.option(form.Flag, 'hy_portmap', _('Port mapping'), _('Opens a port on the modem by UPnP or NAT-PMP, for a better chance of a direct connection.'));
			if (/^\s*(client\s*$|remote\s+\S+|<ca>)/im.test(link)) {
				nodelink.withBrowse(o, _('an .ovpn file'), { accept: '.ovpn' });
				o = s.option(form.Value, 'ovpn_user', _('OpenVPN user name'));
				o = s.option(form.Value, 'ovpn_pass', _('OpenVPN password'));
				o.password = true;
				o = s.option(form.Value, 'ovpn_keypass', _('OpenVPN key pass phrase'));
				o.password = true;
			}
		} else if (structured) {
			var XR = [ 'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http' ];
			var TLSP = [ 'vless', 'vmess', 'trojan', 'shadowsocks' ];
			/* What has a transport to choose: the TLS protocols, and SOCKS and
			   HTTP. */
			var TRP = TLSP.concat([ 'socks', 'http' ]);

			o = field(form.ListValue, 'proto', _('Protocol'));
			[ [ 'vless', 'VLESS' ], [ 'vmess', 'VMess' ], [ 'trojan', 'Trojan' ], [ 'shadowsocks', 'Shadowsocks' ], [ 'ssr', 'SSR' ], [ 'mieru', 'mieru' ], [ 'shadowquic', 'ShadowQUIC' ],
			  [ 'socks', 'Socks' ], [ 'http', 'HTTP' ], [ 'hysteria2', 'Hysteria2' ], [ 'hysteria', 'Hysteria (v1)' ], [ 'tuic', 'TUIC' ], [ 'ssh', 'SSH' ],
			  [ 'anytls', 'AnyTLS' ], [ 'snell', 'Snell' ], [ 'naive', 'NaiveProxy' ], [ 'openconnect', 'OpenConnect' ],
			  [ 'tailscale', 'Tailscale' ], [ 'warp', 'WARP' ],
			  [ 'wireguard', 'WireGuard' ], [ 'masque', 'MASQUE' ], [ 'openvpn', 'OpenVPN' ], [ 'l2tp', 'L2TP / IPsec' ], [ 'pptp', 'PPTP' ], [ 'sstp', 'SSTP' ], [ 'ikev2', 'IKEv2' ], [ '_balancing', 'Balancing' ],
			  [ '_shunt', 'Shunt' ], [ '_iface', 'Custom Interface' ], [ 'aether', 'Aether' ] ]
				.forEach(function(v) { o.value(v[0], v[1]); });

			var candidates = (data && data[1] && data[1].nodes) || [];
			var origins = (data && data[3]) || {};
			var nodes = candidates.filter(function(n) {
				return !/^(balancing|shunt)$/.test(n.protocol);
			}).map(function(n) {
				var origin = origins[n.tag];
				return origin ? { tag: origin, label: n.label || n.tag, protocol: n.protocol } : null;
			}).filter(Boolean);
			var seenNodes = {};
			nodes.forEach(function(n) { seenNodes[n.tag] = true; });
			function addBalancingNode(tag, label, protocol) {
				if (!tag || tag == sid || seenNodes[tag] ||
					/^(balancing|shunt|_balancing|_shunt)$/.test(protocol)) return;
				seenNodes[tag] = true;
				nodes.push({ tag: tag, label: label || tag, protocol: protocol.replace(/^_/, '') });
			}
			uci.sections('zirgozar', 'node').forEach(function(n) {
				if (n.enabled == '0') return;
				var parsed = parseLink(n.link);
				if (parsed) addBalancingNode(n['.name'], n.name || parsed.name, parsed.proto);
			});
			((data && data[4]) || []).forEach(function(n) {
				var ref = 'sub:' + n.sub + ':' + n.protocol + '|' + n.host + '|' + n.port + '|' + n.label;
				if (n.fp) ref += '|#' + n.fp;
				addBalancingNode(ref, n.label, n.protocol);
			});
			((data && data[5]) || []).forEach(function(n) {
				addBalancingNode(n.tag, n.label, n.protocol);
			});
			var interfaces = (data && data[2] && data[2].interfaces) || [];
			o = s.option(form.MultiValue, 'balancing_node', _('Load balancing node list'));
			o.depends('_proto', '_balancing');
			o.rmempty = false;
			o.widget = 'checkbox';
			/* LuCI's MultiValue renderer reads .length. A newly added node has
			   no balancing_node list yet, so give it the empty list explicitly. */
			o.cfgvalue = function(section_id) {
				var value = uci.get('zirgozar', section_id, 'balancing_node');
				return value == null || value === '' ? [] : (Array.isArray(value) ? value : [ value ]);
			};
			nodes.forEach(function(n) { o.value(n.tag, n.label || n.tag); });
			nodePicker(o, nodes);

			o = s.option(form.ListValue, 'balancingStrategy', _('Balancing Strategy'));
			o.depends('_proto', '_balancing');
			[ [ 'random', 'Random' ], [ 'roundRobin', 'Round robin' ],
			  [ 'leastPing', 'Lowest latency' ], [ 'leastLoad', 'Least load' ] ]
				.forEach(function(v) { o.value(v[0], _(v[1])); });
			o.default = 'random';

			o = s.option(form.ListValue, 'fallback_node', _('Fallback Node'));
			o.depends('_proto', '_balancing');
			o.value('_direct', _('Direct Connection'));
			o.default = '_direct';
			nodes.forEach(function(n) { o.value(n.tag, n.label || n.tag); });

			o = s.option(form.Value, 'probeInterval', _('Probe Interval'));
			o.depends('_proto', '_balancing');
			o.default = '10m';
			if (i18n.get() == 'fa') {
				var intervalWidget = o.renderWidget;
				if (typeof intervalWidget == 'function') o.renderWidget = function() {
					function rtl(widget) {
						var input = widget.matches('input') ? widget : widget.querySelector('input');
						if (input) {
							input.dir = 'rtl';
							input.style.setProperty('direction', 'rtl', 'important');
							input.style.setProperty('text-align', 'right', 'important');
						}
						return widget;
					}
					var widget = intervalWidget.apply(this, arguments);
					return widget && typeof widget.then == 'function' ? widget.then(rtl) : rtl(widget);
				};
				function intervalValue(value) {
					return String(value || '').replace(/[۰-۹]/g, function(d) { return '۰۱۲۳۴۵۶۷۸۹'.indexOf(d); })
						.replace(/\s*ثانیه\s*$/, 's').replace(/\s*دقیقه\s*$/, 'm').replace(/\s*ساعت\s*$/, 'h').trim();
				}
				o.cfgvalue = function(section_id) {
					var value = uci.get('zirgozar', section_id, 'probeInterval') || this.default;
					return value.replace(/^([0-9]+)(s|m|h)$/, function(all, number, unit) {
						return number.replace(/[0-9]/g, function(d) { return '۰۱۲۳۴۵۶۷۸۹'[Number(d)]; }) + ' ' + ({ s: 'ثانیه', m: 'دقیقه', h: 'ساعت' })[unit];
					});
				};
				o.validate = function(section_id, value) { return /^[1-9][0-9]*(s|m|h)$/.test(intervalValue(value)) || 'فاصله را مانند «۱ دقیقه» وارد کنید.'; };
				o.write = function(section_id, value) { uci.set('zirgozar', section_id, 'probeInterval', intervalValue(value)); };
			}

			o = s.option(form.Value, 'probeUrl', _('Probe URL'));
			o.depends('_proto', '_balancing');
			o.default = 'https://www.google.com/generate_204';

			o = s.option(form.ListValue, 'iface', _('Interface'));
			o.depends('_proto', '_iface');
			o.rmempty = false;
			interfaces.forEach(function(x) {
				if (x && x.dev) o.value(x.dev, x.net && x.net != x.dev ? x.net + ' (' + x.dev + ')' : x.dev);
			});

			var rules = uci.sections('zirgozar', 'shunt_rules');
			var shuntGroups = {};
			rules.forEach(function(r) { if (r.group) shuntGroups[r.group] = true; });
			o = s.option(form.ListValue, 'shunt_group', _('Shunt Rule Group'));
			o.depends('_proto', '_shunt');
			o.value('', _('default'));
			Object.keys(shuntGroups).sort().forEach(function(g) { o.value(g); });

			o = s.option(form.ListValue, 'shunt_default', _('Default Node'));
			o.depends('_proto', '_shunt');
			o.value('_direct', _('Direct Connection'));
			o.value('_blackhole', _('Blackhole (Block)'));
			nodes.forEach(function(n) { o.value(n.tag, n.label || n.tag); });

			rules.forEach(function(r) {
				var id = r['.name'], title = r.remarks || id;
				o = s.option(form.ListValue, 'shunt_' + id, _('Rule destination') + ': ' + title);
				o.depends('_proto', '_shunt');
				o.value('_default', _('Default Node'));
				o.value('_direct', _('Direct Connection'));
				o.value('_blackhole', _('Blackhole (Block)'));
				nodes.forEach(function(n) { o.value(n.tag, n.label || n.tag); });
			});

			o = s.option(form.DummyValue, '_traffic_rules', _('Traffic Rules'));
			o.depends('_proto', '_shunt');
			o.render = function() {
				return E('div', { 'class': 'cbi-value-field' }, [
					E('a', { 'href': L.url('admin', 'services', 'zirgozar', 'traffic') }, _('Open Traffic Rules'))
				]);
			};

			/* --------------------------------------------------- OpenVPN
			   The profile as it is, pasted or read from its file, and what it
			   may not carry itself: an account's user name and password, and
			   the pass phrase of an encrypted key. Each is left empty when the
			   profile needs none. */
			o = field(form.TextValue, 'ovpn_profile', _('OpenVPN profile'),
				_('The whole .ovpn profile. Choose the file and its contents are put in the box for you.'));
			o.rows = 10;
			o.monospace = true;
			o.rmempty = false;
			o.depends('_proto', 'openvpn');
			nodelink.withBrowse(o, _('an .ovpn file'), { accept: '.ovpn' });
			o.validate = function(section_id, value) {
				if (!value) return true;
				return /^\s*(client\s*$|remote\s+\S+|<ca>)/im.test(value) ? true : _('That is not an OpenVPN profile.');
			};
			o = s.option(form.Value, 'ovpn_user', _('OpenVPN user name'),
				_('Only for an OpenVPN profile that asks for a user name and password.'));
			o.depends('_proto', 'openvpn');
			o = s.option(form.Value, 'ovpn_pass', _('OpenVPN password'));
			o.password = true;
			o.depends('_proto', 'openvpn');
			o = s.option(form.Value, 'ovpn_keypass', _('OpenVPN key pass phrase'),
				_('Only for an OpenVPN profile whose private key is encrypted.'));
			o.password = true;
			o.depends('_proto', 'openvpn');

			var aetherChoices = {
				protocol: [ 'wg', 'masque', 'gool', 'mim', 'wg-over-masque' ],
				transport: [ 'h2', 'h3' ], scan: [ 'balanced', 'turbo', 'thorough', 'verified', 'ironclad' ],
				ip: [ 'v4', 'v6', 'both' ], tor: [ 'off', 'only', 'chain', 'reverse' ],
				psiphon: [ 'off', 'only', 'chain', 'reverse' ], psiphon_mode: [ 'auto', 'cdn', 'direct' ],
				psiphon_tactics: [ 'auto', 'on', 'off' ],
				noize: [ '', 'off', 'light', 'firewall', 'balanced', 'gfw', 'aggressive' ],
				fingerprint: [ '', 'chrome', 'semi-python', 'firefox', 'go', 'chrome-shuffle', 'semi-python-shuffle', 'firefox-shuffle', 'go-shuffle' ],
				fragment: [ '', '0', '1' ], ech: [ '', '0', '1' ], psiphon_bundled: [ '', '0', '1' ],
				api_ech: [ '', '0', '1' ],
				tor_bridges: [ 'auto', 'first', 'never', 'own' ], tor_relays: [ 'auto', 'only', 'off' ]
			};
			'stats quick_reconnect quic_v2 data_check disable_grease enable_grease_sigalgs enable_ech_grease disable_ocsp_stapling disable_sct disable_session_ticket disable_extension_permutation profile_retry gateway route_sniff reprovision'.split(' ').forEach(function(k) { aetherChoices[k] = [ '', '0', '1' ]; });
			aetherChoices.opener = [ '', 'auto', 'stun', 'quic-v2', 'off' ];
			aetherChoices.perf = [ '', 'low', 'medium', 'high' ];
			aetherChoices.log_level = [ '', 'error', 'warn', 'info', 'debug', 'trace' ];
			aetherChoices.tor_log = [ '', 'info', 'debug', 'trace' ];
			aetherChoices.tor_relay_ports = [ '', 'web', 'any' ];
			aetherChoices.tls_alps = [ '', 'new', 'old' ];
			var aetherTitles = { protocol: _('Aether protocol'), transport: _('MASQUE transport'),
				scan: _('Scan mode'), ip: _('IP version'), outer: _('Outer endpoint'), inner: _('Inner endpoint'),
				tor: _('Tor mode'), psiphon: _('Psiphon mode'), noize: _('Obfuscation profile'),
				endpoint: _('Aether endpoint'), dns: _('Aether DNS'), exit_loc: _('Exit countries'),
				fragment: _('TLS fragmentation'), fragment_size: _('Fragment size'), fragment_delay: _('Fragment delay'),
				ech: 'ECH', ech_dns: _('ECH resolver'), ech_domain: _('ECH domain'), fingerprint: _('Fingerprint'), sni: 'MASQUE SNI',
				api_address: _('WARP account API address'), api_ech: _('WARP account ECH'), api_ech_dns: _('WARP account ECH resolver'),
				psiphon_mode: _('Psiphon connection mode'), psiphon_tactics: _('Fetch Psiphon tactics'), region: _('Exit country'), tor_bridges: _('Tor bridges'),
				tor_relays: _('Tor relay source'), bridges: _('Tor bridge lines'), psiphon_bundled: _('Psiphon bundled servers'),
				cdn_ips: _('CDN addresses'), cdn_sni: _('CDN server names'), cdn_sets: _('CDN sets'),
				psiphon_servers: _('Psiphon server list file') };
			Object.assign(aetherTitles, {
				api_host: _('WARP API HTTP host'), api_sni: _('WARP API TLS server name'),
				exit_loc_secs: _('Exit country check interval'), stats: _('Traffic statistics'), stats_secs: _('Statistics interval'),
				handshake_via: _('HTTP/3 handshake via'), nat64: _('Gool NAT64'), opener: _('HTTP/3 opener'),
				quick_reconnect: _('Reuse last working gateway'), h2_peer: _('HTTP/2 endpoint'), quic_v2: _('QUIC v2 opener'),
				data_check: _('Validate tunnel traffic'), validate_secs: _('Validation timeout'), startup_secs: _('Startup timeout'),
				psiphon_ready_secs: _('Psiphon startup timeout'), tor_direct_secs: _('Tor direct connection timeout'),
				tor_stall_secs: _('Tor bridge inactivity timeout'), tor_bridge_secs: _('Tor bridge connection timeout'),
				tor_country: _('Tor bridge request country'), tor_log: _('Tor log level'),
				reconnect_secs: _('Reconnect delay'), ech_config: _('Custom ECH key'),
				keepalive: _('WireGuard keepalive'), profile_retry: _('Retry obfuscation profiles'),
				tor_relay_ports: _('Tor relay ports'), tor_bridge_file: _('Tor bridge file'), psiphon_config: _('Psiphon configuration file'),
				team: _('Zero Trust team'), access_id: _('Service token client ID'), access_secret: _('Service token secret'),
				access_token: _('Zero Trust enrollment token'), gateway: _('Organization gateway'),
				route_block: _('Aether blocked destinations'), route_direct: _('Aether direct destinations'), routes: _('Aether routes file'),
				perf: _('Resource profile'), log_level: _('Log level'), route_sniff: _('Read destination server name'),
				route_sniff_ms: _('Server name read timeout (ms)'), wg_endpoint_cooldown_secs: _('Endpoint cooldown'),
				wg_stale_secs: _('WireGuard silence timeout'), masque_h2_keepalive_secs: _('HTTP/2 keepalive interval'),
				masque_h2_keepalive_timeout_secs: _('HTTP/2 keepalive timeout'), ironclad_port: _('Ironclad test port'),
				max_clients: _('Maximum proxy clients'), half_close_secs: _('Half-closed connection timeout'),
				tcp_keepalive_secs: _('TCP keepalive interval'), tcp_connect_secs: _('TCP connection timeout'),
				reprovision: _('Replace rejected WARP identity')
			});
			Object.assign(aetherTitles, {
				tls_ciphers: _('TLS 1.2 cipher suites'), tls13_ciphers: _('TLS 1.3 cipher suites'), tls_groups: _('TLS groups'),
				tls_key_shares: _('TLS key shares'), disable_grease: _('Disable TLS GREASE'), enable_grease_sigalgs: _('GREASE signature algorithms'),
				tls_sigalgs: _('TLS signature algorithms'), tls_cert_compression: _('TLS certificate compression'), tls_alps: _('TLS ALPS'),
				tls_trust_anchors: _('TLS trust anchors'), tls_server_padding: _('TLS server padding'), enable_ech_grease: _('ECH GREASE'),
				disable_ocsp_stapling: _('Disable OCSP stapling'), disable_sct: _('Disable certificate timestamps'),
				disable_session_ticket: _('Disable TLS session tickets'), disable_extension_permutation: _('Keep TLS extension order')
			});
			var aetherBasic = [ 'protocol', 'transport', 'scan', 'ip', 'outer', 'inner', 'endpoint', 'tor', 'psiphon', 'region', 'sni' ];
			o = s.option(form.Flag, '_aether_advanced', _('Advanced Aether options'));
			o.depends('_proto', 'aether');
			o.cfgvalue = function() { return AETHER_FIELDS.some(function(k) { return aetherBasic.indexOf(k) < 0 && f['aether_' + k]; }) ? '1' : '0'; };
			o.write = function() {};
			var aetherCaps = data[7] || [];
			var aetherHas = function(cap) { return aetherCaps.indexOf(cap) >= 0; };
			var aetherOptional = {
				handshake_via: '--handshake-via', psiphon_tactics: '--psiphon-tactics',
				psiphon_ready_secs: 'AETHER_PSIPHON_READY_SECS',
				tor_direct_secs: 'AETHER_TOR_DIRECT_SECS', tor_stall_secs: 'AETHER_TOR_STALL_SECS',
				tor_bridge_secs: 'AETHER_TOR_BRIDGE_SECS', tor_country: 'AETHER_TOR_COUNTRY', tor_log: 'AETHER_TOR_LOG',
				enable_grease_sigalgs: '--enable-grease-sigalgs',
				nat64: '--nat64', opener: '--opener', quic_v2: '--no-quic-v2',
				h2_peer: '--h2-peer', startup_secs: '--startup-secs',
				disable_extension_permutation: '--disable-extension-permutation'
			};
			('api_host api_sni exit_loc_secs stats stats_secs validate_secs reconnect_secs tls_ciphers tls13_ciphers ' +
			 'tls_groups tls_key_shares tls_sigalgs tls_cert_compression tls_alps tls_trust_anchors tls_server_padding ' +
			 'disable_grease enable_ech_grease disable_ocsp_stapling disable_sct disable_session_ticket keepalive ' +
			 'tor_relay_ports tor_bridge_file psiphon_config team access_id access_secret access_token gateway ' +
			 'route_block route_direct routes perf log_level').split(' ').forEach(function(k) {
				aetherOptional[k] = '--' + k.replace(/_/g, '-');
			});
			('route_sniff route_sniff_ms wg_endpoint_cooldown_secs wg_stale_secs masque_h2_keepalive_secs ' +
			 'masque_h2_keepalive_timeout_secs ironclad_port max_clients half_close_secs tcp_keepalive_secs ' +
			 'tcp_connect_secs reprovision').split(' ').forEach(function(k) {
				aetherOptional[k] = 'AETHER_' + k.toUpperCase();
			});
			Object.assign(aetherOptional, {
				quick_reconnect: '--no-quick-reconnect', data_check: '--no-data-check', profile_retry: '--no-profile-retry',
				psiphon_mode: '--psiphon-mode', psiphon_servers: '--psiphon-server-entries',
				cdn_ips: '--psiphon-cdn-ips', cdn_sni: '--psiphon-cdn-sni', cdn_sets: '--psiphon-cdn-sets',
				fragment_size: '--fragment-size', fragment_delay: '--fragment-delay', ech_config: '--ech'
			});
			var masqueProtocol = /^(masque|mim|wg-over-masque)$/;
			var helperMode = /^(only|chain|reverse)$/;
			var warpMode = /^(?!only$).*$/;
			var handshakeMode = /^(?!only$|reverse$).*$/;
			var helperCountry = /^[A-Za-z]{2}$/;
			function aetherFormValue(option, section, key) {
				var input = (option.map.lookupOption('_aether_' + key, section) || [])[0];
				return input ? input.formvalue(section) : f['aether_' + key];
			}
			AETHER_FIELDS.concat([ 'endpoint' ]).forEach(function(k) {
				if (k == 'tls_verify' || (aetherOptional[k] && !aetherHas(aetherOptional[k])) ||
				    (k == 'enable_grease_sigalgs' && aetherHas('grease-sigalgs-default'))) return;
				var values = aetherChoices[k];
				var x = field(values ? form.ListValue : form.Value, 'aether_' + k, aetherTitles[k] || ('Aether ' + k));
				x.retain = true;
				if (k == 'scan') {
					var scanCfg = x.cfgvalue;
					x.cfgvalue = function(section) {
						var value = scanCfg.call(this, section);
						return /^(stealth|proven|quiet)$/.test(value) ? 'verified' : value;
					};
					if (aetherHas('h3-gateway-list'))
						x.description = _('For personal WARP over HTTP/3, Aether scans a fixed list of gateways and ports for the selected IP family.');
				}
				if (k == 'psiphon_tactics') {
					x.cfgvalue = function() {
						var value = f.aether_psiphon_tactics;
						return ({ '1': 'on', '0': 'off', on: 'on', off: 'off' })[value] || 'auto';
					};
					x.write = function() { var value = arguments[1]; f.aether_psiphon_tactics = value == 'auto' ? '' : value; };
					x.description = _('Auto follows Psiphon settings. Enabled and Disabled override the connection mode and custom Psiphon configuration.');
				}
				if (/^(access_secret|access_token|ech_config)$/.test(k)) x.password = true;
				if (/(_secs|_ms)$/.test(k) || k == 'keepalive' || k == 'max_clients') x.datatype = 'uinteger';
				if (/^(psiphon_ready_secs|tor_(direct|stall|bridge)_secs)$/.test(k)) x.datatype = 'min(1)';
				if (k == 'tor_country') {
					x.placeholder = 'IR';
					x.validate = function(section, value) {
						return !value || helperCountry.test(value) || _('Use one uppercase two-letter country code, such as DE.');
					};
				}
				if (k == 'ironclad_port') x.datatype = 'port';
				if (k == 'tls_server_padding') x.datatype = 'range(0,65535)';
				if (k == 'tor_relays') x.value('80', '80');
				if (/^(tor_bridge_file|psiphon_config|routes)$/.test(k)) x.description = _('Existing file under /etc/zirgozar; leave empty for the default.');
				if (k == 'gateway') x.description = _('Send web traffic through the organization gateway, including its filtering and logging.');
				if (k == 'route_direct') x.description = _('Matching destinations bypass Aether. Router traffic rules still apply before Aether.');
				if (k == 'exit_loc' || k == 'region') {
					// A non-empty UI sentinel keeps Auto selectable in a LuCI combobox.
					// The stored/share-link value remains empty, not the sentinel.
					x.default = 'auto';
					x.rmempty = true;
					x.retain = true;
					x.cfgvalue = function() { return f['aether_' + k] || 'auto'; };
					x.write = function() { var value = arguments[1]; f['aether_' + k] = value == 'auto' ? '' : value || ''; };
					x.remove = function() { f['aether_' + k] = ''; };
					x.value('auto', _('Auto'));
					[ ['DE', 'Germany'], ['SE', 'Sweden'], ['FI', 'Finland'], ['NL', 'Netherlands'],
						['FR', 'France'], ['GB', 'United Kingdom'], ['US', 'United States'], ['CA', 'Canada'],
						['TR', 'Turkey'], ['JP', 'Japan'], ['SG', 'Singapore'] ].forEach(function(c) {
						x.value(c[0], _(c[1]) + ' (' + c[0] + ')');
					});
					if (k == 'exit_loc') {
						x.value('DE,SE', _('Only Germany and Sweden'));
						x.value('!IR,AZ,RU', _('Exclude Iran, Azerbaijan and Russia'));
						x.placeholder = 'DE,SE / !IR,AZ,RU';
						x.description = _('Exit country filter, not a country changer. Empty accepts any country. DE,SE accepts only Germany or Sweden; !IR,AZ,RU rejects these countries. You can enter comma-separated two-letter country codes. If no allowed exit is found, the tunnel will not connect.');
						x.validate = function(section, value) {
							return !value || value == 'auto' || /^!?[A-Z]{2}(,[A-Z]{2})*$/.test(value) || _('Use uppercase two-letter country codes separated by commas, optionally starting with !.');
						};
					} else {
						var countryNames = typeof Intl.DisplayNames === 'function' ?
							new Intl.DisplayNames([i18n.get()], { type: 'region' }) : null;
						(data[6] || []).forEach(function(code) {
							x.value(code, countryNames ? '%s (%s)'.format(countryNames.of(code), code) : code);
						});
						x.description = _('Requests a Psiphon exit country. Empty selects automatically. You can enter another uppercase two-letter country code; availability depends on Psiphon servers.');
						x.validate = function() {
							var value = arguments[1];
							return !value || value == 'auto' || /^[A-Z]{2}$/.test(value) || _('Use one uppercase two-letter country code, such as DE.');
						};
					}
				}
				if (k == 'psiphon_servers') x.description = _('Plain server entries file under /etc/zirgozar. Empty uses the core’s saved servers and discovery.');
				if (k == 'cdn_sets') x.description = 'cloudflare, fastly, cloudfront, psiphon-akamai, psiphon-bunny, vercel, github, curated-fronting, legacy-android-overrides';
				if (k == 'api_ech') x.description = _('Used only to create WARP keys; it does not enable ECH on the tunnel.');
				if (k == 'api_ech_dns') x.placeholder = 'udp://8.8.8.8';
				if (k == 'api_address') x.placeholder = _('Auto');
				if (k == 'handshake_via') {
					x.placeholder = 'DE / socks5://[::1]:1080 / http://127.0.0.1:8080';
					x.description = aetherHas('handshake-ipv6')
						? _('Use a country code or a proxy for the HTTP/3 handshake. A proxy URL requires a direct Aether entry.')
						: _('This core uses IPv4 for Handshake via. IPv6 requires Aether 2.5.2 or newer.');
					x.validate = function(section, value) {
						if (!value) return true;
						var match = /^(socks5|socks5h|socks|http):\/\/([^\s]+)$/.exec(value);
						var endpoint = match && match[2].replace(/\/+$/, '').replace(/^.*@/, '');
						var addr = endpoint && /^(?:\[[0-9a-f:.]+\]|[a-z0-9_.-]+|[0-9a-f:.]*:[0-9a-f:.]+):(\d+)$/i.exec(endpoint);
						if (!helperCountry.test(value) && !(addr && +addr[1] > 0 && +addr[1] <= 65535))
							return _('Enter a two-letter country code or a SOCKS5 or HTTP proxy with a port.');
						var protocol = aetherFormValue(this, section, 'protocol');
						var transport = aetherFormValue(this, section, 'transport');
						if ((protocol && !masqueProtocol.test(protocol)) || (transport && transport != 'h3'))
							return _('Handshake via requires MASQUE over HTTP/3.');
						if (!handshakeMode.test(aetherFormValue(this, section, 'tor') || '') ||
						    !handshakeMode.test(aetherFormValue(this, section, 'psiphon') || ''))
							return _('Handshake via is unavailable with standalone or reverse Tor or Psiphon.');
						if (!aetherHas('handshake-ipv6') && aetherFormValue(this, section, 'ip') == 'v6')
							return _('IPv6 Handshake via requires Aether 2.5.2 or newer.');
						var entry = (this.map.lookupOption('aether_exit_node', section) || [])[0];
						var tag = entry && entry.formvalue(section);
						return !match || !tag || tag == '_direct'
							|| _('A Handshake via proxy cannot be combined with an Aether upstream.');
					};
				}
				if (k == 'nat64') {
					x.placeholder = 'auto / NL,GB / 64:ff9b::/96 / off';
					x.validate = function(section, value) {
						return !value || aetherFormValue(this, section, 'protocol') == 'wg-over-masque'
							|| _('NAT64 requires WireGuard over MASQUE.');
					};
				}
				if (k == 'sni') {
					x.description = _('Aether 2.5 accepts auto or comma-separated server names.');
					x.placeholder = 'chatgpt.com';
					[ 'chatgpt.com', 'www.chatgpt.com', 'chat.openai.com', 'ws.chatgpt.com',
					  'android.chat.openai.com', 'tcr9i.chat.openai.com', 'chess.com', 'openai.com' ].forEach(function(host) {
						x.value(host, host);
					});
				}
				if (k == 'api_host' || k == 'api_sni') x.placeholder = 'api.devices.cloudflare.com';
				if (k == 'outer' || k == 'endpoint') x.description = _('Leave empty to scan automatically. A fixed endpoint disables automatic endpoint selection.');
				var deps = { '_proto': 'aether' };
				if (aetherBasic.indexOf(k) < 0) deps._aether_advanced = '1';
				if (/^(transport|sni|handshake_via|opener|quic_v2|h2_peer|startup_secs|masque_h2_keepalive.*)$/.test(k))
					Object.assign(deps, { _aether_protocol: masqueProtocol, _aether_tor: warpMode, _aether_psiphon: warpMode });
				if (k == 'handshake_via')
					Object.assign(deps, { _aether_transport: 'h3', _aether_tor: handshakeMode, _aether_psiphon: handshakeMode });
				if (k == 'opener' || k == 'quic_v2') deps._aether_transport = 'h3';
				if (k == 'quic_v2' && aetherHas('--opener')) deps._aether_opener = /^(auto)?$/;
				if (/^(h2_peer|masque_h2_keepalive.*)$/.test(k)) deps._aether_transport = 'h2';
				if (k == 'nat64') Object.assign(deps, { _aether_protocol: 'wg-over-masque', _aether_tor: warpMode, _aether_psiphon: warpMode });
				if (/^(tor_bridges|tor_relays|bridges|tor_relay_ports|tor_bridge_file|tor_direct_secs|tor_stall_secs|tor_bridge_secs|tor_country|tor_log)$/.test(k))
					deps._aether_tor = helperMode;
				if (k == 'bridges') deps._aether_tor_bridges = 'own';
				if (/^(scan|ip|noize|endpoint|outer|inner)$/.test(k))
					Object.assign(deps, { _aether_tor: warpMode, _aether_psiphon: warpMode });
				if (k == 'region') deps._aether_psiphon = helperMode;
				if (k == 'stats_secs') deps._aether_stats = '1';
				if (k == 'ironclad_port') deps._aether_scan = 'ironclad';
				if (k == 'api_ech_dns') deps._aether_api_ech = /^(1)?$/;
				if (k == 'fragment_size' || k == 'fragment_delay') deps._aether_fragment = '1';
				if (/^(access_id|access_secret|access_token|gateway)$/.test(k)) deps._aether_team = /.+/;
				if (/^(psiphon_mode|psiphon_tactics|psiphon_ready_secs|psiphon_config|psiphon_bundled|psiphon_servers|cdn_ips|cdn_sni|cdn_sets)$/.test(k)) {
					x.depends(Object.assign({}, deps, { _aether_handshake_via: helperCountry, _aether_protocol: masqueProtocol,
						_aether_transport: 'h3', _aether_tor: handshakeMode, _aether_psiphon: handshakeMode }));
					deps._aether_psiphon = helperMode;
				}
				// Keep saved values accessible so they can be cleared in an incompatible mode.
				if ((k == 'handshake_via' || k == 'nat64') && f['aether_' + k])
					x.depends({ '_proto': 'aether', '_aether_advanced': '1' });
				x.depends(deps);
				if (values) values.forEach(function(v) {
					var label = v || _('Auto');
					if (v == '0' || v == '1') label = v == '1' ? _('On') : _('Off');
					if (k == 'psiphon_tactics') label = { auto: _('Auto'), on: _('Enabled'), off: _('Disabled') }[v];
					if (k == 'protocol') label = { wg: 'WireGuard', masque: 'MASQUE', gool: 'WARP in WARP (classic Gool)', mim: 'MASQUE in MASQUE', 'wg-over-masque': 'WireGuard over MASQUE (new Gool)' }[v];
					x.value(v, label);
				});
			});
			o = s.option(form.ListValue, 'aether_exit_node', _('Exit node'),
				_('The selected config carries Aether: selected-node → WARP / Psiphon / Tor.'));
			o.depends('_proto', 'aether');
			o.value('_direct', _('Direct'));
			aetherExitNodes(uci.sections('zirgozar', 'node'), sid).forEach(function(n) { o.value(n.tag, n.label); });
			o.default = '_direct';
			function aetherEntryField(option, key) {
				option.cfgvalue = function(section) {
					var v = uci.get('zirgozar', section, this.option);
					return v == null ? ((f.rest || {})[key] || '') : v;
				};
				option.write = function(section, value) {
					uci.set('zirgozar', section, this.option, value || '');
					f.rest = f.rest || {}; f.rest[key] = value || '';
				};
				option.remove = function(section) { this.write(section, ''); };
				return option;
			}
			o = presets.withFinalMask(aetherEntryField(s.option(form.TextValue, 'aether_exit_finalmask', _('Exit-node FinalMask JSON')), 'fm'));
			o.depends('_proto', 'aether');
			o.rows = 3;
			o.description = _('Applied to the direct entry of Aether. When an exit node is selected, edit that node’s own settings.');
			o.validate = function(section, value) {
				if (!value || !value.trim()) return true;
				try { var parsed = JSON.parse(value); return parsed && typeof parsed == 'object' && !Array.isArray(parsed) ? true : _('Expected a JSON object.'); }
				catch (e) { return _('Expected a JSON object.'); }
			};
			o = presets.withDialMode(aetherEntryField(s.option(form.Value, 'aether_exit_dial_mode', _('Exit-node dialMode')), 'dialMode'));
			o.depends('_proto', 'aether');
			o = linkOption(s.option(form.Value, '_aether_tcp_user_timeout', _('Exit-node TCP user timeout (ms)'),
				_('Applies to Aether’s direct entry when it connects over TCP.')), 'tut');
			o.datatype = 'range(1,2147483647)';
			o.depends('_proto', 'aether');
			o = s.option(form.Button, '_aether_endpoint_scan', _('Endpoint scan'));
			o.depends({ '_proto': 'aether', '_aether_tor': warpMode, '_aether_psiphon': warpMode });
			o.inputtitle = _('Scan endpoints');
			o.onclick = function() {
				return m.parse().then(function() {
					return aetherscan.open({ sid: sid, link: uci.get('zirgozar', sid, 'link'),
						exit_node: uci.get('zirgozar', sid, 'aether_exit_node') || '_direct',
						fm: uci.get('zirgozar', sid, 'aether_exit_finalmask') || (f.rest || {}).fm || '',
						dialMode: uci.get('zirgozar', sid, 'aether_exit_dial_mode') || (f.rest || {}).dialMode || ''
					}, function(result, protocol) { aetherscan.applyEndpoints(m, sid, f, result, protocol); });
				});
			};
			o = s.option(form.Button, '_aether_clear_psiphon', _('Clear Psiphon data'));
			o.depends('_proto', 'aether');
			o.inputtitle = _('Clear Psiphon data');
			o.onclick = function() {
				return callAction('aether_clear_psiphon', sid).then(function(r) {
					showFormNotice(E('p', {}, r.ok ? _('Psiphon data cleared.') : _(r.error || 'Could not clear Psiphon data.')), r.ok ? 'ok' : 'error');
				});
			};

			/* A server of its own for all but WARP and OpenVPN, whose profile
			   names its own. */
			var SERVERS = XR.concat([ 'ssr', 'mieru', 'shadowquic', 'hysteria2', 'hysteria', 'tuic', 'ssh', 'anytls', 'snell', 'naive', 'openconnect', 'wireguard', 'masque', 'l2tp', 'pptp', 'sstp', 'ikev2' ]);
			o = field(form.Value, 'address', _('Address (Support Domain Name)'));
			o.rmempty = false;
			o.validate = function(section_id, value) {
				var proto = this.section.formvalue(section_id, '_proto'), host = l2tpServer(value);
				if (!PPP_PORT[proto] || /^[A-Za-z0-9_.-]+$/.test(host)) return true;
				if ((proto == 'l2tp' || proto == 'sstp') && host.indexOf(':') >= 0 && /^[0-9A-Fa-f:.]+$/.test(host)) return true;
				return proto == 'l2tp' || proto == 'sstp' ? _('Enter the server IPv4 or IPv6 address or domain name.') : _('Enter the server IPv4 address or domain name.');
			};
			/* An L2TP server is often handed out as a web address -
			   "http://tp.example.com/" - and only the name in it is meant. */
			o.write = function(section_id, value) {
				f.address = PPP_PORT[this.section.formvalue(section_id, '_proto')] ? l2tpServer(value) : value;
			};
			SERVERS.forEach(function(p) { o.depends('_proto', p); });
			/* Required, except for L2TP: its port is always 1701 and the
			   accounts are handed out without one. */
			o = field(form.Value, 'port', _('Port'), _('For L2TP, PPTP, SSTP and IKEv2 it can be left empty: the standard port is used (1701, 1723, 443 and 500).'));
			o.datatype = 'port';
			o.validate = function(section_id, value) {
				if (value || PPP_PORT[this.section.formvalue(section_id, '_proto')]) return true;
				return _('Expecting: non-empty value');
			};
			SERVERS.forEach(function(p) { o.depends('_proto', p); });

			o = field(form.Flag, 'l2tp_ipsec', _('Use IPsec'),
				_('Enable only for an L2TP/IPsec account. Enter the shared key supplied by the provider. Plain L2TP does not encrypt traffic.'));
			o.depends('_proto', 'l2tp');
			o = field(form.Value, 'l2tp_psk', _('IPsec shared key (PSK)'));
			o.password = true; o.rmempty = false;
			o.depends({ '_proto': 'l2tp', '_l2tp_ipsec': '1' });
			o = field(form.Value, 'l2tp_mtu', 'MTU', _('Default: 1400. Reduce it if the tunnel connects but some pages do not load.'));
			o.datatype = 'range(576,1460)'; o.placeholder = '1400';
			[ 'l2tp', 'pptp', 'sstp', 'ikev2' ].forEach(function(p) { o.depends('_proto', p); });
			o = s.option(form.DummyValue, '_l2tp_help', _('L2TP tests'));
			o.depends('_proto', 'l2tp');
			o.cfgvalue = function() { return _('L2TP normally uses UDP port 1701. Ping measures the server address. TCPing measures a TCP connection through the tunnel to the test URL; URL Test measures the full request. Iran routing and traffic rules are applied by the routing core.'); };

			/* PPTP and SSTP: the same account fields as L2TP, carried by
			   zgz-pppvpn. On unless the link says otherwise - a new node has
			   no value yet, and almost every PPTP server needs it. */
			o = field(form.Flag, 'pptp_mppe', _('MPPE encryption'),
				_('Almost every PPTP server requires it. Turn it off only if the provider says the server does not encrypt.'));
			o.cfgvalue = function() { return f.pptp_mppe == '0' ? '0' : '1'; };
			o.depends('_proto', 'pptp');
			o = s.option(form.DummyValue, '_pptp_help', _('PPTP tests'));
			o.depends('_proto', 'pptp');
			o.cfgvalue = function() { return _('PPTP uses TCP port 1723 and GRE. Its encryption is weak: use it only when nothing else gets through. Ping measures the server address. TCPing measures a TCP connection through the tunnel to the test URL; URL Test measures the full request.'); };
			o = s.option(form.DummyValue, '_sstp_help', _('SSTP tests'));
			o.depends('_proto', 'sstp');
			o.cfgvalue = function() { return _('SSTP runs inside HTTPS, normally on port 443, so it gets through most firewalls. The server certificate is not checked. Ping measures the server address. TCPing measures a TCP connection through the tunnel to the test URL; URL Test measures the full request.'); };

			/* IKEv2: a username and password, with the server proving itself by
			   certificate, or a shared key alone. Carried by zgz-ikev2. */
			o = field(form.ListValue, 'ikev2_auth', _('Authentication method'));
			o.value('eap', _('Username and password'));
			o.value('file', _('Username and local credential file'));
			o.value('file_psk', _('Shared key from local credential file'));
			o.value('psk', _('Shared key (PSK)'));
			o.widget = 'select';
			o.default = 'eap';
			o.cfgvalue = function() { return ['psk', 'file', 'file_psk'].indexOf(f.ikev2_auth) >= 0 ? f.ikev2_auth : 'eap'; };
			o.depends('_proto', 'ikev2');
			o = field(form.Value, 'ikev2_credential_ref', _('Local credential reference'),
				_('Use an administrator-provisioned IKEv2 credential directory. A matching server identity is required.'));
			o.rmempty = false;
			o.validate = function(...args) {
				return /^[A-Za-z0-9_-]{1,64}$/.test(args[1]) ? true : _('Enter a valid local credential reference.');
			};
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'file' });
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'file_psk' });
			o = field(form.Value, 'ikev2_psk', _('Shared key (PSK)'));
			o.password = true; o.rmempty = false;
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'psk' });
			o = field(form.Value, 'ikev2_id', _('Server identity'),
				_('Optional. With an IP address, leave empty to accept the identity from the verified server certificate. Enter the provider’s identity to require an exact match. With a domain address, the domain is used by default.'));
			o.validate = function(section_id, value) {
				return ['file', 'file_psk'].indexOf(this.section.formvalue(section_id, '_ikev2_auth')) < 0 ||
					/^[A-Za-z0-9][A-Za-z0-9.-]*[A-Za-z0-9]$/.test(value || '') ? true : _('Enter an exact server certificate identity.');
			};
			o.depends('_proto', 'ikev2');
			o = field(form.Value, 'ikev2_local_id', _('Local identity'),
				_('Optional. Only when the provider gives one for this router.'));
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'psk' });
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'file_psk' });
			o.validate = function(section_id, value) {
				return this.section.formvalue(section_id, '_ikev2_auth') != 'file_psk' ||
					/^[A-Za-z0-9][A-Za-z0-9.-]*[A-Za-z0-9]$/.test(value || '') ? true : _('Enter an exact local identity.');
			};
			o = field(form.TextValue, 'ikev2_ca', _('Certificate authority'),
				_('Optional. The CA certificate the provider supplies, in PEM form. Left empty, the server certificate must be from a public authority, such as Let’s Encrypt.'));
			o.rows = 5;
			nodelink.withBrowse(o, _('Certificate file (PEM / DER)'), { certificate: true, accept: '.pem,.crt,.cer,.der,text/plain,application/x-pem-file,application/pkix-cert' });
			o.placeholder = '-----BEGIN CERTIFICATE-----';
			o.validate = function(section_id, value) {
				return !value || /^\s*-----BEGIN CERTIFICATE-----[\s\S]+-----END CERTIFICATE-----\s*$/.test(value) ? true : _('Paste the whole certificate, from BEGIN CERTIFICATE to END CERTIFICATE.');
			};
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'eap' });
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'file' });
			o = s.option(form.DummyValue, '_ikev2_help', _('IKEv2 tests'));
			o.depends('_proto', 'ikev2');
			o.cfgvalue = function() { return _('IKEv2 uses UDP ports 500 and 4500, and strongSwan on the router. The server certificate is checked. Ping measures the server address. TCPing measures a TCP connection through the tunnel to the test URL; URL Test measures the full request.'); };

			o = field(form.Value, 'masque_key', _('Private Key'));
			o.password = true;
			o.depends('_proto', 'masque');
			o.validate = function(section, value) {
				return !!value == !!this.section.formvalue(section, '_masque_peer') || _('Enter both MASQUE keys or leave both empty.');
			};
			o = field(form.Value, 'masque_peer', _('Peer Public Key'));
			o.depends('_proto', 'masque');
			o.validate = function(section, value) {
				return !!value == !!this.section.formvalue(section, '_masque_key') || _('Enter both MASQUE keys or leave both empty.');
			};
			o = field(form.Value, 'masque_address', _('Local Address'));
			o.depends('_proto', 'masque');
			o = field(form.Value, 'masque_dns', _('MASQUE remote DNS'));
			o.depends('_proto', 'masque');
			o = field(form.TextValue, 'masque_headers', _('MASQUE headers (JSON)'));
			o.rows = 3;
			o.depends('_proto', 'masque');
			o.validate = function(section, value) {
				if (!value) return true;
				try {
					var data = JSON.parse(value);
					if (data && typeof data === 'object' && !Array.isArray(data) &&
					    Object.keys(data).every(function(k) { return typeof data[k] === 'string'; })) return true;
				} catch (e) {}
				return _('Enter a JSON object with text values for the headers.');
			};

			/* ------------------------------------------------- WireGuard
			   The fields of a [Interface] and [Peer] pair, entered by hand.
			   A whole .conf is given with Add file instead. */
			o = field(form.ListValue, 'wg_auth', _('Authentication method'));
			o.value('inline', _('Private Key'));
			o.value('file', _('Local credential reference'));
			o.default = 'inline';
			o.cfgvalue = function() { return f.wg_auth == 'file' ? 'file' : 'inline'; };
			o.depends('_proto', 'wireguard');
			o = field(form.Value, 'wg_credential_ref', _('Local credential reference'));
			o.rmempty = false;
			o.validate = function(...args) {
				return /^[A-Za-z0-9_-]{1,64}$/.test(args[1]) ? true : _('Enter a valid local credential reference.');
			};
			o.depends({ '_proto': 'wireguard', '_wg_auth': 'file' });
			o = field(form.Value, 'wg_secret', _('Private Key'));
			o.password = true;
			o.rmempty = false;
			o.depends({ '_proto': 'wireguard', '_wg_auth': 'inline' });
			o = field(form.Value, 'wg_address', _('Local Address'),
				_('This side’s address in the tunnel, as the server gave it: 10.0.0.2/32, and an IPv6 one after a comma if there is one.'));
			o.rmempty = false;
			o.placeholder = '10.0.0.2/32';
			o.depends('_proto', 'wireguard');
			o = field(form.Value, 'wg_pubkey', _('Peer Public Key'));
			o.rmempty = false;
			o.depends('_proto', 'wireguard');
			o = field(form.Value, 'wg_psk', _('Pre-shared Key'), _('Only if the server gave one.'));
			o.password = true;
			o.depends({ '_proto': 'wireguard', '_wg_auth': 'inline' });
			o = field(form.Flag, 'wg_psk_file', _('Shared key from local credential file'));
			o.default = '0';
			o.depends({ '_proto': 'wireguard', '_wg_auth': 'file' });
			o = field(form.Value, 'wg_reserved', _('Reserved'),
				_('Three numbers, such as 12,34,56. Empty unless you were told otherwise.'));
			o.depends('_proto', 'wireguard');
			o.validate = function(section_id, value) {
				return (!value || /^\d{1,3},\d{1,3},\d{1,3}$/.test(value)) ? true : _('Three numbers with commas between them.');
			};
			o = field(form.Value, 'wg_mtu', 'MTU');
			o.datatype = 'range(576,9200)';
			o.placeholder = '1420';
			o.depends('_proto', 'wireguard');
			o = field(form.Value, 'wg_keepalive', _('Keep Alive'), _('Seconds between keep-alive packets. Empty sends none.'));
			o.datatype = 'uinteger';
			o.depends('_proto', 'wireguard');
			o = s.option(form.Flag, 'warpplus', _('Carry with warp-plus'),
				_('warp-plus sends junk ahead of every WireGuard handshake, which gets it past a filter that drops WireGuard on sight. It needs warp-plus, from App Update. As a pre-proxy or a landing node, the config is still carried by Xray.'));
			o.depends('_proto', 'wireguard');
			o = s.option(form.Flag, 'wg_system', _('System interface'), _('Only with the sing-box engine: the tunnel is a network interface of the router.'));
			o.depends('_proto', 'wireguard');

			/* ------------------------------------------------------ WARP */
			o = field(form.ListValue, 'warp_mode', _('Mode'),
				_('WARP: Cloudflare’s own exit. WARP in WARP: a second WARP behind the first, for an exit address the first does not show. Psiphon behind WARP: an exit in the country chosen below. WARP over MASQUE: WARP reached over HTTP/3 on port 443 rather than WireGuard, for a connection that blocks WireGuard; it needs Vwarp.'));
			o.value('warp', _('WARP'));
			o.value('gool', _('WARP in WARP'));
			o.value('psiphon', _('Psiphon behind WARP'));
			o.value('masque', _('WARP over MASQUE'));
			o.depends('_proto', 'warp');

			o = field(form.ListValue, 'warp_country', _('Exit country'));
			WARP_COUNTRIES.forEach(function(c) { o.value(c); });
			o.depends({ '_proto': 'warp', '_warp_mode': 'psiphon' });

			o = field(form.Value, 'warp_endpoint', _('Endpoint'),
				_('A WARP address and port, such as 162.159.192.1:2408. Empty lets warp-plus choose one.'));
			o.placeholder = _('Auto');
			o.depends('_proto', 'warp');
			o.validate = function(section_id, value) {
				if (!value || splitHostPort(value)) return true;
				/* MASQUE is always on 443, so an address alone will do. */
				if (this.section.formvalue(section_id, '_warp_mode') == 'masque' && /^[0-9A-Za-z.:-]+$/.test(value)) return true;
				return _('An address and a port, such as 162.159.192.1:2408.');
			};

			o = field(form.Flag, 'warp_scan', _('Scan for an address'),
				_('Try the WARP addresses and use one that answers from here. Most of them are blocked in Iran, so leave this on.'));
			[ 'warp', 'gool', 'psiphon' ].forEach(function(md) {
				o.depends({ '_proto': 'warp', '_warp_mode': md, '_warp_endpoint': '' });
			});

			o = field(form.Value, 'warp_rtt', _('Scan: slowest answer (ms)'),
				_('Addresses that answer more slowly than this are passed over.'));
			o.placeholder = '1000';
			o.datatype = 'range(100,10000)';
			[ 'warp', 'gool', 'psiphon' ].forEach(function(md) {
				o.depends({ '_proto': 'warp', '_warp_mode': md, '_warp_endpoint': '', '_warp_scan': '1' });
			});

			o = field(form.ListValue, 'warp_ipv', _('IP version'),
				_('Which WARP addresses to use: IPv4 is the one most connections in Iran have.'));
			o.value('', _('Both'));
			o.value('4', _('IPv4 only'));
			o.value('6', _('IPv6 only'));
			o.depends('_proto', 'warp');

			o = field(form.ListValue, 'warp_mt', _('MASQUE over'),
				_('When Xray carries WARP over MASQUE itself (Disguise Off): HTTP/2 goes over TCP 443, which gets through where UDP is blocked; HTTP/3 is QUIC over UDP 443, Cloudflare’s own default.'));
			o.value('h2', _('HTTP/2 (TCP)'));
			o.value('h3', _('HTTP/3 (QUIC)'));
			o.depends({ '_proto': 'warp', '_warp_mode': 'masque' });

			o = field(form.ListValue, 'warp_noize', _('Disguise (noize)'),
				_('Junk and padding sent around the first packets, so that a filter does not recognise WireGuard or MASQUE. Heavier gets past more and connects more slowly. Anything but Off needs Vwarp. WARP over MASQUE with Off is carried by Xray itself when it speaks MASQUE - patterniha’s 26.10.8 or later - and Vwarp is then only needed to register the account.'));
			o.value('off', _('Off'));
			NOIZE.forEach(function(v) { o.value(v); });
			o.depends('_proto', 'warp');

			o = field(form.Value, 'warp_key', _('WARP+ licence'),
				_('Optional. A licence from the 1.1.1.1 app turns the account into WARP+. One licence works on five devices.'));
			o.password = true;
			o.depends('_proto', 'warp');
			o.validate = function(section_id, value) {
				return (!value || /^[A-Za-z0-9-]+$/.test(value)) ? true : _('A WARP+ licence is letters, digits and dashes.');
			};

			o = field(form.Value, 'warp_dns', _('DNS inside WARP'));
			o.placeholder = '1.1.1.1';
			o.datatype = 'ipaddr';
			o.depends('_proto', 'warp');

			o = field(form.Value, 'warp_reserved', _('Reserved'),
				_('Three numbers, such as 12,34,56. Empty uses the account’s own, which is right unless you were told otherwise.'));
			o.depends('_proto', 'warp');
			o.validate = function(section_id, value) {
				return (!value || /^\d{1,3},\d{1,3},\d{1,3}$/.test(value)) ? true : _('Three numbers with commas between them.');
			};

			if (f.proto == 'warp') {
				o = s.option(form.DummyValue, '_warp_account', _('WARP account'));
				o.render = function() { return warpAccount(sid); };
			}

			o = field(form.Value, 'uuid', _('ID'));
			o.password = true;
			[ 'vless', 'vmess', 'tuic' ].forEach(function(p) { o.depends('_proto', p); });

			o = field(form.Value, 'user', _('Username'));
			o.validate = function(section_id, value) {
				return !PPP_PORT[this.section.formvalue(section_id, '_proto')] || !!value ? true : _('This account requires a username and password.');
			};
			[ 'socks', 'http', 'l2tp', 'pptp', 'sstp', 'naive', 'openconnect', 'ssh', 'mieru', 'shadowquic' ].forEach(function(p) { o.depends('_proto', p); });
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'eap' });
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'file' });

			o = field(form.Value, 'password', _('Password'));
			o.password = true;
			o.validate = function(section_id, value) {
				return !PPP_PORT[this.section.formvalue(section_id, '_proto')] || !!value ? true : _('This account requires a username and password.');
			};
			[ 'trojan', 'shadowsocks', 'ssr', 'mieru', 'shadowquic', 'socks', 'http', 'hysteria2', 'hysteria', 'tuic', 'anytls', 'naive', 'openconnect', 'ssh', 'l2tp', 'pptp', 'sstp' ].forEach(function(p) { o.depends('_proto', p); });
			o.depends({ '_proto': 'ikev2', '_ikev2_auth': 'eap' });

			o = field(form.Value, 'snell_psk', 'PSK');
			o.password = true; o.rmempty = false;
			o.depends('_proto', 'snell');
			o = field(form.ListValue, 'snell_version', _('Version'));
			o.value('4', 'v4 / v5'); o.value('6', 'v6');
			o.depends('_proto', 'snell');
			o = field(form.ListValue, 'snell_obfs', _('Obfuscation'));
			o.value('', _('None')); o.value('http', 'http');
			o.depends({ '_proto': 'snell', '_snell_version': '4' });
			o = field(form.Value, 'snell_obfs_host', _('Obfuscation host'));
			o.placeholder = 'bing.com';
			o.depends({ '_proto': 'snell', '_snell_version': '4', '_snell_obfs': 'http' });
			o = field(form.ListValue, 'snell_mode', _('Mode'));
			o.value('', 'default'); o.value('unshaped', 'unshaped'); o.value('unsafe-raw', 'unsafe-raw');
			o.depends({ '_proto': 'snell', '_snell_version': '6' });

			o = field(form.Flag, 'naive_quic', 'QUIC', _('Over QUIC instead of HTTP/2. Needs sing-box-lx.'));
			o.depends('_proto', 'naive');

			o = field(form.ListValue, 'oc_flavor', _('Server type'));
			OC_FLAVORS.forEach(function(v) { o.value(v[0], v[1]); });
			o.depends('_proto', 'openconnect');
			o = field(form.Value, 'oc_group', _('Group'), _('Optional.'));
			o.depends('_proto', 'openconnect');
			o = field(form.Value, 'oc_path', _('Path'), _('Optional, such as /staff.'));
			o.depends('_proto', 'openconnect');
			o = field(form.Value, 'oc_fpr', _('Certificate fingerprint'), _('Optional. For a self-signed server certificate.'));
			o.depends('_proto', 'openconnect');

			o = field(form.Value, 'ts_key', _('Auth key'));
			o.password = true; o.rmempty = false;
			o.depends('_proto', 'tailscale');
			o = field(form.Value, 'ts_exit', _('Exit node'), _('Name or Tailscale IP of the exit node.'));
			o.rmempty = false;
			o.depends('_proto', 'tailscale');
			o = field(form.Value, 'ts_hostname', _('Device name'));
			o.placeholder = 'zirgozar';
			o.depends('_proto', 'tailscale');
			o = field(form.Value, 'ts_control', _('Control server'), _('Empty for Tailscale; a Headscale address otherwise.'));
			o.placeholder = 'controlplane.tailscale.com';
			o.depends('_proto', 'tailscale');

			o = field(form.ListValue, 'http_version', _('HTTP proxy version'),
				_('HTTP/2 and HTTP/3 require official sing-box 1.15 or newer and a compatible HTTPS proxy. UDP uses CONNECT-UDP when supported by the server.'));
			o.value('', _('Default')); o.value('2', 'HTTP/2'); o.value('3', 'HTTP/3');
			o.depends({ '_proto': 'http', '_type': 'tcp', '_header_type': 'none' });
			o = field(form.Flag, 'http_no_fallback', _('Disable HTTP version fallback'));
			o.depends({ '_proto': 'http', '_http_version': '2' });
			o.depends({ '_proto': 'http', '_http_version': '3' });

			o = field(form.Flag, 'uot', _('UDP over TCP'),
				_('UDP is carried inside the TCP connection, for a SOCKS server that takes it that way. Only sing-box does this, so a node with it on is carried by sing-box when there is one.'));
			/* sing-box's socks has no transport, so plain TCP only. */
			o.depends({ '_proto': 'socks', '_type': 'tcp', '_header_type': 'none' });

			o = field(form.Value, 'encryption', _('VLESS encryption value'));
			o.placeholder = 'none';
			o.depends('_proto', 'vless');
			o.validate = function(section_id, value) {
				return this.section.formvalue(section_id, '_type') == 'xdrive' && (!value || value == 'none')
					? _('XDRIVE requires VLESS encryption from xray vlessenc.') : true;
			};

			o = field(form.ListValue, 'flow', _('flow'));
			o.default = '';
			o.value('', _('Disable'));
			o.value('xtls-rprx-vision', 'xtls-rprx-vision');
			o.value('xtls-rprx-vision-udp443', 'xtls-rprx-vision-udp443');
			o.depends('_proto', 'vless');
			o.validate = function(section_id, value) {
				return value && this.section.formvalue(section_id, '_type') == 'xdrive'
					? _('Disable VLESS flow for XDRIVE.') : true;
			};

			o = field(form.Value, 'alter_id', 'alterId');
			o.datatype = 'uinteger';
			o.depends('_proto', 'vmess');

			o = field(form.ListValue, 'vmess_security', _('Encrypt Method'));
			[ 'auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero' ].forEach(function(v) { o.value(v); });
			o.depends('_proto', 'vmess');

			o = field(form.Value, 'ss_method', _('Encrypt Method'));
			[ 'aes-128-gcm', 'aes-256-gcm', 'chacha20-poly1305', 'chacha20-ietf-poly1305', 'xchacha20-poly1305',
			  'xchacha20-ietf-poly1305', '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm',
			  '2022-blake3-chacha20-poly1305', 'none' ].forEach(function(v) { o.value(v); });
			o.depends('_proto', 'shadowsocks');

			/* SSR, carried by Mihomo. */
			o = field(form.Value, 'ssr_method', _('Encrypt Method'));
			[ 'aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb', 'aes-128-ctr', 'aes-256-ctr', 'chacha20-ietf', 'rc4-md5', 'none' ]
				.forEach(function(v) { o.value(v); });
			o.depends('_proto', 'ssr');
			o = field(form.Value, 'ssr_protocol', _('Protocol'));
			[ 'origin', 'auth_sha1_v4', 'auth_aes128_md5', 'auth_aes128_sha1', 'auth_chain_a', 'auth_chain_b' ]
				.forEach(function(v) { o.value(v); });
			o.depends('_proto', 'ssr');
			o = field(form.Value, 'ssr_protocol_param', _('Protocol parameter'));
			o.depends('_proto', 'ssr');
			o = field(form.Value, 'ssr_obfs', _('Obfuscation'));
			[ 'plain', 'http_simple', 'http_post', 'random_head', 'tls1.2_ticket_auth' ].forEach(function(v) { o.value(v); });
			o.depends('_proto', 'ssr');
			o = field(form.Value, 'ssr_obfs_param', _('Obfuscation parameter'));
			o.depends('_proto', 'ssr');

			/* mieru and ShadowQUIC, carried by Mihomo. */
			o = field(form.ListValue, 'mieru_transport', _('Transport'));
			o.value('TCP', 'TCP');
			o.value('UDP', 'UDP');
			o.depends('_proto', 'mieru');
			o = field(form.Value, 'mieru_range', _('Port range'), _('Such as 2090-2099, in place of the port. Empty for one port.'));
			o.validate = function(section_id, value) {
				return (!value || /^\d+-\d+$/.test(value)) ? true : _('Not valid, please re-enter: %s').format(value);
			};
			o.depends('_proto', 'mieru');
			o = field(form.ListValue, 'mieru_mux', _('Multiplexing'));
			o.value('', _('Default'));
			[ 'MULTIPLEXING_OFF', 'MULTIPLEXING_LOW', 'MULTIPLEXING_MIDDLE', 'MULTIPLEXING_HIGH' ].forEach(function(v) { o.value(v, v.replace('MULTIPLEXING_', '').toLowerCase()); });
			o.depends('_proto', 'mieru');
			o = field(form.ListValue, 'mieru_handshake', _('Handshake'));
			o.value('', _('Default'));
			o.value('HANDSHAKE_STANDARD', _('Standard'));
			o.value('HANDSHAKE_NO_WAIT', _('No wait (0-RTT)'));
			o.depends('_proto', 'mieru');

			o = field(form.ListValue, 'sq_udp', _('UDP relay mode'));
			o.value('stream', 'stream');
			o.value('datagram', 'datagram');
			o.depends('_proto', 'shadowquic');
			o = field(form.Flag, 'sq_zero_rtt', _('0-RTT handshake'));
			o.depends('_proto', 'shadowquic');

			/* ------------------------------------------------ security */
			o = field(form.ListValue, 'security', _('Security'));
			o.value('none', _('None'));
			o.value('tls', 'TLS');
			o.value('reality', 'REALITY');
			TLSP.forEach(function(p) { o.depends('_proto', p); });
			o.validate = function(section_id, value) {
				return value == 'reality' && this.section.formvalue(section_id, '_type') == 'xdrive'
					? _('XDRIVE supports TLS or no security, not REALITY.') : true;
			};

			function onTls(x, withHyTuic) {
				TLSP.forEach(function(p) {
					x.depends({ '_proto': p, '_security': 'tls' });
					x.depends({ '_proto': p, '_security': 'reality' });
				});
				if (withHyTuic) { x.depends('_proto', 'hysteria2'); x.depends('_proto', 'hysteria'); x.depends('_proto', 'tuic'); x.depends('_proto', 'naive'); }
				x.depends('_proto', 'anytls');
				x.depends('_proto', 'masque');
			}

			o = field(form.Value, 'sni', _('SNI Domain'));
			onTls(o, true);
			o.depends('_proto', 'shadowquic');

			o = field(form.Value, 'alpn', 'alpn');
			[ 'h3', 'h2', 'http/1.1', 'h2,http/1.1', 'h3,h2,http/1.1' ].forEach(function(v) { o.value(v); });
			TLSP.forEach(function(p) { o.depends({ '_proto': p, '_security': 'tls' }); });
			o.depends('_proto', 'tuic');
			o.depends('_proto', 'anytls');
			o.depends('_proto', 'shadowquic');
			o.depends('_proto', 'hysteria');
			o.depends('_proto', 'masque');
			o.validate = function(section, value) {
				return this.section.formvalue(section, '_proto') != 'masque' || !value || /^(h2|h3)$/.test(value) ||
					_('MASQUE requires h2 or h3.');
			};

			o = field(form.Value, 'fp', _('Finger Print'));
			o.value('', _('Default'));
			[ 'chrome', 'firefox', 'safari', 'ios', 'android', 'edge', '360', 'qq', 'random', 'randomized', 'unsafe' ]
				.forEach(function(v) { o.value(v); });
			onTls(o, false);

			o = field(form.Value, 'pbk', _('Public Key'));
			TLSP.forEach(function(p) { o.depends({ '_proto': p, '_security': 'reality' }); });
			o = field(form.Value, 'sid', _('Short Id'));
			TLSP.forEach(function(p) { o.depends({ '_proto': p, '_security': 'reality' }); });
			o = field(form.Value, 'spx', _('Spider X'));
			TLSP.forEach(function(p) { o.depends({ '_proto': p, '_security': 'reality' }); });
			/* pqv: the server's ML-DSA-65 key, 2603 characters of base64url.
			   Xray refuses the whole node over anything else, so the router
			   leaves out a value that is not one - say so here, before saving. */
			o = field(form.Value, 'pqv', _('ML-DSA-65 Verify (pqv)'),
				_('The post-quantum check of the REALITY server: its ML-DSA-65 public key. Empty connects without the check. sing-box has no such check.'));
			o.validate = function(section_id, value) {
				var v = String(value || '').replace(/=+$/, '');
				if (v === '' || (/^[A-Za-z0-9_-]+$/.test(v) && v.length == 2603)) return true;
				return _('Not an ML-DSA-65 key: it has to be 2603 characters of base64url, and this is %d.').format(v.length);
			};
			TLSP.forEach(function(p) { o.depends({ '_proto': p, '_security': 'reality' }); });

			o = field(form.Flag, 'insecure', _('allowInsecure'));
			[ 'hysteria2', 'hysteria', 'tuic', 'anytls', 'openconnect' ].forEach(function(p) { o.depends('_proto', p); });

			o = field(form.ListValue, 'hy2_obfs', _('Obfuscation'));
			o.value('', _('None'));
			o.value('salamander', 'salamander');
			o.value('gecko', 'gecko');
			o.depends('_proto', 'hysteria2');
			o = field(form.Value, 'hy2_obfs_password', _('Obfuscation password'));
			o.password = true;
			o.depends('_hy2_obfs', 'salamander');
			o.depends('_hy2_obfs', 'gecko');

			o = field(form.ListValue, 'cc', _('Congestion control'));
			o.value('', _('Default'));
			[ 'bbr', 'cubic', 'new_reno' ].forEach(function(v) { o.value(v); });
			o.depends('_proto', 'tuic');

			o = field(form.ListValue, 'tuic_udp', _('UDP relay mode'));
			o.value('', _('Default'));
			o.value('native', 'native');
			o.value('quic', 'quic');
			o.depends('_proto', 'tuic');
			o = field(form.Flag, 'tuic_zero_rtt', _('0-RTT handshake'));
			o.depends('_proto', 'tuic');
			o = field(form.Value, 'tuic_heartbeat', _('Heartbeat (s)'));
			o.datatype = 'uinteger';
			o.depends('_proto', 'tuic');

			/* Hysteria, both versions. */
			o = field(form.Value, 'hy1_obfs', _('Obfuscation password'));
			o.password = true;
			o.depends('_proto', 'hysteria');
			o = field(form.Value, 'hy_ports', _('Port hopping'), _('Ports the server hops over, such as 20000-30000. Empty for none.'));
			o.validate = function(section_id, value) {
				return (!value || /^\d+([-:]\d+)?(,\d+([-:]\d+)?)*$/.test(value)) ? true : _('Not valid, please re-enter: %s').format(value);
			};
			o.depends('_proto', 'hysteria2');
			o.depends('_proto', 'hysteria');
			o = field(form.Value, 'hy_hop', _('Hop interval (s)'));
			o.validate = function(section, value) {
				if (!value || /^[1-9][0-9]{0,8}[mh]$/.test(value)) return true;
				var range = /^([1-9][0-9]{0,8})(?:-([1-9][0-9]{0,8}))?$/.exec(value);
				return !!range && (!range[2] || Number(range[1]) <= Number(range[2])) ||
					_('Enter positive seconds or an ascending range.');
			};
			o.placeholder = '30';
			o.depends('_proto', 'hysteria2');
			o.depends('_proto', 'hysteria');
			o = field(form.Value, 'hy_up', _('Upload (Mbps)'));
			o.datatype = 'uinteger';
			o.depends('_proto', 'hysteria2');
			o.depends('_proto', 'hysteria');
			o = field(form.Value, 'hy_down', _('Download (Mbps)'));
			o.datatype = 'uinteger';
			o.depends('_proto', 'hysteria2');
			o.depends('_proto', 'hysteria');

			o = field(form.TextValue, 'ssh_key', _('Private key'), _('Optional, instead of the password.'));
			o.rows = 4;
			o.monospace = true;
			o.depends('_proto', 'ssh');

			o = field(form.ListValue, 'ss_plugin', _('Plugin'));
			o.value('', _('None'));
			o.value('obfs-local', 'obfs-local (simple-obfs)');
			o.value('v2ray-plugin', 'v2ray-plugin');
			o.value('shadow-tls', 'ShadowTLS');
			o.depends('_proto', 'shadowsocks');
			o = field(form.Value, 'ss_plugin_opts', _('Plugin options'), _('Such as obfs=http;obfs-host=bing.com'));
			o.depends({ '_proto': 'shadowsocks', '_ss_plugin': 'obfs-local' });
			o.depends({ '_proto': 'shadowsocks', '_ss_plugin': 'v2ray-plugin' });
			o.depends({ '_proto': 'shadowsocks', '_ss_plugin': 'shadow-tls' });
			o = s.option(form.Flag, 'ssrust', _('Carry with shadowsocks-rust'), _('Its own client, from App Update, in place of the core.'));
			o.depends({ '_proto': 'shadowsocks', '_ss_plugin': '' });

			/* ----------------------------------------------- transport */
			o = field(form.ListValue, 'type', _('Transport'));
			[ [ 'tcp', 'RAW (TCP)' ], [ 'ws', 'WebSocket' ], [ 'grpc', 'gRPC' ], [ 'http', 'HTTP/2' ],
			  [ 'httpupgrade', 'HTTPUpgrade' ], [ 'xhttp', 'XHTTP' ], [ 'xdrive', 'XDRIVE (VLESS)' ], [ 'kcp', 'mKCP' ] ]
				.forEach(function(v) { o.value(v[0], v[1]); });
			TRP.forEach(function(p) { o.depends('_proto', p); });
			o.validate = function(section_id, value) {
				return value == 'xdrive' && this.section.formvalue(section_id, '_proto') != 'vless'
					? _('XDRIVE works with VLESS only.') : true;
			};

			function onType(x, types) {
				TRP.forEach(function(p) { types.forEach(function(t) { x.depends({ '_proto': p, '_type': t }); }); });
			}

			o = field(form.TextValue, 'xdrive_settings', _('XDRIVE settings (JSON)'),
				_('Set service, remoteFolder and secrets here. Optional xmux and template settings are preserved, including hrefPath. For HTTP/3, select TLS and set ALPN to h3 only. Requires Xray 26.10.22 or newer.') + ' ' +
				_('S3: use a bucket endpoint at the top level and s3 {prefix, region} with Xray 26.12.31 or newer. Legacy S3 settings remain supported. Set secrets to [AccessKeyID, SecretAccessKey, optional SessionToken].') + ' ' + _('For Google Drive, use Xray 26.11.9 or newer with the same version on both client and server.'));
			o.rows = 10; o.monospace = true; o.rmempty = false;
			o.placeholder = '{"service":"google-drive","remoteFolder":"folder-id","secrets":["ClientID","ClientSecret","RefreshToken"]}';
			o.validate = function(section_id, value) { return nodelink.validateXdrive(value); };
			o.depends({ '_proto': 'vless', '_type': 'xdrive' });

			o = field(form.ListValue, 'header_type', _('Camouflage Type'));
			[ 'none', 'http' ].forEach(function(v) { o.value(v); });
			onType(o, [ 'tcp' ]);

			o = field(form.Value, 'host', 'Host');
			o.depends('_proto', 'masque');
			onType(o, [ 'ws', 'httpupgrade', 'http', 'xhttp' ]);
			TRP.forEach(function(p) { o.depends({ '_proto': p, '_type': 'tcp', '_header_type': 'http' }); });

			o = field(form.Value, 'path', 'Path');
			o.depends('_proto', 'masque');
			onType(o, [ 'ws', 'httpupgrade', 'http', 'xhttp' ]);
			TRP.forEach(function(p) { o.depends({ '_proto': p, '_type': 'tcp', '_header_type': 'http' }); });

			o = field(form.Value, 'service_name', _('Service Name'));
			onType(o, [ 'grpc' ]);
			o = field(form.ListValue, 'grpc_mode', _('Transfer mode'));
			o.value('', 'gun');
			o.value('multi', 'multi');
			onType(o, [ 'grpc' ]);

			o = field(form.ListValue, 'xhttp_mode', _('XHTTP Mode'));
			[ 'auto', 'packet-up', 'stream-up', 'stream-one' ].forEach(function(v) { o.value(v); });
			onType(o, [ 'xhttp' ]);
			o = field(form.TextValue, 'extra', _('XHTTP Extra'),
				_('XHTTP settings in JSON, including h2Params for HTTP/2 on supporting Xray versions. These settings are kept in shared links.'));
			o.rows = 4;
			o.monospace = true;
			onType(o, [ 'xhttp' ]);
			o.validate = function(section_id, value) {
				if (!value) return true;
				try { JSON.parse(value); return true; } catch (e) { return _('Must be JSON text!'); }
			};

			o = field(form.ListValue, 'kcp_header', _('Camouflage Type'));
			o.cfgvalue = function() { return f.header_type || 'none'; };
			o.write = function(section_id, value) { if (f.type == 'kcp') f.header_type = value; };
			o.remove = function() {};
			[ 'none', 'srtp', 'utp', 'wechat-video', 'dtls', 'wireguard' ].forEach(function(v) { o.value(v); });
			onType(o, [ 'kcp' ]);
			o = field(form.Value, 'kcp_seed', _('mKCP Seed'));
			onType(o, [ 'kcp' ]);
			[ [ 'mtu', 'MTU', '1350' ], [ 'tti', 'TTI (ms)', '50' ] ].forEach(function(k) {
				o = linkOption(s.option(form.Value, '_kcp_' + k[0], k[1]), k[0], 'kcp_' + k[0]);
				o.datatype = 'range(0,65535)';
				o.placeholder = k[2];
				onType(o, [ 'kcp' ]);
			});
			[ [ 'kcp_uplink', _('Uplink capacity (MB/s)'), '5' ], [ 'kcp_downlink', _('Downlink capacity (MB/s)'), '20' ],
			  [ 'kcp_read', _('Read buffer (MB)'), '2' ], [ 'kcp_write', _('Write buffer (MB)'), '2' ] ].forEach(function(k) {
				o = s.option(form.Value, k[0], k[1]);
				o.datatype = 'uinteger';
				o.placeholder = k[2];
				onType(o, [ 'kcp' ]);
			});
			o = s.option(form.Flag, 'kcp_congestion', _('Congestion control'));
			onType(o, [ 'kcp' ]);

			o = s.option(form.Value, 'ws_heartbeat', _('Heartbeat (s)'), _('Keeps an idle WebSocket open. Empty for none.'));
			o.datatype = 'uinteger';
			onType(o, [ 'ws' ]);
			o = s.option(form.Value, 'grpc_idle', _('Health check interval (s)'), _('Empty for none.'));
			o.datatype = 'uinteger';
			onType(o, [ 'grpc' ]);
			o = s.option(form.Value, 'grpc_health', _('Health check timeout (s)'));
			o.datatype = 'uinteger';
			o.placeholder = '20';
			onType(o, [ 'grpc' ]);
			o = s.option(form.Flag, 'grpc_permit', _('Health check without streams'));
			onType(o, [ 'grpc' ]);
			o = s.option(form.Value, 'grpc_window', _('Initial window size'));
			o.datatype = 'uinteger';
			onType(o, [ 'grpc' ]);
			o = linkOption(s.option(form.Value, '_grpc_authority', _('gRPC authority')), 'authority');
			onType(o, [ 'grpc' ]);

			/* ------------------- The lower half: settings of the node */
			function xr(x) { XR.concat('masque').forEach(function(p) { x.depends('_proto', p); }); return x; }
			function tlsOnly(x) { TLSP.forEach(function(p) { x.depends({ '_proto': p, '_security': 'tls' }); }); x.depends('_proto', 'masque'); return x; }

			o = tlsOnly(linkOption(s.option(form.Value, '_tls_pin', _('TLS Chain Fingerprint (SHA256)'),
				_('Once set, connects only when the server’s chain fingerprint matches.')), 'pcs', 'tls_pin'));
			o = tlsOnly(linkOption(s.option(form.ListValue, '_tls_session_resumption', _('TLS session resumption'),
				_('Reuse TLS sessions, including uTLS fingerprints with Xray-patterniha 26.11.9 or newer. Default uses the core setting.')), 'esr', 'tls_session_resumption'));
			o.value('', _('Default')); o.value('1', _('Enabled')); o.value('0', _('Disabled'));
			o = tlsOnly(linkOption(s.option(form.Value, '_tls_curves', _('TLS curve preferences'),
				_('Enter TLS group names in order, separated by commas.')), 'cp'));
			o.placeholder = 'X25519,P-256';
			o.validate = function(section, value) {
				return !value || /^[A-Za-z0-9_-]+(?:\s*,\s*[A-Za-z0-9_-]+)*$/.test(value.trim()) ||
					_('Enter TLS group names in order, separated by commas.');
			};
			o = tlsOnly(linkOption(s.option(form.Value, '_cert_name', _('TLS Certificate Name (CertName)'),
				_('TLS is used to verify the leaf certificate name.')), 'vcn', 'cert_name'));
			o = tlsOnly(s.option(form.TextValue, 'tls_pem', _('TLS Certificate (PEM)'),
				_('A certificate the server’s chain is checked against, in place of the usual ones.')));
			o.rows = 4;
			o.monospace = true;
			o = tlsOnly(linkOption(s.option(form.Value, '_ech', 'ECH',
				_('An ECH configuration, or a domain and the DNS that publishes it, such as cloudflare-ech.com+https://1.1.1.1/dns-query.')), 'ech', 'ech'));
			o = tlsOnly(linkOption(s.option(form.TextValue, '_ech_outbound', _('ECH outbound (JSON)'),
				_('Routes ECH lookups through this Xray outbound. Set an ECH configuration and give the outbound a distinct tag.')), 'echOutbound'));
			o.rows = 3;
			o.monospace = true;
			o.validate = function(section, value) {
				if (!value || !value.trim()) return true;
				try {
					var data = JSON.parse(value);
					if (data && typeof data.protocol === 'string' && data.protocol &&
					    typeof data.tag === 'string' && data.tag.trim() && !/[\x00-\x1f\x7f]/.test(data.tag) &&
					    !/^(?:proxy|direct$|block$)/.test(data.tag)) return true;
				} catch (e) {}
				return _('Enter an Xray outbound JSON object with a protocol and a distinct tag.');
			};
			o = tlsOnly(s.option(form.Flag, 'ech_repack', _('ECH DNS through TLS (echOutbound)'),
				_('Fetches ECH keys with h2c through 1.1.1.1:443 using the Microsoft TLS preset. Requires Xray with echSockopt and fromMitM support. An explicit ECH query domain is preserved; otherwise SNI is used.')));
			o.default = '0';
			o = tlsOnly(linkOption(s.option(form.Value, '_cipher_suites', _('Cipher Suites'),
				_('Configures the list of supported cipher suites, separated by colons.')), 'cs', 'cipher_suites'));
			[ 'TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256',
			  'TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256:TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256' ]
				.forEach(function(v) { o.value(v); });

			o = s.option(form.Value, 'user_agent', 'User-Agent');
			o.value('', _('default'));
			o.value('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36', 'Chrome');
			o.value('Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:143.0) Gecko/20100101 Firefox/143.0', 'Firefox');
			o.value('Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15', 'Safari');
			onType(o, [ 'ws', 'httpupgrade', 'xhttp', 'grpc' ]);

			o = presets.withFinalMask(xr(linkOption(s.option(form.TextValue, '_node_finalmask', 'FinalMask',
				_('Xray’s finalmask for this node, as a JSON object. The fragment and noise of the Xray tab are still added, unless this has its own.')), 'fm', 'finalmask')));
			o.rows = 4;
			o.monospace = true;
			o = presets.withDialMode(xr(linkOption(s.option(form.Value, '_dial_mode', 'dialMode'), 'dialMode', 'dial_mode')));
			o = xr(linkOption(s.option(form.Value, '_tcp_user_timeout', _('TCP user timeout (ms)'),
				_('Maximum time TCP data may remain unacknowledged. Leave empty to use the system default.')), 'tut', null, 'tcpUserTimeout'));
			o.datatype = 'range(1,2147483647)';
			o = xr(s.option(form.ListValue, 'target_strategy', _('Outbound target strategy'),
				_('Controls how Xray resolves the destination requested through this outbound.')));
			o.value('', _('Default'));
			[ 'AsIs', 'UseIP', 'UseIPv4', 'UseIPv6', 'UseIPv4v6', 'UseIPv6v4',
			  'ForceIP', 'ForceIPv4', 'ForceIPv6', 'ForceIPv4v6', 'ForceIPv6v4' ].forEach(function(v) { o.value(v); });

			o = xr(s.option(form.Flag, 'tcp_fast_open', _('TCP Fast Open'), _('Need node support required')));
			o = xr(s.option(form.Flag, 'tcp_mptcp', 'tcpMptcp',
				_('Enable Multipath TCP, need to be enabled in both server and client configuration.')));

			o = xr(s.option(form.Value, 'dns_resolver', _('Domain DNS Resolve'),
				_('If the node address is a domain name, this DNS will be used for resolution.')));
			o.value('', _('Auto'));
			[ 'udp://1.1.1.1', 'udp://8.8.8.8', 'tcp://1.1.1.1', 'tcp://8.8.8.8',
			  'https://1.1.1.1/dns-query', 'https://8.8.8.8/dns-query', 'udp://178.22.122.100', 'udp://10.202.10.202' ]
				.forEach(function(v) { o.value(v); });

			o = xr(s.option(form.ListValue, 'domain_strategy', _('Domain Strategy'),
				_('If is domain name, The requested domain name will be resolved to IP before connect.')));
			o.value('', _('Auto'));
			[ 'AsIs', 'UseIP', 'UseIPv4', 'UseIPv6', 'UseIPv4v6', 'UseIPv6v4', 'ForceIP', 'ForceIPv4', 'ForceIPv6' ]
				.forEach(function(v) { o.value(v); });

			o = xr(s.option(form.Flag, 'happy_eyeballs', _('Enable Happy Eyeballs'),
				_('Attempts IPv4 and IPv6 simultaneously; automatically uses the faster connection.')));
			transport.addFields(s, xr, tlsOnly, sid);

			/* Multiplex, for the sing-box engine. */
			o = s.option(form.ListValue, 'sb_mux', _('sing-box Mux'), _('Only with the sing-box engine.'));
			o.value('', _('Off'));
			[ 'smux', 'yamux', 'h2mux' ].forEach(function(v) { o.value(v); });
			[ 'vless', 'vmess', 'trojan', 'shadowsocks' ].forEach(function(p) { o.depends('_proto', p); });
			o = s.option(form.Value, 'sb_mux_streams', _('Max streams'));
			o.datatype = 'uinteger';
			o.placeholder = '0';
			o.depends('sb_mux', /.+/);
			o = s.option(form.Flag, 'sb_mux_padding', _('Padding'));
			o.depends('sb_mux', /.+/);
			o = s.option(form.Value, 'sb_brutal_up', _('TCP Brutal upload (Mbps)'), _('The server must support it. Empty for off.'));
			o.datatype = 'uinteger';
			o.depends('sb_mux', /.+/);
			o = s.option(form.Value, 'sb_brutal_down', _('TCP Brutal download (Mbps)'));
			o.datatype = 'uinteger';
			o.depends('sb_mux', /.+/);
		}

		/* The Chain Proxy, with its option names. */
		var others = uci.sections('zirgozar', 'node').filter(function(n) { return n['.name'] != sid; });
		o = s.option(form.ListValue, 'chain_proxy', _('Chain Proxy'));
		[ 'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http', 'hysteria2', 'tuic', 'warp', 'wireguard', 'openvpn' ]
			.forEach(function(p) { o.depends('_proto', p); });
		o.value('', _('Close'));
		o.value('1', _('Preproxy Node'));
		o.value('2', _('Landing Node'));
		o = s.option(form.ListValue, 'preproxy_node', _('Preproxy Node'),
			_('This node is reached through the one chosen here.') + ' ' + _('The pre-proxy must use a protocol Xray supports directly. L2TP and IKEv2 cannot be pre-proxies; they can be the main connection or balancing members.'));
		[ 'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http', 'hysteria2', 'tuic', 'warp', 'wireguard', 'openvpn' ]
			.forEach(function(p) { o.depends({ 'chain_proxy': '1', '_proto': p }); });
		others.forEach(function(n) { o.value(n['.name'], n.name || n['.name']); });
		o = s.option(form.ListValue, 'to_node', _('Landing Node'),
			_('Traffic goes through this node first and leaves from the one chosen here.'));
		[ 'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http', 'hysteria2', 'tuic', 'warp', 'wireguard', 'openvpn' ]
			.forEach(function(p) { o.depends({ 'chain_proxy': '2', '_proto': p }); });
		others.forEach(function(n) { o.value(n['.name'], n.name || n['.name']); });

		/* The link is put back together after every field has been read, from
		   the fields and the name as they now stand. */
		if (structured) {
			var parse = m.parse;
			m.parse = function() {
				return parse.apply(this, arguments).then(function() {
					readAetherCountries(m, sid, f);
					var built = buildLink(f, uci.get('zirgozar', sid, 'name') || f.name || '');
					if (built) uci.set('zirgozar', sid, 'link', built);
					/* A profile has no #name: its comment or its server names it. */
					if (built && f.proto == 'openvpn' && !uci.get('zirgozar', sid, 'name')) {
						var got = nodelink.nameFromLink(built);
						if (got) uci.set('zirgozar', sid, 'name', got);
					}
				});
			};
		}

		/* A link or a file is kept as it was given, and named from it when no
		   name was typed. */
		if (isFile) {
			var parseFile = m.parse;
			m.parse = function() {
				return parseFile.apply(this, arguments).then(function() {
					if (uci.get('zirgozar', sid, 'name')) return;
					var got = nodelink.nameFromLink(uci.get('zirgozar', sid, 'link'));
					if (got) uci.set('zirgozar', sid, 'name', got);
				});
			};
		}

		/* An added node is saved only when it is not one already there, under
		   any name; then the address becomes the list's, so that Save &
		   Apply's reload goes back to Configs rather than to another empty
		   node. */
		if (isNew) {
			var save = m.save;
			m.save = function() {
				var self = this, args = arguments;
				var needs = '', pkgs = '';
				return m.parse().then(function() {
					var l = String(uci.get('zirgozar', sid, 'link') || '').trim();
					var scope = uci.sections('zirgozar', 'node').map(function(n) { return n['.name']; }).join(',');
					if (uci.get('zirgozar', sid, 'xray_full_profile') == '1') return {};
					return l ? callAction('node_dup', sid + '|' + scope + ';' + l) : {};
				}).then(function(d) {
					if (d && d.error) {
						showFormNotice(E('p', {}, _(d.error)), 'error');
						return Promise.reject(new Error(d.error));
					}
					if (d && d.dup_id) {
						var msg = _('This config is already in the list: %s').format(d.dup_name || d.dup_id);
						showFormNotice(E('p', {}, msg), 'error');
						return Promise.reject(new Error(msg));
					}
					needs = (d && d.needs) || '';
					pkgs = (d && d.packages) || '';
					return save.apply(self, args);
				}).then(function(r) {
					window.history.replaceState(window.history.state, '', back);
					/* Said with the buttons that install what is missing. */
					var cores = pui.listOf(needs), packages = pui.listOf(pkgs);
					if (cores.length || packages.length)
						showFormNotice(pui.installNotice(pui.needsText(cores, packages), cores, packages), 'warn');
					return r;
				});
			};
		}

		/* The link as the fields now stand, saved or not: the form is read
		   into the page's copy of the configuration, which is what Save would
		   send, and the link is put back together from it. */
		function currentLink(b) {
			return m.parse().then(function() {
				var l = String(uci.get('zirgozar', sid, 'link') || '').trim();
				if (!l) pui.note(b, _('There is no link yet.'), 'warn');
				return l;
			}, function() {
				pui.note(b, _('Some fields are not filled in correctly.'), 'error');
				return '';
			});
		}

		function fromShareUrl() {
			var box = linkBox('', false);
			ui.showModal(_('From Share URL'), [
				E('p', {}, _('The link, or the whole file, takes the place of what this config has now. Press Save & Apply afterwards to keep it.')),
				box,
				E('div', { 'class': 'right' }, [
					closeBtn(), ' ',
					E('button', {
						'class': 'btn cbi-button cbi-button-positive',
						'click': ui.createHandlerFn(null, function(ev) {
							var b = ev.currentTarget, v = box.value.trim();
							if (!/:\/\//.test(v) && !/^\s*(\[(interface|peer)\]|client\s*$|remote\s+\S+|<ca>)/im.test(v)) {
								pui.note(b, _('Please enter the correct link.'), 'error');
								return;
							}
							var p = parseLink(v);
							uci.set('zirgozar', sid, 'link', v);
							if (p && p.name) uci.set('zirgozar', sid, 'name', p.name);
							/* Kept among the unsaved changes, and the page drawn
							   again from them: the fields are now the new link's. */
							return uci.save().then(function() {
								ui.hideModal();
								location.reload();
							});
						})
					}, _('Import'))
				])
			]);
		}

		function buildShareUrl(ev) {
			var b = ev.currentTarget;
			return currentLink(b).then(function(l) {
				if (!l) return;
				var box = linkBox(l, true);
				ui.showModal(_('Build Share URL'), [
					box,
					E('div', { 'class': 'right' }, [
						closeBtn(), ' ',
						E('button', {
							'class': 'btn cbi-button cbi-button-action',
							'click': function(e) { copyText(box, e.currentTarget); }
						}, _('Copy'))
					])
				]);
			});
		}

		function generateQr(ev) {
			var b = ev.currentTarget;
			return currentLink(b).then(function(l) {
				if (!l) return;
				var code = qr.svg(l, 300);
				if (!code) {
					pui.note(b, _('This config is too long for a QR code.'), 'error');
					return;
				}
				ui.showModal(_('Generate QRCode'), [
					E('div', { 'style': 'text-align:center;margin:8px 0 12px' }, [ code ]),
					E('div', { 'class': 'right' }, [ closeBtn() ])
				]);
			});
		}

		/* The node as saved: the configuration is made on the router, from
		   what is there. */
		function exportConfig(ev) {
			var b = ev.currentTarget;
			return callNodeConfig(sid).then(function(r) {
				if (!r || !r.ok || !r.config) {
					pui.note(b, (r && r.error == 'not xray')
						? _('Xray does not speak this protocol, so there is no Xray config file for it.')
						: _('This config could not be read.'), 'error');
					return;
				}
				var text = r.config;
				try { text = JSON.stringify(JSON.parse(text), null, 2); } catch (e) {}
				var name = String(uci.get('zirgozar', sid, 'name') || (f && f.name) || sid)
					.replace(/[\\\/:*?"<>|\s]+/g, '_');
				download(name + '.json', text + '\n');
			});
		}

		function tool(title, fn) {
			return E('button', { 'class': 'btn cbi-button cbi-button-action', 'click': ui.createHandlerFn(null, fn) }, title);
		}
		var tools = E('div', {
			'style': 'display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end;margin:0 0 14px'
		}, [
			tool(_('From Share URL'), fromShareUrl),
			tool(_('Build Share URL'), buildShareUrl),
			tool(_('Generate QRCode'), generateQr),
			tool(_('Export Config File'), exportConfig)
		]);

		return m.render().then(function(mapEl) {
			/* Under the page's title. */
			var head = mapEl.querySelector('.cbi-section > h3, .cbi-section > legend');
			if (head) head.parentNode.insertBefore(tools, head.nextSibling);
			else mapEl.insertBefore(tools, mapEl.firstChild);
			tools.parentNode.insertBefore(formNotice, tools.nextSibling);
			return pui.page([
				E('div', { 'style': 'margin-bottom:12px' }, [
					E('a', { 'class': 'btn cbi-button', 'href': back }, _('Back to configs'))
				]),
				mapEl
			]);
		});
	}
});
