#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Controlled WireGuard interruption test against an isolated OpenWrt guest.

Requires a local sing-box, an installed guest sing-box, and an existing trusted
SSH connection. No installed VPN profile is used. --reboot explicitly reboots
the guest; use a disposable lab and keep its console available.
"""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ipaddress
import json
from pathlib import Path
import re
import shlex
import socket
import subprocess
import tempfile
import threading
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--router", required=True, help="SSH user@address")
    parser.add_argument("--port", type=int, default=22)
    parser.add_argument("--key", type=Path)
    parser.add_argument("--known-hosts", type=Path)
    parser.add_argument("--core", type=Path, required=True)
    parser.add_argument("--guest-core", default="/usr/libexec/zirgozar/sing-box")
    parser.add_argument("--server-address", required=True, type=ipaddress.ip_address,
                        help="controller UDP address reachable from the guest")
    parser.add_argument("--target-address", required=True, type=ipaddress.ip_address,
                        help="local controller address on which to bind the HTTP fixture")
    parser.add_argument("--reboot", action="store_true")
    args = parser.parse_args()
    if args.target_address.version != 4:
        parser.error("this fixture requires an IPv4 controller bind address")
    ssh = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-p", str(args.port)]
    if args.key:
        ssh += ["-i", str(args.key)]
    if args.known_hosts:
        ssh += ["-o", f"UserKnownHostsFile={args.known_hosts}"]
    ssh.append(args.router)

    def remote(command, *, timeout=15):
        result = subprocess.run(ssh + [command], capture_output=True, text=True, timeout=timeout)
        if result.returncode:
            raise RuntimeError(result.stderr[-1000:])
        return result.stdout.strip()

    remote(f"test -x {shlex.quote(args.guest_core)}")
    pairs = [dict(line.split(": ", 1) for line in subprocess.check_output(
        [str(args.core), "generate", "wg-keypair"], text=True).splitlines()) for _ in range(2)]
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        probe.bind((str(args.server_address), 0))
        udp = probe.getsockname()[1]

    class Fixture(BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"controlled-wireguard-fixture")

        def log_message(self, *_args):
            pass

    with tempfile.TemporaryDirectory(prefix="zgz-network-crypto-") as temporary, \
            ThreadingHTTPServer((str(args.target_address), 0), Fixture) as web:
        work = Path(temporary)
        threading.Thread(target=web.serve_forever, daemon=True).start()
        server = {
            "log": {"level": "warn"},
            "endpoints": [{"type": "wireguard", "tag": "server", "address": ["10.7.0.1/24"],
                           "private_key": pairs[0]["PrivateKey"], "listen_port": udp,
                           "peers": [{"public_key": pairs[1]["PublicKey"], "allowed_ips": ["10.7.0.2/32"]}]}],
            "outbounds": [{"type": "direct", "tag": "direct"}], "route": {"final": "direct"},
        }
        client = {
            "log": {"level": "warn"},
            "inbounds": [{"type": "socks", "tag": "fixture", "listen": "127.0.0.1", "listen_port": 24961}],
            "endpoints": [{"type": "wireguard", "tag": "client", "address": ["10.7.0.2/32"],
                           "private_key": pairs[1]["PrivateKey"], "peers": [{
                               "address": str(args.server_address), "port": udp,
                               "public_key": pairs[0]["PublicKey"], "allowed_ips": ["0.0.0.0/0"]}]}],
            "route": {"final": "client"},
        }
        path = work / "server.json"
        path.write_text(json.dumps(server))
        path.chmod(0o600)
        process, guest_pid, guest_dir = None, None, None
        log = (work / "server.log").open("w")

        def start_server():
            return subprocess.Popen([str(args.core), "run", "-c", str(path)], stdout=log, stderr=log)

        def stop_client():
            if guest_pid:
                # Check ownership before terminating a PID supplied by a guest.
                remote(f"grep -Fq {shlex.quote(guest_dir)} /proc/{guest_pid}/cmdline && kill {guest_pid} || true")

        def start_client():
            nonlocal guest_pid, guest_dir
            guest_dir = remote("mktemp -d /tmp/zgz-wg-network.XXXXXX")
            if not re.fullmatch(r"/tmp/zgz-wg-network\.[A-Za-z0-9]+", guest_dir):
                raise RuntimeError("invalid guest temporary directory")
            guest_path = guest_dir + "/client.json"
            subprocess.run(ssh + [f"umask 077; cat > {guest_path}"], input=json.dumps(client),
                           text=True, check=True, capture_output=True, timeout=10)
            guest_pid = remote(f"{shlex.quote(args.guest_core)} run -c {guest_path} "
                               f"> {guest_dir}/core.log 2>&1 < /dev/null & echo $!")
            if not guest_pid.isdecimal():
                raise RuntimeError("invalid guest PID")
            time.sleep(1)

        def request():
            return subprocess.run(ssh + [
                "curl -q --noproxy '' --proxy socks5h://127.0.0.1:24961 "
                f"--connect-timeout 2 --max-time 4 -fsS http://{args.target_address}:{web.server_port}/"],
                capture_output=True, text=True, timeout=10)

        def accepted():
            result = request()
            return result.returncode == 0 and result.stdout == "controlled-wireguard-fixture"

        try:
            process = start_server()
            start_client()
            assert process.poll() is None and accepted(), "encrypted tunnel did not carry the fixture"
            process.terminate()
            process.wait(timeout=5)
            process = None
            result = request()
            assert result.returncode != 0 and not result.stdout, "request bypassed the stopped tunnel"
            remote("true")
            luci = remote("curl -q --noproxy '*' -s -o /dev/null -w '%{http_code}' "
                          "--max-time 4 http://127.0.0.1/cgi-bin/luci")
            assert luci in ("200", "301", "302", "401", "403"), "LuCI service became unreachable"
            process = start_server()
            stop_client()
            remote(f"rm -f {guest_dir}/client.json {guest_dir}/core.log; rmdir {guest_dir}")
            start_client()
            assert accepted(), "client/server restart did not recover the encrypted tunnel"
            result = {"encrypted_request": True, "stopped_tunnel_request": False,
                      "ssh_while_stopped": True, "luci_http_status": int(luci),
                      "client_server_restart": True, "guest_reboot": "not requested"}
            if args.reboot:
                before = remote("cat /proc/sys/kernel/random/boot_id")
                subprocess.run(ssh + ["reboot"], capture_output=True, timeout=10)
                ready = False
                for _ in range(60):
                    time.sleep(2)
                    try:
                        if remote("cat /proc/sys/kernel/random/boot_id") != before:
                            ready = True
                            break
                    except (RuntimeError, subprocess.TimeoutExpired):
                        continue
                assert ready, "guest management did not return after reboot; use the lab console"
                guest_pid = None
                start_client()
                recovered = False
                for _ in range(5):
                    if accepted():
                        recovered = True
                        break
                    time.sleep(1)
                assert recovered, "encrypted path did not return after reboot"
                after_luci = remote("curl -q --noproxy '*' -s -o /dev/null -w '%{http_code}' "
                                    "--max-time 4 http://127.0.0.1/cgi-bin/luci")
                assert after_luci in ("200", "301", "302", "401", "403"), "LuCI did not return after reboot"
                result["luci_after_reboot"] = int(after_luci)
                result["guest_reboot"] = True
            print(json.dumps(result, indent=2))
        finally:
            if guest_pid:
                try:
                    stop_client()
                    remote(f"rm -f {guest_dir}/client.json {guest_dir}/core.log; rmdir {guest_dir}")
                except (RuntimeError, subprocess.TimeoutExpired):
                    pass
            if process:
                process.terminate()
                process.wait(timeout=5)
            log.close()
            web.shutdown()


if __name__ == "__main__":
    main()
