#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors

set -eu
tag="${1:?usage: release-notes.sh vVERSION-rREVISION [notes-directory]}"
notes="${2:-.github/release-notes}"

choose_notes() {
	for base in "$tag" "${tag%-r*}"; do
		if [ -e "$notes/$base.fa.md" ] || [ -e "$notes/$base.en.md" ]; then
			[ -s "$notes/$base.fa.md" ] && [ -s "$notes/$base.en.md" ] || {
				printf 'Release %s needs both %s.fa.md and %s.en.md.\n' "$tag" "$base" "$base" >&2
				return 1
			}
			printf '%s\n' "$base"
			return 0
		fi
	done
	printf 'No Persian and English release notes were found for %s.\n' "$tag" >&2
	return 1
}

base="$(choose_notes)"
printf '## فارسی\n\n'
cat "$notes/$base.fa.md"
cat <<'EOF'

بستهٔ اصلی را بر اساس مدیر بسته انتخاب کنید: `.apk` برای OpenWrt 25.12
و `.ipk` برای OpenWrt 24.10 و 23.05. برای بستهٔ وابستگی‌های آفلاین،
معماری روتر (`DISTRIB_ARCH` در `/etc/openwrt_release`) و سازگاری فریمور
و کرنل را بررسی کنید.

[راهنمای فارسی](https://github.com/dreamboxone/zirgozar/blob/master/README.md)

## English

EOF
cat "$notes/$base.en.md"
cat <<'EOF'

Select the application package by package manager: `.apk` for OpenWrt
25.12 and `.ipk` for OpenWrt 24.10 and 23.05. For the offline dependency
archive, check the router architecture (`DISTRIB_ARCH` in
`/etc/openwrt_release`) and the supported firmware and kernel.

[English guide](https://github.com/dreamboxone/zirgozar/blob/master/README.en.md)
EOF
