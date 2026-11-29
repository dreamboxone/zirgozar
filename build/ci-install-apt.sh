#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>

set -euo pipefail
. /etc/os-release

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
chmod 755 "$work"
mkdir "$work/lists"
sources="$work/ubuntu.sources"
apt_options=(
	-o "Dir::Etc::sourcelist=$sources"
	-o Dir::Etc::sourceparts=-
	-o "Dir::State::lists=$work/lists"
	-o Acquire::Retries=0
	-o Acquire::ForceIPv4=true
	-o Acquire::https::Timeout=8
)

for mirror in \
	https://us-east-1.ec2.archive.ubuntu.com/ubuntu \
	https://mirrors.mit.edu/ubuntu \
	https://mirror.math.princeton.edu/pub/ubuntu \
	https://azure.archive.ubuntu.com/ubuntu \
	https://archive.ubuntu.com/ubuntu
do
	if ! curl -4fsSL --connect-timeout 5 --max-time 10 -o /dev/null \
		"$mirror/dists/$VERSION_CODENAME-security/InRelease"; then
		continue
	fi
	printf 'Using Ubuntu mirror %s\n' "$mirror"
	cat > "$sources" <<EOF
Types: deb
URIs: $mirror
Suites: $VERSION_CODENAME $VERSION_CODENAME-updates $VERSION_CODENAME-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
	if timeout -k 5 65 apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update &&
		timeout -k 5 100 apt-get "${apt_options[@]}" install -y "$@"; then
		exit 0
	fi
done

printf '%s\n' 'Could not install CI dependencies from an Ubuntu mirror.' >&2
exit 1
