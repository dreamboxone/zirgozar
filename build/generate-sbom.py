#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Build a scoped CycloneDX inventory of the final release artifacts."""

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REPO = "https://github.com/dreamboxone/zirgozar"
SCHEMA_URL = "http://cyclonedx.org/schema/bom-1.6.schema.json"
UI = "www/luci-static/resources/zirgozar/"
AMNEZIA = "usr/libexec/zirgozar/zgz-amnezia"
HEV = "usr/libexec/zirgozar/hev-socks5-tproxy"
HEV_NOTICE = "usr/share/zirgozar/hev.LICENSE"
HEV_SOURCE = "https://github.com/heiher/hev-socks5-tproxy"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def hashes(value):
    return [{"alg": "SHA-256", "content": value}]


def prop(name, value):
    return {"name": "zirgozar:" + name, "value": str(value)}


def component(ref, name, kind="application", version=None, sha256=None,
              license_id=None, source=None, properties=()):
    result = {"bom-ref": ref, "type": kind, "name": name}
    if version is not None:
        result["version"] = version
    if sha256 is not None:
        result["hashes"] = hashes(sha256)
    if license_id:
        result["licenses"] = [{"license": {"id": license_id}}]
    if source:
        result["externalReferences"] = [{"type": "vcs", "url": source}]
    if properties:
        result["properties"] = list(properties)
    return result


def assignment(text, name):
    matches = re.findall(r"^" + re.escape(name) + r'=(?:"([^"\n]*)"|([^\s"\n]+))$', text, re.M)
    if len(matches) != 1:
        raise ValueError(f"Expected exactly one literal assignment for {name}")
    return matches[0][0] or matches[0][1]


def package_manifest(root):
    source = (root / "build/packages.inc.sh").read_text(encoding="utf-8")
    version = assignment(source, "VERSION") + "-r" + assignment(source, "RELEASE")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+", version):
        raise ValueError("Invalid package version")
    architectures = json.loads((root / "build/ci-architectures.json").read_text())
    if (not architectures or len(set(architectures)) != len(architectures)
            or not all(re.fullmatch(r"[a-z0-9_+-]+", a) for a in architectures)):
        raise ValueError("Invalid architecture manifest")
    deps = assignment(source, "ZGZ_DEPS").split()
    if not deps or len(set(deps)) != len(deps):
        raise ValueError("Invalid declared dependency list")
    return version, architectures, deps, assignment(source, "LICENSE")


def member_bytes(archive, name):
    matches = [item for item in archive.getmembers()
               if item.name.removeprefix("./") == name]
    if len(matches) != 1 or not matches[0].isfile():
        raise ValueError(f"Missing, duplicate or non-regular archive member: {name}")
    with archive.extractfile(matches[0]) as stream:
        return stream.read()


def control_fields(raw):
    fields = {}
    for line in raw.decode("utf-8").splitlines():
        if line.startswith((" ", "\t")) or not line:
            continue
        key, sep, value = line.partition(":")
        if not sep or key in fields:
            raise ValueError("Invalid IPK control metadata")
        fields[key] = value.strip()
    return fields


def read_ipk(path, name, version, arch, requirements):
    with tarfile.open(path, "r:gz") as outer:
        if member_bytes(outer, "debian-binary").strip() != b"2.0":
            raise ValueError(f"Unexpected IPK format: {path.name}")
        with tarfile.open(fileobj=io.BytesIO(member_bytes(outer, "control.tar.gz")),
                          mode="r:gz") as control:
            fields = control_fields(member_bytes(control, "control"))
        expected = {"Package": name, "Version": version, "Architecture": arch}
        if any(fields.get(key) != value for key, value in expected.items()):
            raise ValueError(f"IPK identity mismatch: {path.name}")
        declared = [value.strip() for value in fields.get("Depends", "").split(",")]
        if sorted(declared) != sorted(requirements):
            raise ValueError(f"IPK dependency mismatch: {path.name}")
        return member_bytes(outer, "data.tar.gz")


