#!/bin/sh
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
# Part of Zirgozar - https://github.com/dreamboxone/zirgozar
#
# The checks that catch a thing being written down in two places and only
# changed in one.
#
#   sh test/test-package.sh
#
# None of this needs a router, a core or a network. All of it has bitten this
# project before: a helper added to one packaging path and not the other, a
# menu entry naming a view that was never shipped, an rpcd method the web
# interface is not allowed to call.

. "$(dirname "$0")/rig.sh"

ROOT="$RIG_SRC"

echo "== every shell script parses"
for f in "$ROOT"/package/zirgozar/files/zgz-* "$ROOT"/package/zirgozar/files/zirgozar.init "$ROOT"/package/zirgozar/files/zirgozar-led.init "$ROOT"/package/zirgozar/files/zirgozar-dns.init "$ROOT"/package/zirgozar/files/zirgozar-server.init \
         "$ROOT"/package/zirgozar/files/zirgozar-killswitch.init "$ROOT"/package/zirgozar/files/zirgozar-killswitch.hotplug \
         "$ROOT"/package/zirgozar/files/luci.zirgozar "$ROOT"/package/zirgozar/files/luci.zirgozar_clients "$ROOT"/package/zirgozar/files/zirgozar-clients.init "$ROOT"/build/*.sh "$ROOT"/test/*.sh; do
	case "$f" in
		*zgz-doh-wire|*zgz-xray-hysteria2)
			if command -v ucode >/dev/null 2>&1; then
				ucode -c -o /dev/null "$f" 2>/dev/null &&
					ok "${f##*/} compiles as ucode" || bad "${f##*/} does not compile"
			else echo "  skip - ${f##*/} compilation needs ucode"; fi
			continue ;;
	esac
	case "$f" in *zgz-parse|*zgz-crypto-policy|*zgz-sbconfig|*zgz-sbstats|*zgz-l2tpconfig|*zgz-ikev2config|*zgz-delta-plan|*zgz-aether-scan-result|*zgz-xray-profile|*zgz-xray-outbound) continue ;; esac
	if sh -n "$f" 2>/dev/null; then
		ok "$(basename "$f")"
	else
		bad "$(basename "$f") does not parse"
	fi
done

echo "== the awk parser compiles"
if echo '' | awk -f "$ROOT/package/zirgozar/files/zgz-parse" >/dev/null 2>&1; then
	ok "zgz-parse"
else
	bad "zgz-parse does not compile"
fi

echo "== upgrading preserves saved DNS, server and client settings"
(
	upgrade="$(mktemp -d)" || exit 1
	trap 'rm -rf "$upgrade"' EXIT
	for format in standalone sdk; do
		root="$upgrade/$format"
		mkdir -p "$root/etc/config" "$root/libexec" || exit 1
		case "$format" in
			standalone) source="$ROOT/build/packages.inc.sh"; unescape='s/\\\$/\$/g' ;;
			sdk) source="$ROOT/package/zirgozar/Makefile"; unescape='s/\$\$/\$/g' ;;
		esac
		sed -n '/^# Preserve saved settings/,/^# Preserve cores/{ /^# Preserve cores/d; p; }' "$source" |
			sed -e "$unescape" -e "s|/etc/|$root/etc/|g" > "$root/save.sh"
		sed -n '/^upgrade_configs=/,/^fi$/p' "$source" |
			sed -e "$unescape" -e "s|/etc/|$root/etc/|g" > "$root/restore.sh"
		{
			printf '%s\n' 'bounded() { shift; "$@"; }'
			printf 'upgrade_configs="%s"\n' "$root/etc/zirgozar/.config-before-upgrade.tar"
			sed -n '/^if ! .*\/zgz-server remove-legacy/,/^rm -f .*upgrade_configs/p' "$source" |
				sed -e "$unescape" -e "s|/usr/libexec/|$root/libexec/|g"
		} > "$root/migrate.sh"
		grep -q 'tar -cf' "$root/save.sh" && grep -q 'tar -xf' "$root/restore.sh" || exit 1
		grep -q 'retire-console-password' "$root/migrate.sh" || exit 1
		printf '%s\n' '#!/bin/sh' 'exit "${SERVER_MIGRATION_STATUS:-0}"' > "$root/libexec/zgz-server"
		printf '%s\n' '#!/bin/sh' 'exit "${CONSOLE_MIGRATION_STATUS:-0}"' > "$root/libexec/zgz-lb"
		chmod +x "$root/libexec/zgz-server" "$root/libexec/zgz-lb" || exit 1

                # Model only the UCI operations used by the DNS migration.
                mkdir -p "$root/bin" || exit 1
                export UCI_TEST_ROOT="$root"
                export PATH="$root/bin:$PATH"
                cat > "$root/bin/uci" <<'UCI'
