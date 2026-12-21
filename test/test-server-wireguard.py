#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise the WireGuard server configuration through its shipped entry point."""
from base64 import b64encode
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import socket
import subprocess
import shutil
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "package/zirgozar/files/zgz-server"
CORE = os.environ.get("RIG_SINGBOX")

if not shutil.which("ucode"):
    print("skip - server configuration test requires ucode")
    raise SystemExit(0)


def key(byte):
    return b64encode(bytes([byte]) * 32).decode()


def generated_pair():
    output = subprocess.check_output([CORE, "generate", "wg-keypair"], text=True)
    return dict(line.split(": ", 1) for line in output.splitlines())


def available_port(kind):
    with socket.socket(socket.AF_INET, kind) as listener:
        listener.bind(("127.0.0.1", 0))
        return listener.getsockname()[1]


@contextmanager
def running_core(config, path):
    path.write_text(json.dumps(config))
    with path.with_suffix(".log").open("w+") as log:
        child = subprocess.Popen([CORE, "run", "-c", str(path)], stdout=log, stderr=log)
        try:
            time.sleep(0.35)
            if child.poll() is not None:
                log.seek(0)
                raise RuntimeError(log.read())
            yield
        finally:
            child.terminate()
            child.wait(timeout=10)


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"wireguard-only"
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def live_test(run, config, server, clients, directory):
    target = os.environ.get("RIG_WIREGUARD_TARGET", "127.0.0.1")
    udp = available_port(socket.SOCK_DGRAM)
    socks = available_port(socket.SOCK_STREAM)
    client_config = {
        "inbounds": [{"type": "socks", "tag": "test-in", "listen": "127.0.0.1", "listen_port": socks}],
        "endpoints": [{"type": "wireguard", "tag": "wireguard-client", "address": ["10.7.0.2/32"],
                       "private_key": clients[0][0]["PrivateKey"], "peers": [{
                           "address": "127.0.0.1", "port": udp, "public_key": server["PublicKey"],
                           "allowed_ips": ["0.0.0.0/0"],
                       }]}],
        "route": {"final": "wireguard-client"},
    }
    with ThreadingHTTPServer((target, 0), Fixture) as site:
        worker = threading.Thread(target=site.serve_forever)
        worker.start()
        try:
            def server_config(allow_lan):
                result = run(config | {"global.port": str(udp), "global.accept_lan": allow_lan,
                                       "global.outbound": "direct",
                                       "global.loglevel": "debug"}, "config")
                assert result.returncode == 0, result.stderr
                return json.loads(result.stdout)

            def request(private_key, address):
                client_config["endpoints"][0].update(private_key=private_key, address=[address])
                with running_core(client_config, directory / "live-client.json"):
                    return subprocess.run(
                        ["curl", "-fsS", "--max-time", "3", "--noproxy", "",
                         "--proxy", f"socks5h://127.0.0.1:{socks}",
                         f"http://{target}:{site.server_port}/"],
                        capture_output=True, check=False,
                    )

            with running_core(server_config("1"), directory / "live-server.json"):
                for pair, address in clients:
                    accepted = request(pair["PrivateKey"], address)
                    assert accepted.returncode == 0 and accepted.stdout == b"wireguard-only", accepted.stderr
                assert request(generated_pair()["PrivateKey"], clients[0][1]).returncode != 0
            with running_core(server_config("0"), directory / "live-server.json"):
                assert request(clients[0][0]["PrivateKey"], clients[0][1]).returncode != 0
            # A public-looking fixture destination only the local SOCKS relay
            # knows how to reach. Do not send test traffic onto the WAN.
            relay_port = available_port(socket.SOCK_STREAM)
            fixture_ip = "198.51.100.10"
            relay = {
                "inbounds": [{"type": "socks", "tag": "relay", "listen": "127.0.0.1",
                              "listen_port": relay_port}],
                "outbounds": [{"type": "direct", "tag": "direct"}],
                "route": {"rules": [{"ip_cidr": [fixture_ip + "/32"], "action": "route",
                                     "override_address": target, "outbound": "direct"},
                                    {"action": "reject"}], "final": "direct"},
            }
            selected = run(config | {"global.port": str(udp), "global.accept_lan": "0",
                                     "global.outbound": "tunnel"}, "config",
                           dns_config={"node_socks_port": str(relay_port)})
            assert selected.returncode == 0, selected.stderr
            selected_config = json.loads(selected.stdout)

            def tunnel_request():
                client_config["endpoints"][0].update(
                    private_key=clients[0][0]["PrivateKey"], address=[clients[0][1]])
                with running_core(client_config, directory / "live-client.json"):
                    return subprocess.run(
                        ["curl", "-fsS", "--max-time", "3", "--noproxy", "",
                         "--proxy", f"socks5h://127.0.0.1:{socks}",
                         f"http://{fixture_ip}:{site.server_port}/"],
                        capture_output=True, check=False,
                    )

            with running_core(selected_config, directory / "live-server.json"):
                with running_core(relay, directory / "live-relay.json"):
                    accepted = tunnel_request()
                    assert accepted.returncode == 0 and accepted.stdout == b"wireguard-only", accepted.stderr
                assert tunnel_request().returncode != 0
            print("WireGuard tunnel mode reaches the SOCKS relay and fails when it stops")
        finally:
            site.shutdown()
            worker.join()
    print("WireGuard tunnel accepts the named and both anonymous peers, rejects an unknown key and blocks private destinations by default")


