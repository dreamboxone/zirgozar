#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Verify local management access and transparent interception."""

import os
import socket
import socketserver
import subprocess
import sys
import threading
import time


def run(*args):
    return subprocess.check_output(
        args, stderr=subprocess.STDOUT,
        text=True, timeout=6
    )


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        port = self.server.server_address[1]
        labels = {
            53: "SYSTEM_DNS",
            1054: "ISOLATED_DNS",
            1082: "PROXY",
            1085: "PROXY",
        }
        self.request.sendall(
            (labels.get(port, "MANAGEMENT") + "\n").encode()
        )


class Server(socketserver.TCPServer):
    allow_reuse_address = True

    def server_bind(self):
        if self.address_family == socket.AF_INET6:
            self.socket.setsockopt(
                socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1
            )
        if self.server_address[1] == 1082:
            if self.address_family == socket.AF_INET6:
                self.socket.setsockopt(socket.IPPROTO_IPV6, 75, 1)
            else:
                self.socket.setsockopt(socket.SOL_IP, 19, 1)
        super().server_bind()


class IPv6Server(Server):
    address_family = socket.AF_INET6


PROBE = """
import socket
import sys

with socket.create_connection(
    (sys.argv[1], int(sys.argv[2])), timeout=2
) as client:
    client.settimeout(2)
    print(client.recv(128).decode().strip())
"""


def exercise(main_rules, local_rules):
    run("ip", "link", "set", "lo", "up")
    peer = subprocess.Popen(["unshare", "--net", "sleep", "60"])
    servers = []

    try:
        for _ in range(50):
            if peer.poll() is not None:
                raise RuntimeError("Client namespace failed")
            if os.readlink(f"/proc/{peer.pid}/ns/net") != os.readlink(
                "/proc/self/ns/net"
            ):
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("Client namespace not ready")

        client = ("nsenter", "-t", str(peer.pid), "-n")

        run("ip", "link", "add", "lan-test", "type", "veth",
            "peer", "name", "client-test")
        run("ip", "link", "set", "client-test", "netns",
            str(peer.pid))
        run("ip", "link", "set", "lan-test", "up")
        run(*client, "ip", "link", "set", "lo", "up")
        run(*client, "ip", "link", "set", "client-test", "up")

        for addr in ("192.168.55.1/24", "192.0.2.1/24"):
            run("ip", "addr", "add", addr, "dev", "lan-test")
        for addr in ("192.168.55.2/24", "192.0.2.2/24"):
            run(*client, "ip", "addr", "add", addr,
                "dev", "client-test")

        for addr in ("fd55::1/64", "2001:db8:55::1/64"):
            run("ip", "-6", "addr", "add", addr,
                "dev", "lan-test", "nodad")
        for addr in ("fd55::2/64", "2001:db8:55::2/64"):
            run(*client, "ip", "-6", "addr", "add", addr,
                "dev", "client-test", "nodad")

        run(*client, "ip", "route", "add", "default",
            "via", "192.168.55.1")
        run(*client, "ip", "-6", "route", "add", "default",
            "via", "2001:db8:55::1", "dev", "client-test")

        run("ip", "link", "add", "external-test", "type", "dummy")
        run("ip", "link", "set", "external-test", "up")
        run("ip", "addr", "add", "198.51.100.1/24",
            "dev", "external-test")
        run("ip", "-6", "addr", "add", "2001:db8:99::1/64",
            "dev", "external-test", "nodad")

        for interface in ("all", "default", "lan-test"):
            run("sysctl", "-qw",
                f"net.ipv4.conf.{interface}.rp_filter=0")

        run("ip", "rule", "add", "fwmark", "0x162",
            "lookup", "100", "priority", "100")
        run("ip", "route", "add", "local", "0.0.0.0/0",
            "dev", "lo", "table", "100")
        run("ip", "-6", "rule", "add", "fwmark", "0x162",
            "lookup", "100", "priority", "100")
        run("ip", "-6", "route", "add", "local", "::/0",
            "dev", "lo", "table", "100")

        for cls, addr in ((Server, "0.0.0.0"), (IPv6Server, "::")):
            for port in (22, 53, 80, 443, 1054, 1082, 1085):
                server = cls((addr, port), Handler)
                servers.append(server)
                threading.Thread(
                    target=server.serve_forever, daemon=True
                ).start()

        run("nft", "-f", main_rules)
        run("nft", "-f", local_rules)

        def probe(address, port, expected):
            actual = run(
                *client, sys.executable, "-c", PROBE,
                address, str(port)
            ).strip()
            message = (
                f"{address}:{port} "
                f"expected={expected} actual={actual}"
            )
            print(message, flush=True)
            if actual != expected:
                raise AssertionError(message)

        for address in (
            "192.168.55.1", "192.0.2.1",
            "fd55::1", "2001:db8:55::1"
        ):
            for port in (22, 80, 443):
                probe(address, port, "MANAGEMENT")

        probe("198.51.100.2", 80, "PROXY")
        probe("2001:db8:99::2", 80, "PROXY")
        probe("192.0.2.1", 53, "ISOLATED_DNS")
        probe("2001:db8:55::1", 53, "ISOLATED_DNS")

    finally:
        peer.terminate()
        peer.wait(timeout=5)
        for server in servers:
            server.server_close()


def main():
    if len(sys.argv) == 3:
        result = subprocess.run(
            ["unshare", "--net", sys.executable,
             __file__, *sys.argv[1:], "--inside"],
            capture_output=True, text=True, timeout=45
        )
        print(result.stdout, end="")
        print(result.stderr, end="", file=sys.stderr)

        if (
            result.returncode
            and "Operation not permitted" in result.stderr
            and os.environ.get("CI") != "true"
        ):
            return 77
        return result.returncode

    exercise(sys.argv[1], sys.argv[2])
    return 0


if __name__ == "__main__":
    sys.exit(main())
