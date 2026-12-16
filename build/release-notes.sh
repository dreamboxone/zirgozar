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

بستهٔ مناسب معماری روتر را نصب کنید. OpenWrt 25.12 و جدیدتر از `.apk` و
OpenWrt 24.10 و 23.05 از `.ipk` استفاده می‌کنند. معماری روتر در
`DISTRIB_ARCH` در فایل `/etc/openwrt_release` آمده است. برای فریمور اصلی
Flint 3 (GL-BE9300)، معماری بسته را با `opkg print-architecture` بررسی کنید.

[راهنمای فارسی](https://github.com/dreamboxone/zirgozar/blob/master/README.md)

## English

EOF
cat "$notes/$base.en.md"
cat <<'EOF'

Install the package matching your router architecture. OpenWrt 25.12 and
later use `.apk`; OpenWrt 24.10 and 23.05 use `.ipk`. Check
`DISTRIB_ARCH` in `/etc/openwrt_release`. On Flint 3 (GL-BE9300) running
stock firmware, confirm the package architecture with `opkg print-architecture`.

[English guide](https://github.com/dreamboxone/zirgozar/blob/master/README.en.md)
EOF
