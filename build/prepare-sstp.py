#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Prepare the pinned OpenWrt SSTP package with reviewed TLS patches."""

import argparse
import re
import shutil
from pathlib import Path


VERSION = "1.0.22"
RELEASE = "3"
SOURCE_HASH = "351bf191994cffcbb611fc675b6f35aa86d7d031fe76eddcb2c79cc56f7bae71"


def replace_field(text, name, value):
    text, count = re.subn(
        rf"(?m)^{name}:=.*$",
        lambda _: f"{name}:={value}",
        text,
    )
    if count != 1:
        raise ValueError(f"Unexpected recipe field: {name}")
    return text


def prepare(recipe):
    makefile = recipe / "Makefile"
    text = makefile.read_text()

    accepted = {
        "PKG_NAME": {"sstp-client"},
        "PKG_VERSION": {"1.0.20", VERSION},
        "PKG_HASH": {
            "9150c96c61c71aa3fd0ac7c2b95f60cecb8bf761febb07e00e34794c47eac9fa",
            SOURCE_HASH,
        },
    }

    fields = text.splitlines()
    for name, values in accepted.items():
        matches = [
            line.removeprefix(f"{name}:=")
            for line in fields
            if line.startswith(f"{name}:=")
        ]
        if len(matches) != 1 or matches[0] not in values:
            raise ValueError(f"Unsupported upstream recipe field: {name}")

    for name, value in (
        ("PKG_VERSION", VERSION),
        ("PKG_RELEASE", RELEASE),
        ("PKG_HASH", SOURCE_HASH),
        ("PKG_SOURCE_URL",
         f"https://gitlab.com/sstp-project/sstp-client/-/archive/{VERSION}/"),
    ):
        text = replace_field(text, name, value)

    text = re.sub(r"(?m)^/etc/ppp/chap-secrets\n", "", text)

    proto = recipe / "files/lib/netifd/proto/sstp.sh"
    script = proto.read_text()
    script = re.sub(r"(?m)^[ \t]*--cert-warn[ \t]*\\\n", "", script)

    if "--cert-warn" in script:
        raise ValueError("Unexpected certificate-warning option")

    patches = Path(__file__).resolve().parent / "patches/sstp-client"

    names = (
        "300-enforce-tls-verification.patch",
        "301-zirgozar-tls-policy-version.patch",
    )

    for name in names:
        if not (patches / name).is_file():
            raise ValueError(f"Missing patch: {name}")

    makefile.write_text(text)
    proto.write_text(script)

    (recipe / "files/etc/ppp/chap-secrets").unlink(missing_ok=True)

    for name in names:
        shutil.copyfile(patches / name, recipe / "patches" / name)

    print(f"Prepared secure SSTP {VERSION}-r{RELEASE}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("recipe", type=Path)
    prepare(parser.parse_args().recipe)