with tempfile.TemporaryDirectory() as work:
    directory = Path(work)
    uci = directory / "uci"
    uci.write_text("""#!/usr/bin/env python3
import json, os, sys
path = os.environ["WG_FIXTURE"]
args = sys.argv[1:]
config_dir = None

while args and args[0].startswith("-"):
    option = args.pop(0)
    if option in ("-c", "-C", "-t", "-p", "-P"):
        value = args.pop(0)
        if option == "-c":
            config_dir = value
    elif option != "-q":
        sys.exit(1)

action, search = args

if config_dir is not None:
    path = os.path.join(config_dir, "zirgozar_server")

with open(path) as fixture:
    config = json.load(fixture)

if action == "changes":
    print(os.environ.get("WG_UCI_PENDING", ""), end="")
    sys.exit(0)

if os.environ.get("WG_UCI_FAIL") == action:
    sys.exit(1)
exact = config.get(search)
if action == "get":
    if exact is None:
        sys.exit(1)
    print(exact)
elif action == "show":
    for name, value in config.items():
        if name == search or name.startswith(search + "."):
            print(f"{name}={value if name.count('.') == 1 else repr(value)}")
elif action == "delete":
    config = {name: value for name, value in config.items()
              if name != search and not name.startswith(search + ".")}
    with open(path, "w") as fixture:
        json.dump(config, fixture)
elif action == "set":
    name, value = search.split("=", 1)
    config[name] = value
    with open(path, "w") as fixture:
        json.dump(config, fixture)
""")
    uci.chmod(0o755)
    data = directory / "zirgozar_server"
    env = dict(os.environ, PATH=f"{directory}:{os.environ['PATH']}", WG_FIXTURE=str(data),
               ZGZ_LIB=str(SCRIPT.parent), ZGZ_ETC=str(directory), ZGZ_RUN=str(directory))

    env["ZGZ_UCI_DIR"] = str(directory)

    def run(config, *args, dns_config=None):
        fixture = {f"zirgozar_server.{k}": v for k, v in config.items()}
        fixture.update({f"zirgozar.config.{k}": v for k, v in (dns_config or {}).items()})
        data.write_text(json.dumps(fixture))
        return subprocess.run(["sh", str(SCRIPT), *args], env=env, text=True, capture_output=True, check=False)

    server = generated_pair() if CORE else {"PrivateKey": key(7), "PublicKey": key(8)}
    client = generated_pair() if CORE else {"PublicKey": key(9)}
    global_options = {
        "global": "global", "global.schema": "wireguard", "global.enable": "1",
        "global.port": "51939", "global.address": "10.7.0.1/24",
        "global.private_key": server["PrivateKey"], "global.public_key": server["PublicKey"],
    }
    peer = {"client": "peer", "client.address": "10.7.0.2", "client.public_key": client["PublicKey"]}
    legacy = {"old": "user", "old.protocol": "http", "old.password": "obsolete-password"}
    config = global_options | peer
    result = run(config, "config")
    assert result.returncode == 0, result.stderr
    wireguard = json.loads(result.stdout)
    endpoint, = wireguard["endpoints"]
    assert endpoint["type"] == "wireguard" and endpoint["listen_port"] == 51939
    assert endpoint["peers"] == [{"public_key": client["PublicKey"], "allowed_ips": ["10.7.0.2/32"]}]
    mixed = config.copy()
    live_clients = [(client, "10.7.0.2/32")]
    for index in range(2):
        section = f"@peer[{index + 1}]"
        address = f"10.7.0.{index + 3}"
        pair = generated_pair() if CORE else {"PublicKey": key(index + 10)}
        mixed.update({section: "peer", f"{section}.address": address,
                      f"{section}.public_key": pair["PublicKey"]})
        live_clients.append((pair, address + "/32"))
    result = run(mixed, "config")
    assert result.returncode == 0, result.stderr
    assert json.loads(result.stdout)["endpoints"][0]["peers"] == [
        {"public_key": pair["PublicKey"], "allowed_ips": [address]} for pair, address in live_clients
    ]
    assert run(mixed, "check-backup", work).returncode == 0
    assert run(mixed | {"@peer[1].address": "10.7.0.2"}, "config").returncode != 0
    assert wireguard["route"]["rules"][-1]["action"] == "reject"
    assert wireguard["route"]["final"] == "tunnel"
    tunnel = next(o for o in wireguard["outbounds"] if o["tag"] == "tunnel")
    assert tunnel == {"type": "socks", "tag": "tunnel", "server": "127.0.0.1",
                      "server_port": 1070, "version": "5", "routing_mark": 255}
    assert wireguard["dns"]["final"] == "dns-tunnel"
    dns, = wireguard["dns"]["servers"]
    assert dns["type"] == "https" and dns["detour"] == "tunnel"
    assert dns["tls"]["server_name"] == "cloudflare-dns.com" and dns["tls"]["insecure"] is False
    assert wireguard["route"]["rules"][0]["action"] == "hijack-dns"
    assert json.loads(run(mixed, "config").stdout)["route"]["final"] == "tunnel"
    explicit = run(config | {"global.outbound": "tunnel"}, "config",
                   dns_config={"node_socks_port": "12070"})
    assert explicit.returncode == 0, explicit.stderr
    assert json.loads(explicit.stdout)["outbounds"][-1]["server_port"] == 12070
    lan = json.loads(run(config | {"global.accept_lan": "1"}, "config").stdout)
    assert lan["route"]["rules"][-1]["outbound"] == "direct" and lan["route"]["final"] == "tunnel"
    direct = run(config | {"global.outbound": "direct"}, "config", dns_config={"node_socks_port": "0"})
    assert direct.returncode == 0, direct.stderr
    direct_json = json.loads(direct.stdout)
    assert direct_json["route"]["final"] == "direct"
    assert all(o["type"] == "direct" for o in direct_json["outbounds"])
    for mode in ("tunnel", "direct"):
        assert run(config | {"global.outbound": mode}, "check-backup", work).returncode == 0
    assert run(config | {"global.outbound": "invalid"}, "config").returncode != 0
    assert run(config | {"global.outbound": "invalid"}, "check-backup", work).returncode != 0
    for invalid_port in ("0", "65536", "abc", "01070"):
        bad = run(config, "config", dns_config={"node_socks_port": invalid_port})
        assert bad.returncode != 0 and not bad.stdout
    if CORE:
        tunnel_path = directory / "tunnel-server.json"
        tunnel_path.write_text(result.stdout)
        checked = subprocess.run([CORE, "check", "-c", str(tunnel_path)], capture_output=True, text=True)
        assert checked.returncode == 0, checked.stderr
    assert run(config, "ports").stdout.strip() == "51939"
    secure = run(config | {"global.outbound": "direct"}, "config", dns_config={"direct_dns_protocol":"doh", "direct_dns":"1.1.1.1",
                                              "route_ir":"1", "ir_dns":"192.0.2.53"})
    assert secure.returncode == 0, secure.stderr
    secure_config = json.loads(secure.stdout)
    servers = secure_config['dns']['servers']
    assert not any(server['type'] == 'local' for server in servers)
    public = next(server for server in servers if server['tag'] == 'dns-direct')
    assert public['type'] == 'https' and public['server'] == '1.1.1.1'
    assert public['tls']['server_name'] == 'cloudflare-dns.com' and public['tls']['insecure'] is False
    assert public['routing_mark'] == 255
    domestic = next(server for server in servers if server['tag'] == 'dns-iran')
    assert domestic['server'] == '192.0.2.53' and domestic['type'] == 'udp'
    if CORE:
        secure_path = directory / 'secure-server.json'
        secure_path.write_text(secure.stdout)
        checked = subprocess.run([CORE, 'check', '-c', str(secure_path)], capture_output=True, text=True)
        assert checked.returncode == 0, checked.stderr
    print('Inbound server inherits encrypted DNS and keeps the explicit domestic scope')


    # Explicit file mode separates the router key from ordinary UCI settings.
    file_config = {k: v for k, v in config.items() if k != "global.private_key"}
    file_config["global.key_source"] = "file"
    secrets = directory / "secrets"
    secrets.mkdir(mode=0o700)
    secrets.chmod(0o700)
    keyfile = secrets / "server-wireguard.key"

    def write_key(value):
        keyfile.write_text(value + "\n")
        keyfile.chmod(0o600)

    # A missing selected file must not fall back to an old inline secret.
    assert run(file_config | {"global.private_key": server["PrivateKey"]}, "config").returncode != 0
    write_key(server["PrivateKey"])
    result = run(file_config, "config")
    assert result.returncode == 0, result.stderr
    assert json.loads(result.stdout)["endpoints"][0]["private_key"] == server["PrivateKey"]
    assert run(file_config, "check-backup", work).returncode == 0
    assert server["PrivateKey"] not in data.read_text()

    rotated = generated_pair() if CORE else {"PrivateKey": key(21), "PublicKey": key(22)}
    write_key(rotated["PrivateKey"])
    result = run(file_config | {"global.public_key": rotated["PublicKey"]}, "config")
    assert result.returncode == 0, result.stderr
    assert json.loads(result.stdout)["endpoints"][0]["private_key"] == rotated["PrivateKey"]
    keyfile.chmod(0o644)
    assert run(file_config, "config").returncode != 0
    keyfile.chmod(0o600)
    secrets.chmod(0o755)
    assert run(file_config, "config").returncode != 0
    secrets.chmod(0o700)
    write_key("invalid")
    assert run(file_config, "config").returncode != 0
    write_key(server["PrivateKey"])
    target = directory / "unrelated-key"
    keyfile.rename(target)
    keyfile.symlink_to(target)
    assert run(file_config, "config").returncode != 0
    keyfile.unlink()
    os.link(target, keyfile)
    assert run(file_config, "config").returncode != 0
    keyfile.unlink()
    assert target.read_text().strip() == server["PrivateKey"]
    target.unlink()
    secrets.rmdir()
    assert run(config | {"global.key_source": "unknown"}, "config").returncode != 0
    print("Separate WireGuard key file, replacement and fail-closed validation passed")
    assert run(config, "check-backup", work).returncode == 0
    assert run(config | legacy, "check-backup", work).returncode != 0
    assert run(config | {"client.password": "obsolete-password"}, "check-backup", work).returncode != 0
    assert run(global_options | legacy, "config").returncode != 0
    assert "obsolete-password" not in run(config | legacy, "config").stdout
    result = run({"global": "global", "global.enable": "1"} | legacy, "remove-legacy")
    assert result.returncode == 0, result.stderr
    archive = directory / "legacy-server-backup"
    assert not archive.exists()

    print("No legacy password backup created")

    migrated = json.loads(data.read_text())
    assert migrated == {"zirgozar_server.global": "global", "zirgozar_server.global.enable": "0",
                        "zirgozar_server.global.schema": "wireguard"}
    assert run(config, "remove-legacy").returncode == 0
    assert json.loads(data.read_text()) == {f"zirgozar_server.{k}": v for k, v in config.items()}
    for changes in ({"client.address": "10.7.1.2"}, {"client.address": "10.7.0.1"},
                    {"client.address": "10.7.0.255"}, {"client.public_key": key(0)},
                    {"client.public_key": server["PublicKey"]}, {"global.port": "65536"},
                    {"global.port": "051820"}, {"global.address": "8.8.8.1/24"},
                    {"client.enable": "0"}, {"global.enable": "0"},
                    {"other": "peer", "other.address": "10.7.0.2", "other.public_key": key(12)},
                    {"other": "peer", "other.address": "10.7.0.3", "other.public_key": client["PublicKey"]}):
        rejected = run(config | changes, "config")
        assert rejected.returncode != 0 and not rejected.stdout, changes


    # Legacy WireGuard migration regression.
    old_wg = {
        "oldwg": "user",
        "oldwg.protocol": "wireguard",
        "oldwg.port": "51939",
        "oldwg.wg_address": "10.7.0.1/24",
        "oldwg.wg_private_key": server["PrivateKey"],
        "oldwg.wg_public_key": server["PublicKey"],
        "oldwg.wg_client_public_key": client["PublicKey"],
        "oldwg.wg_client_private_key": key(15),
        "oldwg.accept_lan": "0",
    }

    old_config = {
        "global": "global",
        "global.enable": "1",
    } | old_wg | legacy

    result = run(old_config, "remove-legacy")
    assert result.returncode == 0, result.stderr

    migrated = json.loads(data.read_text())
    prefix = "zirgozar_server."

    expected = {
        "global.schema": "wireguard",
        "global.enable": "0",
        "global.port": "51939",
        "global.address": "10.7.0.1/24",
        "global.private_key": server["PrivateKey"],
        "global.public_key": server["PublicKey"],
        "global.accept_lan": "0",
        "migrated_peer": "peer",
        "migrated_peer.enable": "1",
        "migrated_peer.address": "10.7.0.2",
        "migrated_peer.public_key": client["PublicKey"],
    }

    for name, value in expected.items():
        assert migrated.get(prefix + name) == value, name

    assert not any(
        name.startswith((prefix + "old.", prefix + "oldwg."))
        for name in migrated
    )

    assert key(15) not in migrated.values()
    assert "obsolete-password" not in migrated.values()
    assert not archive.exists()

    print("Legacy WireGuard keys, address and port preserved")
    print("Retired credentials removed")
    print("Migrated server remains disabled")

    migrated_config = {
        name[len(prefix):]: value
        for name, value in migrated.items()
    }

    assert run(migrated_config, "remove-legacy").returncode == 0
    assert json.loads(data.read_text()) == migrated

    print("Repeated migration preserves settings")

    # Multiple independent servers must not be silently deleted.
    second = {
        name.replace("oldwg", "secondwg", 1): value
        for name, value in old_wg.items()
    }

    multiple = old_config | second
    rejected = run(multiple, "remove-legacy")

    assert rejected.returncode != 0
    assert json.loads(data.read_text()) == {
        prefix + name: value for name, value in multiple.items()
    }

    print("Multiple WireGuard servers preserved for manual migration")

    invalid = old_config | {"oldwg.wg_private_key": "invalid"}
    rejected = run(invalid, "remove-legacy")

    assert rejected.returncode != 0
    assert json.loads(data.read_text()) == {
        prefix + name: value for name, value in invalid.items()
    }

    print("Invalid legacy keys prevent destructive migration")

    # Transaction failure regression.
    for action in ("set", "delete", "commit"):
        env["WG_UCI_FAIL"] = action
        try:
            rejected = run(old_config, "remove-legacy")
            assert rejected.returncode != 0, action
            assert json.loads(data.read_text()) == {
                prefix + name: value
                for name, value in old_config.items()
            }, action
            assert not list(directory.glob(".zgz-migration.*")), action
        finally:
            env.pop("WG_UCI_FAIL", None)

        print("Original settings preserved after UCI " + action + " failure")

    env["WG_UCI_PENDING"] = "pending changes"
    try:
        rejected = run(old_config, "remove-legacy")
        assert rejected.returncode != 0
        assert json.loads(data.read_text()) == {
            prefix + name: value
            for name, value in old_config.items()
        }
    finally:
        env.pop("WG_UCI_PENDING", None)

    print("Pending UCI changes prevent migration")

    assert run(old_config, "remove-legacy").returncode == 0
    assert data.stat().st_mode & 0o777 == 0o600
    assert not list(directory.glob(".zgz-migration.*"))

    print("Successful migration uses private permissions and cleans temporary files")

    # Reject retired or unknown server schemas.
    for schema in ("", "legacy", "unknown"):
        rejected = run(
            config | {"global.schema": schema},
            "config"
        )
        assert rejected.returncode != 0
        assert not rejected.stdout

    print("Retired and unknown server schemas rejected")

    if CORE:
        output = directory / "wireguard.json"
        output.write_text(json.dumps(wireguard))
        subprocess.run([CORE, "check", "-c", str(output)], check=True)
        print("Generated router configuration accepted by sing-box")
        if os.environ.get("RIG_WIREGUARD_LIVE") == "1":
            live_test(run, mixed, server, live_clients, directory)

print("WireGuard peer validation, private-network firewall policy and legacy password exclusion passed")
