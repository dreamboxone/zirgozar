#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise resumable authenticated archive retrieval without a network."""

import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "build/fetch-pinned-archive.sh"


class FetchPinnedArchiveTests(unittest.TestCase):
    def test_interrupted_download_resumes_and_cached_archive_is_verified(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            archive = work / "sdk.tar.zst"
            tools = work / "bin"
            tools.mkdir()
            curl = tools / "curl"
            curl.write_text("""#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in -o) output=$2; shift 2 ;; *) shift ;; esac
done
count=$(cat "$TEST_COUNT" 2>/dev/null || echo 0)
count=$((count + 1))
printf '%s' "$count" > "$TEST_COUNT"
if [ "$count" -eq 1 ]; then
    printf 'abcde' > "$output"
    exit 28
fi
test "$(wc -c < "$output")" -eq 5 || exit 1
printf 'fghij' >> "$output"
""")
            curl.chmod(0o755)
            sleep = tools / "sleep"
            sleep.write_text("#!/bin/sh\nexit 0\n")
            sleep.chmod(0o755)
            env = dict(os.environ, PATH=str(tools) + ":" + os.environ["PATH"],
                       TEST_COUNT=str(work / "count"))
            digest = hashlib.sha256(b"abcdefghij").hexdigest()
            command = ["sh", str(SCRIPT), "https://example.invalid/sdk", digest, str(archive)]
            subprocess.run(command, env=env, check=True)
            self.assertEqual(archive.read_bytes(), b"abcdefghij")
            self.assertEqual((work / "count").read_text(), "2")
            subprocess.run(command, env=env, check=True)
            self.assertEqual((work / "count").read_text(), "2")

            archive.write_bytes(b"corrupt")
            (work / "count").write_text("1")
            (work / "sdk.tar.zst.part").write_bytes(b"abcde")
            subprocess.run(command, env=env, check=True)
            self.assertEqual(archive.read_bytes(), b"abcdefghij")

    def test_slow_primary_falls_back_to_pinned_mirror(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            tools = work / "bin"
            tools.mkdir()
            curl = tools / "curl"
            curl.write_text("""#!/bin/sh
for argument do
    case "$argument" in https://*) source=$argument ;; esac
done
printf '%s\n' "$source" >> "$TEST_SOURCES"
case "$source" in
    https://downloads.openwrt.org/*) exit 28 ;;
esac
while [ "$#" -gt 0 ]; do
    case "$1" in -o) output=$2; shift 2 ;; *) shift ;; esac
done
printf 'complete' > "$output"
""")
            curl.chmod(0o755)
            sleep = tools / "sleep"
            sleep.write_text("#!/bin/sh\nexit 0\n")
            sleep.chmod(0o755)
            env = dict(os.environ, PATH=str(tools) + ":" + os.environ["PATH"],
                       TEST_SOURCES=str(work / "sources"))
            archive = work / "sdk.tar.zst"
            digest = hashlib.sha256(b"complete").hexdigest()
            subprocess.run(["sh", str(SCRIPT),
                            "https://downloads.openwrt.org/releases/example/sdk.tar.zst",
                            digest, str(archive)], env=env, check=True)
            sources = (work / "sources").read_text().splitlines()
            self.assertEqual(sources[:4], [sources[0]] * 4)
            self.assertEqual(sources[4],
                             "https://mirror.math.princeton.edu/pub/openwrt/releases/example/sdk.tar.zst")
            self.assertEqual(archive.read_bytes(), b"complete")


if __name__ == "__main__":
    unittest.main()
