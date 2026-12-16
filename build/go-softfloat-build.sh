#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
# Supplemental Go builds need project-specific version/compatibility linker
# flags. Do not silently override a caller's GOFLAGS linker setting.
set -eu
required=${1?expected required linker flags (may be empty)}
shift
effective=$(go env GOFLAGS)
if [ "${ZGZ_GO_LDFLAGS+x}" = x ]; then
    extra=$ZGZ_GO_LDFLAGS
else
    case "$effective" in
        *-ldflags*) echo 'Set ZGZ_GO_LDFLAGS explicitly for supplemental linker flags.' >&2; exit 2 ;;
    esac
    if [ -n "$effective" ]; then extra=; else extra='-s -w'; fi
fi
if [ -n "$required" ] && [ -n "$extra" ]; then
    flags="$required $extra"
else
    flags="$required$extra"
fi
exec go build "-ldflags=$flags" "$@"