def go_build_info(binary):
    # Inspect build metadata without executing a target-architecture binary.
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "helper"
        path.write_bytes(binary)
        env = dict(os.environ, GOTOOLCHAIN="local", GOENV="off",
                   GOWORK="off", GOPROXY="off", GOSUMDB="off")
        output = subprocess.check_output(
            ["go", "version", "-m", str(path)], text=True, env=env, timeout=30)
    lines = output.splitlines()
    if not lines:
        raise ValueError("Missing Go build information")
    version = lines[0].rsplit(": ", 1)[-1]
    if not re.fullmatch(r"go[0-9][A-Za-z0-9.+-]*", version):
        raise ValueError("Unrecognized Go toolchain version")
    records = [line.strip().split("\t") for line in lines[1:]]
    if not any(row[:2] == ["mod", "zirgozar/amnezia"] for row in records):
        raise ValueError("Unexpected Go module in Amnezia helper")
    dependencies = []
    for row in records:
        if row[0] == "=>":
            raise ValueError("Review replaced Go modules before publishing the SBOM")
        if row[0] == "dep":
            if len(row) not in (3, 4) or not row[2]:
                raise ValueError("Invalid Go dependency metadata")
            dependencies.append(row[1:])
    return version, dependencies


def hev_release(arch):
    metadata = subprocess.check_output(
        ["sh", str(ROOT / "build/fetch-hev.sh"), arch, "--metadata"],
        text=True, timeout=10)
    version, asset_arch, expected = metadata.split()
    return version, f"hev-socks5-tproxy-linux-{asset_arch}", expected


def embedded_components(payload, arch, version):
    prefix = "embedded:" + arch + ":"
    with tarfile.open(fileobj=io.BytesIO(payload), mode="r:gz") as archive:
        def shipped(name):
            return member_bytes(archive, name)

        binary = shipped(AMNEZIA)
        go_version, modules = go_build_info(binary)
        runtime = component(prefix + "go-stdlib", "Go standard library", "library",
                            version=go_version.removeprefix("go"),
                            source="https://github.com/golang/go",
                            properties=[prop("evidence", "Go executable build information")])
        helper = component(prefix + "amnezia", "zirgozar/amnezia",
                           version=version, sha256=digest(binary), source=REPO,
                           properties=[prop("path", AMNEZIA), prop("architecture", arch)])
        helper["components"] = [runtime]
        for module in modules:
            path, mod_version, *checksum = module
            properties = [prop("evidence", "Go executable build information")]
            if checksum:
                properties.append(prop("go:moduleChecksum", checksum[0]))
            helper["components"].append(component(prefix + "go:" + path, path,
                                                  "library", version=mod_version,
                                                  properties=properties))
        hev_version, hev_asset, expected = hev_release(arch)
        hev_digest = digest(shipped(HEV))
        if hev_digest != expected:
            raise ValueError(f"HEV binary digest mismatch for {arch}")
        hev = component(prefix + "hev-socks5-tproxy", "hev-socks5-tproxy",
                        version=hev_version, sha256=hev_digest,
                        license_id="MIT", source=HEV_SOURCE, properties=[
                            prop("path", HEV),
                            prop("architecture", arch),
                            prop("licenseNotice", HEV_NOTICE),
                            prop("licenseNoticeSHA256", digest(shipped(HEV_NOTICE))),
                        ])
        hev["externalReferences"].append({
            "type": "distribution",
            "url": f"{HEV_SOURCE}/releases/download/{hev_version}/{hev_asset}",
            "hashes": hashes(expected),
        })
        notice_path = "usr/share/zirgozar/client-manager/NOTICE"
        notice = shipped(notice_path)
        revision = re.search(rb"Upstream revision ([0-9a-f]{40})", notice)
        if not revision:
            raise ValueError("Missing client-manager upstream revision")
        clients = component(prefix + "client-manager", "luci-app-client-manager",
                            version=revision.group(1).decode("ascii"),
                            license_id="Apache-2.0",
                            source="https://github.com/nightcodex7/luci-app-client-manager",
                            properties=[prop("evidence", notice_path),
                                        prop("noticeSHA256", digest(notice)),
                                        prop("modification", "Adapted for Zirgozar")])
        toml_path = UI + "toml.js"
        toml = shipped(toml_path)
        toml_version = re.search(rb"smol-toml ([0-9]+\.[0-9]+\.[0-9]+):", toml)
        if not toml_version:
            raise ValueError("Missing smol-toml version")
        parser = component(prefix + "smol-toml", "smol-toml", "library",
                           version=toml_version.group(1).decode("ascii"),
                           sha256=digest(toml), license_id="BSD-3-Clause",
                           source="https://github.com/squirrelchat/smol-toml",
                           properties=[prop("path", toml_path)])
        fonts = []
        for name, file, license_file, license_id, source in (
            ("Vazirmatn", "Vazirmatn.woff2", "OFL.txt", "OFL-1.1",
             "https://github.com/rastikerdar/vazirmatn"),
            ("Twemoji Country Flags", "TwemojiCountryFlags.woff2",
             "TwemojiCountryFlags-LICENSE.md", None,
             "https://github.com/TalkJS/country-flag-emoji-polyfill"),
        ):
            path = UI + "fonts/" + file
            license_path = UI + "fonts/" + license_file
            fonts.append(component(prefix + file, name, "file",
                                   sha256=digest(shipped(path)), license_id=license_id,
                                   source=source,
                                   properties=[prop("path", path),
                                               prop("licenseNotice", license_path),
                                               prop("licenseNoticeSHA256", digest(shipped(license_path))),
                                               prop("versionStatus", "not recorded")]))
        data_path = "usr/share/zirgozar/psiphon-server-entries"
        data = component(prefix + "psiphon-entries", "Psiphon server entries", "data",
                         sha256=digest(shipped(data_path)),
                         properties=[prop("path", data_path),
                                     prop("versionStatus", "not recorded")])
    return [helper, hev, clients, parser, *fonts, data]