#!/bin/sh
set -eu

conf="$UCI_TEST_ROOT/etc/config/zirgozar"
delta="$UCI_TEST_ROOT/dns-delta"

case "$*" in
    '-q get zirgozar.config.direct_dns_compatible_migrated')
        grep -q "option direct_dns_compatible_migrated '1'" "$conf" || exit 1
        printf '1\n'
        ;;
    'set zirgozar.config.direct_dns_protocol=')
        mkdir -p "$delta"
        touch "$delta/protocol"
        ;;
    'set zirgozar.config.direct_dns_compatible_migrated=1')
        mkdir -p "$delta"
        touch "$delta/marker"
        ;;
    'commit zirgozar')
        [ "${DNS_COMMIT_STATUS:-0}" = 0 ] || exit 1
        [ -f "$delta/protocol" ] && [ -f "$delta/marker" ] || exit 1
        sed '/option direct_dns_protocol /d; /option direct_dns_compatible_migrated /d' \
            "$conf" > "$delta/config"
        printf "    option direct_dns_compatible_migrated '1'\n" >> "$delta/config"
        cat "$delta/config" > "$conf"
        rm -rf "$delta"
        ;;
    *)
        printf 'Unexpected UCI operation: %s\n' "$*" >&2
        exit 1
        ;;
esac
UCI
                chmod +x "$root/bin/uci" || exit 1

		for config in zirgozar zirgozar_server zirgozar_clients; do
			if [ "$config" = zirgozar ]; then
                                printf '%s\n' \
                                    "config zirgozar 'config'" \
                                    "    option direct_dns_protocol 'auto_secure'" \
                                    "    option direct_dns '8.8.8.8'" \
                                    "    option remote_dns_protocol 'tcp'" \
                                    > "$root/etc/config/$config"
                        else
                                printf 'saved %s\n' "$config" > "$root/etc/config/$config"
                        fi
			cp "$root/etc/config/$config" "$root/$config.expected"
		done
		chmod 0644 "$root/etc/config/zirgozar_server"
		sh "$root/save.sh" || exit 1
		for config in zirgozar zirgozar_server zirgozar_clients; do
			printf 'package default\n' > "$root/etc/config/$config"
		done
		sh "$root/restore.sh" || exit 1
		archive="$root/etc/zirgozar/.config-before-upgrade.tar"
		[ -f "$archive" ] && [ "$(stat -c %a "$archive")" = 600 ] || exit 1
		if SERVER_MIGRATION_STATUS=1 sh "$root/migrate.sh" >/dev/null 2>&1; then exit 1; fi
		[ -f "$archive" ] || exit 1
		if CONSOLE_MIGRATION_STATUS=1 sh "$root/migrate.sh" >/dev/null 2>&1; then exit 1; fi
		[ -f "$archive" ] || exit 1
		for config in zirgozar zirgozar_server zirgozar_clients; do
			printf 'interrupted migration\n' > "$root/etc/config/$config"
		done
		sh "$root/restore.sh" || exit 1
		for config in zirgozar zirgozar_server zirgozar_clients; do
			cmp "$root/$config.expected" "$root/etc/config/$config" || exit 1
			[ "$(stat -c %a "$root/etc/config/$config")" = 600 ] || exit 1
		done

                # A failed DNS commit must retain the recovery snapshot.
                if DNS_COMMIT_STATUS=1 sh "$root/migrate.sh"; then exit 1; fi
                [ -f "$archive" ] || exit 1
                cmp "$root/zirgozar.expected" "$root/etc/config/zirgozar" || exit 1
                rm -rf "$root/dns-delta"

                # Successful migration changes only the intended DNS fields.
                sh "$root/migrate.sh" || exit 1
                [ ! -e "$archive" ] || exit 1

                sed '/option direct_dns_protocol /d' \
                    "$root/zirgozar.expected" > "$root/dns.expected"
                printf "    option direct_dns_compatible_migrated '1'\n" \
                    >> "$root/dns.expected"

                cmp "$root/dns.expected" "$root/etc/config/zirgozar" || exit 1

                for config in zirgozar_server zirgozar_clients; do
                        cmp "$root/$config.expected" "$root/etc/config/$config" || exit 1
                done

                # A later administrator choice must survive another upgrade.
                printf "    option direct_dns_protocol 'doh'\n" \
                    >> "$root/etc/config/zirgozar"
                cp "$root/etc/config/zirgozar" "$root/dns.expected"

                sh "$root/save.sh" || exit 1
                [ -f "$archive" ] || exit 1

                DNS_COMMIT_STATUS=1 sh "$root/migrate.sh" || exit 1
                [ ! -e "$archive" ] || exit 1
                cmp "$root/dns.expected" "$root/etc/config/zirgozar" || exit 1
	done
) && ok "both package hooks can recover settings after a failed migration" ||
	bad "a package hook failed to recover settings after a failed migration"

