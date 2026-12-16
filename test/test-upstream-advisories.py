#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
import contextlib
import io
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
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


    def test_cli_records_partial_failure(self):
        advisory = {"ghsa_id": "GHSA-abcd-efgh-2345", "severity": "high"}
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "report.json"
            with patch.object(sys, "argv", ["monitor", str(output)]), \
                    patch.object(monitor, "repositories", return_value={"a": "test/a", "b": "test/b"}), \
                    patch.object(monitor, "fetch_advisories", side_effect=[[advisory], OSError("offline")]):
                stdout = io.StringIO()
                with contextlib.redirect_stdout(stdout):
                    self.assertEqual(monitor.main(), 1)
                report = json.loads(output.read_text())
                self.assertEqual([x["status"] for x in report["components"]], ["checked", "unavailable"])
                self.assertIn("GHSA-abcd-efgh-2345 (high)", stdout.getvalue())
                self.assertIn("b: advisory lookup unavailable", stdout.getvalue())
                self.assertIn("installed versions not evaluated", report["scope"])
            with patch.object(sys, "argv", ["monitor", str(output)]), \
                    patch.object(monitor, "repositories", return_value={"a": "test/a"}), \
                    patch.object(monitor, "fetch_advisories", return_value=[]), \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(monitor.main(), 0)

    def test_inventory_rejects_bad_sources(self):
        for records in ([], [{"bom-ref": "other"}],
                        [{"bom-ref": "runtime:core:x", "name": "x",
                          "externalReferences": [{"url": "https://example.invalid/x"}]}],
                        [{"bom-ref": "runtime:core:x", "name": "x",
                          "externalReferences": [{"url": "https://github.com/x"}]}]):
            with patch.object(monitor.runpy, "run_path",
                              return_value={"runtime_components": lambda *args, records=records: records}):
                with self.assertRaises(ValueError):
                    monitor.repositories(ROOT)
        invalid = {"ghsa_id": "GHSA-abcd-efgh-2345", "state": "draft"}
        with patch.object(subprocess, "check_output", return_value=json.dumps([[invalid]])):
            with self.assertRaisesRegex(ValueError, "Unexpected advisory state"):
                monitor.fetch_advisories("test/a")
        invalid.update(state="published", severity="unexpected")
        with patch.object(subprocess, "check_output", return_value=json.dumps([[invalid]])):
            self.assertEqual(monitor.fetch_advisories("test/a")[0]["severity"], "unknown")


if __name__ == "__main__":
    unittest.main()
