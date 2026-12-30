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

بستهٔ اصلی را با معماری روتر و مدیر بسته انتخاب کنید. پسوند `.apk` برای
`apk` و پسوند `.ipk` برای `opkg` است. در نصب آفلاین، ZIP مناسب
معماری و کرنل نصب‌شدهٔ روتر را انتخاب کنید.

[راهنمای فارسی](https://github.com/dreamboxone/zirgozar/blob/master/README.md)

## English

EOF
cat "$notes/$base.en.md"
cat <<'EOF'

Select the application package for the router architecture and package
manager. Use `.apk` with `apk` or `.ipk` with `opkg`. For an offline
installation, choose the ZIP that matches the router architecture and
installed kernel.

[English guide](https://github.com/dreamboxone/zirgozar/blob/master/README.en.md)
EOF
