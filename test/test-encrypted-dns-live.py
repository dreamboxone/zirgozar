#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Verify DNS-over-TLS, proxy chaining, certificate errors and no plain fallback."""
import copy
import json
import os
import pathlib
import select
import signal
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time


def deadline(signum, frame):
    raise TimeoutError('encrypted DNS checks exceeded 60 seconds')


signal.signal(signal.SIGALRM, deadline)
signal.alarm(60)
root = pathlib.Path(os.environ['RIG']) / 'work'
source = json.loads(pathlib.Path(sys.argv[2]).read_text())
native = len(sys.argv) > 3 and sys.argv[3] == 'singbox'
cert, key = root / 'dot.crt', root / 'dot.key'
subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
                '-subj', '/CN=resolver.test', '-addext', 'subjectAltName=DNS:resolver.test',
                '-keyout', str(key), '-out', str(cert)], check=True, capture_output=True, timeout=10)


def listener(kind=socket.SOCK_STREAM):
    s = socket.socket(socket.AF_INET, kind)
    s.bind(('127.0.0.1', 0))
    if kind == socket.SOCK_STREAM:
        s.listen()
    s.settimeout(0.2)
    return s


def exact(s, size):
    result = b''
    while len(result) < size:
        data = s.recv(size - len(result))
        if not data:
            raise OSError('short response')
        result += data
    return result


good_ip = socket.inet_aton('203.0.113.88')
poison_ip = socket.inet_aton('10.10.34.36')


def answer(q):
    end = 12
    while q[end]:
        end += q[end] + 1
    end += 5
    label = q[13:13 + q[12]]
    if label == b'missing':
        return q[:2] + struct.pack('!HHHHH', 0x8183, 1, 0, 0, 0) + q[12:end]
    if label == b'txt':
        record = b'\xc0\x0c' + struct.pack('!HHIH', 16, 1, 0, 3) + b'\x02ok'
        return q[:2] + struct.pack('!HHHHH', 0x8180, 1, 1, 0, 0) + q[12:end] + record
    addresses = {b'poisoned': [poison_ip], b'mixed': [poison_ip, good_ip]}.get(label, [good_ip])
    record = b'\xc0\x0c' + struct.pack('!HHIH', 1, 1, 0, 4)
    return q[:2] + struct.pack('!HHHHH', 0x8180, 1, len(addresses), 0, 0) + q[12:end] + b''.join(record + ip for ip in addresses)


closed = threading.Event()
tls_listener, proxy_listener = listener(), listener()
plain = listener(socket.SOCK_DGRAM)
tls_port, proxy_port = tls_listener.getsockname()[1], proxy_listener.getsockname()[1]
plain_queries, proxy_targets, tls_queries = [], [], []
workers = []


def tls_connection(conn):
    try:
        conn.settimeout(2)
        # Configure the server context before wrapping the local fixture socket.
        context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(cert, key)
        with context.wrap_socket(conn, server_side=True) as secure:
            assert secure.version() in ('TLSv1.2', 'TLSv1.3')
            q = exact(secure, struct.unpack('!H', exact(secure, 2))[0])
            tls_queries.append(q)
            reply = answer(q)
            secure.sendall(struct.pack('!H', len(reply)) + reply)
    except (OSError, ssl.SSLError):
        conn.close()


def proxy_connection(conn):
    try:
        with conn:
            conn.settimeout(3)
            version, count = exact(conn, 2)
            assert version == 5 and 0 in exact(conn, count)
            conn.sendall(b'\x05\x00')
            version, command, _, family = exact(conn, 4)
            assert version == 5 and command == 1
            if family == 1:
                target = socket.inet_ntoa(exact(conn, 4))
            elif family == 3:
                target = exact(conn, exact(conn, 1)[0]).decode()
            else:
                target = socket.inet_ntop(socket.AF_INET6, exact(conn, 16))
            port = struct.unpack('!H', exact(conn, 2))[0]
            proxy_targets.append((target, port))
            if target != '127.0.0.1':
                conn.sendall(b'\x05\x05\x00\x01' + b'\0' * 6)
                return
            try:
                upstream = socket.create_connection((target, port), timeout=2)
            except OSError:
                conn.sendall(b'\x05\x05\x00\x01' + b'\0' * 6)
                return
            with upstream:
                conn.sendall(b'\x05\x00\x00\x01' + b'\0' * 6)
                while not closed.is_set():
                    ready, _, _ = select.select([conn, upstream], [], [], 0.2)
                    for current in ready:
                        data = current.recv(65536)
                        if not data:
                            return
                        (upstream if current is conn else conn).sendall(data)
    except (OSError, AssertionError):
        pass


def serve(sock, handler):
    while not closed.is_set():
        try:
            if sock is plain:
                q, address = sock.recvfrom(4096)
                plain_queries.append(q)
                sock.sendto(answer(q), address)
            else:
                conn, _ = sock.accept()
                t = threading.Thread(target=handler, args=(conn,), daemon=True)
                workers.append(t)
                t.start()
        except OSError:
            pass


