# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
"""Exercise installer outcomes without touching the host package manager."""
import os
import re
from pathlib import Path
import subprocess
import tempfile

source = Path(__file__).resolve().parents[1] / 'package/zirgozar/files/zgz-deps'

# Node cache security requires GNU stat on minimal installations.
project_root = source.parents[3]
native_deps = re.search(
    r'^\s*DEPENDS:=([^\n]+)',
    (project_root / 'package/zirgozar/Makefile').read_text(),
    re.M,
).group(1).split()

release_deps = re.search(
    r'^ZGZ_DEPS="([^"]+)"',
    (project_root / 'build/packages.inc.sh').read_text(),
    re.M,
).group(1).split()

assert '+coreutils-stat' in native_deps
assert 'coreutils-stat' in release_deps
assert {p.removeprefix('+') for p in native_deps} == set(release_deps)
required = re.search(r'^REQUIRED_PACKAGES="([^"]+)"', source.read_text(), re.M).group(1).split()
assert set(required) == set(release_deps)
assert {"kmod-nft-tproxy", "conntrack", "coreutils-stat", "xz", "ucode-mod-socket", "kmod-tun"} <= set(required)
assert not {"xl2tpd", "ppp-mod-pptp", "strongswan-swanctl", "wireguard-tools", "libopenssl-legacy"} & set(required)
print('Native package metadata and runtime requirements match')

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / 'zgz-common.sh').write_text('''
ZGZ_RUN="$TEST_ROOT"
ZGZ_MESSAGE="$ZGZ_RUN/message"
clear_message() { rm -f "$ZGZ_MESSAGE"; }
say_message() { echo "$*" > "$ZGZ_MESSAGE"; }
log() { :; }
warn() { printf '%s\\n' "$*" >> "$TEST_ROOT/runtime.log"; }
forget_caps() { :; }
firewall_backend() { echo none; }
bounded() { shift; "$@"; }
# Package-manager outcomes are tested here; the provider replacement and
# offline rollback are exercised by test-dnsmasq-install.sh.
install_dnsmasq_full() { bounded 180 opkg install dnsmasq-full; }
''')
    common = source.with_name('zgz-common.sh').read_text()
    helpers = '\n'.join(re.search(r'^' + name + r'\(\) \{[\s\S]*?^\}', common, re.M).group(0)
                        for name in ['pkg_lock', 'pkg_unlock', 'pkg_failure', 'pkg_exec', 'pkg_network', 'pkg_refresh', 'sstp_secure_version'])
    with (root / 'zgz-common.sh').open('a') as stream:
        stream.write('\n' + helpers + '\n')
    (root / 'uci').write_text('#!/bin/sh\nexit 0\n')
    (root / 'opkg').write_text('''#!/bin/sh
case "$1" in
list-installed) [ ! -f "$TEST_ROOT/installed-$2" ] || echo "$2 - 1"; exit 0 ;;
update) echo 'index diagnostic'; [ "$SCENARIO" != index ] ;;
install) echo "package diagnostic: $2"; [ "$SCENARIO" != package ] || exit 1; touch "$TEST_ROOT/installed-$2" ;;
esac
''')
    for name in ['uci', 'opkg']:
        (root / name).chmod(0o755)
    env = dict(os.environ, ZGZ_LIB=tmp, TEST_ROOT=tmp, PATH=tmp + ':' + os.environ['PATH'])
    for scenario in ['ok', 'index', 'package']:
        for installed_file in root.glob('installed-*'):
            installed_file.unlink()
        (root / 'deps.json').write_text('{}')
        proc = subprocess.run(['sh', str(source), 'install'], env=dict(env, SCENARIO=scenario))
        result = (root / 'deps-result').read_text()
        assert (proc.returncode == 0) == (scenario == 'ok'), (scenario, proc.returncode)
        assert result.startswith('ok' if scenario == 'ok' else 'error '), result
        assert not (root / 'deps.json').exists()
        log = (root / 'deps-install.log').read_text()
        assert 'index diagnostic' in log
        if scenario != 'index':
            assert 'package diagnostic: curl' in log
    print('Dependency installer: success, index failure, package failure and log retention passed')

    (root / 'apk').write_text('''#!/bin/sh
case "$SCENARIO" in
partial) echo 'WARNING: one repository returned HTTP 404'; echo '1 unavailable, 0 stale; 11418 distinct packages available' ;;
stale) echo '1 unavailable, 1 stale; 11418 distinct packages available' ;;
untrusted) echo 'UNTRUSTED signature'; echo '1 unavailable, 0 stale; 11418 distinct packages available' ;;
empty) echo '1 unavailable, 0 stale; 0 distinct packages available' ;;
dns) echo 'DNS lookup failed' ;;
blocked)
    echo 'wgetFailed to send request: Operation not permitted'
    echo 'WARNING: updating https://example.test/packages.adb: unexpected end of file'
    for feed in 1 2 3 4 5 6 7 8 9 10; do echo "[https://example.test/healthy/$feed]"; done ;;
esac
exit 1
''')
    (root / 'apk').chmod(0o755)
    for scenario in ['partial', 'stale', 'untrusted', 'empty', 'dns', 'blocked']:
        for policy in ['', 'partial']:
            logfile = root / 'refresh.log'
            logfile.write_text('')
            report = root / 'runtime.log'
            report.write_text('')
            proc = subprocess.run(['sh', '-c', '. "$ZGZ_LIB/zgz-common.sh"; pkg_refresh apk "$TEST_ROOT/refresh.log" "$POLICY"'],
                                  env=dict(env, SCENARIO=scenario, POLICY=policy))
            assert (proc.returncode == 0) == (scenario == 'partial' and policy == 'partial'), (scenario, policy)
            if scenario == 'blocked':
                details = report.read_text()
                assert 'apk update failed (exit 1)' in details
                assert 'Operation not permitted' in details
                assert 'https://example.test/packages.adb' in details
                assert '/healthy/' not in details
    print('Dependency refresh: partial signed indexes accepted only by opt-in; stale, untrusted and empty indexes rejected')

    functions = root / 'deps-functions'
    functions.write_text(source.read_text().split('case "${1:-check}" in', 1)[0])
    probe = subprocess.run(['sh', '-c', '''
. "$TEST_ROOT/deps-functions"
pkg_manager() { echo opkg; }
opkg() { echo "sstp-client - 1.0.22"; }

sstpc() { echo "sstp-client version 1.0.22"; }
if installed sstp-client; then exit 1; fi

sstpc() {
    echo "sstp-client version 1.0.22"
    echo "Zirgozar TLS policy: 1"
}
installed sstp-client || exit 1

sstpc() {
    echo "sstp-client version 1.0.22"
    echo "Zirgozar TLS policy: 0"
}
if installed sstp-client; then exit 1; fi

exit 0
'''], env=env)
    assert probe.returncode == 0
    assert '--force-overwrite' not in source.read_text()
    print('SSTP dependency: unpatched clients rejected; reviewed policy accepted')
    protocol_packages = {
        'l2tp://user:pass@example.com': {'ppp', 'xl2tpd', 'ppp-mod-pppol2tp', 'kmod-l2tp', 'kmod-pppol2tp', 'ucode-mod-socket'},
        'l2tp+ipsec://user:pass@example.com?psk=test': {'ppp', 'xl2tpd', 'ppp-mod-pppol2tp', 'kmod-l2tp', 'kmod-pppol2tp', 'ucode-mod-socket', 'strongswan-default', 'strongswan-swanctl'},
        'pptp://user:pass@example.com': {'ppp', 'ppp-mod-pptp', 'kmod-mppe'},
        'sstp://user:pass@example.com': {'ppp', 'sstp-client', 'kmod-mppe', 'libopenssl-legacy'},
        'ikev2://user:pass@example.com': {'strongswan-default', 'strongswan-swanctl', 'strongswan-mod-openssl',
            'strongswan-mod-eap-identity', 'strongswan-mod-eap-mschapv2', 'strongswan-mod-md4', 'strongswan-mod-eap-md5',
            'kmod-xfrm-interface', 'kmod-crypto-gcm', 'kmod-crypto-seqiv', 'ucode-mod-socket'},
        'vless://example.com': set(), 'wireguard://example.com': set(), 'warp://auto': set(),
    }
    for link, expected in protocol_packages.items():
        result = subprocess.run(['sh', '-c', '. "$TEST_ROOT/deps-functions"; link_wanted'],
                                input=link, env=env, capture_output=True, text=True, check=True)
        assert set(result.stdout.split()) == expected, (link, result.stdout)
    print('Protocol prerequisites: L2TP, IPsec, PPTP, SSTP, IKEv2 and userspace-only nodes verified')
    probe = subprocess.run(['sh', '-c', '''. "$TEST_ROOT/deps-functions"
wanted() { echo dnsmasq-full; }
installed() { return 1; }
have_tproxy() { return 1; }
have_ip_full() { return 1; }
have_https() { return 1; }
install_dnsmasq_full() { touch "$TEST_ROOT/unexpected-install"; }
cmd_check
'''], env=env, capture_output=True, text=True)
    assert probe.returncode == 0, probe.stderr
    import json
    assert 'dnsmasq-full' in json.loads(probe.stdout)['missing']
    assert not (root / 'unexpected-install').exists(), 'Requirements check must never install packages'
    print('Dependency check: reports missing dnsmasq-full without modifying the router')
    probe = subprocess.run(['sh', '-c', """. "$TEST_ROOT/deps-functions"
missing() { echo xl2tpd; }
pkg_refresh() { touch "$TEST_ROOT/unexpected-install"; return 1; }
pkg_exec() { touch "$TEST_ROOT/unexpected-install"; return 1; }
cmd_require && exit 2
missing() { :; }
cmd_require
"""], env=env, capture_output=True, text=True)
    assert probe.returncode == 0, probe.stderr
    assert 'Required router packages' in (root / 'message').read_text()
    assert 'xl2tpd' in (root / 'runtime.log').read_text()
    assert not (root / 'unexpected-install').exists()
    print('Connection prerequisites are checked without network or installation')
    # Exercise the shipped nft probe without touching host firewall state.
    (root / 'nft-probe-functions').write_text(re.search(
        r'^nft_probe\(\) \{[\s\S]*?^\}', common, re.M).group(0))
    probe = subprocess.run(['sh', '-ec', """. "$ZGZ_LIB/zgz-common.sh"
. "$TEST_ROOT/nft-probe-functions"
nft() {
    case "$1" in
        -f) cat > "$TEST_ROOT/probe-rule"
            if [ ! -f "$TEST_ROOT/probe-ok" ]; then
                echo 'kernel capability unavailable' >&2
                return 1
            fi ;;
        delete) : ;;
        *) exit 99 ;;
    esac
}
echo 0 > "$ZGZ_RUN/caps.tproxy"
if nft_probe tproxy; then exit 2; fi
[ ! -e "$ZGZ_RUN/caps.tproxy" ]
grep -q 'kernel capability unavailable' "$ZGZ_RUN/nft-probe.tproxy.log"
touch "$TEST_ROOT/probe-ok"
nft_probe tproxy
[ "$(cat "$ZGZ_RUN/caps.tproxy")" = 1 ]
grep -q 'tproxy ip to' "$TEST_ROOT/probe-rule"
"""], env=env, capture_output=True, text=True)
    assert probe.returncode == 0, (probe.stdout, probe.stderr)
    print('TProxy capability failure is recorded and retried; successful probe is cached')

    (root / 'apk').write_text('''#!/bin/sh
case "$1" in
update) echo 'WARNING: kmods repository HTTP 404'; echo '1 unavailable, 0 stale; 11418 distinct packages available'; exit 1 ;;
add) touch "$TEST_ROOT/installed-xl2tpd" ;;
esac
''')
    proc = subprocess.run(['sh', '-c', '''. "$TEST_ROOT/deps-functions"
pkg_manager() { echo apk; }
missing() { [ -f "$TEST_ROOT/installed-xl2tpd" ] || echo xl2tpd; }
ensure_kmods_feed() { say_message "kernel repository HTTP error"; return 1; }
cmd_install
'''], env=env)
    assert proc.returncode == 0
    assert (root / 'installed-xl2tpd').exists(), 'Missing kernel feed must not block available dependencies'
    assert (root / 'deps-result').read_text().strip() == 'ok'
    assert not (root / 'message').exists(), 'Successful installation must clear the earlier feed error'
    print('Dependency install: failed kernel feed does not block available signed packages or leave a stale error')

    project = source.parents[3]
    def network_body(path):
        return re.search(r'^pkg_network\(\) \{[\s\S]*?^\}', path.read_text(), re.M).group()
    body = network_body(source.with_name('zgz-common.sh'))
    assert body == network_body(project / 'install.sh')
    for pm in ('apk', 'opkg'):
        feeds = root / ('apk-feeds' if pm == 'apk' else 'opkg-feeds')
        feeds.mkdir()
        conf = root / 'opkg.conf'
        conf.write_text('option check_signature\n')
        dist = feeds / ('distfeeds.list' if pm == 'apk' else 'distfeeds.conf')
        prefix = '' if pm == 'apk' else 'src/gz openwrt_base '
        path = '/releases/25.12.6/packages/x86_64/base'
        original = prefix + 'https://downloads.openwrt.org' + path + '\nhttps://third-party.invalid/releases/x\n'
        dist.write_text(original)
        script = body.replace('/etc/apk/repositories.d', str(feeds)).replace('/etc/opkg', str(root / 'opkg-feeds')).replace(str(feeds)+'.conf', str(conf))
        script += """
pkg_exec() {
    echo "$*" >>"$TEST_ROOT/calls"
    case "$2" in
        -f|--repositories-file) cat "$3" >"$TEST_ROOT/seen"; return 0 ;;
        *) echo "$FAILURE"; return 1 ;;
    esac
}
ZGZ_FEED_STATE="$TEST_ROOT/marker"
pkg_network "$PM" update && pkg_network "$PM" install example
"""
        for failure in ('connection refused', 'signature invalid: connection refused',
                        'TLS certificate timeout', 'checksum mismatch: failed to download', 'no space left'):
            for item in ('seen', 'marker', 'calls'):
                (root / item).unlink(missing_ok=True)
            result = subprocess.run(['sh', '-ec', script], env=dict(env, PM=pm, FAILURE=failure), capture_output=True)
            retry = failure == 'connection refused'
            assert (result.returncode == 0) == retry, (pm, result)
            assert (root / 'seen').exists() == retry
            assert dist.read_text() == original
            if retry:
                seen = (root / 'seen').read_text()
                assert prefix + 'https://mirror-03.infra.openwrt.org' + path in seen
                assert 'third-party' not in seen
                assert len((root / 'calls').read_text().splitlines()) == 3
                if pm == 'opkg':
                    assert 'option check_signature' in seen
    print('Mirror fallback preserves paths, requires transport failure and leaves router feeds untouched')
    for arch in json.loads((project / 'build/ci-architectures.json').read_text()):
        mapping = subprocess.check_output(['sh', project / 'build/fetch-hev.sh', arch, '--mapping'], text=True)
        assert re.fullmatch(r'\w+ [a-f0-9]{64}\n', mapping)
    print('All release architectures have pinned HEV assets')


