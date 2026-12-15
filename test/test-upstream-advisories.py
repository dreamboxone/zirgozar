#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
import importlib.util
import json
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("advisories", ROOT / "build/check-upstream-advisories.py")
monitor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(monitor)


class AdvisoryTests(unittest.TestCase):
    def test_inventory(self):
        repos = monitor.repositories(ROOT)
        self.assertEqual(len(repos), 10)
        self.assertEqual(repos["aether"], "CluvexStudio/Aether")
        self.assertEqual(repos["xray"], "XTLS/Xray-core")

    def test_multiple_pages_and_empty_result(self):
        first = {"ghsa_id": "GHSA-abcd-efgh-2345", "state": "published",
                 "severity": "high", "vulnerabilities": [{"vulnerable_version_range": "< 2"}]}
        second = {"ghsa_id": "GHSA-2345-abcd-efgh", "state": "published", "severity": None}
        with patch.object(subprocess, "check_output", return_value=json.dumps([[first], [second, first]])) as fetch:
            result = monitor.fetch_advisories("example/project")
            self.assertEqual(len(result), 2)
            self.assertEqual(result[0]["severity"], "unknown")
            self.assertEqual(result[1]["severity"], "high")
            self.assertEqual(result[1]["vulnerabilities"], first["vulnerabilities"])
            self.assertIn("--paginate", fetch.call_args.args[0])
            self.assertIn("state=published", fetch.call_args.args[0][-1])
        with patch.object(subprocess, "check_output", return_value="[[]]"):
            self.assertEqual(monitor.fetch_advisories("example/project"), [])

    def test_malformed_response_is_not_empty_success(self):
        for body in ("{}", "[]", "[{}]", "[[null]]", '[[{"ghsa_id":"invalid"}]]', "not JSON"):
            with self.subTest(body=body), patch.object(subprocess, "check_output", return_value=body):
                with self.assertRaises(ValueError):
                    monitor.fetch_advisories("example/project")

    def test_lookup_failure_keeps_other_results(self):
        with patch.object(monitor, "fetch_advisories", side_effect=[
            subprocess.CalledProcessError(1, ["gh"]), [],
        ]):
            report = monitor.collect({"a": "example/a", "b": "example/b"})
        self.assertEqual(report[0]["status"], "unavailable")
        self.assertNotIn("advisories", report[0])
        self.assertEqual(report[1]["status"], "checked")
        self.assertEqual(report[1]["advisories"], [])


if __name__ == "__main__":
    unittest.main()
