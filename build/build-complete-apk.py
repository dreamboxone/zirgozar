#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Build a signed, extract-only APK carrier from authenticated local feeds.

The native packages remain separate and retain their original bytes. The carrier
is not an installable replacement for zirgozar: extract it only after verifying
its signature with the independently trusted project key.
"""
import argparse
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


def checked(pattern, value):
    if not re.fullmatch(pattern, value):
        raise ValueError(f"Invalid bundle identity: {value!r}")
    return value


def identity(args):
    checked(r"\d+\.\d+\.\d+-r\d+", args.version)
    checked(r"25\.12\.\d+", args.release)
    checked(r"[a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+", args.target)
    checked(r"[a-zA-Z0-9_-]+", args.arch)
    match = re.fullmatch(r"(\d+\.\d+\.\d+)-(\d+)-([0-9a-f]{32,64})", args.kernel)
    if not match:
        raise ValueError("Invalid kernel ABI")
    kernel_version = f"{match[1]}~{match[3]}-r{match[2]}"
    return kernel_version


def run(*args, capture=False, cwd=None):
    return subprocess.run([str(a) for a in args], check=True, text=True,
                          stdout=subprocess.PIPE if capture else None,
                          stdin=subprocess.DEVNULL, cwd=cwd).stdout


def files_only(directory):
    for p in directory.rglob('*'):
        if p.is_symlink() or not (p.is_dir() or p.is_file()):
            raise ValueError(f"Invalid input member: {p}")


EXCLUDED_CORES = frozenset(("openvpn-openssl", "openvpn-mbedtls", "openvpn-wolfssl", "haproxy"))
SUPPORT_ROOTS = frozenset(("iptables-mod-tproxy", "iptables-mod-conntrack-extra"))


def support_names(text):
    names = text.splitlines()
    if (names != sorted(set(names)) or not SUPPORT_ROOTS.issubset(names)
            or any(not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.+~-]*", name)
                   or name in EXCLUDED_CORES | {"kernel", "zirgozar", "sstp-client"}
                   for name in names)):
        raise ValueError("Invalid native support inventory")
    return names


def is_core_archive(name):
    return any(re.fullmatch(re.escape(core) + r"-[0-9].*\.apk", name)
               for core in EXCLUDED_CORES)


def build(args):
    kernel_version = identity(args)
    source = args.source.resolve(strict=True)
    files_only(source)
    main = source / f"zirgozar-{args.version}.apk"
    sstp = source / "sstp/sstp-client-1.0.22-r3.apk"
    support = support_names((source / "support-packages").read_text(encoding="ascii"))
    feeds = [f"targets/{args.target}/packages",
             f"targets/{args.target}/kmods/{args.kernel}"]
    feeds.extend(f"packages/{args.arch}/{f}" for f in
                 ("base", "luci", "packages", "routing", "telephony", "video"))
    official = [source / "openwrt" / f / "packages.adb" for f in feeds]
    index = source / "sstp/packages.adb"
    if any(not p.is_file() for p in [main, sstp, index, *official]):
        raise ValueError("Missing package or signed repository index")
    if set(source.iterdir()) != {main, source / "openwrt", source / "sstp", source / "support-packages"}:
        raise ValueError("Unexpected top-level bundle member")
    if set((source / "sstp").iterdir()) != {sstp, index}:
        raise ValueError("Unexpected SSTP repository member")
    if set((source / "openwrt").rglob("packages.adb")) != set(official):
        raise ValueError("Unexpected official repository index")
    for path in (source / "openwrt").rglob("*"):
        if path.is_file() and (path.parent not in {i.parent for i in official}
                               or (path.name != "packages.adb" and not re.fullmatch(
                                   r"[A-Za-z0-9_.+~-]+\.apk", path.name))):
            raise ValueError(f"Unexpected repository member: {path}")
        if path.is_file() and is_core_archive(path.name):
            raise ValueError(f"Core binary must remain separate: {path}")
    output = args.output.resolve()
    if output.exists() or source in output.parents:
        raise ValueError("Output must be a new file outside the source directory")
    with tempfile.TemporaryDirectory(prefix="zgz-complete-apk-") as temp:
        work = Path(temp)
        project_keys = work / "project-keys"
        project_keys.mkdir()
        shutil.copyfile(args.project_key, project_keys / "zirgozar.pem")
        public_key = work / "signing.pem"
        run("openssl", "pkey", "-in", args.sign_key, "-pubout", "-out", public_key)
        if public_key.read_bytes() != args.project_key.read_bytes():
            raise ValueError("Signing key does not match the supplied project key")
        apk = args.apk
        for path in (main, sstp, index):
            run(apk, "--keys-dir", project_keys, "verify", path)
        for path in official:
            run(apk, "--keys-dir", args.official_keys, "verify", path)
        root = work / "verify-root"
        keydir = root / "etc/apk/keys"
        keydir.mkdir(parents=True)
        for key in args.official_keys.iterdir():
            if key.is_file() and not key.is_symlink() and key.suffix == ".pem":
                shutil.copyfile(key, keydir / key.name)
        if not list(keydir.iterdir()) or (keydir / "zirgozar.pem").exists():
            raise ValueError("Expected an independent OpenWrt keyring")
        shutil.copyfile(args.project_key, keydir / "zirgozar.pem")
        opts = [apk, "--root", root, "--arch", args.arch,
                "--repositories-file", "/dev/null", "--no-network"]
        for path in [*official, index]:
            opts.extend(["--repository", path.as_uri()])
        run(*opts, "--no-scripts", "add", "--initdb", main, "sstp-client=1.0.22-r3", *support)
        for name, version in (("kernel", kernel_version),
                              ("zirgozar", args.version),
                              ("sstp-client", "1.0.22-r3")):
            listing = run(*opts, "list", "--installed", name, capture=True)
            if not any(line.startswith(f"{name}-{version} ") for line in listing.splitlines()):
                raise ValueError(f"Incorrect installed identity for {name}: {listing}")
        required = (Path(__file__).with_name("packages.inc.sh")).read_text()
        match = re.search(r'^ZGZ_DEPS="([^"]+)"$', required, re.M)
        if not match:
            raise ValueError("Cannot determine native requirements")
        for package in sorted(set(match[1].split() + support)):
            run(*opts, "info", "-e", package)
        payload = work / "payload"
        payload.mkdir()
        (payload / "identity").write_text(
            f"complete-apk-v1\n{args.version}\n{args.release}\n{args.target}\n{args.arch}\n{args.kernel}\n",
            encoding="ascii")
        # GNU tar preserves the hard links used for identical repository files.
        # Do not include signing keys, build logs, or unrelated input members.
        run("tar", "-czf", payload / "packages.tar.gz", "-C", source,
            main.name, "openwrt", "sstp", "support-packages")
        os.chmod(payload / "identity", 0o644)
        os.chmod(payload / "packages.tar.gz", 0o644)
        candidate = work / "complete.apk"
        run(apk, "mkpkg", "--info", "name:zirgozar-complete",
            "--info", f"version:{args.version}", "--info", f"arch:{args.arch}",
            "--info", "description:Authenticated extract-only dependency bundle",
            "--info", "license:AGPL-3.0-or-later", "--files", payload,
            "--sign-key", args.sign_key, "--output", candidate)
        run(apk, "--keys-dir", project_keys, "verify", candidate)
        unpack = work / "unpack"
        unpack.mkdir()
        run(apk, "--keys-dir", project_keys, "extract", "--destination", unpack,
            "--no-chown", candidate)
        for name in ("identity", "packages.tar.gz"):
            run("cmp", payload / name, unpack / name)
        output.parent.mkdir(parents=True, exist_ok=True)
        with output.open("xb") as dest, candidate.open("rb") as src:
            shutil.copyfileobj(src, dest)
        print(f"Signed complete APK carrier: {output} ({output.stat().st_size} bytes)")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("apk", "source", "official-keys", "project-key", "sign-key", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    for name in ("version", "release", "target", "arch", "kernel"):
        p.add_argument("--" + name, required=True)
    args = p.parse_args()
    if os.geteuid() != 0:
        p.error("Run in the isolated root build environment so ownership is correct")
    build(args)


if __name__ == "__main__":
    main()
