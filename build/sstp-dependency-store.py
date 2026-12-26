#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Store and retrieve authenticated SSTP build inputs outside GitHub Releases."""

import argparse
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
STAGE = runpy.run_path(str(ROOT / "stage-package-feed.py"))
REPO = "dreamboxone/zirgozar"
WORKFLOW = REPO + "/.github/workflows/release-sstp.yml"
PROOFS = {"release-provenance.intoto.jsonl", "release-provenance.sigstore.json"}


def run(*args, **kwargs):
    return subprocess.run([str(arg) for arg in args], check=True, **kwargs)


def branch(tag):
    if not re.fullmatch(r"v-sstp-[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+(?:-matrix[0-9]+)?", tag):
        raise ValueError("Invalid SSTP dependency tag")
    return "deps/sstp/" + tag


def pin():
    value = json.loads((ROOT / "sstp-release.json").read_text())
    branch(value["tag"])
    if value["signer_workflow"] != WORKFLOW:
        raise ValueError("Unexpected SSTP signer workflow")
    return value


def regular(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Invalid SSTP dependency file: {path.name}")
    return path


def verify(directory, tag, commit, expected_hash):
    branch(tag)
    if not re.fullmatch(r"[0-9a-f]{40}", commit) or not re.fullmatch(r"[0-9a-f]{64}", expected_hash):
        raise ValueError("Invalid SSTP provenance pin")
    manifest = regular(directory / "SHA256SUMS")
    if STAGE["digest"](manifest) != expected_hash:
        raise ValueError("SSTP dependency manifest checksum mismatch")
    records = STAGE["read_manifest"](manifest)
    names = set(records) | {"SHA256SUMS"} | PROOFS
    if ".git" in names or set(records) & ({"SHA256SUMS"} | PROOFS):
        raise ValueError("Invalid SSTP dependency manifest inventory")
    if {entry.name for entry in directory.iterdir()} - {".git"} != names:
        raise ValueError("SSTP dependency inventory mismatch")
    for name in names:
        regular(directory / name)
    run("gh", "attestation", "verify", manifest, "--repo", REPO,
        "--signer-workflow", WORKFLOW, "--source-ref", "refs/tags/" + tag,
        "--source-digest", commit, "--bundle", directory / "release-provenance.intoto.jsonl")
    for name, digest in records.items():
        if STAGE["digest"](directory / name) != digest:
            raise ValueError(f"SSTP dependency checksum mismatch: {name}")
    arches = json.loads((ROOT / "ci-architectures.json").read_text())
    STAGE["independent_sstp_assets"](directory, arches)
    return names


def remote():
    return "https://github.com/" + REPO + ".git"


def exists(tag):
    result = run("git", "ls-remote", "--heads", remote(), "refs/heads/" + branch(tag),
                 capture_output=True, text=True)
    return bool(result.stdout.strip())


def fetch(directory, tag, commit, expected_hash):
    directory.mkdir(parents=True, exist_ok=True)
    if directory.is_symlink() or any(directory.iterdir()):
        raise ValueError("SSTP destination is not an empty directory")
    with tempfile.TemporaryDirectory(prefix="zgz-sstp-store-") as work:
        clone = Path(work) / "snapshot"
        run("git", "clone", "--depth", "1", "--no-tags", "--single-branch",
            "--branch", branch(tag), remote(), clone)
        names = verify(clone, tag, commit, expected_hash)
        for name in sorted(names):
            shutil.copyfile(clone / name, directory / name)


def publish(directory, tag, commit, expected_hash):
    names = verify(directory, tag, commit, expected_hash)
    if exists(tag):
        with tempfile.TemporaryDirectory(prefix="zgz-sstp-existing-") as work:
            fetch(Path(work), tag, commit, expected_hash)
        print("Existing authenticated SSTP dependency snapshot; not overwritten.")
        return
    with tempfile.TemporaryDirectory(prefix="zgz-sstp-publish-") as work:
        repo = Path(work)
        run("git", "init", "--initial-branch=dependencies", repo)
        for name in sorted(names):
            shutil.copyfile(directory / name, repo / name)
        run("git", "-C", repo, "add", "-f", "--", ".")
        # Generated binary storage, not a source contribution or release tag.
        run("git", "-C", repo, "-c", "user.name=github-actions[bot]", "-c",
            "user.email=41898282+github-actions[bot]@users.noreply.github.com",
            "commit", "--no-gpg-sign", "-m", "Store authenticated SSTP dependency " + tag)
        run("gh", "auth", "setup-git", "--hostname", "github.com")
        run("git", "-C", repo, "push", remote(), "HEAD:refs/heads/" + branch(tag))
    # Read the remote copy back and authenticate it, not just the local tree.
    with tempfile.TemporaryDirectory(prefix="zgz-sstp-readback-") as work:
        fetch(Path(work), tag, commit, expected_hash)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for command in ("fetch", "publish"):
        sub.add_parser(command).add_argument("directory", type=Path)
    sub.add_parser("migrate")
    args = parser.parse_args()
    if args.command == "publish":
        if os.environ.get("GITHUB_REPOSITORY") != REPO:
            raise ValueError("Unexpected repository for SSTP publication")
        tag, commit = os.environ["GITHUB_REF_NAME"], os.environ["GITHUB_SHA"]
        if os.environ.get("GITHUB_REF") != "refs/tags/" + tag:
            raise ValueError("SSTP publication requires a signed-tag build")
        publish(args.directory, tag, commit, STAGE["digest"](regular(args.directory / "SHA256SUMS")))
        return
    value = pin()
    tag, commit, digest = value["tag"], value["commit"], value["manifest_sha256"]
    if args.command == "fetch":
        fetch(args.directory, tag, commit, digest)
    else:
        if os.environ.get("GITHUB_REPOSITORY") != REPO or os.environ.get("GITHUB_REF") != "refs/heads/master":
            raise ValueError("SSTP migration requires the upstream default branch")
        with tempfile.TemporaryDirectory(prefix="zgz-sstp-migration-") as work:
            if exists(tag):
                fetch(Path(work), tag, commit, digest)
            else:
                run("gh", "release", "download", tag, "--repo", REPO, "--dir", work, "--pattern", "*")
                publish(Path(work), tag, commit, digest)


if __name__ == "__main__":
    main()