# Release packages still use the API asset endpoint. The public APK key
# now comes from its stable project-feed URL, independently of release assets.
installer_source = (project_root / 'install.sh').read_text()
asset_function = re.search(r'^fetch_asset\(\) \{[\s\S]*?^\}', installer_source, re.M).group()
die_function = re.search(r'^die\(\) \{[^\n]*\}', installer_source, re.M).group()
assert 'fetch_asset "$work/$package" "$package"' in installer_source
assert 'fetch_asset "$main" "$package"' in installer_source
key_function = re.search(r'^online_apk_key\(\) \([\s\S]*?^\)', installer_source, re.M).group()
verify_key = re.search(r'^online_key\(\) \{[\s\S]*?^\}', installer_source, re.M).group()
register_function = re.search(
    r'^online_register_key\(\) \([\s\S]*?^\)',
    installer_source, re.M
).group()
assert 'online_register_key /etc/apk/keys/zirgozar.pem ' in key_function
assert ' zirgozar.pem' in key_function
assert 'https://dreamboxone.github.io/zirgozar/$name' in register_function
assert register_function.index('online_key "$pending" "$hash"') < register_function.index('ln "$pending" "$key"')
assert 'sha256sum -c -' in verify_key
assert '[ ! -L "$1" ]' in verify_key
assert installer_source.count("online_apk_key || die 'Project signing key setup failed.'") == 3

