#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Regression checks for secure transport and server configuration creation."""
from pathlib import Path
import re
import shlex
import ssl
import socket
import socketserver
import select
import os
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
files = root / "package/zirgozar/files"

# Every project-managed curl invocation must ignore ~/.curlrc so ambient
# settings cannot silently disable certificate or hostname verification.
for directory in (files, root / "build"):
    candidates = directory.iterdir() if directory == files else directory.glob("*.sh")
    for path in candidates:
        if not path.is_file():
            continue
        for number, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
            stripped = line.lstrip()
            if stripped.startswith("#") or stripped.startswith("echo ") or "ZGZ_DEPS=" in line or "command -v curl" in line or "(curl $code" in line:
                continue
            # A static dependency inventory names packages, not shell commands.
            if re.fullmatch(r'REQUIRED_PACKAGES="[A-Za-z0-9+_. -]+"', stripped):
                continue
            for match in re.finditer(r"(?<![\w-])curl\s+", line):
                options = line[match.end():].lstrip()
                assert options.startswith("-q ") or options == "-q" or options.startswith("-q\t"), \
                    f"{path.relative_to(root)}:{number}: curl must start with -q"

# The shipped SSTP patch must enforce peer verification and make the old
# certificate-warning switch unable to continue after a verification error.
sstp_patch = (root / "build/patches/sstp-client/300-enforce-tls-verification.patch").read_text()
assert "SSL_CTX_set_min_proto_version" in sstp_patch and "TLS1_2_VERSION" in sstp_patch
assert "SSL_CTX_set_verify" in sstp_patch and "SSL_VERIFY_PEER" in sstp_patch
assert 'sstp_die("Verification of server certificate failed", -2);' in sstp_patch
assert not any(line.startswith("+") and "SSTP_OPT_CERTWARN" in line for line in sstp_patch.splitlines())
for name in ("zgz-cores", "zgz-delta"):
    source = (files / name).read_text()
    calls = re.findall(r"curl -q -fsSL[^\n]*", source)
    assert calls, name
    assert all("--proto '=https' --proto-redir '=https' --tlsv1.2" in line for line in calls), name

common = (files / "zgz-common.sh").read_text()
assert 'https://*) set -- --proto "=https" --proto-redir "=https" --tlsv1.2 "$1"' in common
assert 'https://*) set -- "$@" --proto "=https" --proto-redir "=https" --tlsv1.2' in common

init = (files / "zirgozar-server.init").read_text()
start = init.split("start_service() {", 1)[1]
assert start.index("umask 077") < start.index('> "$SCONF.new"')
with tempfile.TemporaryDirectory() as work:
    # Execute the actual permission directive with a permissive inherited umask.
    directive = re.search(r"^\s*umask 077$", start, re.M).group().strip()
    subprocess.run(["sh", "-c", "umask 022; " + directive + "; : > \"$1/server.json.new\"", "sh", work], check=True)
    assert (Path(work) / "server.json.new").stat().st_mode & 0o777 == 0o600

ui = (root / "package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/server.js").read_text()
assert "'PrivateKey = <client-private-key>'" in ui
assert "'wg_client_private_key'" not in ui
assert "'password'" not in ui
print("HTTPS-only core/delta transfer flags and private server staging checks passed")

# Verify installed defaults and all configured test URL fallback sites.
for name in ("zgz-test", "zgz-openvpn", "zgz-l2tp", "zgz-warp", "zgz-pppvpn",
             "zgz-aether", "zgz-balancing", "zgz-ikev2", "zgz-probe"):
    source = (files / name).read_text()
    defaults = re.findall(r"cfg test_url '([^']+)'", source)
    assert defaults and set(defaults) == {"https://www.gstatic.com/generate_204"}, name
assert "option test_url 'https://www.gstatic.com/generate_204'" in (files / "zirgozar.config").read_text()
nodes = (root / "package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/nodes.js").read_text()
assert "o.default = 'https://www.gstatic.com/generate_204';" in nodes
assert "cfg test_url" not in (files / "zgz-aether-scan").read_text(), "endpoint discovery must not depend on the complete exit-chain URL Test"
scan = (files / "zgz-aether-scan").read_text()
assert "--proxy socks5h://127.0.0.1:24923" in scan
assert "--noproxy ''" in scan
assert '[ "$_code" = 204 ]' in scan
print("HTTPS probe defaults match across UCI, LuCI and runtime paths")

