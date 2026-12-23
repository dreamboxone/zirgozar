#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the shipped bootstrap helper with local DNS/TLS fixtures."""
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import shutil
import socket
import ssl
import struct
import subprocess
import tempfile
import threading

root = Path(__file__).resolve().parents[1]
core = os.environ.get("RIG_XRAY")
if not core or not shutil.which("ucode"):
    print("skip - set RIG_XRAY and install ucode for stream DNS sockets")
    raise SystemExit(77)


def exact(connection, count):
    result = b""
    while len(result) < count:
        part = connection.recv(count - len(result))
        if not part:
            raise OSError("short DNS frame")
        result += part
    return result


def wrap_server_socket(connection, cert, key):
    context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert, key)
    return context.wrap_socket(connection, server_side=True)


with tempfile.TemporaryDirectory(prefix="zgz-stream-test-") as temporary:
    work = Path(temporary)
    (work / "run").mkdir()
    (work / "bin").mkdir()
    cert, key = work / "ca.pem", work / "key.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                    "-days", "1", "-subj", "/CN=resolver.test", "-addext",
                    "subjectAltName=DNS:resolver.test,DNS:fetch.test,DNS:next.test,DNS:fetch.ir,DNS:next.ir", "-keyout", str(key), "-out", str(cert)],
                   check=True, capture_output=True)
    queries, leaks, errors = [], [], []
    closed = threading.Event()
    listeners = []

    def respond(connection, encrypted):
        try:
            connection.settimeout(3)
            if encrypted:
                connection = wrap_server_socket(connection, cert, key)
            with connection:
                while not closed.is_set():
                    query = exact(connection, struct.unpack("!H", exact(connection, 2))[0])
                    queries.append((encrypted, query))
                    end = 12
                    while query[end]:
                        end += query[end] + 1
                    end += 5
                    kind = struct.unpack("!H", query[end - 4:end - 2])[0]
                    first = query[13:13 + query[12]]
                    if first in (b"fetch", b"next"):
                        data = socket.inet_aton("127.0.0.1") if kind == 1 else b""
                    else:
                        data = socket.inet_aton("203.0.113.17") if kind == 1 else socket.inet_pton(socket.AF_INET6, "2001:db8::17")
                    answer = query[:2] + struct.pack("!HHHHH", 0x8180, 1, bool(data), 0, 0) + query[12:end]
                    if data:
                        answer += b"\xc0\x0c" + struct.pack("!HHIH", kind, 1, 60, len(data)) + data
                    connection.sendall(struct.pack("!H", len(answer)) + answer)
        except (OSError, ssl.SSLError) as error:
            errors.append(str(error))
            connection.close()

    def serve(listener, encrypted):
        while not closed.is_set():
            try:
                connection, _ = listener.accept()
                threading.Thread(target=respond, args=(connection, encrypted), daemon=True).start()
            except OSError:
                pass

    def listen(family, encrypted):
        listener = socket.socket(family)
        listener.bind(("::1" if family == socket.AF_INET6 else "127.0.0.1", 0))
        listener.listen()
        listener.settimeout(.2)
        listeners.append(listener)
        threading.Thread(target=serve, args=(listener, encrypted), daemon=True).start()
        return listener.getsockname()[1]

    requests, user_agents = [], []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            user_agents.append(self.headers.get("User-Agent"))
            if self.path == "/redirect":
                self.send_response(302)
                self.send_header("Location", f"https://{'next.ir' if self.headers.get('Host', '').startswith('fetch.ir:') else 'next.test'}:{web.server_port}/final")
                self.end_headers()
            else:
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b"subscription fixture")

        def log_message(self, *_args):
            pass

    web = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    web.socket = wrap_server_socket(web.socket, cert, key)
    threading.Thread(target=web.serve_forever, daemon=True).start()
    domestic_enabled = threading.Event()
    domestic_enabled.set()
    domestic = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        domestic.bind(("127.0.0.2", 53))
    except OSError:
        domestic.close()
        domestic = None
        if os.environ.get("CI") == "true":
            raise
        print("skip - domestic DNS socket fixture requires an available privileged loopback port")
    else:
        domestic.settimeout(.2)

        def serve_domestic():
            while not closed.is_set():
                try:
                    query, address = domestic.recvfrom(4096)
                    if not domestic_enabled.is_set():
                        continue
                    end = 12
                    while query[end]:
                        end += query[end] + 1
                    end += 5
                    kind = struct.unpack("!H", query[end - 4:end - 2])[0]
                    data = socket.inet_aton("127.0.0.1") if kind == 1 else b""
                    reply = query[:2] + struct.pack("!HHHHH", 0x8180, 1, bool(data), 0, 0) + query[12:end]
                    if data:
                        reply += b"\xc0\x0c" + struct.pack("!HHIH", kind, 1, 60, len(data)) + data
                    domestic.sendto(reply, address)
                except OSError:
                    pass

        threading.Thread(target=serve_domestic, daemon=True).start()
    tls_port = listen(socket.AF_INET, True)
    tcp_port = listen(socket.AF_INET, False)
    trap = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    trap.bind(("127.0.0.1", tls_port))
    trap.settimeout(.2)

    def sniff():
        while not closed.is_set():
            try:
                leaks.append(trap.recvfrom(4096))
            except OSError:
                pass

    threading.Thread(target=sniff, daemon=True).start()
    # Keep production transport generation and lifecycle; select fixture binaries
    # without scanning or changing the user's installed core selection.
    (work / "zgz-common.sh").write_text(f'''. '{root}/package/zirgozar/files/zgz-common.sh'
cfg() {{
 case "$1" in
 direct_dns_tls_server_name) echo "$TEST_TLS_NAME" ;;
 direct_dns_protocol) echo "${{TEST_PROTOCOL:-}}" ;;
 route_ir) echo "${{TEST_IR:-0}}" ;;
 ir_dns) [ "${{TEST_IR:-0}}" != 1 ] || echo 127.0.0.2 ;;
 direct_dns) echo 127.0.0.1 ;;
 direct_dns_tls_port) echo "${{TEST_DNS_PORT:-853}}" ;;
 *) printf '%s\\n' "${{2:-}}" ;;
 esac
}}
test_core() {{
 if [ "$TEST_TRUSTED" = 1 ]; then
  ucode -e '
   import {{readfile, writefile}} from "fs";
   let c=json(readfile(ARGV[0]));
   for(let o in c.outbounds)
    if(o.streamSettings?.tlsSettings)
     o.streamSettings.tlsSettings.certificates=[{{certificateFile:ARGV[1],usage:"verify"}}];
   writefile(ARGV[0],sprintf("%J",c));
  ' "$1" "$SSL_CERT_FILE" || return 1
 fi
 if [ "$TEST_KIND" = singbox ]; then
  ucode '{root}/package/zirgozar/files/zgz-sbconfig' mode=test level=none < "$1" > "$1.sb" || return 1
  mv "$1.sb" "$1"
 fi
 echo "$TEST_KIND $TEST_CORE"
}}
''')
    nslookup = work / "bin/nslookup"
    nslookup.write_text('#!/bin/sh\nexec busybox nslookup "$@"\n')
    nslookup.chmod(0o755)

    def lookup(kind, binary, transport, address, port, name="resolver.test", trusted=True, fetch=False):
        env = dict(os.environ, ZGZ_LIB=str(work), ZGZ_RUN=str(work / "run"), ZGZ_ETC=str(work / "etc"),
                   TEST_KIND=kind, TEST_CORE=binary, TEST_TLS_NAME=name, TEST_TRUSTED="1" if trusted else "0",
                   SSL_CERT_FILE=str(cert) if trusted else "/dev/null",
                   PATH=f"{work}/bin:{os.environ['PATH']}")
        arguments = ["--fetch", f"{transport} {address} {port}", "-fsSL", "--cacert", str(cert),
                     "--proto", "=https", "--proto-redir", "=https", "--max-time", "4",
                     f"https://fetch.test:{web.server_port}/redirect"] if fetch else ["bootstrap.example", f"{transport} {address} {port}"]
        result = subprocess.run(["sh", str(root / "package/zirgozar/files/zgz-dns-stream"), *arguments],
                                env=env, capture_output=True, text=True, timeout=16)
        assert not list((work / "run").glob("dns-stream.*/*")), "helper left temporary state"
        return result

    try:
        engines = [("xray", core)]
        if os.environ.get("RIG_SINGBOX"):
            engines.append(("singbox", os.environ["RIG_SINGBOX"]))
        for kind, binary in engines:
            if domestic is not None:
                result = lookup(kind, binary, "udp", "127.0.0.2", 53)
                assert result.returncode == 0 and result.stdout.strip() == "127.0.0.1", (
                    kind, result.stdout, result.stderr)
                result = lookup(kind, binary, "udp", "127.0.0.2", 53, fetch=True)
                assert result.returncode != 0, "UDP lookup transport was accepted for HTTPS fetch"
            result = lookup(kind, binary, "tls", "127.0.0.1", tls_port)
            assert "203.0.113.17" in result.stdout, (kind, result.stdout, result.stderr, errors)
            assert "2001:db8" in result.stdout, (kind, result.stdout)
            before = len(queries)
            for name, trusted in [("wrong.test", True), ("resolver.test", False)]:
                result = lookup(kind, binary, "tls", "127.0.0.1", tls_port, name, trusted)
                assert "203.0.113.17" not in result.stdout, (kind, result.stdout)
            assert len(queries) == before, "invalid certificate accepted a DNS request"
            result = lookup(kind, binary, "tcp", "127.0.0.1", tcp_port)
            assert "203.0.113.17" in result.stdout, (kind, result.stdout, result.stderr, errors)
            try:
                ipv6_port = listen(socket.AF_INET6, True)
            except OSError:
                print("skip - IPv6 sockets unavailable")
            else:
                result = lookup(kind, binary, "tls", "::1", ipv6_port)
                assert "203.0.113.17" in result.stdout, (kind, result.stdout, result.stderr, errors)
            requests.clear()
            result = lookup(kind, binary, "tls", "127.0.0.1", tls_port, fetch=True)
            assert result.returncode == 0 and result.stdout == "subscription fixture", (kind, result.stdout, result.stderr)
            assert requests == ["/redirect", "/final"], requests
            assert any(q[13:13 + q[12]] == b"next" for _, q in queries), "redirect host bypassed selected DNS"
            managed_env = dict(os.environ, ZGZ_LIB=str(work), ZGZ_RUN=str(work / "run"), ZGZ_ETC=str(work / "etc"),
                               TEST_KIND=kind, TEST_CORE=binary, TEST_TLS_NAME="resolver.test",
                               TEST_TRUSTED="1", TEST_PROTOCOL="tls", TEST_DNS_PORT=str(tls_port),
                               SSL_CERT_FILE=str(cert), PATH=f"{work}/bin:{os.environ['PATH']}")
            # This copy supplies only the executable entry point; all resolver
            # functions and engine configuration remain the shipped versions.
            shutil.copyfile(root / "package/zirgozar/files/zgz-dns-stream", work / "zgz-dns-stream")
            (work / "zgz-dns-stream").chmod(0o755)
            result = subprocess.run(["sh", "-c", '. "$ZGZ_LIB/zgz-common.sh"; curl "$@"', "sh",
                                     "-4", "--interface", "if!lo", "--noproxy", "*", "-A", "-6",
                                     "-fsSL", "--cacert", str(cert), "--proto", "=https",
                                     "--proto-redir", "=https", "--max-time", "4",
                                     f"https://fetch.test:{web.server_port}/redirect"],
                                    env=managed_env, capture_output=True, text=True, timeout=16)
            assert result.returncode == 0 and result.stdout == "subscription fixture", (kind, result.stdout, result.stderr)
            assert user_agents[-1] == "-6", "curl option data was reinterpreted as a family flag"
            if domestic is not None:
                managed_env["TEST_IR"] = "1"
                before = len(queries)
                domestic_enabled.set()
                command = ["sh", "-c", '. "$ZGZ_LIB/zgz-common.sh"; curl "$@"', "sh",
                           "-fsSL", "--cacert", str(cert), "--proto", "=https", "--proto-redir", "=https",
                           "--max-time", "4", f"https://fetch.ir:{web.server_port}/redirect"]
                result = subprocess.run(command, env=managed_env, capture_output=True, text=True, timeout=16)
                assert result.returncode == 0 and result.stdout == "subscription fixture", (kind, result.stderr)
                assert len(queries) == before, "Iran hostname was sent to the public resolver"
                domestic_enabled.clear()
                result = subprocess.run(command, env=managed_env, capture_output=True, text=True, timeout=16)
                assert result.returncode != 0 and not result.stdout, "unavailable Iran resolver did not fail closed"
                assert len(queries) == before, "Iran resolver failure switched to a foreign provider"
                domestic_enabled.set()
            print(f"{kind}: DoT IPv4/IPv6, A/AAAA, trust/name failures, TCP, redirects, WAN binding, option data, Iran isolation/outage and cleanup passed")
        assert not leaks, "stream DNS downgraded to UDP"
    finally:
        closed.set()
        web.shutdown()
        web.server_close()
        trap.close()
        if domestic is not None:
            domestic.close()
        for listener in listeners:
            listener.close()
