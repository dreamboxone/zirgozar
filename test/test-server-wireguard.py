#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Exercise the WireGuard server configuration through its shipped entry point."""
from base64 import b64encode
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "package/zirgozar/files/zgz-server"
CORE = os.environ.get("RIG_SINGBOX")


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


def live_test(run, config, server, client, directory):
    target = os.environ.get("RIG_WIREGUARD_TARGET", "127.0.0.1")
    udp = available_port(socket.SOCK_DGRAM)
    socks = available_port(socket.SOCK_STREAM)
    client_config = {
        "inbounds": [{"type": "socks", "tag": "test-in", "listen": "127.0.0.1", "listen_port": socks}],
        "endpoints": [{"type": "wireguard", "tag": "wireguard-client", "address": ["10.7.0.2/32"],
                       "private_key": client["PrivateKey"], "peers": [{
                           "address": "127.0.0.1", "port": udp, "public_key": server["PublicKey"],
                           "allowed_ips": ["0.0.0.0/0"],
                       }]}],
        "route": {"final": "wireguard-client"},
    }
    with ThreadingHTTPServer((target, 0), Fixture) as site:
        worker = threading.Thread(target=site.serve_forever)
        worker.start()
        try:
            def request(allow_lan, private_key):
                result = run(config | {"global.port": str(udp), "global.accept_lan": allow_lan,
                                       "global.loglevel": "debug"}, "config")
                assert result.returncode == 0, result.stderr
                client_config["endpoints"][0]["private_key"] = private_key
                with running_core(json.loads(result.stdout), directory / "live-server.json"):
                    with running_core(client_config, directory / "live-client.json"):
                        return subprocess.run(
                            ["curl", "-fsS", "--max-time", "3", "--noproxy", "",
                             "--proxy", f"socks5h://127.0.0.1:{socks}",
                             f"http://{target}:{site.server_port}/"],
                            capture_output=True, check=False,
                        )

            accepted = request("1", client["PrivateKey"])
            if accepted.returncode != 0 or accepted.stdout != b"wireguard-only":
                logs = "\n".join(f"{p.name}:\n{p.read_text()}" for p in directory.glob("live-*.log"))
                raise AssertionError(accepted.stderr.decode() + logs)
            assert request("1", generated_pair()["PrivateKey"]).returncode != 0
            assert request("0", client["PrivateKey"]).returncode != 0
        finally:
            site.shutdown()
            worker.join()
    print("WireGuard tunnel accepts the registered key, rejects an unknown key and blocks private destinations by default")