# Exercise the real key bootstrap with an isolated keyring and local fixture.
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    public = project_root / 'build/keys/zirgozar.pem'
    local_key = root / 'keys/zirgozar.pem'
    script = ('set -eu\n' + die_function + '\n' + verify_key + '\n' +
              register_function + '\n' +
              key_function.replace('/etc/apk/keys', str(root / 'keys')) + '\n' + r'''
DISTRIB_RELEASE="$FIRMWARE"
bundle=""
fetch() {
    [ "$2" = https://dreamboxone.github.io/zirgozar/zirgozar.pem ]
    printf 'fetch\n' >> "$TEST_ROOT/calls"
    case "$SCENARIO" in
        unavailable) return 7 ;;
        invalid-download) printf tampered > "$1" ;;
        *) cp "$PUBLIC_KEY" "$1" ;;
    esac
}
online_apk_key
''')
    for scenario in ('fresh', 'existing', 'invalid-download', 'unavailable',
                     'invalid-existing', 'symlink', 'alternate-firmware'):
        local_key.unlink(missing_ok=True)
        (root / 'calls').unlink(missing_ok=True)
        local_key.parent.mkdir(exist_ok=True)
        if scenario == 'existing':
            local_key.write_bytes(public.read_bytes())
        elif scenario == 'invalid-existing':
            local_key.write_text('unexpected')
        elif scenario == 'symlink':
            local_key.symlink_to(public)
        result = subprocess.run(['sh', '-ec', script], capture_output=True, text=True,
                                env=dict(os.environ, TEST_ROOT=tmp, PUBLIC_KEY=str(public),
                                         FIRMWARE='24.10.8' if scenario == 'alternate-firmware' else '25.12.7',
                                         SCENARIO=scenario))
        assert (result.returncode == 0) == (scenario in ('fresh', 'existing', 'alternate-firmware')), (scenario, result.stderr)
        assert (root / 'calls').exists() == (scenario in ('fresh', 'alternate-firmware', 'invalid-download', 'unavailable'))
        assert not list(local_key.parent.glob('.zirgozar-key.*'))
        if scenario in ('fresh', 'existing', 'alternate-firmware'):
            assert local_key.read_bytes() == public.read_bytes()
        elif scenario == 'invalid-existing':
            assert local_key.read_text() == 'unexpected'
        elif scenario == 'symlink':
            assert local_key.is_symlink()
        else:
            assert not local_key.exists()
        if scenario == 'fresh':
            assert local_key.stat().st_mode & 0o777 == 0o644