def core_specs(root):
    source = (root / "package/zirgozar/files/zgz-cores").read_text(encoding="utf-8")
    specs = []
    for name, tag_var, repo, archive in (
        ("warp-plus", "WARPPLUS_SOFTFLOAT_TAG", "bepass-org/warp-plus",
         "warp-plus_linux-arm-softfloat.zip"),
        ("vwarp", "VWARP_SOFTFLOAT_TAG", "voidr3aper-anon/Vwarp",
         "vwarp_linux-arm-softfloat.zip"),
        ("sing-box-lx", "LX_SOFTFLOAT_TAG", "Leadaxe/sing-box-lx",
         "sing-box-{version}-linux-arm-softfloat.tar.gz"),
        ("aether", "AETHER_SOFTFLOAT_TAG", "CluvexStudio/Aether",
         "aether-linux-arm-softfloat.tar.gz"),
    ):
        tag = assignment(source, tag_var)
        if not re.fullmatch(r"v[0-9][A-Za-z0-9.+-]*", tag):
            raise ValueError(f"Invalid release tag for {name}")
        specs.append((name, tag, "https://github.com/" + repo,
                      archive.format(version=tag.removeprefix("v")),
                      name + "_arm-softfloat-source.tar.gz"))
    return specs


def runtime_components(root, requirements):
    """Inventory selectable components, not installed or bundled versions."""
    source = (root / "package/zirgozar/files/zgz-cores").read_text(encoding="utf-8")
    upstream = {
        "xray": "XRAY_REPO",
        "xray-patterniha": "PATTERNIHA_REPO",
        "sing-box": "SINGBOX_REPO",
        "sing-box-lx": "LX_REPO",
        "geoview": "GEOVIEW_REPO",
        "warp-plus": "WARPPLUS_REPO",
        "vwarp": "VWARP_REPO",
        "aether": "AETHER_REPO",
        "mihomo": "MIHOMO_REPO",
        "sslocal": "SSRUST_REPO",
    }
    package_cores = {"openvpn", "haproxy"}
    names = assignment(source, "CORE_NAMES").split()
    if len(names) != len(set(names)) or set(names) != set(upstream) | package_cores:
        raise ValueError("Review runtime core inventory against CORE_NAMES")
    result = []
    for name, variable in sorted(upstream.items()):
        repository = assignment(source, variable)
        if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
            raise ValueError(f"Invalid runtime core repository: {name}")
        item = component("runtime:core:" + name, name,
                         source="https://github.com/" + repository,
                         properties=[
                             prop("relationship", "optional runtime engine or utility"),
                             prop("versionStatus", "selected at runtime; not resolved"),
                             prop("evidence", "package/zirgozar/files/zgz-cores"),
                         ])
        item["scope"] = "optional"
        result.append(item)

    # Explicit package names selected by zgz-deps or zgz-cores.
    # Router firmware, transitive packages and user-installed tools may differ.
    optional_packages = {
        "xl2tpd", "ppp-mod-pppol2tp", "ucode-mod-socket",
        "strongswan-default", "strongswan-swanctl", "ppp-mod-pptp",
        "kmod-mppe", "sstp-client", "libopenssl-legacy",
        "strongswan-mod-openssl", "strongswan-mod-eap-identity",
        "strongswan-mod-eap-mschapv2", "strongswan-mod-md4",
        "strongswan-mod-eap-md5", "kmod-xfrm-interface", "kmod-crypto-gcm",
        "kmod-crypto-seqiv", "wireguard-tools", "kmod-wireguard", "haproxy",
        "iptables-mod-tproxy", "iptables-mod-conntrack-extra",
        "openvpn-openssl", "openvpn-mbedtls", "openvpn-wolfssl", "xz",
    }
    for name in sorted(optional_packages - set(requirements)):
        item = component("runtime:openwrt:" + name, name, "library", properties=[
            prop("relationship", "optional OpenWrt package"),
            prop("versionStatus", "resolved by target router; not bundled"),
            prop("evidence", "package/zirgozar/files/zgz-deps and zgz-cores"),
        ])
        item["scope"] = "optional"
        result.append(item)
    return result