# Run the actual fixed HTTPS option prefix used by the core downloader against
# local TLS and plaintext fixtures. No public network or real credential needed.
flags = shlex.split(re.search(r"curl -q -fsSL --proto '=https' --proto-redir '=https' --tlsv1\.2",
                             (files / "zgz-cores").read_text()).group())
received = []
private_headers = []


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        private_headers.append((self.server.server_port, self.headers.get("Cookie"),
                                self.headers.get("x-device-os")))
        received.append((self.server.server_port, self.headers.get("Authorization")))
        if self.path == "/secure-redirect":
            self.send_response(302)
            self.send_header("Location", f"https://localhost:{secure.server_port}/target")
        elif self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", f"http://127.0.0.1:{plain.server_port}/target")
        else:
            self.send_response(204)
        self.end_headers()

    def log_message(self, *_args):
        pass


class LoopbackProxy(socketserver.StreamRequestHandler):
    """Minimal SOCKS5 relay limited to the local TLS fixture."""
    rbufsize = 0

    def handle(self):
        def read(n):
            return self.request.recv(n, socket.MSG_WAITALL)

        version, count = read(2)
        assert version == 5 and 0 in read(count)
        self.request.sendall(bytes([5, 0]))
        version, command, _, kind = read(4)
        assert (version, command) == (5, 1)
        if kind == 3:
            assert read(read(1)[0]) in (b"localhost", b"127.0.0.1")
        else:
            assert kind == 1 and read(4) == socket.inet_aton("127.0.0.1")
        assert int.from_bytes(read(2), "big") == secure.server_port
        with socket.create_connection(secure.server_address, timeout=3) as upstream:
            self.request.sendall(bytes([5, 0, 0, 1]) + bytes(6))
            peers = {self.request: upstream, upstream: self.request}
            try:
                while ready := select.select(list(peers), [], [], 4)[0]:
                    for source in ready:
                        data = source.recv(16384)
                        if not data:
                            return
                        peers[source].sendall(data)
            except ConnectionError:
                return


