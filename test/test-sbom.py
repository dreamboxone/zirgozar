#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import importlib.util
import io
import json
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from jsonschema.exceptions import RefResolutionError

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("sbom", ROOT / "build/generate-sbom.py")
sbom = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sbom)
VERSION = "5.0.1-r1"
ARCH = "x86_64"
REVISION = "a" * 40


def archive(files):
    result = io.BytesIO()
    with tarfile.open(fileobj=result, mode="w:gz") as tar:
        for name, data in files.items():
            entry = tarfile.TarInfo("./" + name)
            entry.size = len(data)
            tar.addfile(entry, io.BytesIO(data))
    return result.getvalue()


def ipk(name, arch, dependencies, payload):
    control = (f"Package: {name}\nVersion: {VERSION}\nArchitecture: {arch}\n"
               f"Depends: {', '.join(dependencies)}\n").encode()
    return archive({"debian-binary": b"2.0\n",
                    "control.tar.gz": archive({"control": control}),
                    "data.tar.gz": archive(payload)})


class InventoryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        self.payload = {
            sbom.AMNEZIA: b"binary",
            sbom.HEV: b"hev binary",
            sbom.HEV_NOTICE: b"MIT notices",
            "usr/share/zirgozar/client-manager/NOTICE": b"Upstream revision " + b"b" * 40,
            sbom.UI + "toml.js": b"/* smol-toml 1.9.1: upstream */",
            sbom.UI + "fonts/Vazirmatn.woff2": b"font1",
            sbom.UI + "fonts/OFL.txt": b"notice1",
            sbom.UI + "fonts/TwemojiCountryFlags.woff2": b"font2",
            sbom.UI + "fonts/TwemojiCountryFlags-LICENSE.md": b"notice2",
            "usr/share/zirgozar/psiphon-server-entries": b"public data",
        }
        self.requirements = ["dnsmasq-full", "nftables"]
        self.main_ipk = self.directory / f"zirgozar_{VERSION}_{ARCH}.ipk"
        self.main_ipk.write_bytes(ipk("zirgozar", ARCH, self.requirements, self.payload))
        self.main_apk = self.directory / f"zirgozar-{VERSION}.{ARCH}.apk"
        self.main_apk.write_bytes(b"test apk")
        self.go = patch.object(sbom, "go_build_info", return_value=("go1.26.10", []))
        self.go.start()
        self.addCleanup(self.go.stop)
        self.hev = patch.object(sbom, "hev_release", return_value=(
            "2.15.0", "hev-socks5-tproxy-linux-x86_64", sbom.digest(b"hev binary")))
        self.hev.start()
        self.addCleanup(self.hev.stop)

    def build(self, cores=()):
        return sbom.build_bom(self.directory, VERSION, [ARCH], self.requirements,
                              "AGPL-3.0-or-later", REVISION, cores=cores, smoke=True)

    def test_artifacts_dependencies_and_versions(self):
        bom = self.build()
        self.assertEqual(bom["specVersion"], "1.6")
        self.assertEqual(bom["compositions"][0]["aggregate"], "incomplete")
        components = {item["bom-ref"]: item for item in bom["components"]}
        for filename, *_ in sbom.expected_packages(VERSION, [ARCH]):
            item = components["artifact:" + filename]
            self.assertEqual(item["hashes"], sbom.hashes(sbom.file_digest(self.directory / filename)))
        for name in self.requirements:
            self.assertNotIn("version", components["openwrt:requirement:" + name])
        embedded = components["artifact:" + self.main_ipk.name]["components"]
        by_name = {item["name"]: item for item in embedded}
        self.assertEqual(by_name["smol-toml"]["version"], "1.9.1")
        self.assertNotIn("version", by_name["Vazirmatn"])
        self.assertEqual(by_name["zirgozar/amnezia"]["components"][0]["version"], "1.26.10")
        self.assertEqual(by_name["zirgozar/amnezia"]["hashes"], sbom.hashes(sbom.digest(b"binary")))
        hev = by_name["hev-socks5-tproxy"]
        self.assertEqual(hev["version"], "2.15.0")
        self.assertEqual(hev["hashes"], sbom.hashes(sbom.digest(b"hev binary")))
        self.assertEqual(hev["licenses"], [{"license": {"id": "MIT"}}])
        self.assertIn(sbom.prop("licenseNoticeSHA256", sbom.digest(b"MIT notices")), hev["properties"])
        self.assertTrue(hev["externalReferences"][1]["url"].endswith(
            "/releases/download/2.15.0/hev-socks5-tproxy-linux-x86_64"))
        self.assertEqual(len(bom["dependencies"]), 2)

    def test_invalid_hev_binary_or_missing_notice(self):
        for file in (sbom.HEV, sbom.HEV_NOTICE):
            payload = dict(self.payload)
            if file == sbom.HEV:
                payload[file] = b"modified binary"
            else:
                del payload[file]
            self.main_ipk.write_bytes(ipk("zirgozar", ARCH, self.requirements, payload))
            expected = "HEV binary digest mismatch" if file == sbom.HEV else "archive member"
            with self.subTest(file=file), self.assertRaisesRegex(ValueError, expected):
                self.build()

    def test_missing_and_unexpected_artifacts(self):
        self.main_apk.unlink()
        with self.assertRaisesRegex(ValueError, "missing="):
            self.build()
        self.main_apk.write_bytes(b"restored")
        (self.directory / "extra.apk").write_bytes(b"unexpected")
        with self.assertRaisesRegex(ValueError, "unexpected="):
            self.build()

    def test_dependency_mismatch(self):
        self.main_ipk.write_bytes(ipk("zirgozar", ARCH, ["wrong"], self.payload))
        with self.assertRaisesRegex(ValueError, "dependency mismatch"):
            self.build()

    def test_wrong_architecture(self):
        self.main_ipk.write_bytes(ipk("zirgozar", "wrong", self.requirements, self.payload))
        with self.assertRaisesRegex(ValueError, "identity mismatch"):
            self.build()

    def test_missing_bundled_component(self):
        del self.payload[sbom.AMNEZIA]
        self.main_ipk.write_bytes(ipk("zirgozar", ARCH, self.requirements, self.payload))
        with self.assertRaisesRegex(ValueError, "archive member"):
            self.build()

    def test_selectable_runtime_inventory(self):
        runtime = sbom.runtime_components(ROOT, ["xz"])
        by_ref = {item["bom-ref"]: item for item in runtime}
        self.assertEqual(len(by_ref), len(runtime))
        self.assertEqual(sum(ref.startswith("runtime:core:") for ref in by_ref), 10)
        self.assertEqual(by_ref["runtime:core:aether"]["externalReferences"],
                         [{"type": "vcs", "url": "https://github.com/CluvexStudio/Aether"}])
        self.assertIn("runtime:openwrt:openvpn-openssl", by_ref)
        self.assertIn("runtime:openwrt:haproxy", by_ref)
        self.assertIn("runtime:openwrt:strongswan-swanctl", by_ref)
        self.assertNotIn("runtime:openwrt:xz", by_ref)
        for item in runtime:
            self.assertEqual(item["scope"], "optional")
            self.assertNotIn("version", item)
            self.assertNotIn("hashes", item)
        bom = sbom.build_bom(self.directory, VERSION, [ARCH], self.requirements,
                             "AGPL-3.0-or-later", REVISION, smoke=True, runtime=runtime)
        self.assertTrue(set(by_ref).issubset({item["bom-ref"] for item in bom["components"]}))
        self.assertEqual(bom["compositions"][0]["aggregate"], "incomplete")

    def test_runtime_core_inventory_detects_new_core(self):
        root = self.directory / "fixture"
        source = root / "package/zirgozar/files/zgz-cores"
        source.parent.mkdir(parents=True)
        original = (ROOT / "package/zirgozar/files/zgz-cores").read_text(encoding="utf-8")
        source.write_text(original.replace('CORE_NAMES="', 'CORE_NAMES="new-core ', 1),
                          encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Review runtime core inventory"):
            sbom.runtime_components(root, [])

    def test_application_inventory_rejects_bundled_sstp(self):
        name = sbom.sstp_assets(ROOT)[0]
        (self.directory / name).write_bytes(b"unexpected SSTP package")

        with self.assertRaisesRegex(ValueError, "unexpected="):
            self.build()

    def test_independent_sstp_inventory(self):
        directory = self.directory / "sstp"
        directory.mkdir()

        for name in sbom.sstp_assets(ROOT):
            (directory / name).write_bytes(b"fixture")

        (directory / "sstp-client-1.0.22-r3-source.tar.gz").write_bytes(
            b"source"
        )

        bom = sbom.build_sstp_bom(directory, REVISION)

        self.assertEqual(len(bom["components"]), 80)
        self.assertEqual(
            bom["metadata"]["component"]["name"], "sstp-client"
        )

        (directory / "unexpected.apk").write_bytes(b"unexpected")

        with self.assertRaisesRegex(ValueError, "artifact mismatch"):
            sbom.build_sstp_bom(directory, REVISION)

    def test_independent_sstp_cli(self):
        directory = self.directory / "sstp"
        directory.mkdir()

        for name in sbom.sstp_assets(ROOT):
            (directory / name).write_bytes(name.encode())

        source = directory / "sstp-client-1.0.22-r3-source.tar.gz"
        source.write_bytes(b"source")

        schemas = self.directory / "schemas"
        schemas.mkdir()

        (schemas / "bom-1.6.schema.json").write_text(json.dumps({
            "$id": sbom.SCHEMA_URL,
            "type": "object",
            "required": ["bomFormat", "components"],
            "properties": {
                "bomFormat": {"const": "CycloneDX"},
                "components": {"minItems": 80, "maxItems": 80},
            },
        }))

        for filename in ("spdx.schema.json", "jsf-0.82.schema.json"):
            (schemas / filename).write_text(json.dumps({
                "$id": "https://example.invalid/" + filename
            }))

        args = [
            "generate-sbom.py", str(directory),
            "--schema-dir", str(schemas), "--sstp-only",
        ]

        with patch.object(sys, "argv", args):
            sbom.main()

        output = directory / "sstp-client.cdx.json"
        bom = json.loads(output.read_text())

        self.assertEqual(len(bom["components"]), 80)
        self.assertEqual(
            bom["metadata"]["component"]["name"], "sstp-client"
        )

        with patch.object(sys, "argv", args + ["--smoke-arch", ARCH]):
            with self.assertRaises(SystemExit):
                sbom.main()

        with self.assertRaisesRegex(ValueError, "Invalid SSTP source commit"):
            sbom.build_sstp_bom(directory, "invalid")

        source.unlink()
        source.symlink_to(self.main_ipk)

        with self.assertRaisesRegex(ValueError, "Invalid SSTP release asset"):
            sbom.build_sstp_bom(directory, REVISION)

    def test_sstp_release_inventory(self):
        names = sbom.sstp_assets(ROOT)
        self.assertEqual(len(names), 79)
        self.assertEqual(len(set(names)), 79)
        self.assertEqual(sum(".25.12.7." in n for n in names), 27)

        for name in names:
            (self.directory / name).write_bytes(b"fixture SSTP package")

        source_archive = self.directory / "sstp-client-1.0.22-r3-source.tar.gz"
        source_archive.write_bytes(b"fixture SSTP source")

        bom = sbom.build_bom(
            self.directory, VERSION, [ARCH], self.requirements,
            "AGPL-3.0-or-later", REVISION, smoke=True, sstp=names,
        )

        components = {item["bom-ref"]: item for item in bom["components"]}

        for name in names:
            item = components["artifact:" + name]
            self.assertEqual(item["version"], "1.0.22-r3")
            self.assertEqual(item["scope"], "optional")
            self.assertEqual(
                item["licenses"],
                [{"license": {"id": "GPL-2.0-or-later"}}],
            )
            self.assertEqual(
                item["hashes"],
                sbom.hashes(sbom.file_digest(self.directory / name)),
            )

        source = components["artifact:" + source_archive.name]
        self.assertEqual(
            source["hashes"],
            sbom.hashes(sbom.file_digest(source_archive)),
        )

        source_archive.unlink()

        with self.assertRaisesRegex(ValueError, "missing="):
            sbom.build_bom(
                self.directory, VERSION, [ARCH], self.requirements,
                "AGPL-3.0-or-later", REVISION, smoke=True, sstp=names,
            )

        source_archive.write_bytes(b"fixture SSTP source")

        (self.directory / names[0]).unlink()

        with self.assertRaisesRegex(ValueError, "missing="):
            sbom.build_bom(
                self.directory, VERSION, [ARCH], self.requirements,
                "AGPL-3.0-or-later", REVISION, smoke=True, sstp=names,
            )

    def test_optional_core_archives(self):
        cores = [("core", "v1.0", "https://example.org/core", "core.zip", "core-source.tar.gz")]
        (self.directory / "core.zip").write_bytes(b"core")
        with self.assertRaisesRegex(ValueError, "missing="):
            self.build(cores)
        (self.directory / "core-source.tar.gz").write_bytes(b"source")
        core = next(c for c in self.build(cores)["components"] if c["bom-ref"] == "core:core")
        self.assertEqual(len(core["components"]), 2)
        self.assertEqual(core["components"][0]["hashes"], sbom.hashes(sbom.digest(b"core")))

    def test_cli_writes_inventory_only_after_local_schema_validation(self):
        schemas = self.directory / "schemas"
        schemas.mkdir()
        schema_path = schemas / "bom-1.6.schema.json"
        spdx = "https://example.org/spdx.schema.json"
        (schemas / "spdx.schema.json").write_text(json.dumps({
            "$id": spdx, "const": "CycloneDX",
        }), encoding="utf-8")
        (schemas / "jsf-0.82.schema.json").write_text(json.dumps({
            "$id": "https://example.org/jsf-0.82.schema.json",
        }), encoding="utf-8")

        def schema(reference):
            schema_path.write_text(json.dumps({
                "$id": sbom.SCHEMA_URL, "required": ["bomFormat"],
                "properties": {"bomFormat": {"$ref": reference}},
            }), encoding="utf-8")

        output = self.directory / "zirgozar.cdx.json"
        args = ["generate-sbom.py", str(self.directory), "--schema-dir",
                str(schemas), "--smoke-arch", ARCH]
        manifest = (VERSION, [ARCH], self.requirements, "AGPL-3.0-or-later")
        with patch.object(sbom, "package_manifest", return_value=manifest), patch.object(sys, "argv", args):
            schema("https://example.org/unpinned.schema.json")
            with self.assertRaisesRegex(RefResolutionError, "Unpinned schema reference"):
                sbom.main()
            self.assertFalse(output.exists())

            schema(spdx)
            sbom.main()
            bom = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual(bom["bomFormat"], "CycloneDX")
            self.assertEqual(bom["specVersion"], "1.6")

    def test_package_manifest_rejects_invalid_release_inputs(self):
        config = self.directory / "build"
        config.mkdir()
        matrix = config / "ci-architectures.json"
        declarations = config / "packages.inc.sh"
        release = 'VERSION=5.0.1\nRELEASE=1\nLICENSE=AGPL-3.0-or-later\n'
        matrix.write_text(json.dumps([ARCH]), encoding="utf-8")
        declarations.write_text(release + 'ZGZ_DEPS="dnsmasq-full nftables"\n', encoding="utf-8")
        self.assertEqual(sbom.package_manifest(self.directory),
                         (VERSION, [ARCH], self.requirements, "AGPL-3.0-or-later"))

        matrix.write_text(json.dumps([ARCH, ARCH]), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Invalid architecture manifest"):
            sbom.package_manifest(self.directory)
        matrix.write_text(json.dumps([ARCH]), encoding="utf-8")
        declarations.write_text(release + 'ZGZ_DEPS="nftables nftables"\n', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Invalid declared dependency list"):
            sbom.package_manifest(self.directory)
        declarations.write_text(release.replace("5.0.1", "invalid"), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Invalid package version"):
            sbom.package_manifest(self.directory)


if __name__ == "__main__":
    unittest.main()