def expected_packages(version, architectures):
    result = []
    for arch in architectures:
        result.append((f"zirgozar-{version}.{arch}.apk", "zirgozar", arch, "apk"))
        result.append((f"zirgozar_{version}_{arch}.ipk", "zirgozar", arch, "ipk"))
    return result


def sstp_assets(root):
    collector = runpy.run_path(str(root / "build/collect-sstp.py"))
    expected = collector["expected_assets"]()
    return sorted(name for names in expected.values() for name in names)


def sstp_component(directory, filename):
    match = re.fullmatch(
        r"sstp-client-1\.0\.22-r3\.(25\.12\.[67])\.([a-z0-9_-]+)\.apk",
        filename,
    )
    if match:
        release, arch, fmt = match[1], match[2], "apk"
    else:
        match = re.fullmatch(
            r"sstp-client_1\.0\.22-r3_24\.10\.6_([a-z0-9_-]+)\.ipk",
            filename,
        )
        if not match:
            raise ValueError(f"Invalid SSTP asset: {filename}")
        release, arch, fmt = "24.10.6", match[1], "ipk"

    item = component(
        "artifact:" + filename,
        filename,
        version="1.0.22-r3",
        sha256=file_digest(directory / filename),
        license_id="GPL-2.0-or-later",
        source="https://gitlab.com/sstp-project/sstp-client",
        properties=[
            prop("packageName", "sstp-client"),
            prop("architecture", arch),
            prop("openwrtRelease", release),
            prop("format", fmt),
            prop("tlsPolicy", "1"),
            prop("upstreamCommit", "bc803ece45b25fa707f64f3903c07a48bdfae115"),
            prop("relationship", "optional patched SSTP package"),
            prop("dependencyStatus", "transitive inventory not resolved"),
        ],
    )
    item["scope"] = "optional"
    return item