for sock, handler in [(tls_listener, tls_connection), (proxy_listener, proxy_connection), (plain, None)]:
    threading.Thread(target=serve, args=(sock, handler), daemon=True).start()


def query(port, label):
    name = f'{label}.encrypted.example.net'
    packet = struct.pack('!HHHHHH', 1234, 0x100, 1, 0, 0, 0)
    packet += b''.join(bytes([len(x)]) + x.encode() for x in name.split('.')) + b'\0'
    packet += struct.pack('!HH', 16 if label == 'txt' else 1, 1)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
        client.settimeout(2)
        client.sendto(packet, ('127.0.0.1', port))
        reply = client.recv(4096)
    assert reply[:2] == packet[:2], 'mismatched DNS transaction'
    if label == 'missing':
        return (reply[3] & 15) == 3
    if label == 'txt':
        return (reply[3] & 15) == 0 and b'\x02ok' in reply[len(packet):]
    assert poison_ip not in reply[len(packet):], f'{name}: DNS returned a poisoned address'
    return (reply[3] & 15) == 0 and struct.unpack('!H', reply[6:8])[0] == 1 and reply[-4:] == good_ip


def exercise(name, server_name, server_port, expected, udp_source=None):
    c = copy.deepcopy(source if udp_source is None else udp_source)
    with listener() as probe:
        port = probe.getsockname()[1]
    recovery_ports = {}
    if native:
        c['inbounds'] = [dict(next(i for i in c['inbounds'] if i['tag'] == 'dns-in'), listen='127.0.0.1', listen_port=port)]
        c['log'] = {'level': 'warn'}
        c.pop('experimental', None)
        c['route'].update(rules=[{'inbound': ['dns-in'], 'action': 'hijack-dns'}], final='proxy')
        c['outbounds'] = [{'type': 'socks', 'tag': 'proxy', 'server': '127.0.0.1', 'server_port': proxy_port}, {'type': 'direct', 'tag': 'direct'}]
        remote = next(s for s in c['dns']['servers'] if s.get('tag') == 'dns-remote')
        remote['server'], remote['server_port'] = '127.0.0.1', server_port
        remote['tls']['server_name'] = server_name
        remote['tls']['certificate_path'] = str(cert)
        c['dns']['servers'].append({'type': 'udp', 'tag': 'plain', 'server': '127.0.0.1', 'server_port': plain.getsockname()[1]})
        c['route']['default_domain_resolver'] = {'server': 'dns-remote'}
    else:
        c['inbounds'] = [dict(next(i for i in c['inbounds'] if i['tag'] == 'dns-in'), listen='127.0.0.1', port=port)]
        c['log'] = {'loglevel': 'warning'}
        c.pop('api', None)
        c['routing'] = {'domainStrategy': 'AsIs', 'rules': [r for r in c['routing']['rules'] if r.get('inboundTag') in (['dns-in'], ['dns-remote'])]}
        if name == 'valid':
            for tag, destination_port in [('poison-in', 853), ('poison-redir', 443)]:
                with listener() as probe:
                    inbound_port = probe.getsockname()[1]
                recovery_ports[tag] = inbound_port
                inbound = dict(next(i for i in source['inbounds'] if i['tag'] == tag))
                inbound.update(listen='127.0.0.1', port=inbound_port)
                inbound['settings'] = {'address': '10.10.34.36', 'port': destination_port, 'network': 'tcp'}
                inbound.pop('streamSettings')
                c['inbounds'].append(inbound)
            c['routing'] = copy.deepcopy(source['routing'])
        c['outbounds'] = [o for o in c['outbounds'] if o['tag'] in ('dns-tls', 'dns-out', 'direct', 'block')]
        c['outbounds'].insert(0, {'tag': 'proxy', 'protocol': 'socks', 'settings': {'servers': [{'address': '127.0.0.1', 'port': proxy_port}]}})
        for o in c['outbounds']:
            # The unprivileged local test has no firewall. Keep the production
            # TLS and dialerProxy settings, omitting only the kernel socket mark.
            o.get('streamSettings', {}).get('sockopt', {}).pop('mark', None)
            if o['tag'] == 'dns-tls':
                o['streamSettings']['tlsSettings']['serverName'] = server_name
                o['streamSettings']['tlsSettings']['certificates'] = [{'certificateFile': str(cert), 'usage': 'verify'}]
        remote = next(s for s in c['dns']['servers'] if isinstance(s, dict) and s.get('tag') == 'dns-remote')
        if udp_source is None:
            remote['address'] = f'tcp://127.0.0.1:{server_port}'
        else:
            assert remote['address'] == '1.1.1.2' and remote['port'] == 53
            remote.update(address='127.0.0.1', port=server_port)
        remote['queryStrategy'] = 'UseIPv4'
        remote['timeoutMs'] = 600
        c['dns']['hosts'] = {}
        c['dns']['servers'] = [remote, {'address': '127.0.0.1', 'port': plain.getsockname()[1], 'domains': ['full:unrelated.example.net'], 'skipFallback': True}]
    conf = root / f'{name}.json'
    conf.write_text(json.dumps(c))
    env = dict(os.environ, SSL_CERT_FILE=str(cert))
    with open(root / f'{name}.log', 'w') as log:
        process = subprocess.Popen([sys.argv[1], 'run', '-c' if native else '-config', str(conf)], env=env, stdout=log, stderr=log)
        try:
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    break
                if any(any(line.split()[1].rsplit(':',1)[-1] == f'{port:04X}' for line in pathlib.Path(table).read_text().splitlines()[1:]) for table in ('/proc/net/udp','/proc/net/udp6')):
                    break
                time.sleep(0.05)
            else:
                raise AssertionError('DNS listener did not become ready')
            if process.poll() is not None:
                log.flush()
                reason = (root / f'{name}.log').read_text()
                if native and 'create netlink socket: operation not permitted' in reason and os.environ.get('CI') != 'true':
                    print('  skip - native TLS sockets require netlink; CI must exercise them')
                    sys.exit(77)
                raise AssertionError(f'core exited: {reason}')
            try:
                success = query(port, name)
            except OSError:
                success = False
            assert success == expected, f'{name}: expected success={expected}, got {success}'
            for tag, inbound_port in recovery_ports.items():
                for payload, outbound in (
                    (b'GET / HTTP/1.1\r\nHost: 10.10.34.36\r\n\r\n', 'block'),
                    (b'no hostname in this payload\n', 'block'),
                    (b'GET / HTTP/1.1\r\nHost: recovered.example.net\r\n\r\n', 'proxy'),
                ):
                    path = root / f'{name}.log'
                    before = path.stat().st_size
                    with socket.create_connection(('127.0.0.1', inbound_port), timeout=3) as client:
                        client.sendall(payload)
                        client.shutdown(socket.SHUT_WR)
                        try:
                            client.recv(4096)
                        except ConnectionResetError:
                            pass
                    # The access logger can write after the socket has closed.
                    expected_route = f'[{tag} -> {outbound}]'.encode()
                    deadline = time.monotonic() + 3
                    while True:
                        with path.open('rb') as access_log:
                            access_log.seek(before)
                            entries = access_log.read()
                        if expected_route in entries:
                            break
                        assert time.monotonic() < deadline, (expected_route, entries)
                        time.sleep(0.05)
            if recovery_ports:
                assert {('recovered.example.net', 443), ('recovered.example.net', 853)} <= set(proxy_targets), proxy_targets
                assert not any(target == '10.10.34.36' for target, _ in proxy_targets)
                print('  live - both poison inbounds block a literal IP and proxy a recovered hostname')
        finally:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=3)


