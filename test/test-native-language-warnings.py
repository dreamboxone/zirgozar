#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Check that AWK warning changes are compared without line-number noise."""
import importlib.util
from pathlib import Path
import unittest


SOURCE = Path(__file__).resolve().parents[1] / "build/check-native-languages.py"
spec = importlib.util.spec_from_file_location("check_native_languages", SOURCE)
native = importlib.util.module_from_spec(spec)
spec.loader.exec_module(native)


class WarningComparisonTests(unittest.TestCase):
    def test_line_moves_do_not_create_new_warnings(self):
        before = "gawk: parser.awk:10: warning: function `f': parameter `i' shadows global variable\n"
        after = "gawk: parser.awk:30: warning: function `f': parameter `i' shadows global variable\n"
        self.assertFalse(native.lint_warnings(after) - native.lint_warnings(before))

    def test_duplicate_warning_is_new(self):
        warning = "gawk: parser.awk:10: warning: function `f': parameter `i' shadows global variable\n"
        self.assertEqual(sum((native.lint_warnings(warning * 2) - native.lint_warnings(warning)).values()), 1)

    def test_real_lint_finding_fails_comparison(self):
        before = native.lint_parser(b"BEGIN { print 1 }\n", "")
        after = native.lint_parser(b"BEGIN { print x }\n", "")
        self.assertEqual(before.returncode, 0)
        self.assertEqual(after.returncode, 0)
        self.assertTrue(native.lint_warnings(after.stderr) - native.lint_warnings(before.stderr))


if __name__ == "__main__":
    unittest.main()