def build_bom(directory, version, architectures, requirements, license_id,
              revision, cores=(), smoke=False, runtime=(), sstp=(), complete=()):
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("Expected the exact Git source commit")
    packages = expected_packages(version, architectures)
    expected = {item[0] for item in packages}
    expected.update(file for spec in cores for file in spec[3:])
    expected.update(sstp)
    expected.update(row["asset"] for row in complete)
    sstp_source = "sstp-client-1.0.22-r3-source.tar.gz"
    if sstp:
        expected.add(sstp_source)
    found = {p.name for p in directory.iterdir()
             if p.name.endswith((".apk", ".ipk", ".zip", ".tar.gz"))}
    if found != expected:
        raise ValueError(f"Release artifact mismatch: missing={sorted(expected-found)} "
                         f"unexpected={sorted(found-expected)}")
    if any(not (directory / name).is_file() or (directory / name).is_symlink()
           for name in expected):
        raise ValueError("Expected regular release files")

    components = list(runtime)
    components.extend(sstp_component(directory, name) for name in sstp)
    if sstp:
        components.append(component(
            "artifact:" + sstp_source,
            sstp_source,
            "file",
            sha256=file_digest(directory / sstp_source),
            properties=[
                prop("archiveRole", "corresponding source"),
                prop("upstreamVersion", "1.0.22"),
                prop("packageRevision", "3"),
            ],
        ))
    dependencies = []
    root_ref = "release:zirgozar:" + version
    root = component(root_ref, "Zirgozar", version=version, source=REPO,
                     license_id=license_id, properties=[
                         prop("sourceCommit", revision),
                         prop("inventoryScope", "single architecture CI fixture" if smoke
                              else "published packages and supplemental core archives"),
                         prop("coverage", "incomplete; see docs/security/sbom.md"),
                     ])
    dep_refs = ["openwrt:requirement:" + name for name in requirements]
    for name, ref in zip(requirements, dep_refs, strict=True):
        components.append(component(ref, name, "library", properties=[
            prop("relationship", "declared OpenWrt package requirement"),
            prop("versionStatus", "resolved by the target router; not embedded in native application packages"),
        ]))
    main_refs = {}
    bundled = {}
    for arch in architectures:
        ipk_name = f"zirgozar_{version}_{arch}.ipk"
        data = read_ipk(directory / ipk_name, "zirgozar", version, arch, requirements)
        bundled[arch] = embedded_components(data, arch, version)
        main_refs[arch] = "artifact:" + ipk_name

    for filename, name, arch, fmt in packages:
        ref = "artifact:" + filename
        evidence = ("IPK control metadata" if fmt == "ipk" else
                    "shared APK/IPK packaging manifest; IPK metadata cross-check")
        item = component(ref, filename, version=version,
                         sha256=file_digest(directory / filename),
                         license_id=license_id, source=REPO, properties=[
                             prop("packageName", name), prop("architecture", arch),
                             prop("format", fmt), prop("dependencyEvidence", evidence),
                         ])
        if fmt == "ipk":
            item["components"] = bundled[arch]
        else:
            item["properties"].append(prop("embeddedComponentEvidence", main_refs[arch]))
        dependencies.append({"ref": ref, "dependsOn": dep_refs})
        components.append(item)

    for row in complete:
        filename = row["asset"]
        components.append(component(
            "artifact:" + filename, filename, "file", version=version,
            sha256=file_digest(directory / filename), properties=[
                prop("archiveRole", "extract-only complete native dependency carrier"),
                prop("openwrtRelease", row["release"]),
                prop("target", row["target"]), prop("architecture", row["arch"]),
                prop("kernelABI", row["kernel"]),
                prop("inventoryScope", "outer carrier only; inner dependencies not enumerated here"),
            ]))

    for name, tag, repo, binary, source in cores:
        item = component("core:" + name, name, version=tag, source=repo, properties=[
            prop("relationship", "optional separately distributed ARM core"),
            prop("dependencyStatus", "transitive inventory not resolved"),
        ])
        item["components"] = [
            component("artifact:" + file, file, "file",
                      sha256=file_digest(directory / file),
                      properties=[prop("archiveRole", role)])
            for file, role in ((binary, "binary"), (source, "source"))
        ]
        components.append(item)

    return {
        "$schema": SCHEMA_URL,
        "bomFormat": "CycloneDX",
        "specVersion": "1.6",
        "version": 1,
        "metadata": {"component": root},
        "components": components,
        "dependencies": dependencies,
        "compositions": [{"aggregate": "incomplete", "assemblies": [root_ref]}],
    }