echo "== the two packaging paths ship the same helpers"
MK=$(sed -n 's/^ZGZ_SCRIPTS:=//p' "$ROOT/package/zirgozar/Makefile" | tr ' ' '\n' | grep . | sort)
INC=$(sed -n 's/^ZGZ_SCRIPTS="//p' "$ROOT/build/packages.inc.sh" | tr -d '"' | tr ' ' '\n' | grep . | sort)
if [ "$MK" = "$INC" ]; then
	ok "package/zirgozar/Makefile and build/packages.inc.sh agree"
else
	bad "package/zirgozar/Makefile and build/packages.inc.sh disagree"
	printf '%s\n' "$MK" > "$RIG/mk.list"
	printf '%s\n' "$INC" > "$RIG/inc.list"
	diff "$RIG/mk.list" "$RIG/inc.list" || true
fi

echo "== every helper named actually exists"
for s in $MK; do
	if [ -f "$ROOT/package/zirgozar/files/$s" ]; then
		ok "$s"
	else
		bad "$s is named by the packaging but is not in the tree"
	fi
done

echo "== every helper in the tree is packaged"
MK_LINE=" $(printf '%s ' $MK)"
for f in "$ROOT"/package/zirgozar/files/zgz-*; do
	b=$(basename "$f")
	case "$b" in zgz-common.sh) continue ;; esac
	case "$MK_LINE" in
		*" $b "*) ok "$b is packaged" ;;
		*) bad "$b is in the tree but no packaging installs it" ;;
	esac
done

echo "== the web interface can call what the backend implements"
ACL=$(tr -d ' \t\n' < "$ROOT/package/luci-app-zirgozar/root/usr/share/rpcd/acl.d/luci-app-zirgozar.json" |
	sed 's/"luci\.zirgozar":\[/\n/g' | sed -n '2,$p' | sed 's/\].*//' |
	grep -o '"[a-z_]*"' | tr -d '"' | sort -u | tr '\n' ' ')
IMPL=$(sed -n '/^	call)/,/esac/p' "$ROOT/package/zirgozar/files/luci.zirgozar" |
	sed -n 's/^\t\t\t\([a-z_]*\)).*/\1/p' | sort -u | tr '\n' ' ')
if [ "$ACL" = "$IMPL" ]; then
	ok "the ACL lists exactly the methods rpcd implements ($IMPL)"
else
	bad "ACL [$ACL] does not match implemented [$IMPL]"
fi

echo "== every method the views call is in the ACL"
for m in $(grep -ho "method: *'[a-z_]*'" "$ROOT"/package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/*.js |
           sed "s/.*'\\([a-z_]*\\)'.*/\\1/" | sort -u); do
	case " $ACL " in
		*" $m "*) ok "$m" ;;
		*) bad "the web interface calls $m, which the ACL does not allow" ;;
	esac
done