print('APK key bootstrap: fresh, existing, invalid, unavailable and alternate firmware passed')

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    script = die_function + '\n' + asset_function + '\n' + '''
work=$TEST_ROOT
tag=v1.0.0-r1
jsonfilter() {
    test "$#" -eq 4
    test "$1" = -i
    test "$2" = "$work/release.json"
    test "$3" = -e
    test "$4" = "@.assets[@.name=\\"$ASSET\\"].url"
    printf '%s' "$URL"
}
wget() {
    printf '%s\\n' "$@" > "$work/arguments"
    [ "$FAIL_DOWNLOAD" = 0 ] || return 7
    printf fixture > "$work/download"
}
fetch_asset "$work/download" "$ASSET"
'''
    endpoint = 'https://api.github.com/repos/dreamboxone/zirgozar/releases/assets/12345'
    for asset in ('luci-app-zirgozar-5.10.5-r2.apk', 'zirgozar-1.0.0-r1.x86_64.apk'):
        for url, fail, expected in ((endpoint, '0', 0), (endpoint, '1', 7),
                                    ('', '0', 1), ('https://example.invalid/asset', '0', 1)):
            for name in ('arguments', 'download'):
                (root / name).unlink(missing_ok=True)
            result = subprocess.run(['sh', '-ec', script], capture_output=True, text=True,
                                    env=dict(os.environ, TEST_ROOT=tmp, ASSET=asset,
                                             URL=url, FAIL_DOWNLOAD=fail))
            assert result.returncode == expected, (asset, result.stderr)
            assert (root / 'arguments').exists() == (url == endpoint)
            assert (root / 'download').exists() == (expected == 0)
            if url == endpoint:
                assert (root / 'arguments').read_text().splitlines() == [
                    '-4', '-T', '90', '--header=Accept: application/octet-stream',
                    '-O', str(root / 'download'), endpoint,
                ]
print('Installer release assets: API path, timeout, missing assets and download failure passed')