with tempfile.TemporaryDirectory() as work:
    directory = Path(work)
    cert, key = directory / "cert.pem", directory / "key.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                    "-days", "1", "-subj", "/CN=localhost", "-addext",
                    "subjectAltName=DNS:localhost", "-keyout", str(key),
                    "-out", str(cert)], check=True, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    (directory / ".curlrc").write_text("insecure\n")
    env = dict(os.environ, HOME=work, CURL_HOME=work, XDG_CONFIG_HOME=work)
    with socketserver.ThreadingTCPServer(("127.0.0.1", 0), LoopbackProxy) as proxy, \
            ThreadingHTTPServer(("127.0.0.1", 0), Handler) as plain, \
            ThreadingHTTPServer(("127.0.0.1", 0), Handler) as secure:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.maximum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(cert, key)
        secure.socket = context.wrap_socket(secure.socket, server_side=True)
        for server in (plain, secure, proxy):
            threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            def fetch(host, path, *extra):
                return subprocess.run(flags + ["--noproxy", "*", "--connect-timeout", "3",
                                              "--max-time", "5", "--resolve",
                                              f"localhost:{secure.server_port}:127.0.0.1",
                                              "-H", "Authorization: Bearer synthetic-fixture",
                                              *extra, f"https://{host}:{secure.server_port}{path}"],
                                      env=env, capture_output=True, check=False).returncode

            assert fetch("localhost", "/") == 60 and not received
            assert fetch("127.0.0.1", "/", "--cacert", str(cert)) == 60 and not received
            assert fetch("localhost", "/", "--cacert", str(cert)) == 0
            assert received == [(secure.server_port, "Bearer synthetic-fixture")]
            assert fetch("localhost", "/redirect", "--cacert", str(cert)) != 0
            assert received == [(secure.server_port, "Bearer synthetic-fixture")] * 2
            # Run the production shell functions with synthetic credentials.
            source = (files / "zgz-nodes").read_text()
            functions = source[source.index("sub_private() {"):source.index("# What is left of the allowance")]
            script = functions + """
cfg() { echo "$PROXY_PORT"; }
resolve_direct() { echo 127.0.0.1; }
url="$1"
sub_curl "$2" "$3" 2 4 0 "$4"
"""
            def subscription(target, mode="plain", original=None, trusted=True, **settings):
                options = dict(env, PROXY_PORT=str(proxy.server_address[1]), SUB_HDR=str(directory / "headers"), SUB_COOKIE="sid=fixture",
                               SUB_UA_DEFAULT="v2rayN/9.99", SUB_UA="curl", SUB_HWID="1")
                if trusted:
                    options["CURL_CA_BUNDLE"] = str(cert)
                options.update(settings)
                return subprocess.run(["sh", "-c", script, "sh", original or target, target,
                                       str(directory / "body"), mode], env=options).returncode

            base = f"https://localhost:{secure.server_port}"
            plain_url = f"http://127.0.0.1:{plain.server_port}/"
            private_headers.clear()
            for mode in ("plain", "direct", "proxy"):
                assert subscription(base, mode, trusted=False) == 60
                assert subscription(base.replace("localhost", "127.0.0.1"), mode) == 60
                assert subscription(plain_url, mode) != 0
                assert subscription(base + "/mirror", mode, original=base) != 0
                assert not private_headers
                assert subscription(base, mode) == 0
                for path in ("/redirect", "/secure-redirect"):
                    assert subscription(base + path, mode) == 47
                assert private_headers == [(secure.server_port, "sid=fixture", "OpenWrt")] * 3
                private_headers.clear()
            assert subscription(plain_url, SUB_COOKIE="") != 0
            assert subscription(plain_url, SUB_HWID="0") != 0
            assert subscription(plain_url, SUB_HWID="0", SUB_COOKIE="", SUB_UA="private") != 0
            assert not private_headers
            assert subscription(plain_url, SUB_COOKIE="", SUB_HWID="0") == 0
            assert private_headers == [(plain.server_port, None, None)]
            print("Subscription cookies and device headers restricted to the verified original URL")
        finally:
            proxy.shutdown()
            secure.shutdown()
            plain.shutdown()
print("Live TLS: untrusted certificate, hostname mismatch and HTTP downgrade rejected; trusted TLS 1.2 accepted")

# Exercise subscription protocol selection for every route without a network.
source = (files / "zgz-nodes").read_text()
function = re.search(r"^sub_curl\(\) \(\n.*?^\)", source, re.M | re.S).group()
with tempfile.TemporaryDirectory() as work:
    directory = Path(work)
    script = directory / "subscription-policy.sh"
    script.write_text("""cfg() { case "$1" in node_socks_port) echo 1070 ;; *) printf '%s\\n' "${2:-}" ;; esac; }
resolve_direct() { echo 192.0.2.1; }
curl() { printf '%s\\n' "$@" > "$TEST_ARGS"; }
SUB_UA=''; SUB_HWID=0; SUB_COOKIE=''; SUB_HDR=/dev/null
""" + function + '\nsub_curl "$1" /dev/null 1 1 0 "$2"\n')
    for route in ("proxy", "direct", "plain"):
        for scheme in ("https", "http", "ftp"):
            args = directory / "args"
            args.unlink(missing_ok=True)
            result = subprocess.run(["sh", str(script), f"{scheme}://subscription.example/list", route],
                                    env=dict(os.environ, TEST_ARGS=str(args)), capture_output=True)
            if scheme == "ftp":
                assert result.returncode != 0 and not args.exists()
                continue
            assert result.returncode == 0, (route, scheme, result.stderr)
            values = args.read_text().splitlines()
            redirects = [values[i + 1] for i, v in enumerate(values) if v == "--proto-redir"]
            assert redirects[-1] == ("=https" if scheme == "https" else "=http,https")
print("Subscription routes reject FTP and preserve HTTPS-only redirects; explicit HTTP remains available")