try:
    exercise('valid', 'resolver.test', tls_port, True)
    assert tls_queries and ('127.0.0.1', tls_port) in proxy_targets, 'TLS DNS bypassed the proxy'
    print('  live - authenticated TLS DNS traverses the proxy and returns a DNS answer')
    if native:
        ecs = struct.pack('!HHHBB', 8, 8, 1, 32, 0) + socket.inet_aton('192.0.2.33')
        assert any(ecs in request for request in tls_queries), 'configured EDNS client subnet was omitted'
        exercise('poisoned', 'resolver.test', tls_port, False)
        exercise('mixed', 'resolver.test', tls_port, False)
        exercise('txt', 'resolver.test', tls_port, True)
        exercise('missing', 'resolver.test', tls_port, True)
        print('  live - sing-box sends ECS and refuses replies containing excluded addresses')
    else:
        exercise('poisoned', 'resolver.test', tls_port, False)
        exercise('mixed', 'resolver.test', tls_port, True)
        print('  live - Xray drops poisoned answers and retains the clean address from a mixed reply')
    exercise('wrong-certificate', 'wrong.test', tls_port, False)
    print('  live - a certificate for the wrong name is rejected')
    with listener() as unavailable:
        unavailable_port = unavailable.getsockname()[1]
    exercise('unavailable', 'resolver.test', unavailable_port, False)
    assert not plain_queries, 'encrypted DNS fell back to a plain DNS server'
    print('  live - TLS failure and upstream failure never fall back to plain DNS')
    if not native:
        udp_source = json.loads(pathlib.Path(sys.argv[4]).read_text())
        before = len(proxy_targets)
        for label, good in [('clean', True), ('poisoned', False), ('mixed', True)]:
            exercise(label, None, plain.getsockname()[1], good, udp_source)
        assert {b'clean', b'poisoned', b'mixed'} <= {q[13:13 + q[12]] for q in plain_queries}
        assert len(proxy_targets) == before, 'explicit direct DNS was sent through the proxy'
        print('  live - explicit direct UDP reaches its own upstream and filters poisoned addresses')
finally:
    closed.set()
    for sock in (tls_listener, proxy_listener, plain):
        sock.close()
    for worker in workers:
        worker.join(timeout=0.3)
