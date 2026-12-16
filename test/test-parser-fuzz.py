#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Bounded deterministic mutation tests for the subscription parser."""
import base64
import json
import os
from pathlib import Path
import random
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PARSER = ROOT / "package/zirgozar/files/zgz-parse"
SEED = 41327
rng = random.Random(SEED)
uid = "11111111-2222-3333-4444-555555555555"
sample = {"add": "example.invalid", "port": "443", "id": uid, "net": "ws", "path": "/test", "ps": "sample"}
seeds = [
    f"vless://{uid}@example.invalid:443?security=tls&type=ws&path=%2Ftest#sample",
    "trojan://sample@example.invalid:443?type=tcp#sample",
    "hysteria2://sample@example.invalid:443?sni=example.invalid#sample",
    "socks5://example.invalid:1080#sample",
    "vmess://" + base64.b64encode(json.dumps(sample).encode()).decode(),
]
tokens = ["%", "%00", "%01", "%08", "%0B", "%1F", "%22", "%5C", '"', "\\", ":", "?", "#", "&", "65536", "999999999", "\t", "\r", "\x01", "\u0633"]
cases = list(seeds)
for _ in range(1200):
    s = rng.choice(seeds)
    for _ in range(rng.randint(1, 4)):
        i = rng.randrange(len(s) + 1)
        if rng.randrange(3) == 0:
            s = s[:i] + s[i + rng.randrange(1, 10):]
        else:
            s = s[:i] + rng.choice(tokens) + s[i:]
    cases.append(s)
cases.extend("vmess://" + base64.b64encode(json.dumps(dict(sample, port=v)).encode()).decode() for v in ["0", "-1", "65536", "999999999"])
cases.extend(f"trojan://sample%{n:02X}@example.invalid:443#control" for n in range(1, 32))
cases.extend(f"vless://{uid}@example.invalid:443?security=tls&type=ws&path={v}#invalid" for v in ["%D3", "%C0%AF", "%ED%A0%80", "%F4%90%80%80", "%80"])
commands = [["awk"]]
if shutil.which("busybox"):
    commands.append(["busybox", "awk"])
for command in commands:
    def parse(data, command=command):
        result = subprocess.run(command + ["-f", str(PARSER)], input=data,
                                capture_output=True, timeout=15, env=dict(os.environ, LC_ALL="C"))
        assert result.returncode == 0, (command, "parser failed")
        return result.stdout
    good = f"vless://{uid}@example.invalid:443?security=tls&type=ws&path=%2F%E2%98%83#\u0633\u0644\u0627\u0645"
    output = parse((good + "\n").encode())
    assert output and "\u0633\u0644\u0627\u0645" in output.decode("utf-8"), "valid UTF-8 remark lost"
    assert json.loads(output.split(b"\t", 5)[5])["streamSettings"]["wsSettings"]["path"] == "/\u2603"
    for bad in ["%D3", "%C0%AF", "%ED%A0%80", "%F4%90%80%80", "%80"]:
        link = f"vless://{uid}@example.invalid:443?security=tls&type=ws&path={bad}#bad"
        assert not parse((link + "\n").encode()), (command, "invalid UTF-8 path accepted", bad)
    for value in ["0", "-1", "65536", "999999999"]:
        link = "vmess://" + base64.b64encode(json.dumps(dict(sample, port=value)).encode()).decode()
        assert not parse((link + "\n").encode()), (command, "invalid port accepted", value)
    count = 0
    for start in range(0, len(cases), 100):
        batch = cases[start:start+100]
        result = subprocess.run(command + ["-f", str(PARSER)], input=("\n".join(batch)+"\n").encode(),
                                capture_output=True, timeout=15, env=dict(os.environ, LC_ALL="C"))
        assert result.returncode == 0, (command, start, "parser failed")
        for record in result.stdout.split(b"\n"):
            if not record:
                continue
            fields = record.split(b"\t")
            assert len(fields) == 6, (command, start, "invalid TSV shape")
            fields[1].decode("utf-8")
            assert re.fullmatch(rb"[A-Za-z0-9._:-]+", fields[3]), (command, start, "invalid host")
            assert fields[4].isdigit() and 1 <= int(fields[4]) <= 65535, (command, start, "invalid port")
            try:
                payload = json.loads(fields[5])
            except (UnicodeError, ValueError):
                raise AssertionError((command, start, "invalid JSON payload", repr(record))) from None
            assert isinstance(payload, dict), (command, start, "non-object payload")
            count += 1
    assert count > 0, "valid seeds were not accepted"
    print(f"{' '.join(command)}: {len(cases)} mutated/seed inputs; {count} valid records checked")