def build_sstp_bom(directory, revision):
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("Invalid SSTP source commit")

    version = runpy.run_path(
        str(ROOT / "build/build-sstp-targets.py")
    )["VERSION"]

    packages = sstp_assets(ROOT)
    source = f"sstp-client-{version}-source.tar.gz"
    expected = set(packages) | {source}

    found = {
        p.name for p in directory.iterdir()
        if p.name.endswith((".apk", ".ipk", ".tar.gz", ".zip"))
    }

    if found != expected:
        raise ValueError("Independent SSTP artifact mismatch")

    for name in expected:
        path = directory / name
        if path.is_symlink() or not path.is_file():
            raise ValueError("Invalid SSTP release asset")

    root_ref = "release:sstp-client:" + version
    components = [
        sstp_component(directory, name) for name in packages
    ]

    components.append(component(
        "artifact:" + source, source, "file",
        sha256=file_digest(directory / source),
        properties=[prop("archiveRole", "corresponding source")],
    ))

    return {
        "$schema": SCHEMA_URL,
        "bomFormat": "CycloneDX",
        "specVersion": "1.6",
        "version": 1,
        "metadata": {
            "component": component(
                root_ref, "sstp-client", version=version,
                license_id="GPL-2.0-or-later",
                source="https://gitlab.com/sstp-project/sstp-client",
                properties=[prop("sourceCommit", revision)],
            )
        },
        "components": components,
        "compositions": [
            {"aggregate": "incomplete", "assemblies": [root_ref]}
        ],
    }


def validate_schema(bom, directory):
    # The caller supplies the pinned local schema files. Never resolve a
    # reference over the network during validation.
    from jsonschema import Draft7Validator, RefResolver

    schemas = {}
    for name in ("bom-1.6.schema.json", "spdx.schema.json", "jsf-0.82.schema.json"):
        value = json.loads((directory / name).read_text(encoding="utf-8"))
        schemas[value["$id"]] = value

    def reject(uri):
        raise ValueError(f"Unpinned schema reference: {uri}")

    schema = schemas[SCHEMA_URL]
    resolver = RefResolver.from_schema(schema, store=schemas,
                                       handlers={"http": reject, "https": reject,
                                                 "file": reject})
    Draft7Validator(schema, resolver=resolver).validate(bom)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--schema-dir", required=True, type=Path)
    parser.add_argument("--smoke-arch", help="Validate one CI architecture without optional archives")
    parser.add_argument("--sstp-only", action="store_true")
    args = parser.parse_args()

    if args.sstp_only:
        if args.smoke_arch:
            parser.error("SSTP inventory requires the complete matrix")
        revision = subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True
        ).strip()
        bom = build_sstp_bom(args.directory, revision)
        validate_schema(bom, args.schema_dir)
        output = args.directory / "sstp-client.cdx.json"
        output.write_text(json.dumps(bom, indent=2) + "\n")
        return
    version, architectures, requirements, license_id = package_manifest(ROOT)
    if args.smoke_arch:
        if args.smoke_arch not in architectures:
            parser.error("Unknown smoke architecture")
        architectures = [args.smoke_arch]
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT,
                                       text=True, timeout=10).strip()
    complete = [] if args.smoke_arch else runpy.run_path(
        str(ROOT / "build/complete-release-assets.py"))["rows"](args.directory, version)
    bom = build_bom(args.directory, version, architectures, requirements, license_id,
                    revision, cores=[] if args.smoke_arch else core_specs(ROOT),
                    smoke=bool(args.smoke_arch),
                    runtime=runtime_components(ROOT, requirements),
                    sstp=[], complete=complete)
    if not args.smoke_arch:
        reference = args.directory / "sstp-release.json"
        if (reference.is_symlink() or not reference.is_file()
                or reference.read_bytes() !=
                (ROOT / "build/sstp-release.json").read_bytes()):
            raise ValueError("Missing or incorrect independent SSTP reference")

    validate_schema(bom, args.schema_dir)
    output = args.directory / "zirgozar.cdx.json"
    output.write_text(json.dumps(bom, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Validated CycloneDX 1.6 inventory: {output}")


if __name__ == "__main__":
    main()
