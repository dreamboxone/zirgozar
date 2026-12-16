#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
set -eu
# The generated libFuzzer driver imports the target as a library.
sed -i "s/^package main$/package amnezia/" ./*.go
compile_native_go_fuzzer_v2 . FuzzDecodeLink fuzz_decode_link
test -x "$OUT/fuzz_decode_link"
