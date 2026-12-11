#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Exercise the shipped HAProxy config and migration, plus real HTTP auth in CI."""
import base64
import http.client
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "package/zirgozar/files/zgz-lb"

def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]

def status(port, user=None, password=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    headers = {}
    if user is not None:
        token = base64.b64encode(f"{user}:{password}".encode()).decode()
        headers["Authorization"] = "Basic " + token
    try:
        conn.request("GET", "/", headers=headers)
        result = conn.getresponse()
        result.read()
        return result.status
    finally:
        conn.close()

with tempfile.TemporaryDirectory() as work:
    root = Path(work)
    uci = root / "uci"
    # Runtime queries come from a JSON fixture. Staged migration queries use a
    # small UCI file fixture and the unique temporary package name.
    uci.write_text("""#!/usr/bin/env python3
import json, os, shlex, sys
from pathlib import Path
args = sys.argv[1:]
if args[0] == "-q":
    args.pop(0)
if args[0] == "-c":
    directory = Path(args[1])
    assert args[2] == "-t" and Path(args[3]).parent == directory
    command, key = args[4:]
    package = key.split(".")[0]
    assert package.startswith("zgzconsole") and package != "zirgozar"
    path = directory / package
    lines = path.read_text().splitlines()
    section = ""
    if command == "show" or command == "commit":
        sys.exit(0)
    for i, line in enumerate(lines):
        words = shlex.split(line)
        if not words:
            continue
        if words[0] == "config":
            section = words[2]
        if words[0] == "option" and package + "." + section + "." + words[1] == key:
            if command == "get":
                print(words[2])
                sys.exit(0)
            if command == "delete":
                lines.pop(i)
                path.write_text("\\n".join(lines) + "\\n")
                sys.exit(0)
    sys.exit(1)
data = json.loads(Path(os.environ["LB_FIXTURE"]).read_text())
command, key = args
if command == "show" and key == "zirgozar":
    print("zirgozar.peer=haproxy_config")
    sys.exit(0)
if command == "get" and key in data:
    print(data[key])
    sys.exit(0)
sys.exit(1)
""")
    uci.chmod(0o755)
    fixture = root / "runtime.json"
    env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}",
               LB_FIXTURE=str(fixture), ZGZ_LIB=str(SCRIPT.parent),
               ZGZ_RUN=str(root / "run"), ZGZ_ETC=str(root / "etc"))
    console_port, group_port, backend_port = free_port(), free_port(), free_port()
    while len({console_port, group_port, backend_port}) != 3:
        console_port, group_port, backend_port = free_port(), free_port(), free_port()
    config = {
        "zirgozar.config.balancing_enable": "1",
        "zirgozar.config.console_port": str(console_port),
        "zirgozar.config.console_user": "admin",
        "zirgozar.peer.lbss": f"127.0.0.1:{backend_port}",
        "zirgozar.peer.lbort": str(group_port),
        "zirgozar.peer.lbweight": "5",
        "zirgozar.peer.enabled": "1",
    }
    prefix = "zirgozar.config."
    def render(**changes):
        fixture.write_text(json.dumps(config | {prefix + k: v for k, v in changes.items()}))
        return subprocess.check_output(["sh", str(SCRIPT), "config"], env=env, text=True)

    def no_console(**changes):
        output = render(**changes)
        assert f"listen lb-{group_port}" in output
        assert "listen console" not in output and "userlist zirgozar-console" not in output
        return output

    old = secrets.token_urlsafe(24)
    assert old not in no_console(console_password=old)
    assert old not in no_console(console_password_hash=old)
    example = "$2y$12$" + "A" * 53
    for changes in (
        {"console_password_hash": example.replace("$12$", "$04$")},
        {"console_password_hash": example[:30] + "\n" + example[30:]},
        {"console_password_hash": example[:-1] + "'"},
        {"console_password_hash": example, "console_user": "admin\nlisten evil"},
        {"console_password_hash": example, "console_user": ""},
        {"console_password_hash": example, "console_port": str(group_port)},
        {"console_password_hash": example, "console_port": "65536"},
        {"console_password_hash": example, "console_port": "0"},
    ):
        no_console(**changes)
    output = render(console_password_hash=example, console_password=old)
    assert old not in output
    assert "stats auth" not in output and "insecure-password" not in output
    assert f"bind 127.0.0.1:{console_port}" in output
    assert f"bind :::{group_port} v4v6" in output
    assert f"user admin password '{example}'" in output
    assert "stats http-request auth unless { http_auth(zirgozar-console) }" in output

    # Legacy backups and upgrade settings keep all unrelated fields.
    saved = root / "zirgozar"
    saved.write_text(f"config zirgozar 'config'\n\toption console_password '{old}'\n"
                     f"\toption console_password_hash '{example}'\n"
                     f"\toption console_port '{console_port}'\n\toption balancing_enable '1'\n"
                     "config haproxy_config 'peer'\n\toption lbweight '5'\n")
    subprocess.run(["sh", str(SCRIPT), "retire-console-password", work], env=env, check=True)
    sanitized = saved.read_text()
    assert old not in sanitized and "option console_password " not in sanitized
    assert example in sanitized and "option lbweight '5'" in sanitized
    assert saved.stat().st_mode & 0o777 == 0o600
    subprocess.run(["sh", str(SCRIPT), "retire-console-password", work], env=env, check=True)
    assert saved.read_text() == sanitized
    saved.write_text(sanitized.replace(example, old))
    subprocess.run(["sh", str(SCRIPT), "retire-console-password", work], env=env, check=True)
    assert old not in saved.read_text()
    assert "option lbweight '5'" in saved.read_text()
    if os.environ.get("RIG_RELEASE_MIGRATION") == "1":
        old_lib = root / "old-release"
        old_lib.mkdir()
        for name in ("zgz-common.sh", "zgz-lb"):
            (old_lib / name).write_bytes(subprocess.check_output([
                "git", "show", "084878ae6d360bdb11bb40bbb4f19bbe55157571:package/zirgozar/files/" + name
            ], cwd=ROOT))
        old_env = env | {"ZGZ_LIB": str(old_lib)}
        fixture.write_text(json.dumps(config | {prefix + "console_password": old}))
        snapshot = fixture.read_bytes()
        command = ["sh", str(old_lib / "zgz-lb"), "config"]
        before = subprocess.check_output(command, env=old_env, text=True)
        assert f"stats auth admin:{old}" in before
        after = render(console_password_hash=example, console_password=old)
        assert "stats auth" not in after and old not in after
        assert f"bind :::{group_port} v4v6" in after
        fixture.write_bytes(snapshot)
        assert subprocess.check_output(command, env=old_env, text=True) == before
        print("Previous release HAProxy source: verifier-only transition and rollback fixture passed")
    print("HAProxy verifier-only config, loopback listener, balancing preservation and migration passed")

    haproxy, htpasswd = shutil.which("haproxy"), shutil.which("htpasswd")
    if os.environ.get("RIG_HAPROXY_LIVE") == "1":
        assert haproxy and htpasswd, "live HAProxy and bcrypt tools are required"
    if haproxy and htpasswd:
        password = secrets.token_urlsafe(24)
        verifier = subprocess.check_output(
            [htpasswd, "-niB", "-C", "12", "admin"], input=password + "\n", text=True
        ).strip().split(":", 1)[1]
        assert verifier.startswith(("$2y$12$", "$2b$12$", "$2a$12$"))
        path = root / "haproxy.conf"
        path.write_text(render(console_password_hash=verifier, console_password=password))
        assert password not in path.read_text()
        subprocess.run([haproxy, "-c", "-f", str(path)], check=True)
        with (root / "haproxy.log").open("w+") as log:
            process = subprocess.Popen([haproxy, "-db", "-f", str(path)], stdout=log, stderr=log)
            try:
                for _ in range(100):
                    if process.poll() is not None:
                        log.seek(0)
                        raise RuntimeError(log.read())
                    try:
                        result = status(console_port)
                        break
                    except OSError:
                        time.sleep(0.05)
                else:
                    raise RuntimeError("HAProxy console did not start")
                assert result == 401, result
                assert status(console_port, "admin", "incorrect") == 401
                assert status(console_port, "admin", password) == 200
            finally:
                process.terminate()
                process.wait(timeout=10)
        print("Real HAProxy denied anonymous and wrong-password requests, accepted the bcrypt-authenticated user")