echo "== the menu names views that are shipped"
MENU="$ROOT/package/luci-app-zirgozar/root/usr/share/luci/menu.d/luci-app-zirgozar.json"
for v in $(grep -o '"path": *"[^"]*"' "$MENU" | cut -d'"' -f4); do
	# An alias - the old address of a page that has moved - names a menu
	# entry, not a view.
	case "$v" in
		admin/*)
			if grep -q "\"$v\": *{" "$MENU"; then ok "alias to $v"; else bad "the menu aliases $v, which is not in it"; fi
			continue
			;;
	esac
	if [ -s "$ROOT/package/luci-app-zirgozar/root/www/luci-static/resources/view/$v.js" ]; then
		ok "$v.js"
	else
		bad "the menu points at $v.js, which is not in the tree"
	fi
done

echo "== every view file is reachable from the menu"
for f in "$ROOT"/package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/*.js; do
	b="zirgozar/$(basename "$f" .js)"
	if grep -q "\"$b\"" "$MENU"; then
		ok "$b"
	else
		bad "$b is shipped but nothing in the menu leads to it"
	fi
done

echo "== the versions agree"
V_INC=$(sed -n 's/^VERSION=//p' "$ROOT/build/packages.inc.sh")
R_INC=$(sed -n 's/^RELEASE=//p' "$ROOT/build/packages.inc.sh")
mk=package/zirgozar/Makefile
V=$(sed -n 's/^PKG_VERSION:=//p' "$ROOT/$mk")
R=$(sed -n 's/^PKG_RELEASE:=//p' "$ROOT/$mk")
if [ "$V" = "$V_INC" ] && [ "$R" = "$R_INC" ]; then
	ok "$mk is $V-r$R"
else
	bad "$mk is $V-r$R but packages.inc.sh says $V_INC-r$R_INC"
fi

echo "== settings the scripts read all have a default in the shipped config"
CONF="$ROOT/package/zirgozar/files/zirgozar.config"
# Capitals too: some options are named that way - fragment_maxSplit -
# and a name cut short at its first capital is a name that is never found.
for k in $(grep -ho 'cfg\(_bool\)\? [a-zA-Z_0-9]*' "$ROOT"/package/zirgozar/files/* |
           awk '{print $2}' | sort -u); do
	case "$k" in enabled) continue ;; esac
	# a commented default counts: it documents the setting and its value
	if grep -Eq "(option|list) $k " "$CONF"; then
		:
	else
		bad "the scripts read '$k' but /etc/config/zirgozar ships no default for it"
	fi
done
ok "checked every setting the scripts read"

echo "== no function ends in a bare && test"
# Such a function returns non-zero and, called unguarded from a script under
# set -e, takes the whole script down. It is the single most common way this
# codebase has broken.
FOUND=$(awk '
	/^[a-z_0-9]+\(\) \{/ { fn = $1; last = "" }
	/^\}/ { if (fn != "" && last ~ /^\[.*\][ \t]*&&/) print FILENAME ": " fn; fn = "" }
	{ if ($0 !~ /^[[:space:]]*(#|$)/) { last = $0; sub(/^[[:space:]]+/, "", last) } }
' "$ROOT"/package/zirgozar/files/* 2>/dev/null)
if [ -z "$FOUND" ]; then
	ok "none"
else
	bad "these would kill a caller running under set -e: $FOUND"
fi

# The web interface has two packaging paths too, and only one of them was
# being checked. The OpenWrt Makefile installed overview.js and neither of the
# other two views: a package built that way was one page and two blank ones,
# and nothing said so, because the shell builders - which the releases use -
# ship all three.
echo "== every file the web interface needs is in both packaging paths"
LUCI_FILES="www/luci-static/resources/view/zirgozar/subscribe.js
www/luci-static/resources/view/zirgozar/geoview.js
www/luci-static/resources/view/zirgozar/nodes.js
www/luci-static/resources/view/zirgozar/traffic.js
www/luci-static/resources/view/zirgozar/acl.js
www/luci-static/resources/view/zirgozar/settings.js
www/luci-static/resources/view/zirgozar/log.js
www/luci-static/resources/view/zirgozar/server.js
www/luci-static/resources/zirgozar/i18n.js
www/luci-static/resources/zirgozar/logfa.js
www/luci-static/resources/zirgozar/status.js
www/luci-static/resources/zirgozar/qr.js
www/luci-static/resources/zirgozar/nodelink.js
www/luci-static/resources/zirgozar/toml.js
usr/share/luci/menu.d/luci-app-zirgozar.json
usr/share/rpcd/acl.d/luci-app-zirgozar.json"
# And every page the menu opens: a view added to the menu and to the tree but
# not to a packaging path is a page that answers "not found" on the router.
for v in $(grep -o '"path": *"[^"]*"' "$ROOT/package/luci-app-zirgozar/root/usr/share/luci/menu.d/luci-app-zirgozar.json" |
           cut -d'"' -f4 | grep -v '^admin/'); do
	LUCI_FILES="$LUCI_FILES
www/luci-static/resources/view/$v.js"
done
for f in "$ROOT"/package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/*.js; do
	LUCI_FILES="$LUCI_FILES
www/luci-static/resources/zirgozar/$(basename "$f")"
done
MISSING=""
for f in $LUCI_FILES; do
	[ -f "$ROOT/package/luci-app-zirgozar/root/$f" ] || MISSING="$MISSING $f(not in the tree)"
	case "$f" in
		www/luci-static/resources/view/zirgozar/users/*.js)
			grep -Fq "${f%/*}/*.js" "$ROOT/package/zirgozar/Makefile" || MISSING="$MISSING $f(Makefile)"
			grep -Fq "${f%/*}/\"*.js" "$ROOT/build/packages.inc.sh" || MISSING="$MISSING $f(packages.inc.sh)"
			continue
			;;
	esac
	grep -qw "$(basename "$f")" "$ROOT/package/zirgozar/Makefile" || MISSING="$MISSING $f(Makefile)"
	# Without the extension: the shell builder installs the three views from a
	# loop over their names, so the file name never appears in it whole.
	grep -qw "$(basename "$f" .js)" "$ROOT/build/packages.inc.sh" || MISSING="$MISSING $f(packages.inc.sh)"
done
if [ -z "$MISSING" ]; then
	ok "all of them, in both"
else
	bad "missing:$MISSING"
fi

echo "== the staged web package contains every application module"
(
	_stage="$(mktemp -d)"
	trap 'rm -rf "$_stage"' EXIT
	. "$ROOT/build/packages.inc.sh"
	printf 'exit 0\n' > "$_stage/zirgozar.postinst"
	stage_luci_assets "$_stage" "$ROOT"
	[ ! -e "$_stage/luci-app-zirgozar" ] || exit 1
	[ ! -e "$ROOT/package/luci-app-zirgozar/Makefile" ] || exit 1
	for _file in $LUCI_FILES; do
		cmp -s "$ROOT/package/luci-app-zirgozar/root/$_file" "$_stage/zirgozar/$_file" || exit 1
	done
) && ok 'all application modules reach the staged package unchanged' || bad 'an application module is missing or changed in the staged package'

echo "== every bundled font and its license reaches the package"
(
	set -e
	_font_stage="$(mktemp -d)"
	trap 'rm -rf "$_font_stage"' EXIT
	. "$ROOT/build/packages.inc.sh"
	printf 'exit 0\n' > "$_font_stage/zirgozar.postinst"
	stage_luci_assets "$_font_stage" "$ROOT"
	for _font in "$ROOT"/package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/fonts/*; do
		_font_name="$(basename "$_font")"
		grep -Fq "fonts/$_font_name" "$ROOT/package/zirgozar/Makefile"
		cmp "$_font" "$_font_stage/zirgozar/www/luci-static/resources/zirgozar/fonts/$_font_name"
	done
) && ok 'font bytes and licenses are included in both packaging paths' || bad 'a font or its license is missing from the package'

# A shared helper must not take a variable name away from whoever called it.
#
# There is no `local` in this shell, so every name a function assigns is
# global. download_checked kept its partial file in _tmp; an installer
# kept the file it wanted in _tmp; and after the download the caller's path
# pointed at the temporary name that had just been moved away. The core
# downloaded perfectly and the program then reported that it "will not run on
# this router - probably built for a different processor", about a build that
# was correct. Driven for real here, because the collision only shows when the
# helper actually runs.
echo "== a helper does not overwrite its caller's variables"
mkdir -p "$RIG/work"
PAYLOAD="$RIG/work/payload.bin"
dd if=/dev/urandom of="$PAYLOAD" bs=1024 count=8 2>/dev/null

write_caller() {
	# The helper out of the tree, not out of the rig: this suite is the one
	# that needs nothing, and it never calls rig_setup - so $RIG/lib exists
	# only on a machine where some other suite has already run. That is why
	# this passed on a development router and failed on a clean runner.
	cat > "$RIG/work/caller.sh" <<CALLER
. "$ROOT/package/zirgozar/files/zgz-common.sh"
_tmp="$RIG/work/dest.bin"
_url="$1"
download_checked "\$_url" "\$_tmp" 8192 >/dev/null 2>&1
printf '%s|%s\n' "\$_tmp" "\$_url"
CALLER
}

run_caller() {
	ZGZ_RUN="$RIG/run" ZGZ_ETC="$RIG/etc" \
		sh "$RIG/work/caller.sh" 2>"$RIG/work/caller.err"
	echo "$?" > "$RIG/work/caller.rc"
}

# When this goes wrong it goes wrong silently - the caller dies and hands back
# nothing, and "expected X, got []" says which of a dozen things happened only
# if you already know. So say what the shell said.
caller_why() {
	printf '     exit %s' "$(cat "$RIG/work/caller.rc" 2>/dev/null)"
	if [ -s "$RIG/work/caller.err" ]; then
		printf ', stderr: %s' "$(head -3 "$RIG/work/caller.err" | tr '\n' ' ')"
	fi
	printf '\n'
	printf '     sh is %s\n' "$(readlink -f /bin/sh 2>/dev/null || echo /bin/sh)"
}

# The collision happens where the helper assigns, which is before it transfers
# anything - so the transfer is not allowed to decide whether this check means
# something. A download that cannot possibly work exercises it just as well,
# and does it on every machine: whether curl here will fetch a file:// URL at
# all is not this project's business, and a check that depends on it fails
# somewhere eventually for a reason that has nothing to do with what it checks.
NOWHERE="file://$RIG/work/there-is-no-such-file"
write_caller "$NOWHERE"
GOT="$(run_caller)"
if [ "$GOT" = "$RIG/work/dest.bin|$NOWHERE" ]; then
	ok "a download that fails leaves the caller's _tmp and _url alone"
else
	bad "a download that fails leaves the caller's _tmp and _url alone (got [$GOT])"
	caller_why
fi

# And where curl will fetch one, that the file lands where it was asked to.
if command -v curl >/dev/null 2>&1 && curl -fsS "file://$PAYLOAD" -o /dev/null 2>/dev/null; then
	rm -f "$RIG/work/dest.bin"
	write_caller "file://$PAYLOAD"
	check "$(run_caller)" "$RIG/work/dest.bin|file://$PAYLOAD" \
		"a download that works leaves them alone too"
	if [ -s "$RIG/work/dest.bin" ]; then
		ok "and the file is where it was asked to put it"
	else
		bad "and the file is where it was asked to put it"
	fi
else
	echo "  skip - curl here will not fetch a file:// URL"
fi

# Every string the web interface shows has a Persian translation.
#
# The dictionary is keyed on the English source string, so a string added to a
# view and not to the dictionary is not an error at runtime - it simply comes
# back in English, on a page the reader has set to Persian, next to Persian.
# Which is the same thing as an untranslated interface and nothing says so.
echo "== every string in the views is in the Persian dictionary"
I18N="$ROOT/package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/i18n.js"
sed -n "s/^	'\(.*\)':.*/\1/p" "$I18N" | sort -u > "$RIG/keys.txt"
grep -ho "_('[^']*')" "$ROOT"/package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/*.js |
	sed "s/^_('//; s/')$//" | sort -u > "$RIG/used.txt"
UNTRANSLATED="$(comm -23 "$RIG/used.txt" "$RIG/keys.txt")"
if [ -z "$UNTRANSLATED" ]; then
	ok "all $(wc -l < "$RIG/used.txt" | tr -d ' ') of them"
else
	bad "not translated:"
	printf '%s\n' "$UNTRANSLATED" | sed 's/^/       /'
fi

# A translation that loses a %d or a %s does not read oddly - .format() puts
# the number nowhere and the sentence is missing the only part of it that was
# not already known.
echo "== the translations keep their placeholders"
BADFMT=""
while IFS= read -r k; do
	[ -n "$k" ] || continue
	v="$(sed -n "s/^	'$(printf '%s' "$k" | sed 's/[]\/$*.^[]/\\&/g')': *'\(.*\)',*$/\1/p" "$I18N" | head -1)"
	[ -n "$v" ] || continue
	kn="$(printf '%s' "$k" | grep -o '%[ds]' | sort | tr -d '\n')"
	vn="$(printf '%s' "$v" | grep -o '%[ds]' | sort | tr -d '\n')"
	[ "$kn" = "$vn" ] || BADFMT="$BADFMT $k"
done < "$RIG/used.txt"
if [ -z "$BADFMT" ]; then
	ok "none lost or invented"
else
	bad "placeholders differ in:$BADFMT"
fi

# The one file in this package that is not code, and the one that arrived at
# two megabytes. A router's flash is the scarce thing here and the page draws
# this 46 pixels tall, so a picture bigger than the whole web interface is a
# mistake worth catching before it is released rather than after.
echo "== the artwork is a size a router can afford"
LOGO="$ROOT/package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/logo.png"
if [ -f "$LOGO" ]; then
	BYTES=$(wc -c < "$LOGO" | tr -d ' ')
	if [ "$BYTES" -le 65536 ]; then
		ok "logo.png is $BYTES bytes"
	else
		bad "logo.png is $BYTES bytes - it goes into the flash of every router this is installed on"
	fi
	MISS=""
	grep -q 'logo.png' "$ROOT/package/zirgozar/Makefile" || MISS="$MISS Makefile"
	grep -q 'logo.png' "$ROOT/build/packages.inc.sh" || MISS="$MISS packages.inc.sh"
	if [ -z "$MISS" ]; then
		ok "and both packaging paths install it"
	else
		bad "logo.png is in the tree but not installed by:$MISS"
	fi
else
	echo "  skip - no logo.png in the tree"
fi

# The question nothing used to ask.
#
# "The core is running and the rules are in place" was taken for a working
# tunnel, and a node that completes a TCP handshake and then carries nothing
# satisfies both of those for ever - so the network stayed pointed into a dead
# tunnel, the whole house lost the internet, and the page said everything was
# fine. The healer asks zgz-test whether a request actually gets through
# now, and the first thing that has to be true of that question is that it
# answers safely when there is nothing chosen at all.
echo "== asking whether the tunnel carries traffic is safe with nothing chosen"
mkdir -p "$RIG/hc/etc" "$RIG/hc/run"
OUT="$(ZGZ_ETC="$RIG/hc/etc" ZGZ_RUN="$RIG/hc/run" \
       ZGZ_LIB="$ROOT/package/zirgozar/files" \
       sh "$ROOT/package/zirgozar/files/zgz-test" current 2>/dev/null)"
RC=$?
if [ "$RC" != "0" ]; then
	ok "it fails rather than claiming a tunnel that does not exist works"
else
	bad "it reported success with no node chosen"
fi
check "$OUT" "0" "and says nothing got through"

# The script that runs after the package is unpacked, which nothing ever
# checked. It is written into the package as text by a builder, so a syntax
# error in it would not show up until an install on somebody's router - and an
# install whose postinst dies half way leaves rpcd never told about the web
# interface, which is a page where every button does nothing and nothing says
# why. That happened.
echo "== the postinst the builder writes is valid shell"
sed -n '/zirgozar.postinst" <<EOF/,/^EOF$/p' "$ROOT/build/packages.inc.sh" |
	sed '1d;$d' > "$RIG/postinst.sh"
if [ -s "$RIG/postinst.sh" ] && sh -n "$RIG/postinst.sh" 2>/dev/null; then
	ok "it parses"
else
	bad "the generated postinst does not parse"
fi
if grep -q 'zgz-rpc ensure' "$RIG/postinst.sh" && ! grep -q '/etc/init.d/rpcd reload' "$RIG/postinst.sh"; then
	ok "and it verifies RPC execution without leaking reloads"
else
	bad "the postinst does not verify RPC execution safely"
fi

# Nothing may call `timeout` directly.
#
# It is not on every router. A stock OpenWrt 25.12 image has no timeout at all
# - not even as a busybox applet - and there `timeout 15 cmd || true` exits 127
# and runs nothing, silently, because the `|| true` swallows it. Every such
# call in this program was one that mattered: rpcd never learned the web
# interface existed, the crontab was never reloaded, Connect ran a restart that
# never happened, dnsmasq was never told to send lookups down the tunnel, and
# installing the missing dependencies installed nothing. A whole program that
# did nothing on a freshly flashed router, and said nothing about it.
#
# `bounded` in the helper does the same job with a watchdog when timeout is
# missing. The packaging scripts, which cannot source the helper, carry their
# own two-line version.
echo "== nothing calls timeout, which a stock OpenWrt does not have"
BARE=$(grep -rnE '(^|[[:space:]])timeout[[:space:]]+[0-9]' \
	"$ROOT/package" "$ROOT/build" 2>/dev/null |
	grep -v -e 'command -v timeout' -e 'timeout 5 true' || true)
if [ -z "$BARE" ]; then
	ok "none"
else
	bad "these do nothing at all on a router without timeout:"
	printf '%s\n' "$BARE" | sed 's/^/       /'
fi

# And the fallback has to actually bound something, or it is a worse lie than
# the one it replaces.
echo "== bounded returns what the command returned, and cuts a hang short"
cat > "$RIG/bt.sh" <<BT
ZGZ_RUN="$RIG/bt/run"; ZGZ_ETC="$RIG/bt/etc"
. "$ROOT/package/zirgozar/files/zgz-common.sh"
ZGZ_HAVE_TIMEOUT=0
bounded 5 true; echo "true=\$?"
bounded 5 sh -c 'exit 7'; echo "seven=\$?"
_t0=\$(date +%s)
bounded 2 sleep 20 >/dev/null 2>&1; echo "hang=\$?"
echo "took=\$(( \$(date +%s) - _t0 ))"
BT
mkdir -p "$RIG/bt/run" "$RIG/bt/etc"
BT_OUT="$(sh "$RIG/bt.sh" 2>/dev/null)"
check "$(printf '%s\n' "$BT_OUT" | sed -n 's/^true=//p')" "0" "a command that works reports success"
check "$(printf '%s\n' "$BT_OUT" | sed -n 's/^seven=//p')" "7" "and one that fails reports its own status"
BT_TOOK="$(printf '%s\n' "$BT_OUT" | sed -n 's/^took=//p')"
if [ -n "$BT_TOOK" ] && [ "$BT_TOOK" -le 6 ]; then
	ok "a twenty-second hang is cut short after two ($BT_TOOK s)"
else
	bad "the watchdog did not cut the hang short (took ${BT_TOOK:-?} s)"
fi

# A timeout that is there and does not work: /usr/bin/timeout linked to a
# busybox built without the applet, which answers everything with 127. It
# was found on a freshly flashed 25.12 router, where every bounded call -
# starting the tunnel among them - failed at once.
echo "== a timeout that exists but does not run is not used"
mkdir -p "$RIG/bt/bin"
cat > "$RIG/bt/bin/timeout" <<'FAKE'
#!/bin/sh
echo "timeout: applet not found" >&2
exit 127
FAKE
chmod 755 "$RIG/bt/bin/timeout"
cat > "$RIG/bt2.sh" <<BT
PATH="$RIG/bt/bin:\$PATH"
ZGZ_RUN="$RIG/bt/run"; ZGZ_ETC="$RIG/bt/etc"
. "$ROOT/package/zirgozar/files/zgz-common.sh"
bounded 5 true; echo "true=\$?"
bounded 5 sh -c 'exit 7'; echo "seven=\$?"
echo "have=\$ZGZ_HAVE_TIMEOUT"
BT
BT2_OUT="$(sh "$RIG/bt2.sh" 2>/dev/null)"
check "$(printf '%s\n' "$BT2_OUT" | sed -n 's/^true=//p')" "0" "the command still runs, through the watchdog"
check "$(printf '%s\n' "$BT2_OUT" | sed -n 's/^seven=//p')" "7" "and its own status still comes back"
check "$(printf '%s\n' "$BT2_OUT" | sed -n 's/^have=//p')" "0" "the broken timeout was recognised as not working"

# A page asks for the node list and the subscriptions before either exists -
# nothing read yet, or only nodes added by hand. The answer has to be JSON
# all the same: it was the start of one with the empty answer glued on.
echo "== the web interface's lists, before there is anything in them"
# Out of the tree and into a folder of its own: this suite never calls
# rig_setup, so $RIG/lib is there only where another suite ran first.
ZGZ_RUN="$RIG/ul/run"; ZGZ_ETC="$RIG/ul/etc"
export ZGZ_RUN ZGZ_ETC
rm -rf "$RIG/ul"; mkdir -p "$ZGZ_RUN" "$ZGZ_ETC"
: > "$RIG/ul/jshn.sh"
sed -e "s|^ZGZ_LIB=/usr/libexec|ZGZ_LIB=$ROOT/package/zirgozar/files|" -e "s|/usr/share/libubox/jshn.sh|$RIG/ul/jshn.sh|" \
	"$ROOT/package/zirgozar/files/luci.zirgozar" > "$RIG/ul/luci.zirgozar"
for m in nodes subs; do
	check "$(sh "$RIG/ul/luci.zirgozar" call $m 2>/dev/null)" "{\"$m\":[],\"count\":0}" "$m with nothing read yet is an empty list"
done
printf 'n0\tOne\tvless\ta.example.com\t443\t{}\n' > "$ZGZ_RUN/candidates.tsv"
case "$(sh "$RIG/ul/luci.zirgozar" call nodes 2>/dev/null)" in
	'{"nodes":[{"tag":"n0","label":"One",'*'],"count":1,"groups":[]}') ok "and nodes with a list is that list" ;;
	*) bad "and nodes with a list is that list" ;;
esac

echo "== every script of the web interface parses"
# One stray quote in one file and a whole page stops loading - the Runtime
# Logs page did, over logfa.js. LuCI's files end in a top-level return, so
# each is read as the body of a function, the way LuCI itself runs it.
if command -v node >/dev/null 2>&1; then
	for _js in "$RIG_SRC"/package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/*.js \
	           "$RIG_SRC"/package/luci-app-zirgozar/root/www/luci-static/resources/view/zirgozar/*.js; do
		if node -e 'new Function(require("fs").readFileSync(process.argv[1], "utf8"))' "$_js" 2>"$RIG/js.err"; then
			ok "parses: ${_js##*/resources/}"
		else
			bad "parses: ${_js##*/resources/}: $(grep -m1 -i 'error' "$RIG/js.err")"
		fi
	done
else
	echo "  skip - no node on this machine"
fi

echo "== one version everywhere"
_pv="$(sed -n 's/^VERSION=//p' "$ROOT/build/packages.inc.sh")-r$(sed -n 's/^RELEASE=//p' "$ROOT/build/packages.inc.sh")"
mk="$ROOT/package/zirgozar/Makefile"
check "$(sed -n 's/^PKG_VERSION:=//p' "$mk")-r$(sed -n 's/^PKG_RELEASE:=//p' "$mk")" "$_pv" "$(basename "$(dirname "$mk")") Makefile is $_pv"
# The web pages compare this with the installed version; left behind, every
# visit reloads them once more.
check "$(sed -n "s/^var BUILD = '\(.*\)';$/\1/p" "$ROOT/package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/ui.js")" "$_pv" "ui.js BUILD is $_pv"

rig_report
