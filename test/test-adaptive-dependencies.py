#!/usr/bin/env python3
"""Keep the committed signature-verification dependency graph patched.

This regression guard is not a substitute for cargo audit's live advisory DB.
No dependency is downloaded or executed by this test (Python 3.11+).
"""
import pathlib
import tomllib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1] / "adaptive-engine"


class CryptoDependencies(unittest.TestCase):
    def test_all_locked_curve_versions_are_patched(self):
        lock = tomllib.loads((ROOT / "Cargo.lock").read_text())
        curves = [p for p in lock["package"] if p["name"] == "curve25519-dalek"]
        self.assertTrue(curves, "signature verification must not silently disappear")
        for package in curves:
            version = package["version"]
            self.assertNotIn("-", version, "require a patched stable release")
            self.assertGreaterEqual(tuple(map(int, version.split("."))), (5, 1, 0))
            self.assertEqual(
                package["source"],
                "registry+https://github.com/rust-lang/crates.io-index",
            )
            self.assertEqual(len(package["checksum"]), 64)

    def test_manifest_retains_security_floor(self):
        manifest = tomllib.loads((ROOT / "Cargo.toml").read_text())
        deps = manifest["dependencies"]
        self.assertEqual(deps["ed25519-dalek"]["version"], "3")
        self.assertEqual(deps["curve25519-dalek"]["version"], "5.1")
        for name in ("ed25519-dalek", "curve25519-dalek"):
            self.assertFalse(deps[name]["default-features"])


if __name__ == "__main__":
    unittest.main()