with tempfile.TemporaryDirectory() as work:
    directory = Path(work)
    uci = directory / "uci"
    uci.write_text("""#!/usr/bin/env python3
import json, os, sys
path = os.environ["WG_FIXTURE"]
with open(path) as fixture:
    config = json.load(fixture)
args = sys.argv[1:]
if args[0] == "-q":
    args.pop(0)
if args[0] == "-c":
    args = args[2:]
action, search = args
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
    data = directory / "settings.json"
    env = dict(os.environ, PATH=f"{directory}:{os.environ['PATH']}", WG_FIXTURE=str(data),
               ZGZ_LIB=str(SCRIPT.parent), ZGZ_ETC=str(directory), ZGZ_RUN=str(directory))

    def run(config, *args):
        data.write_text(json.dumps({f"zirgozar_server.{k}": v for k, v in config.items()}))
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
    assert wireguard["route"]["rules"][-1]["action"] == "reject"
    assert run(config, "ports").stdout.strip() == "51939"
    assert run(config, "check-backup", work).returncode == 0
    assert run(config | legacy, "check-backup", work).returncode != 0
    assert run(config | {"client.password": "obsolete-password"}, "check-backup", work).returncode != 0
    assert run(global_options | legacy, "config").returncode != 0
    assert "obsolete-password" not in run(config | legacy, "config").stdout
    result = run({"global": "global", "global.enable": "1"} | legacy, "remove-legacy")
    assert result.returncode == 0, result.stderr
    migrated = json.loads(data.read_text())
    assert migrated == {"zirgozar_server.global": "global", "zirgozar_server.global.enable": "0",
                        "zirgozar_server.global.schema": "wireguard"}
    assert run(config, "remove-legacy").returncode == 0
    assert json.loads(data.read_text()) == {f"zirgozar_server.{k}": v for k, v in config.items()}
    # Rehearse a compatible listener from the former server schema.
    old_wireguard = {
        "global": "global", "global.enable": "1",
        "old": "user", "old.enable": "1", "old.protocol": "wireguard",
        "old.port": "51939", "old.wg_address": "10.7.0.1/24",
        "old.wg_private_key": server["PrivateKey"], "old.wg_public_key": server["PublicKey"],
        "old.wg_client_public_key": client["PublicKey"],
        "old.wg_client_private_key": key(10), "old.link_address": "vpn.example.test",
    }
    assert run(old_wireguard, "remove-legacy").returncode == 0
    migrated = json.loads(data.read_text())
    migrated = {k.removeprefix("zirgozar_server."): v for k, v in migrated.items()}
    assert migrated["global.enable"] == "1"
    assert migrated["global.endpoint"] == "vpn.example.test"
    assert not any(k.startswith("old.") or k == "old" for k in migrated)
    assert key(10) not in migrated.values()
    new_config = run(migrated, "config")
    assert new_config.returncode == 0, new_config.stderr
    assert json.loads(new_config.stdout)["endpoints"] == wireguard["endpoints"]
    assert run(migrated, "remove-legacy").returncode == 0
    assert json.loads(data.read_text()) == {f"zirgozar_server.{k}": v for k, v in migrated.items()}
    for incompatible in ({"old.outbound": "_tunnel"}, {"old.bind_local": "1"},
                         {"other": "user", "other.protocol": "http", "other.password": "fixture"}):
        assert run(old_wireguard | incompatible, "remove-legacy").returncode == 0
        assert json.loads(data.read_text())["zirgozar_server.global.enable"] == "0"
    assert run(config | legacy, "remove-legacy").returncode == 0
    assert json.loads(data.read_text()) == {f"zirgozar_server.{k}": v for k, v in config.items()}
    if os.environ.get("RIG_RELEASE_MIGRATION") == "1":
        # Use the actual previous release source, not a reconstruction of its
        # configuration generator. All values and state are isolated fixtures.
        old_lib = directory / "old-release"
        old_lib.mkdir()
        for name in ("zgz-common.sh", "zgz-server"):
            (old_lib / name).write_bytes(subprocess.check_output([
                "git", "show", "084878ae6d360bdb11bb40bbb4f19bbe55157571:package/zirgozar/files/" + name
            ], cwd=ROOT))
        old_env = env | {"ZGZ_LIB": str(old_lib)}
        for prior, engine in (
            (old_wireguard, "singbox"),
            ({"global": "global", "global.enable": "1", "global.loglevel": "warning",
              "old": "user", "old.enable": "1", "old.protocol": "http",
              "old.port": "51939", "old.auth": "1", "old.username": "fixture",
              "old.password": "obsolete-password"}, "xray"),
        ):
            data.write_text(json.dumps({f"zirgozar_server.{k}": v for k, v in prior.items()}))
            snapshot = data.read_bytes()
            command = ["sh", str(old_lib / "zgz-server"), "config", engine]
            before = json.loads(subprocess.check_output(command, env=old_env))
            assert run(prior, "remove-legacy").returncode == 0
            current = json.loads(data.read_text())
            assert not any(k.startswith("zirgozar_server.old.") for k in current)
            if engine == "singbox":
                output = subprocess.check_output(["sh", str(SCRIPT), "config"], env=env)
                previous_endpoint, = before["endpoints"]
                new_endpoint, = json.loads(output)["endpoints"]
                for field in ("address", "listen_port", "private_key", "peers"):
                    assert previous_endpoint[field] == new_endpoint[field], field
            else:
                assert current["zirgozar_server.global.enable"] == "0"
                assert not subprocess.run(["sh", str(SCRIPT), "config"], env=env,
                                          capture_output=True, check=False).stdout
            data.write_bytes(snapshot)
            assert json.loads(subprocess.check_output(command, env=old_env)) == before
        print("Previous release source: WireGuard conversion and password-server rollback fixtures passed")
    for changes in ({"client.address": "10.7.1.2"}, {"client.address": "10.7.0.1"},
                    {"client.address": "10.7.0.255"}, {"client.public_key": key(0)},
                    {"client.public_key": server["PublicKey"]}, {"global.port": "65536"},
                    {"global.port": "051820"}, {"global.address": "8.8.8.1/24"},
                    {"client.enable": "0"}, {"global.enable": "0"},
                    {"other": "peer", "other.address": "10.7.0.2", "other.public_key": key(12)},
                    {"other": "peer", "other.address": "10.7.0.3", "other.public_key": client["PublicKey"]}):
        rejected = run(config | changes, "config")
        assert rejected.returncode != 0 and not rejected.stdout, changes

    if CORE:
        output = directory / "wireguard.json"
        output.write_text(json.dumps(wireguard))
        subprocess.run([CORE, "check", "-c", str(output)], check=True)
        print("Generated router configuration accepted by sing-box")
        if os.environ.get("RIG_WIREGUARD_LIVE") == "1":
            live_test(run, config, server, client, directory)

print("WireGuard peer validation, private-network firewall policy and legacy password exclusion passed")
