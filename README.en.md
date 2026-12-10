<p align="center">
  <img alt="Zirgozar" src="package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/logo.png" width="200">
</p>

<h3 align="center">A router-wide tunnel for OpenWrt</h3>

<p align="center">
  <a href="https://github.com/dreamboxone/zirgozar/releases/latest"><img alt="release" src="https://img.shields.io/github/v/release/dreamboxone/zirgozar?style=for-the-badge&color=0b3d91&label=release&cacheSeconds=300"></a>
  <a href="https://github.com/dreamboxone/zirgozar/releases"><img alt="downloads" src=".github/badges/downloads.svg"></a>
  <img alt="OpenWrt" src="https://img.shields.io/badge/OpenWrt-23.05%20%7C%2024.10%20%7C%2025.12-00B5E2?style=for-the-badge&logo=openwrt&logoColor=white">
  <img alt="Xray" src="https://img.shields.io/badge/core-Xray-7c3aed?style=for-the-badge">
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-AGPL--3.0-16a34a?style=for-the-badge"></a>
  <a href="https://t.me/routekernel1"><img alt="Telegram" src="https://img.shields.io/badge/Telegram-routekernel1-26A5E4?style=for-the-badge&logo=telegram&logoColor=white"></a>
</p>

<p align="center">
  <a href="https://github.com/dreamboxone/zirgozar/releases/latest">⬇️ <b>Download the latest release</b></a> ·
  <a href="README.md">🇮🇷 <b>فارسی</b></a> ·
  <a href="README.en.md">🇬🇧 <b>English</b></a> ·
  <a href="README.zh.md"><b>简体中文</b></a> ·
  <a href="README.ru.md"><b>Русский</b></a> ·
  <a href="https://t.me/routekernel1">💬 <b>Support on Telegram</b></a>
</p>

## ✨ Features

<p dir="ltr" align="left">1. <strong>Supported cores</strong></p>

<table dir="ltr">
  <tr>
    <td dir="ltr"><a href="https://github.com/Leadaxe/sing-box-lx">Sing-Box-LX</a></td>
    <td dir="ltr"><a href="https://github.com/SagerNet/sing-box">Sing-Box</a></td>
    <td dir="ltr"><a href="https://github.com/patterniha/Xray-core">Xray (Patterniha)</a></td>
    <td dir="ltr"><a href="https://github.com/XTLS/Xray-core">Xray</a></td>
  </tr>
  <tr>
    <td dir="ltr"><a href="https://github.com/bepass-org/warp-plus">Warp+</a></td>
    <td dir="ltr"><a href="https://github.com/voidr3aper-anon/Vwarp">VWARP</a></td>
    <td dir="ltr"><a href="https://github.com/OpenVPN/openvpn">OpenVPN</a></td>
    <td dir="ltr"><a href="https://github.com/CluvexStudio/Aether">Aether</a></td>
  </tr>
  <tr>
    <td dir="ltr">&nbsp;</td>
    <td dir="ltr"><a href="https://github.com/haproxy/haproxy">HAProxy</a></td>
    <td dir="ltr"><a href="https://github.com/shadowsocks/shadowsocks-rust">ss-rust</a></td>
    <td dir="ltr"><a href="https://github.com/MetaCubeX/mihomo">Mihomo</a></td>
  </tr>
</table>

<p dir="ltr" align="left">2. <strong>Supported protocols and configuration types</strong></p>

<table dir="ltr">
  <tr>
    <td dir="ltr">WIREGUARD</td>
    <td dir="ltr">TROJAN</td>
    <td dir="ltr">VMESS</td>
    <td dir="ltr">VLESS</td>
  </tr>
  <tr>
    <td dir="ltr">AnyTLS</td>
    <td dir="ltr">IKEv2</td>
    <td dir="ltr">OpenVPN</td>
    <td dir="ltr">AMNEZIAWG (All)</td>
  </tr>
  <tr>
    <td dir="ltr">ShadowQUIC</td>
    <td dir="ltr">MASQUE</td>
    <td dir="ltr">SSR</td>
    <td dir="ltr">Aether</td>
  </tr>
  <tr>
    <td dir="ltr">TUIC</td>
    <td dir="ltr">HYSTERIA1,2</td>
    <td dir="ltr">HTTP</td>
    <td dir="ltr">Socks</td>
  </tr>
  <tr>
    <td dir="ltr">TailScale</td>
    <td dir="ltr">OpenConnect</td>
    <td dir="ltr">NaiveProxy</td>
    <td dir="ltr">Snell</td>
  </tr>
  <tr>
    <td dir="ltr">WARP</td>
    <td dir="ltr">SSH</td>
    <td dir="ltr">L2TP</td>
    <td dir="ltr">SSTP</td>
  </tr>
  <tr>
    <td dir="ltr">PPTP</td>
    <td dir="ltr">ShadowSocks</td>
    <td dir="ltr">Balancing</td>
    <td dir="ltr">Shunt</td>
  </tr>
  <tr>
    <td dir="ltr">Custom config</td>
    <td dir="ltr">MIERU</td>
    <td dir="ltr">&nbsp;</td>
    <td dir="ltr">&nbsp;</td>
  </tr>
</table>

<p dir="ltr" align="left">3. Automatically selects the fastest configuration</p>

<p dir="ltr" align="left">4. Full traffic splitting for Iran, China, and Russia</p>

<p dir="ltr" align="left">5. Daily, weekly, and monthly usage statistics</p>

<p dir="ltr" align="left">6. Manage each user and device individually, set upload and download speed limits, and block access</p>

<p dir="ltr" align="left">7. Direct routing or custom access for each device</p>

<p dir="ltr" align="left">8. Run two configurations simultaneously for two separate devices</p>

<p dir="ltr" align="left">9. Load balancing</p>

<p dir="ltr" align="left">10. Update Zirgozar and all cores from within the app</p>

---

## 💾 1. Before you install: has your router got room?

| | Minimum | Comfortable |
|---|---|---|
| **RAM** | 128 MB | 256 MB or more |
| **CPU** | any architecture Xray publishes a build for | two cores or more |

**Packaging.** Install one `zirgozar` package for your router architecture. The application and complete LuCI interface are installed and updated together; no separate interface package is needed.

**Storage.** The main package contains Zirgozar and its LuCI interface. After installation, install Xray from **App Update**. If you need sing-box, install it separately and select it under **Basic Settings → Active core**. Storage needs depend on the core, architecture, and dependencies.

A full installation on the reference router used about 400 MB. The measurement includes Xray, patterniha's Xray, sing-box, sing-box-lx,
Geoview, warp-plus, Vwarp, Aether and its supporting files, Mihomo,
shadowsocks-rust, OpenVPN and HAProxy. The current update cache adds about
38 MB. Full routing data adds about 24 MB; the lite pair is about 2 MB.
There is no fixed maximum: subscriptions, traffic history, optional protocol
packages, caches and later releases can increase usage. Downloads and extraction
also need temporary space. USB storage or extroot is suitable for a full install.

Check actual free space and current usage:

```sh
df -h /overlay /tmp
du -sh /usr/libexec/zirgozar /etc/zirgozar /www/luci-static/resources/zirgozar
```

**RAM.** The Configs page shows the router’s concurrency limit for both passes of automatic selection and rejects higher values. The limits are 3, 5, 10, and 20 configs for routers reporting up to 32, 64, 128, and 256 MiB of RAM respectively. Previously saved values are capped at runtime. Smaller batches can reduce the number of configs reached within the configured batch count. The running core has its own memory requirements.

**CPU.** Throughput is decided by TLS, not by core count. Measured on the
reference router — four Cortex-A7 cores at 717 MHz — **1.6 MB/s** through the
tunnel, and choosing a config out of 98 took **8.8 seconds**. A weaker CPU does
the same work, more slowly.

---

## 📦 2. Install

Every release carries both package formats, because OpenWrt changed package
manager in 25.12. Take the package that matches your router:

| Your OpenWrt | Package manager | The file you need |
|---|---|---|
| 25.12 and later | `apk` | `zirgozar-<version>.<arch>.apk` |
| 24.10, 23.05 | `opkg` | `zirgozar_<version>_<arch>.ipk` |

Your architecture is on the `DISTRIB_ARCH` line of `/etc/openwrt_release`.

Packages are built for 30 architectures across ARM, ARM64, MIPS, x86, RISC-V
and LoongArch, including `arm_cortex-a7_neon-vfpv4`, `aarch64_cortex-a53`,
`mipsel_24kc` and `x86_64`. The main package must match the router's architecture.

On GL.iNet Flint 3 (GL-BE9300) with stock QSDK firmware based on OpenWrt 23.05,
check `opkg print-architecture` and choose the IPK for
`aarch64_cortex-a53_neon-vfpv4`.

### Trust the APK signing key on OpenWrt 25.12 and later

Before installing a signed Zirgozar APK for the first time, run this once over SSH so the package manager can verify its signature.

```sh
(
  set -eu
  key="$(mktemp /tmp/zirgozar-key.XXXXXX)"
  trap 'rm -f "$key"' EXIT
  wget -4 -O "$key" https://github.com/dreamboxone/zirgozar/releases/latest/download/zirgozar.pem
  printf '%s  %s\n' '5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5' "$key" | sha256sum -c -
  chmod 0644 "$key"
  mkdir -p /etc/apk/keys
  mv "$key" /etc/apk/keys/zirgozar.pem
)
```

### The easy way: from LuCI itself

In LuCI go to **System → Software** and press **Upload Package…**. Upload and
install the `zirgozar` package, then press
**Ctrl+F5** once so the new page appears.

### Install directly from GitHub over SSH

SSH into the router and run the command below to download and install or upgrade
the latest published release for its architecture. The command discovers the
release from GitHub automatically and uses OpenWrt's `jsonfilter` utility.

```sh
(
  set -eu
  . /etc/openwrt_release
  install_dir="$(mktemp -d /tmp/zirgozar-install.XXXXXX)"
  trap 'rm -f "$install_dir"/*; rmdir "$install_dir"' EXIT
  wget -4 -O "$install_dir/release.json" https://api.github.com/repos/dreamboxone/zirgozar/releases/latest
  tag="$(jsonfilter -i "$install_dir/release.json" -e '@.tag_name')"
  case "$tag" in
    v[0-9]*) ;;
    *) echo 'Could not determine the latest release.' >&2; exit 1 ;;
  esac
  version="${tag#v}"
  if command -v apk >/dev/null 2>&1; then
    main="zirgozar-$version.$DISTRIB_ARCH.apk"
    if ! asset_url="$(jsonfilter -i "$install_dir/release.json" -e "@.assets[@.name=\"$main\"].url")" || [ -z "$asset_url" ]; then
      echo "Package $main was not found in release $tag." >&2
      exit 1
    fi
    wget -4 -T 90 --header="Accept: application/octet-stream" -O "$install_dir/$main" "$asset_url"
    apk update || echo "Warning: Could not refresh all package feeds." >&2
    apk add --upgrade "$install_dir/$main"
  elif command -v opkg >/dev/null 2>&1; then
    main="zirgozar_${version}_${DISTRIB_ARCH}.ipk"
    if ! asset_url="$(jsonfilter -i "$install_dir/release.json" -e "@.assets[@.name=\"$main\"].url")" || [ -z "$asset_url" ]; then
      echo "Package $main was not found in release $tag." >&2
      exit 1
    fi
    wget -4 -T 90 --header="Accept: application/octet-stream" -O "$install_dir/$main" "$asset_url"
    opkg update || echo "Warning: Could not refresh all package feeds." >&2
    opkg install "$install_dir/$main"
  else
    echo 'apk or opkg was not found.' >&2
    exit 1
  fi
)
```

### Install package files from `/tmp`

Download the `zirgozar` package matching your router's architecture.
Connect to the router with [MobaXterm](https://mobaxterm.mobatek.net/download.html)
and use its file-transfer panel to copy the file to the router's `/tmp` folder.

For older OpenWrt, transfer the `.ipk` file instead. Connect to the router
over SSH and run the matching package-manager commands below. `/tmp` uses RAM:
check `df -h /tmp` before copying. These files disappear after a reboot.
Installation still needs writable storage on `/overlay`, and missing dependencies
are downloaded from the router's package feeds.

After transferring the files to `/tmp` with MobaXterm, install them in the router's terminal.
Keep exactly one matching `zirgozar` package in `/tmp`. This command selects the file for the router's architecture automatically:

```sh
(
  set -eu
  . /etc/openwrt_release
  if command -v apk >/dev/null 2>&1; then
    set -- /tmp/zirgozar-*."$DISTRIB_ARCH".apk
    [ "$#" -eq 1 ] && [ -f "$1" ] || {
      echo 'Keep exactly one matching zirgozar package in /tmp.' >&2; exit 1;
    }
    apk update
    apk add --upgrade "$1"
  elif command -v opkg >/dev/null 2>&1; then
    set -- /tmp/zirgozar_*_"$DISTRIB_ARCH".ipk
    [ "$#" -eq 1 ] && [ -f "$1" ] || {
      echo 'Keep exactly one matching zirgozar package in /tmp.' >&2; exit 1;
    }
    opkg update
    opkg install "$1"
  else
    echo 'apk or opkg was not found.' >&2; exit 1
  fi
)
```

> [!IMPORTANT]
> **The router needs working internet while you install.** Several things
> Zirgozar relies on are not in a stock OpenWrt image — `kmod-nft-tproxy`,
> `curl`, `ip-full` — and the package manager fetches them as it installs. So do
> this on a connection that works, **before** you need the tunnel.

If that step went wrong, or you installed the file by hand, open the **App
Update** page and look at **Router requirements**. It puts
three questions to the running system — can it redirect traffic, can it do
policy routing, can it fetch over HTTPS — and installs whatever is missing at
the press of a button. It never touches `xray-core`, so other programs on
the router are left alone.

**Dependency installation and repository errors.** The requirements check only reports status. Installing packages or replacing DNS requires the install action. Requirements follow the saved configs: L2TP, PPTP, SSTP, IKEv2 and OpenVPN may need additional router packages or kernel modules.

On APK routers, a failed repository does not block packages available from healthy indexes when no stale indexes, signature errors or certificate errors are reported. The package manager still checks signatures, dependencies and compatibility. Missing packages remain errors in the logs. This also applies to installing OpenVPN, HAProxy for load balancing, xz for shadowsocks-rust, and preparing DNS for an application update.

**Kernel repository errors.** An HTTP error or `unexpected end of file` alone does not prove incompatible firmware. Check the repository URL and connectivity first. Kernel modules must match the firmware and exact kernel ABI. If the firmware vendor does not provide them, use that vendor's matching repository or compatible firmware that includes the required modules. Useful diagnostics:

```sh
cat /etc/openwrt_release
uname -r
tail -n 60 /var/run/zirgozar/deps-install.log
```

> [!TIP]
> Nothing runs by itself after installation. The tunnel stays off until you turn
> the **Main switch** on.

---

**DNS prerequisite:** packages now require `dnsmasq-full`. For existing installations, the Dependencies installer replaces basic dnsmasq while preserving DNS and DHCP configuration. apk replaces the provider in one transaction. With opkg, all downloads and an offline rollback package are prepared before removal; a failed replacement restores basic dnsmasq. New opkg installations may need this one-time replacement before installing the package, since opkg cannot resolve the conflict automatically. See the [Persian installation example](README.md#-۲-نصب) for the download, replacement and rollback commands. The in-app updater performs this preparation automatically.

## 🚀 3. Your first connection

1. In LuCI go to **Services → Zirgozar**. The first page is **Basic
   Settings**.
2. As the page opens, the router starts measuring configs straight away; the
   status card shows how far it has got.
3. In the **Main** tab turn on **Main switch**, then press **Save & Apply**.

That is all. If there is no list to choose from — the default subscription
cannot be read, and you have no config of your own — go to **Configs**, press
**Import share links**, paste one of your own configs, and come back.

> [!WARNING]
> **If PassWall2 is running on the same router, turn it off first.** Two
> transparent proxies fight over the same packets and the loser is your
> connection. If Zirgozar sees PassWall2 redirecting traffic, it says so in the
status card.

---

## 🧭 4. The pages, and every option on them

The tabs across the top: **Basic
Settings, Configs, Node Subscribe, Other Settings, App Update, Rule Manage,
Geoview, Server-Side, Access Control, Runtime Logs**.

Choose English, Persian, Simplified Chinese or Russian from the language selector
at the top. The choice is saved in `lang` as `en`, `fa`, `zh` or `ru`.

Every option is also a line in `/etc/config/zirgozar`, an ordinary UCI
file; the name in backticks is its name there. Anything a page does can be done
by editing the file, and the other way round.

Click the question mark beside an option to open its help. Click outside the popup or press Escape to close it.

Two things hold on every page:

- **Nothing is changed until you press Save & Apply** at the foot of the page.
  Buttons that act at once — Manually update, Delete, Use and the like — say so
  beside the button, never at the top of the page.
- **Messages appear beside what they are about.** A warning is red and stays
  until the next press; anything else fades after a few seconds.

### ⚙️ 4.1 Basic Settings

The top row contains Status, Core, connection checks and Usage. Usage shows upload, download and total for today, the last seven days or the last thirty days; the selected period is remembered in the browser. The banner shows the application version and Uptime below the language selector.

Connection and core cards:

| Tile | What it shows |
|---|---|
| **Core** | Core name, version below the title, and RUNNING or NOT RUNNING status |
| **Instagram / Reddit / X Connection** | Press one: a single request is made through whatever the router's traffic goes through, and the time it took is shown — green under a second, amber under two, red above, or *N/A* when the check fails |

The **Status** card shows whether the tunnel is connected, which config
it is using, its protocol, its latency, and how routing is set. The server's
IP address is **blurred** so that it does not end up in a screenshot or a video;
Hover over or tap the address to reveal it. Beside it are the flag and name of the country the tunnel comes out in - the country sites see you in - asked through the tunnel itself for each new config and every quarter of an hour. A
config chosen by hand gets its latency from one handshake to its port. A
progress bar appears while configs are being measured; **Choose again** throws away the
current choice and measures afresh. A message the router needs you to act on
appears here, with a cross to put it away. Each time the tunnel starts again the old message goes; if the trouble is still there, that start says so again.

The form below has five tabs: Main, Shunt Rule, DNS, Log and Maintain.

#### Main

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Main switch** | `enabled` | off | The tunnel on or off. Save and apply for it to take effect; it holds across a reboot |
| **Active core** | `core_engine` | Auto | *Auto* (value `xray`): Xray, and sing-box on its own for a config Xray cannot run (AmneziaWG, hysteria2, tuic); an OpenVPN config is always carried by OpenVPN itself; or `sing-box` or `sing-box-lx` for every config. sing-box is given the same configuration, translated: same inbounds, rules, DNS and Iran split; hysteria2 and tuic nodes are dialled directly, with no helper program. Not carried over: mux, noise, FakeDNS, mKCP and the poisoned-address inbound; traffic statistics are counted by polling and run a little low. The official sing-box has no xhttp; [sing-box-lx](https://github.com/Leadaxe/sing-box-lx) does, and is installed from the Cores list on this page with one press (its path is **Sing-Box-LX App Path**). If the chosen sing-box is missing or cannot run the tunnel, Xray takes over and the page says so |
| **Node** | `node` | Auto (fastest) | Auto measures the configs and uses the fastest. A config chosen here - one added by hand or one from a subscription - is used as it is, and nothing is measured. A subscription's config is kept by what it is, and each time the list is read it is found again: the same config; then protocol, address and port; address and port; address; name. When none is left, the subscription's first config, and the log says so |
| **Preproxy** | `preproxy_enabled` | off | Every config the tunnel may choose dials out through a config of yours first — the pre-proxy. For configs that cannot be reached from here directly, or to hide which ones are being used. With it on, the first-pass handshake is skipped, because no config is reached directly |
| **Preproxy Node** | `preproxy_node` | — | The config dialled first. Only configs added by hand on Configs |
| **Localhost Proxy** | `localhost_proxy` | on | The router's own traffic goes through the tunnel too — its downloads, its clock, its package manager, and so the routing data and the cores from GitHub. While a config is being measured or a subscription read it goes direct, so the router can always repair its own tunnel. On by default |
| **Client Proxy** | `client_proxy` | on | Devices on the LAN go through the tunnel. Turned off, they do not, but the devices named on Access Control still do |
| **Kill switch** | `kill_switch` | off | Off: whenever the tunnel is not carrying the network — stopped, failed, restarting, or not up yet after a reboot — traffic goes out directly, untunnelled ("a cut tunnel is better than a cut internet"). On: a permanent rule of its own, apart from the tunnel (the `zirgozar_ks` table in nftables, the `ZGZ_KS` chain in iptables), closes the devices' way out by the uplink and is not removed when the tunnel stops or fails; a boot script of its own puts it in place before the network is up, so the gap between a restart and a boot is covered too. Devices reach the local network and nothing else, except: the "direct" addresses of the Traffic Rules page, the "not through the tunnel" devices of Access Control, the forwarding ports that go straight out, replies to connections that came in from outside, and — with the Iran split on — Iranian destinations (the list is cut out of `geoip.dat` with Geoview; without it Iranian destinations stay closed too). Pings, which the tunnel does not carry, are blocked as well. The result: without the tunnel there is no foreign internet, but nothing ever goes out directly without your knowing. To get the direct network back, turn this off and save. The router's own DNS behaves as before: when the tunnel stops it goes back to the operator's |
| **Node Socks Listen Port** | `node_socks_port` | 1070 | A SOCKS server on the router that goes out the way the tunnel does. Empty for none |
| **Node Socks Bind Local** | `node_socks_bind_local` | on | That SOCKS server answers the router itself only |
| **Socks Main switch** | `socks_enabled` | off | More SOCKS ports, each through a config of its own — the **Socks Config** table under it |
| **Restore defaults** | `factory_reset` | off | Tick it and save: the tunnel comes down, every config and subscription is deleted and every setting goes back to how it was installed (an untouched copy lives in `/usr/share/zirgozar`). The routing data, the downloaded cores and the traffic history are kept. It asks before it is ticked, and there is no undo |

**Socks Config** (a `config socks` section per row):

| Column | In the file | What it does |
|---|---|---|
| **Enable** | `enabled` | This port on or off |
| **Socks Node** | `node` | The config this port goes out through; empty is the one the tunnel is using |
| **Socks Listen Port** | `port` | The port. A new row suggests the next free one from 1090 |

#### Shunt Rule

Routing by rules. The rules themselves — which traffic each is
about — and where each one goes are both here, in one table.

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Domain Strategy** | `domainStrategy` | Auto | *AsIs*: only the name is used for routing. *IPIfNonMatch*: when no rule matches the name, it is resolved to addresses and the rules are tried again. *IPOnDemand*: the name is resolved as soon as an address rule is met. Auto picks IPIfNonMatch when a rule or the Iran split has addresses in it, and AsIs otherwise |
| **Domain matcher** | `domainMatcher` | hybrid | Xray's matching engine: *hybrid* is faster, *linear* uses less memory |
| **FakeDNS Main switch** | `shunt_fakedns` | off | Lets the rules below use FakeDNS: their names get made-up addresses and the config looks up the real one at the far end — for streaming services that unlock by DNS, or to save a lookup. The router itself can open those names only with Localhost Proxy on |
| **Shunt Rule Group** | `shunt_group` | default | Only the rules of this group are used. Save and apply for the table to show them |
| **Default** | `default_node` | the config the tunnel is using | Where everything no rule claims goes |
| **Default FakeDNS** | `default_fakedns` | off | Everything the tunnel carries gets made-up addresses — the DNS tab's FakeDNS, and like it, only with lookups sent straight into the tunnel |
| **Default Preproxy** | `default_preproxy` | none | When the Default row goes to a config added by hand, it is reached through this one first |

The table has a row per rule of the chosen group (each row a
`config shunt_rules` section). **Add** makes a new rule, **Edit** opens its
details, **Delete** removes it, and the blue handle changes their order — the
rules are applied in that order. Its columns:

| Column | In the file | What it does |
|---|---|---|
| **Rule** | `remarks` | The rule's name |
| **Node** | `node` | *Close (Not use)*: the rule is ignored. *Use default node*: wherever Default goes. *The config the tunnel is using*, *Direct Connection*, *Blackhole (Block)*, or one of your configs |
| **FakeDNS** | `fakedns` | This rule's names get made-up addresses, when the main switch above is on. Not for a rule going direct or blocked |
| **Preproxy** | `preproxy` | When the rule goes to one of your configs, it is reached through this one first. One layer only: a config with a chain of its own keeps it |

In each rule's edit window, the fields:

| Field | In the file | What it does |
|---|---|---|
| **Shunt Rule Group** | `group` | Its group; this tab uses one group at a time. A new rule is made in the chosen group |
| **Protocol** | `protocol` | http, tls, quic, bittorrent — matches only those |
| **Inbound Tag** | `inbound` | Transparent proxy, Socks, or — none ticked — both |
| **Network** | `network` | TCP, UDP or both |
| **Source** | `source` | A device's address, a range, or `geoip:private` |
| **Port** | `port` | Such as `443`, `80,443` or `1000-2000` |
| **Domain** | `domain_list` | One a line: `domain:` a name and everything under it, `full:` that name only, `regexp:`, `keyword:` or a plain word anywhere in the name, `geosite:` a list from the routing data. `#` starts a comment |
| **IP** | `ip_list` | One a line: an address, a range, or `geoip:` and a country code |

Shunt rules steer the tunnel's own traffic — the transparent proxy and the
SOCKS ports without a config of their own. They come after the blocks, the
local network and the direct names, and before the Iran split, so a rule about
one Iranian site is not overruled by the split. A device with a config of its
own on Access Control keeps that config.

#### DNS

The DNS tab: a **Direct DNS** for everything that goes straight out, and
a **Remote DNS** for everything that goes through the tunnel.

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Name lookups** | `dns_mode` | Through dnsmasq | *Through dnsmasq* runs an isolated resolver whose only upstream is the tunnel DNS. Local records and DHCP names are imported without importing system upstream servers; lease changes appear within five seconds. *Straight into the tunnel* resolves outside names and loses the ones on your own network. *Leave alone* does not touch DNS at all |
| **Direct DNS Protocol** | `direct_dns_protocol` | Auto | Direct DNS answers for everything that goes straight out, and for the names of the configs themselves — which can never be looked up through the tunnel they are the way into. Auto uses the router's own upstream, then the ISP's |
| **Direct DNS** | `direct_dns` | — | With UDP or TCP above: the resolver, `1.2.3.4` or `1.2.3.4:53`. Iranian public resolvers are offered; picking one means it sees every name that goes straight out |
| **Direct Query Strategy** | `direct_dns_query_strategy` | UseIPv4 | Which address families to ask the direct resolver for |
| **Remote DNS Protocol** | `remote_dns_protocol` | TCP | TCP, UDP, DoH or DoT; DoQ and DoH3 additionally require sing-box. TCP is the default because a great many free configs carry no UDP, and a lookup sent as UDP through one of them is simply lost |
| **Remote DNS** | `remote_dns` | 8.8.8.8 | The resolver for TCP or UDP. Cloudflare, Google, Quad9 and OpenDNS are offered. Google and not Cloudflare by default: configs built on Cloudflare Workers - patterniha's list, for one - cannot reach 1.1.1.1, and through them no name was ever found. A router left on the old 1.1.1.1 default is moved to 8.8.8.8 once |
| **Remote DNS DoH** | `remote_dns_doh` | `https://8.8.8.8/dns-query` | For DoH: an address, such as the one a DNS service like NextDNS or uBlockDNS gives you. A hostname requires one literal bootstrap IP after a comma. Missing or invalid bootstrap IPs cause an error; the endpoint is never looked up through direct DNS |
| **DoT / DoQ server** | `remote_dns_tls`, `remote_dns_tls_port`, `remote_dns_tls_server_name` | 1.1.1.1, 853, cloudflare-dns.com | IP, port and certificate name. TLS verification is always enabled. DoT works with both engines; DoQ requires sing-box |
| **Client encrypted DNS policy** | `encrypted_dns_policy` | proxy | `proxy`: tunnel 853 and known DoH; `strict`: also protect 5353 and `dns_guard_ports`, block uncaptured connections and preserve the Iran split for ordinary websites; `rules`: follow traffic rules. With Kill switch on, the strict guard survives service stop. Unknown DoH and unlisted ports are outside the guarantee |
| **Remote DNS EDNS Client Subnet** | `remote_dns_client_ip` | — | Tells the DNS server where the client is, so a CDN can answer with an edge near it. Not a private address, and the server must support RFC 7871 |
| **Remote DNS Outbound** | `remote_dns_detour` | Remote | Whether the remote resolver is reached through the tunnel or straight out |
| **FakeDNS** | `remote_fakedns` | off | Answers with made-up addresses and lets the tunnel find the real one at the far end, saving a lookup on every new site. Only with *Straight into the tunnel*: with dnsmasq in front, the router's own lookups would be made up too |
| **Remote Query Strategy** | `remote_dns_query_strategy` | UseIPv4 | Which address families to ask the remote resolver for |
| **Domain Override** | `dns_hosts` | — | One per line: a name, a space, and the address it should resolve to |
| **DNS Redirect** | `dns_hijack` | on | Some devices ignore the router and ask 8.8.8.8 or 1.1.1.1 themselves. Those questions leave without the tunnel, so the answer is whatever the censor wants, and the device connects to it looking perfectly healthy. This drags them back to the router |

#### Log

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Enable Node Log** | `log_node` | on | What the core itself says, shown on Runtime Logs beside this program's own log |
| **Log Level** | `loglevel` | warning | debug, info, warning or error. debug is a great deal of output |

Under them, **Traffic through the tunnel**: today, the last seven days and this
calendar month as rings — the total in the middle, download and upload under it — and
the last fortnight as bars, plus how much went straight out this month. The
figures are read from the core every five minutes and added up in memory; how
often they reach flash is set on Other Settings.

#### Maintain

**Backup** saves client and server settings, configs, subscriptions, shunt rules,
WARP and Aether accounts, and routing data. Core binaries and traffic history
are excluded. **Restore** imports the backup; settings from a different version
may be incompatible.

### 📋 4.2 Configs

The Node List: which configs are used and how they are measured, the
configs you add by hand, and every config the router has.

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Nodes to use** | `sources` | Only manually added configs | *Only manually added configs*, *All configs*, or *Only the subscriptions*. This decides who may be measured, not who wins: the fastest is used, wherever it came from. A config added by hand joins the list rather than replacing it |
| **Automatic detection delay** | `auto_detection_time` | TCP Ping | When the page opens, each config added by hand is measured this way and the answer put in its column: *Close*, *Ping*, or *TCP Ping* |
| **Show server address and port** | `show_node_info` | off | Shows each config's address and port under its name in the list at the bottom |
| **URL Test Address** | `test_url` | `http://www.gstatic.com/generate_204` | What a real request through a config asks for — when configs are measured and when the URL Test column is pressed |

**Node selection** — this program's own: how the
fastest config is found when the Node in Basic Settings is Auto (section 5).

| Option | In the file | Default | What it does |
|---|---|---|---|
| **First pass** | `prefilter` | TCP handshake | How it is decided a config is worth measuring properly: a TCP handshake to its real port, a ping, or both. A ping is wrong often enough to matter: a config behind a CDN answers at the edge, and many working ones drop ICMP |
| **Good enough (ms)** | `good_ms` | 1000 | The first config measured faster than this is the one used. Lower means a better config and a longer wait |
| **Measured at a time** | `batch_size` | 10 | How many configs are measured properly in one go |
| **Batches at most** | `max_batches` | 5 | How far down the list to keep going when none is fast enough |
| **Checked at once** | `sift_parallel` | 30 | How many handshakes run at once in the first pass. **Lower it on a router with little RAM** |

**Nodes added manually** — a `config node` section per row. Above the table,
The buttons:

| Button | What it does |
|---|---|
| **Add** | A new config on its own page, field by field: every protocol, WARP, WireGuard and OpenVPN among them |
| **Import share links** | Paste share links, one per line; each becomes a config of its own, named the way its link names it |
| **Add file** | A config from a link or a whole file: a WireGuard .conf, an OpenVPN .ovpn, an Xray .json, a Clash .yaml or .yml |
| **Select all / DeSelect all** | Ticks or clears the box on every row |
| **Delete select nodes** | Deletes the ticked configs — never the one the tunnel is using right now |
| **Reassign Group** | Puts the ticked configs in a group |
| **Clear all nodes** | Deletes every config added by hand |

Every setting that named a deleted config — the Node in Basic Settings, a
preproxy, a Socks port, an access rule, a shunt rule — is cleared with it,
rather than left pointing at nothing.

| Column / field | In the file | What it does |
|---|---|---|
| **Name** | `name` | Your name for it. Left empty, the name after the `#` in the link is used, Persian included |
| **Type** | — | What the link is: vless, vmess, trojan, shadowsocks, socks, hysteria2, tuic, wireguard, warp |
| **Group Name** | `group` | For your own order; empty is the default group |
| **Ping / TCPing / URL Test** | — | Three different questions: an ICMP round trip to the address (says nothing about the server behind it); a handshake to the port the tunnel will use; a whole request carried through the config — the only one that proves it works. The request is carried by the active core, as the automatic ranking's are: with sing-box or sing-box-lx chosen under **Active core**, by that sing-box, so a config is measured the way the tunnel will run it; by Xray where the tunnel would fall back to Xray too - no sing-box, or a config sing-box cannot speak. Each says *Test* until pressed. `✕` is no answer, `—` a test that cannot be run on that config |
| **On** | `enabled` | This config on or off |
| **Share link** (edit window) | `link` | A share link — vless, vmess, trojan, ss, socks, hysteria2, tuic, wireguard — several one per line, or a whole WireGuard `.conf`. **Browse…** puts a file's contents in the box; nothing is uploaded |
| **Chain Proxy** (edit window) | `chain_proxy` | the chain: *Preproxy Node* — this config is reached through another; *Landing Node* — traffic goes through this config and leaves from another |
| **Preproxy Node** | `preproxy_node` | The config dialled first |
| **Landing Node** | `to_node` | The config traffic finally leaves from |

Beside **Edit** and **Delete** on each row: **To Top** moves it to the top,
**Use** makes it the Node in Basic Settings and reconnects if the tunnel is on,
**Copy** makes a copy under it.

**The edit page.** **Edit** on a config opens a page of its own,
Node Config. A vless, vmess, trojan, shadowsocks, socks, http, hysteria2 or
tuic link is shown there field by field: protocol, address, port, ID or
password, flow, security (TLS or REALITY, with SNI, alpn, fingerprint, public
key, Short Id and Spider X; a link's `pqv`, the ML-DSA-65 key the REALITY
server is checked with, is kept and given to Xray - sing-box has no such check
and connects without it) and transport (RAW, WebSocket, gRPC, HTTP/2,
HTTPUpgrade, XHTTP with its Extra, mKCP with its Seed). Saving builds the link
again from the fields; parameters the page has no field for are kept as they
were. A WireGuard or OpenVPN file, or several links in one config, is edited as
The text it is. Above the fields are the four buttons: **From Share URL** puts a new
link or file in place of this config (Save & Apply keeps it), **Build Share
URL** shows the link the fields make now, ready to copy, **Generate QRCode**
shows that link as a QR code (drawn in the browser, no internet needed), and
**Export Config File** downloads the saved config as a whole Xray client
configuration, with a SOCKS port on 1080 and an HTTP port on 1081 at
127.0.0.1. What a link has no place for is at the bottom of the same page,
and applies to configs Xray carries:

| Field | In the file | What it does |
|---|---|---|
| **TLS Chain Fingerprint (SHA256)** | `tls_pin` | Connects only when the server's chain fingerprint matches |
| **TLS Certificate Name (CertName)** | `cert_name` | The server's certificate name is checked against this |
| **TLS Certificate (PEM)** | `tls_pem` | The server's chain is checked against this certificate instead of the usual ones |
| **ECH** | `ech` | An ECH configuration, or a domain and the DNS that publishes it. A link with an `ech` parameter, as PattN writes them, brings its own; this field wins over it |
| **Cipher Suites** | `cipher_suites` | The cipher suites allowed, separated by colons. Links made by [PattN](https://github.com/patterniha/PattN) carry them in `cs`, and they are read from there; with the `unsafe` fingerprint they change what the first packet of TLS looks like |
| **User-Agent** | `user_agent` | For WebSocket, HTTPUpgrade, XHTTP and gRPC |
| **FinalMask** | `finalmask` | This config's own finalmask as JSON; the fragment and noise of the Xray tab are still added unless it has its own. A link with an `fm` parameter - PattN's fragment of the TLS hello - brings its own |
| **TCP Fast Open** / **tcpMptcp** | `tcp_fast_open` / `tcp_mptcp` | The server has to support it too |
| **Domain DNS Resolve** | `dns_resolver` | When the config's address is a domain, it is looked up directly through this DNS (such as `udp://1.1.1.1` or `https://1.1.1.1/dns-query`) |
| **Domain Strategy** | `domain_strategy` | Whether a domain is turned into an IP before connecting, and which IP version |
| **Happy Eyeballs** | `happy_eyeballs` | IPv4 and IPv6 are tried together and the faster one is used |

With the sing-box core, ECH, the cipher suites, the PEM certificate, TCP Fast
Open, MPTCP and Domain Strategy are translated too; sing-box has no chain
fingerprint or CertName, and those are left out.

**WireGuard.** `PrivateKey`, `Address`, `MTU`, `Reserved`, `PublicKey`,
`PresharedKey`, `Endpoint` and `PersistentKeepalive` are read. `AllowedIPs` and
`DNS` are deliberately ignored: routing and name lookups are Zirgozar's own
settings.

**OpenVPN.** An OpenVPN config is carried by the official OpenVPN client (`openvpn-openssl`) and by nothing else. When it is not on the router, *Router requirements* installs it; until it is, the config does not run and the page says so. The `.ovpn` profile is given to OpenVPN as it is, so every directive the official client knows works: a static key (`<secret>`), `pkcs12`, `socks-proxy` and `http-proxy`, `ping-restart` and `connect-retry`, `tun-mtu`, `mssfix` and `fragment`, and the rest. Only what would act on the router rather than on the connection is taken out: scripts and plugins, the management socket, the routes and DNS the profile would install, and the device name. So are the directives OpenVPN 2.6 refuses a whole profile over, which profiles made for Windows or for an old server carry: `ip-win32`, `route-method`, `dhcp-renew` and the other Windows-only ones, `key-method`, `keysize`, `ncp-disable`; `tls-remote` becomes `verify-x509-name`. A server too old to negotiate a cipher is offered the one the profile's `cipher` line names and falls back on it, as the sing-box that carried OpenVPN before did; BF-CBC and the other old ciphers need `libopenssl-legacy` on the router. The names of the profile's servers are looked up directly, never through the tunnel OpenVPN is opening. What goes through the tunnel is this program's decision, not the profile's. OpenVPN makes the device `zgzovpn` and the core's way out for this node is bound to it, so the Iran split, DNS and the rules work as for any other node, whether the active core is Xray or sing-box. A user name and password, and the pass phrase of an encrypted private key, go in the settings of the config when the profile does not carry them. An OpenVPN config can be built field by field under **Add**, or read from its file with **Add file**. A TAP profile (`dev tap`) is not supported. Like hysteria2 it is chosen by hand: the automatic ranking does not measure it.

**L2TP / IPsec.** Choose L2TP / IPsec under **Add** and enter the IPv4 server or domain, port (usually 1701), username and password. Enable **Use IPsec** and enter the provider PSK for an IPsec account. Import plain accounts as `l2tp://user:password@server:1701?ipsec=0#name` and IPsec accounts as `l2tp+ipsec://user:password@server:1701?psk=key#name`; URL-encode special characters in credentials and PSKs. MTU defaults to 1400. **Router requirements** installs the dependencies. The client creates `zgzl2tp` and the routing core sends the primary outbound through it, retaining the Iran split and routing rules. Ping measures the server address; TCPing measures a TCP handshake through the tunnel to the test URL, and URL Test measures the full request. Plain L2TP has no encryption. L2TP is supported as the primary tunnel and as a balancer member, with a separate device and routing table per member. It cannot be placed in a proxy chain.

**PPTP and SSTP.** Choose PPTP or SSTP under **Add** and enter the server (IPv4 or domain), username and password. The port can be left empty: 1723 for PPTP, 443 for SSTP. Import them as `pptp://user:password@server:1723?mppe=1#name` and `sstp://user:password@server:443#name`; URL-encode special characters in credentials. MTU defaults to 1400. **Router requirements** installs the dependencies: the PPTP plugin and MPPE for PPTP, and `sstp-client` with OpenSSL's legacy module for SSTP. Like L2TP, the client creates a device of its own (`zgzpptp` or `zgzsstp`) and the routing core sends the primary outbound through it, keeping the Iran split and routing rules. SSTP runs inside HTTPS and gets through most firewalls; the server certificate is not checked. PPTP's encryption is weak; its MPPE encryption is on by default. Both are supported as the primary tunnel and as balancer members, with separate devices and routing tables. Proxy chains are not supported.

**IKEv2.** Choose IKEv2 under **Add** and enter the server (IPv4 or domain). **Sign-in** is a username and password (EAP, with the server proving itself by certificate) or a shared key alone (PSK). The port can be left empty: 500. The server certificate must come from a public authority such as Let's Encrypt; when the provider supplies its own CA certificate, paste it under **Certificate authority**, and when the name in the certificate is not the server address, enter it under **Server identity**. Import them as `ikev2://user:password@server:500?id=vpn.example.com#name` and `ikev2://server:500?psk=key#name`; a CA certificate comes as `ca=` in base64. MTU defaults to 1400. Connecting or testing installs missing prerequisites for this protocol: strongSwan with EAP and OpenSSL, and the XFRM interface kernel module. **Router requirements** remains available. Opening a page does not run this check. For PureVPN, select username/password authentication and enter `pointtoserver.com` under **Server identity**; it is not a PSK. The client creates a device of its own (`zgzikev2`) and the routing core sends the primary outbound through it, keeping the Iran split and routing rules. Other strongSwan connections on the router are left alone. Supported as the primary tunnel and as a balancer member, with a separate XFRM device and routing table. Proxy chains are not supported.

**AmneziaWG.** A WireGuard `.conf` that carries any of the AmneziaWG lines - `Jc`, `Jmin`, `Jmax`, `S1` to `S4`, `H1` to `H4` (a number or a range) and the decoy packets `I1` to `I5` - is an AmneziaWG node, version 2 or 3. Xray cannot speak it, and neither can the official sing-box: it is carried by [sing-box-lx](https://github.com/Leadaxe/sing-box-lx). While this config is chosen, sing-box-lx carries the whole tunnel by itself and Xray stands aside. Without sing-box-lx installed the page says so. Chosen by hand, like hysteria2 and OpenVPN.

**Amnezia links and API.** Import native AmneziaWG `vpn://` exports or current API subscriptions through **Configs → Import share links**. To create a Free connection for Iran, import `amnezia://free?country=ir`; when prompted, enter the displayed CAPTCHA and press Import again. Legacy `api_endpoint` keys are rejected explicitly. Bootstrap and renewal need API access; official fallback relays are tried and valid cached configs work offline. Set `zirgozar.config.amnezia_proxy` to an HTTP(S) or SOCKS5 proxy if needed. Private account files live under `/etc/zirgozar/amnezia`. Import API links one at a time.

**WARP.** Made with **Add**, with WARP as the protocol: a name, a mode, the exit country for Psiphon, a WARP+ licence if you have one, and the rest of its settings. It has no server of its own: [warp-plus](https://github.com/bepass-org/warp-plus) registers a free Cloudflare account by itself, finds a WARP address that answers from here, and hands the tunnel to Xray (or sing-box) as a SOCKS port on the router - so shunt rules, DNS, Access Control and the traffic figures work as with any other config. Install warp-plus on **App Update**. In the file it is a `warp://` link - `warp://[licence@]endpoint-or-auto?mode=…#name`, the shape Hiddify writes - and its edit page has these fields:

| Field | In the link | What it does |
|---|---|---|
| **Mode** | `mode` | *WARP*: Cloudflare's own exit. *WARP in WARP*: a second WARP behind the first, for another exit address. *Psiphon behind WARP*: an exit in the country you choose |
| **Exit country** | `country` | Psiphon only: one of the 31 countries warp-plus has |
| **Endpoint** | before the `?` | A WARP address and port, such as `162.159.192.1:2408`. Empty lets warp-plus choose |
| **Scan for an address** | `scan` | Tries the WARP addresses and takes one that answers. Most are blocked in Iran; leave it on. Only with no endpoint |
| **Scan: slowest answer** | `rtt` | Addresses slower than this, in ms, are passed over. 1000 by default |
| **IP version** | `ipv` | Both, IPv4 only or IPv6 only |
| **WARP+ licence** | before the `@` | Optional; makes the account WARP+. One licence works on five devices |
| **DNS inside WARP** | `dns` | `1.1.1.1` by default |
| **Reserved** | `reserved` | Three numbers; empty is the account's own |

**WARP account**, under those fields, says whether there is an account, free or WARP+, and how much WARP+ data is left. Each WARP config keeps its own account in `/etc/zirgozar/warp/<section>`, so a reboot does not register a new one. warp-plus registers one by itself the first time it connects, as long as Cloudflare's registration address opens from here - which in Iran it often does not. **Register** makes the account now, through whatever way the router's own traffic goes: with another config connected and **Localhost Proxy** on, through that config. **New account** throws the current one away and makes another.

Connecting can take up to a minute (the scan, and for Psiphon finding a server), and the service waits two. Like OpenVPN it is chosen by hand: the automatic ranking does not measure it. Its **URL Test** runs a warp-plus of its own for the test and takes up to a minute; Ping and TCPing mean nothing for it.

Plain WARP, once it has an account, also works where Xray has to hold the config itself: as a **Preproxy Node** or a **Landing Node** (vless and then out through WARP, for a site that refuses datacenter addresses), in a **shunt rule**, on **Access Control**, for a **SOCKS port** and as a **Server-Side** way out. There the same account is built as Xray's own WireGuard outbound, sent to the config's endpoint or `162.159.192.1:2408`. WARP in WARP and Psiphon are things only warp-plus does, and run only as the tunnel's own config. A WARP config that is the tunnel's config right now goes the tunnel's way in shunt rules and Access Control, rather than as a second session on the same account.

**Carry with warp-plus.** The edit page of a plain WireGuard config (not AmneziaWG) has a tick box of that name. warp-plus sends junk ahead of every handshake, which gets WireGuard past a filter that drops it on sight. Ticked, the config runs the way WARP does; as a pre-proxy or a landing node Xray still carries it.

**WARP over MASQUE.** A fourth mode for a WARP config: WARP reached over MASQUE (HTTP/3 on port 443) instead of WireGuard, for a connection that blocks WARP's WireGuard. It is carried by [Vwarp](https://github.com/voidr3aper-anon/Vwarp), installed on **App Update**. An empty endpoint is `162.159.198.1:443`; an address alone will do, on 443. Vwarp makes its own MASQUE account, and **Register** makes it through the tunnel that is up. In the link: `mode=masque`.

**Disguise (noize).** A new field of a WARP config: junk and padding around the first packets of WireGuard or MASQUE, so that a filter does not recognise them - *Off*, `minimal`, `light`, `medium`, `heavy`, `stealth`, `gfw` or `firewall`. Heavier gets past more and connects more slowly. Anything but Off hands the config to Vwarp; MASQUE is `medium` unless told otherwise. In the link: `noize=…`.

**All configs** — the list at the bottom: every config the router knows about, measured
first. **TCPing** is filled in for all of them; **URL Test** only for those that
answered, and only until one fast enough was found, so most of that column is
empty by design. **Check all** runs the handshake for the whole list
without disturbing a tunnel that is carrying traffic; **Use** beside a row
connects through that config.

**XDRIVE (VLESS).** Select this transport for a VLESS config and paste its `xdriveSettings` object into **XDRIVE settings (JSON)**. `service` can be `google-drive`, `template`, `local` or `s3`; set `remoteFolder` and the service credentials in `secrets`. Nested `template` operations, including `hrefPath`/`hrefMethod`, and `xmux` settings are preserved. For HTTP/3 select TLS with ALPN set to `h3` only. Use Xray 26.10.22 or newer; S3 requires official Xray 26.10.29 or newer.

For S3, `remoteFolder` is a relative prefix inside the bucket. Put `AccessKeyID`, `SecretAccessKey` and an optional `SessionToken` in the `secrets` array. The `s3` object holds `endpoint`, `region`, `bucket` and `pathStyle`. The default `pathStyle` is true; false requires a DNS endpoint and a DNS-compatible bucket name. Client and server settings and share links preserve these fields. The [Persian guide](README.md) includes a complete S3 JSON example.

Google Drive's new slot transport in Xray 26.10.29 runs inside the core without another application setting. Both client and server must have compatible cores. Local and template storage retain segment transfer.

XDRIVE requires VLESS encryption and no `flow`. Generate a matching pair with `xray vlessenc`: put `decryption` on the server and `encryption` in the client. The required client Mux is enabled automatically; `xmux` separately controls connections to storage. Imported Xray JSON and the app's VLESS share links keep the transport settings. Automatic selection skips the TCP prefilter for XDRIVE and measures the actual proxy path instead.

### 🔗 4.3 Node Subscribe

The Node Subscribe. First, for all subscriptions:

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Keyword filter method inside the config** | `filter_keyword_mode` | Discard List | Configs are kept or dropped by words in their names; a word matches anywhere in the name, exactly as written. *Close*, *Discard List*, *Keep List*, *Discard List, But Keep List First*, *Keep List, But Discard List First* — the five modes |
| **Discard List** | `filter_discard_list` | — | The words that drop a config |
| **Keep List** | `filter_keep_list` | — | The words that keep a config |
| **Nodes kept at most** | `max_nodes` | 300 | From all the subscriptions together. A long list takes longer to measure and more memory to hold |
| **Manual subscription All** | — | — | Reads every subscription now |
| **Delete All Subscribe Node** | — | — | Drops what every subscription brought; it comes back the next time they are read |

Then the table, a `config subscription` section per row: **Name**, **Subscribe
Info** (how many configs, what is left of the allowance and when it runs out —
when the provider says — and when it was last read or why it could not be),
**Subscribe URL**, **On**, and per row **Delete Nodes** and
**Update**.

Accepted: a plain list of links, one base64 block, or a whole configuration —
Xray, sing-box (the [sing-box-lx](https://github.com/Leadaxe/sing-box-lx) fork
and its `xhttp` too), Clash JSON or `.yaml`, a hysteria2 `.yaml`, a WireGuard
`.conf`. AmneziaWG is deliberately skipped: Xray cannot speak it.

Each subscription's edit window:

| Tab | Option | In the file | Default | What it does |
|---|---|---|---|---|
| Main | **Name** | `name` | — | Its name; two subscriptions cannot share one |
| Main | **Subscribe URL** | `url` | — | Its address, `http://` or `https://` |
| Main | **Or a file** | `content` | — | Instead of an address: a configuration file. **Browse…** fills it in; leave the address empty |
| Main | **On** | `enabled` | on | This subscription on or off |
| Main | **Subscribe URL Access Method** | `access_mode` | Auto | *Auto*: the way the router's own traffic goes when Localhost Proxy is on; otherwise through the tunnel when it is up, and straight out when it is not. *Direct Connection*, or *Proxy* — through the tunnel's own SOCKS port |
| Main | **User-Agent** | `user_agent` | v2rayN/9.99 | What the request says it is. Some providers answer an unknown client with a page instead of the list |
| Keyword filter method inside the config | **Keyword filter method inside the config** | `filter_keyword_mode` | Use global config | This subscription's own filter, or the global one above |
| Keyword filter method inside the config | **Discard List / Keep List** | `filter_discard_list` / `filter_keep_list` | — | Its own words |
| Auto Update | **Update Once on Boot** | `boot_update` | off | Read once after every boot |
| Auto Update | **Auto Update Mode** | `update_week_mode` | Disable | *Disable*: only when its button is pressed, or once if it has never been read. *Every 15 minutes* — how the default list is read. *Loop Mode*: every so many hours. *Every day*, or one day of the week |
| Auto Update | **Update Time** | `update_time_mode` | 0:00 | The time, for every day or one day of the week |
| Auto Update | **Update Interval(hour)** | `update_interval_mode` | 2 | The hours, for Loop Mode |
| Chain Proxy | **Chain Proxy** | `chain_proxy` | Close | For every config of this subscription: *Preproxy Node* or *Landing Node*. Xray configs only; a hysteria2 or tuic one is left out of a landing chain |
| Chain Proxy | **Preproxy Node** | `preproxy_node` | — | Each config of this subscription is reached through this one |
| Chain Proxy | **Landing Node** | `to_node` | — | Traffic goes through a config of this subscription and leaves from this one |

What a subscription brought is kept on flash as well — written only when it
changed — so a reboot does not lose a list that is read once a week.

For an ECH node whose plain DNS key lookup is blocked, open the node editor and enable **ECH DNS through TLS (echOutbound)**. This preset queries `h2c://1.1.1.1/dns-query` through a TLS outbound to `1.1.1.1:443` with the Microsoft SNI, `fromMitM` certificate/ALPN handling and Chrome fingerprint. The ECH field can specify the query domain, for example `cloudflare-ech.com+h2c://1.1.1.1/dns-query`; otherwise the node SNI is used. The preset replaces the resolver with Cloudflare. Use a recent Xray with `echSockopt` and `fromMitM` support; sing-box cannot carry this preset. It is off by default and is included in URL tests and exported node configurations when enabled.

### 🧰 4.4 Other Settings

**LED color** is on the Appearance page. On supported RGB indicators, add rules with an inclusive URL-test latency range, a color, and a steady or blinking mode. Blinking allows an adjustable rate on supported hardware. Rules cannot overlap. If no rule matches or the test fails, the indicator shows steady red. Disabling the feature restores OpenWrt LED settings.

Home renders without waiting for subscription processing; node choices are filled in afterwards. The traffic period is remembered in the same browser.

The Other Settings, section by section.

**Delay Settings**

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Open and close Daemon** | `start_daemon` | on | Independent tunnel health checks; two consecutive failed requests trigger repair. Subscription updates have their own schedule |
| **Health check interval** | `health_interval` | 3 minutes | Choose 1, 2, 3, 5, 10, 15 or 30 minutes |
| **Replace a repeatedly slow config** | `health_switch_slow` | on | Auto selection only: two slow checks plus a confirmation trigger an alternative sweep. A replacement must pass another request and be at least 1.5 times faster. Sweeps are at least 10 minutes apart |
| **Minimum slow delay** | `health_slow_ms` | 1500 ms | A request must exceed this delay and twice the best observed delay of the current config. This measures request latency, not download throughput |
| **Delay Start** | `start_delay` | 1 | Seconds to wait after the router boots before starting |
| **Stop automatically mode** / **Stop Time** | `stop_week_mode` / `stop_time_mode` | Disable / 0:00 | Stop the tunnel every day or on one day of the week, at this time |
| **Start automatically mode** / **Start Time** | `start_week_mode` / `start_time_mode` | Disable / 0:00 | Start it the same way |
| **Restart automatically mode** / **Restart Time** | `restart_week_mode` / `restart_time_mode` | Disable / 0:00 | Restart it the same way — or, with *Loop Mode*, every so many hours |
| **Restart Interval(Hour)** | `restart_interval_mode` | 2 | The hours, for Loop Mode |

The week starts on Saturday. These scheduled jobs are kept only while the Main
switch is on.

**Forwarding Settings**

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Do not forward these TCP ports** | `tcp_no_redir_ports` | none | TCP ports that never go through the tunnel — before everything else |
| **Do not forward these UDP ports** | `udp_no_redir_ports` | none | The same for UDP |
| **Forward these TCP ports** | `tcp_redir_ports` | All | The TCP ports that do: all, common ones, or only web (80, 443) |
| **Forward these UDP ports** | `udp_redir_ports` | All | The same for UDP |
| **Prefer firewall tools** | `firewall_backend` | Auto | nftables or iptables. Auto is right unless the router has both and the wrong one is picked |
| **TCP Proxy Way** | `tcp_proxy_way` | REDIRECT | TPROXY carries TCP and UDP on one port. REDIRECT sends TCP to a port of its own, for a kernel whose TPROXY misbehaves with TCP; UDP is always TPROXY |
| **Hijacking ICMP (PING)** | `accept_icmp` | off | A tunnel carries no ICMP, so a ping to a tunnelled address never comes back. With this on, the router answers it |
| **IPv6** | `ipv6` | Refuse it while connected | Almost no free config carries IPv6, and a client that prefers it leaves without the tunnel while looking fine. Refusing it makes the client fall back to IPv4, which is tunnelled |
| **Interfaces to tunnel** | `lan_zone` | All | Read from this router. Unset, every LAN interface is tunnelled; choose one to pick up traffic from that interface only |

**Xray Settings**

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Fragment** | `fragment` | off | TCP fragments, which can deceive the censor in some cases — getting past an SNI blacklist, for one |
| **Fragment Packets** | `fragment_packets` | tlshello | *tlshello* splits the TLS client hello; *1-3* and the like split at the TCP layer, the client's first writes |
| **Fragment Length** | `fragment_lengths` | 3-5,6-8,10-20 | The length of each piece, in bytes |
| **Fragment Delay** | `fragment_delays` | 10-20 | The gap between pieces, in ms |
| **Max Split** | `fragment_maxSplit` | 3-6 | The most pieces |
| **Noise** | `noise` | off | UDP noise, which gets past some UDP restrictions. Xray sends it on mKCP configs and on xhttp over HTTP/3. The packets are in the table below |
| **Mux** | `mux` | off | Several connections carried in one. Not used on a VLESS flow, xhttp or WireGuard config, where it cannot work |
| **Mux concurrency** | `mux_concurrency` | 8 | Connections per Mux |
| **XUDP Mux concurrency** | `xudp_concurrency` | 16 | The same for UDP |
| **Override the connection destination address** | `sniffing_override_dest` | off | Replace the destination with the name found in the connection. Off, the name is used for routing only |
| **Excluded Domains** | `excluded_domains` | Apple push, Xiaomi, WeChat | A name found in the traffic and in this list does not replace the destination — services that break when their address is replaced |
| **Buffer Size** | `buffer_size` | — | Buffer per connection, in kB. Empty is Xray's own |

**Xray Noise Packets** — a `config xray_noise_packets` section per row:

| Column | In the file | What it does |
|---|---|---|
| **Enable** | `enabled` | This packet on or off |
| **Type** | `type` | rand (a random length), str, hex, base64 or array |
| **Packet \| Rand Length** | `packet` | The packet itself, or for rand its length or range, such as `10-20` |
| **Delay (ms)** | `delay` | The gap after it, in ms, or a range |

**Load Balancing**

Install HAProxy from Cores, then enable Load Balancing in Other Settings.
Configure the servers, local listener port, balancing method and health-check
interval. Point a config at `127.0.0.1` and the group's listener port. Servers
that stop answering are excluded. The optional status console has its own
port, username and password settings.

**Traffic history**

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Traffic: written every (Min)** | `stats_flush_minutes` | 5 | How often the running total reaches flash. What is not yet written is lost if the router loses power; five matches how often the counters are read |
| **Forget all recorded traffic** | — | — | Deletes the recorded usage; counting starts again from zero |

**Router clock** — **Set router clock** sets the router's clock to Iran time.
If the router clock is wrong, secure connections and tunnel connections cannot
be made.

### ⬆️ 4.5 App Update

Application updates can reuse unchanged ranges of previously downloaded packages.
Only missing ranges are transferred, then the exact release package is verified
against `SHA256SUMS` and installed with `apk` or `opkg` as usual. The first update
downloads the complete packages to establish a baseline. An optional cache keeps
one package per component (at most 64 MB each) under
`/usr/libexec/zirgozar/.update-cache`, with at least 8 MB of free space reserved.
Missing cache, incompatible releases, little reusable data or failed range requests
fall back to a complete download. Deleting this cache only disables reuse until
the next successful download. This runs only when an update is requested; opening
a page can refresh stale release metadata automatically, but package downloads require an install or update request.

| Card | What it shows |
|---|---|
| **App Update** | This program's version and whether a newer one is published. **Update to …** downloads the new version from GitHub, checks it against that release's checksums and installs it with the router's own package manager (apk or opkg); the settings are kept, the tunnel comes back if it was on, and the page reloads by itself |
| **Cores** | Installed version, release status, binary path and Check, Install, Reinstall, Update or Remove actions. The Xray release selector also offers pre-releases. Only a newer stable Xray release is suggested as an automatic upgrade |
| **Router requirements** | One line: everything is ready, or how many things are missing. **Details** opens the questions put to the running system — transparent proxy, policy routing, HTTPS, the firewall in use, missing packages — with **Install them**. They open by themselves when something is missing |

**Checking and installing cores.** **Check** examines only its row;
**Check all** examines every core, without checking the application itself.
**Up to date** means no newer version was found in the checked source.
HAProxy and OpenVPN use the router package manager's available index.
If that repository fails, **Check all** still checks Xray and the other independent cores. The repository error remains visible, and a stale package version is not presented as a fresh result. The question mark beside **Cores** explains each core and helper.
For Xray, **Reinstall** downloads the installed version again, while
**Install this version** installs the selected release. Other installers use
their project's release or the router package feed; exact-version reinstall
is not implemented for every core. Download percentage and installation status
appear below the affected row only.

The list also includes sing-box-lx, Aether, Mihomo, shadowsocks-rust, OpenVPN
and HAProxy. sing-box can run the entire tunnel as the active core.
patterniha's build disables the check that rejects VLESS and Trojan without
transport security to public destinations. Official Xray exempts private
destinations and VLESS with its own encryption.

**App Path**

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Core download folder** | `core_dir` | `/usr/libexec/zirgozar` | Point it at USB storage on a router short of flash. A core another package installed is used where it is and never moved |
| **Xray App Path** | `core_xray` | — | Empty means whichever Xray on this router accepts the configuration, preferring one already installed |
| **Sing-Box App Path** | `core_singbox` | — | The file sing-box is installed, updated and run from. Empty is this program's own copy in the folder above |
| **Geoview App Path** | `core_geoview` | — | The same for Geoview |
| **warp-plus App Path** | `core_warpplus` | — | The same for warp-plus |
| **Vwarp App Path** | `core_vwarp` | — | The same for Vwarp |

| **Sing-Box-LX App Path** | `core_singbox_lx` | — | Install and run sing-box-lx from this path |
| **Aether App Path** | `core_aether` | — | Aether executable for its supported configs |
| **Mihomo App Path** | `core_mihomo` | — | Mihomo executable for SSR configs |
| **shadowsocks-rust App Path** | `core_sslocal` | — | sslocal executable for Shadowsocks configs that select it |

To run a core from memory, give a path beginning with `/tmp`, save and apply,
and press Install beside it; it has to be installed again after every reboot.

### 🗺️ 4.6 Rule Manage

The Rule Manage: the routing data and the shunt rules — then this
program's own Iran split, blocks, rebind list and direct names.

**Rule status**

| Option | In the file | Default | What it does |
|---|---|---|---|
| **GeoIP Update URL** | `geoip_url` | FDeghy (IR) | Where `geoip.dat` comes from. The Iranian project first, its lite file, Loyalsoldier, MetaCubeX, runetfreedom |
| **Geosite Update URL** | `geosite_url` | FDeghy (IR) | The same for `geosite.dat` |
| **Location of Geo rule files** | `geo_dir` | `/etc/zirgozar/geo` | Where the two files are kept. The full files are about 17 MB and 8 MB; on a router short of flash, point this at USB storage or choose the lite files |
| **Auto Update Mode** | `geo_update_week_mode` | Disable | The ticked files are downloaded again every day, one day of the week, or every so many hours, and the tunnel, if running, restarted to read them |
| **Update Time** | `geo_update_time_mode` | 0:00 | The time |
| **Update Interval(hour)** | `geo_update_interval_mode` | 2 | The hours, for Loop Mode |
| **GeoIP** / **Geosite** | `geoip_update` / `geosite_update` | on | Which files the button below and the automatic update fetch |

**Rule version** shows each file's size and when it was last updated.
**Manually update** fetches the ticked files now. A download that will not fit is
refused rather than half written, and a file the core cannot read is never
installed.

**Sing-Box/Xray Shunt Rule**: the rules, a tab for each group
with its count, in the order they are tried — the higher, the sooner. Type a
name — in any language — and press **Add**, and the new rule opens on a
page of its own (a name of letters, digits and `_` is its ID too; any other is
given an ID of its own) with the fields: Remarks, Shunt Rule Group, Protocol
(http, tls, quic, bittorrent), Inbound Tag (transparent proxy, SOCKS),
Network, Source, Port, Domain, IP and **invert**. **To Top**, dragging by the
handle, **Edit** and **Delete** are beside each rule; the order is kept with
Save & Apply. Where a rule sends what it matches is chosen beside it in the
**Shunt Rule** tab of Basic Settings.

Two things there only sing-box can do. **invert** turns the whole rule round —
its names and addresses together; while Xray carries the tunnel such a rule is
left out, and the log says so, because run the right way round it would send
exactly the other traffic. A `rule-set:local:` or `rule-set:remote:` line
(`rs:` for short) is used by sing-box and passed over by Xray.

**This program's own**

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Direct pass for Iranian traffic** | `route_ir` | off | Iranian sites and addresses skip the tunnel. Needs the routing data above — until then it does nothing, because a core asked for a geo file it has not got refuses to start |
| **Block advertising** | `block_ads` | off | For every device. The names come from `category-ads-all` in the same routing data |
| **Block BitTorrent** | `block_torrent` | off | BitTorrent gets a VPN server blocked and your config cut off for good |
| **Refuse QUIC** | `block_quic` | off | When the config cannot carry UDP, browsers are made to use TCP. Off by default: where UDP works, QUIC is faster |
| **Sites with a rebind weakness** | `rebind_domain` | Iranian banks and services | The dropdown shows built-in and custom domains. The remove button applies to custom entries. Each listed domain and its subdomains are exempt from rebind protection |
| **Direct IP List** | `direct_ip` | — | Addresses that connect directly and never enter the core |
| **Direct domains** | `direct_domain` | — | Sites that always go straight out. A name covers everything under it; `full:`, `regexp:`, `keyword:` are accepted as written |

### 🔍 4.7 Geoview

The Geo View, with its tool Geoview (install it with the button on the
page, or on App Update).

| Field | What it does |
|---|---|
| **Domain/IP Query** | Which geoip or geosite lists hold a name or an address — and which shunt rules name one of those lists, or it |
| **GeoIP/Geosite Query** | What one list holds: `geosite:ir`, `geoip:ir`, `geosite:google`… The first five thousand lines are shown |

### 🛡️ 4.8 Access Control

The Access control: devices with their own way out.

| Option | In the file | Default | What it does |
|---|---|---|---|
| **Main switch** | `acl_enable` | off | The rules below on or off |

A `config acl_rule` section per row:

| Tab | Field | In the file | What it does |
|---|---|---|---|
| Main | **Enable** | `enabled` | This rule on or off |
| Main | **Remarks** | `remarks` | Its name |
| Main | **Source Interface** | `interface` | Only devices on this interface; all by default |
| Main | **Source** | `sources` | The devices: a MAC address, an IP, a range (`192.168.1.50-192.168.1.60`), a network, or `ipset:` and a set's name. Your router's known devices are offered |
| Main | **Mode** | `mode` | *No Proxy*: never through the tunnel. *Proxy* through one config. *Proxy* through the config the tunnel is using |
| Main | **Node** | `node` | For Proxy through one config: one of your configs. A hysteria2 or tuic one cannot have a rule of its own; such a rule uses the tunnel's config |
| Proxy | **Do not forward these TCP / UDP ports**, **Forward these TCP / UDP ports** | `tcp_no_redir_ports` … `udp_redir_ports` | The same as Forwarding Settings, for these devices only |

### 📜 4.9 Runtime Logs

The Runtime Logs: this program's own log — each start and stop step by
step, which config was chosen and why, what failed — with **Clear logs**, and
under it the **Node log**, what the core itself said. Both refresh every few
seconds. In Persian mode, recognised messages are translated for display; the original router log is preserved. Unknown messages remain unchanged.

---

### 🖥️ 4.10 Server-Side

The Server-Side: the router becomes a proxy server, and a phone or
laptop away from home connects to it - to reach the home network, to use the
router's tunnel from anywhere, or as a relay. It has a service and a settings
file of its own (`/etc/init.d/zirgozar-server`, `/etc/config/zirgozar_server`),
so saving a server never restarts the tunnel, and the servers run whether or
not the tunnel does.

| Option | In the file | What it does |
|---|---|---|
| **Enable** | `global.enable` | The switch for all the servers |
| **Protocol** | `protocol` | VLESS, VMess, Trojan, Shadowsocks, Socks and HTTP through Xray; Hysteria2 and TUIC through sing-box, which has to be installed on App Update |
| **Listen Port** / **Bind Local** | `port` / `bind_local` | Each server's port is opened in the firewall while it runs, unless it listens on the router only |
| **ID / Password** | `uuid` | One per user |
| **Security** | `security` | None, TLS (certificate and key as files on the router) or REALITY. REALITY needs no certificate and no domain; **Generate** makes its key pair |
| **Transport** | `transport` | RAW, WebSocket, gRPC, HTTPUpgrade, XHTTP, XDRIVE (VLESS), mKCP |
| **XDRIVE settings** | `xdrive_settings`, `vless_decryption`, `vless_encryption` | Storage settings and the matching VLESS key pair. Only encryption is included in the share link |
| **Allowed / blocked source IPs** | `filter_allowed`, `filter_blocked` | Finalmask filters incoming TCP and UDP by IP or CIDR. A nonempty allowlist rejects other sources; the blocklist takes precedence. Empty lists leave filtering off. Xray servers only; requires Xray 26.10.21 or newer |
| **Outbound** | `outbound` | Where the traffic of whoever connects leaves from: directly, through the Zirgozar tunnel, through a SOCKS server, or through one of the configs added by hand |
| **Accept LAN Access** | `accept_lan` | Off, the private ranges - the home network and the router itself - are refused |
| **Address in the share link** | `link_address` | The router's public address or domain for the link; empty is the address the page was opened at |

**Share link** beside each server shows its link and QR code, ready for
v2rayNG, NekoBox and the like. To connect from outside, the router has to be
reachable from the internet: a public IP, or a port forward on the modem.

### 👥 4.11 User Management

In 5.9.1 and later, open **Services → Zirgozar → User Management** to find connected devices, monitor their traffic and manage internet or WiFi access per device. To set a bandwidth limit, open a device from **Devices**, enter the download and upload limits, and select **Save**. Use **Remove Limit** to clear a saved limit. The download limit applies to IPv4 traffic.

---

## 🎯 5. How a config is chosen

You do not need to know this, but if you are curious: choosing happens in **two
passes**, which is why it takes seconds rather than half a minute.

1. **One TCP handshake to every config**, thirty at a time. On a typical list
   this takes about eight seconds and throws out a third to a half of them
   before anything expensive happens. A config that will not complete a
   handshake cannot carry anything.
2. **The survivors, nearest first, ten at a time** — this time a complete web
   request through each one. As soon as one comes back under a second, that is
   the one, and the rest are never run.

The results are kept, so when the chosen config dies later the router takes
the next one down the list rather than starting again.

> **Why a handshake and not a ping.** Most of these configs sit behind
> Cloudflare, where the ping is answered by the CDN edge — which tells you
> nothing about the server itself. Plenty of healthy servers do not answer pings
> at all. So ping keeps configs that do not work and discards configs that do.
> If you want ping anyway, it is **First pass** on Configs.

---

## 📝 6. In the file only

These are not on any page, because changing them is rare and getting them
wrong is quiet.

| Option | Default | What it does |
|---|---|---|
| `tproxy_port` `dns_port` `api_port` `bridge_port` `redir_port` | 1082, 1053, 10853, 10808, 1085 | The ports the tunnel, the resolver, the statistics interface, the protocol helper and REDIRECT listen on |
| `sift_timeout` | 2 s | How long each handshake is given |
| `test_timeout` | 6 s | How long each full request is given |
| `fresh_seconds` | 3600 s | A measurement younger than this is not taken again |
| `https_probe` | a small file on GitHub | What the Dependencies check fetches to prove the router can reach HTTPS |
| `subs_scheduled` | 1 | Set once subscriptions got schedules of their own |

Configs you add by hand and subscriptions are given a name of their own
(`n…`, `s…`) rather than being known by their place in the file
names its nodes: add, move or delete one and every setting naming another still
names the right one.

> Upgrading from 1.0.x: the old `stats_flush_seconds` is no longer read — use
> `stats_flush_minutes`. `ir_dns` became the Direct DNS, `autostart` the Main
> switch. The default list keeps its quarter-hourly read; any other subscription
> is read on its own schedule from Node Subscribe.

---

## 🛠️ 7. If it does not work

**It says there is no node list yet.** No subscription could be read and you
have no config of your own. Check the subscription on Node Subscribe or — more
reliably — add one of your own configs on Configs. On a censored connection
the subscription address usually will not open until the tunnel is up, and the
tunnel will not come up without a config; one config of your own breaks that
circle.

**It says configs answered but none completed a request.** The configs are
there and something between you and them is stopping the traffic. Press
**Choose again**, and if it says the same thing, change the list.

**It says no config answered at all.** The list has gone stale, or your
connection is blocking all of them. The default list is read every quarter of
an hour and the router repairs itself when the tunnel should be up and is not,
so sometimes the answer is to wait.

**It connects but a site will not open.** First check the Status card really
says **Connected**. If it does:

- If PassWall2 is also running, turn it off.
- Turn on **Refuse QUIC** on Rule Manage. Some configs carry UDP badly and the
  browser gets stuck on QUIC.
- Press **Choose again** to pick a different config.

**Some sites open and some do not.** Usually name resolution. Check that **Name
lookups** in the DNS tab is on *Through dnsmasq*.

**The names of my own devices stopped resolving.** That is exactly what
*Through dnsmasq* prevents; *Straight into the tunnel* has that problem by
design.

**I turned the Iran split on and it seems to do nothing.** If the files are not
downloaded, the Status card says *Iran split is on, but the routing data is
missing* and until then everything goes through the tunnel. Download them on
Rule Manage. If the router has geo files left by another program and they do not
carry the Iranian categories, Zirgozar brings the tunnel up **without** the
split and says so.

**The traffic figures are stuck at zero.** The core is not answering its
statistics interface. Look at Runtime Logs.

### What the Status card can say

The message box in the Status card is only ever for something you have to act
on. The cross in its corner puts it away, and it comes back if the same thing
happens again.

| Message (in short) | What it means | What to do |
|---|---|---|
| PassWall2 is also redirecting traffic | Two transparent proxies on one router | Turn one of them off |
| The routing data on this router is not the pair this expects | Geo files without the Iranian categories. The tunnel came up **without** the split | Update the routing data on Rule Manage |
| Iran routing is on but geoip/geosite are not on the router | The split is on and the files are not downloaded | Manually update on Rule Manage |
| The file that came back is not readable routing data | A wrong address, or an error page. The old file was kept | Check the address on Rule Manage |
| Not enough room in … | Not enough free space for that download | Use the `-lite` files, or free some space |
| Download failed / looks truncated | The address was unreachable or the file arrived half-written | Check the connection and press it again |
| *core* publishes no build for this router's processor | That project has no release for this architecture | That one cannot be installed here |
| The *core* that was downloaded could not be installed | The file arrived but is not for this processor, or is damaged | Try again |
| `unzip` is needed and is not on this router | The archive tool is missing | Install them, on App Update |
| Could not reach GitHub to find out which sing-box is current | This needs a working connection of its own | Connect the tunnel first, then try again |
| This router has neither opkg nor apk | Nothing can be installed automatically | Install by hand |
| These would not install: … | The package names differ on this OpenWrt build | Install by hand |
| This kernel cannot do transparent proxying with nftables/iptables | The tproxy module is missing | Install them, on App Update |
| This router has neither nftables nor iptables | There is no firewall to redirect traffic with | The router image is incomplete |
| Isolated DNS startup or protection failed | DNS is not declared ready; existing protection remains in place | Inspect Runtime Logs, check port conflicts and restart the connection |
| No node on the list answered at all | The list is stale, or your connection is blocking all of them | Read the subscriptions again, or add a config of your own |
| … answered a handshake, but none could complete a request | The configs are there, the traffic is not getting through | Choose again, or another list |
| Nothing in the list could be read as a node | The subscription's format was not recognised | Check the subscription |
| There is no node list yet | No subscription read and no config of your own | Add one on Configs |
| The chosen node speaks hysteria2, tuic or AmneziaWG, which Xray cannot | sing-box is needed to carry the whole tunnel | Install sing-box (sing-box-lx for AmneziaWG) on App Update |
| The chosen node is OpenVPN and OpenVPN is not on the router | An OpenVPN config is carried by OpenVPN alone | Press Install dependencies under Router requirements |
| The helper for this node's protocol would not start | The helper core did not run | Check Runtime Logs, or pick another config |
| A WARP node needs warp-plus | warp-plus is not installed | Install it on App Update |
| WARP did not connect | warp-plus did not open its port within two minutes: no account could be made, or no WARP address answered | Connect through another config and press Register; turn Scan on or give another endpoint |
| Cloudflare could not be reached to register a WARP account | Cloudflare's registration address is blocked from here | Connect through another config with Localhost Proxy on, and press Register again |
| The tunnel process started but never accepted connections | The core ran and never listened | Look at Runtime Logs |
| The node chosen in Basic Settings cannot be read | The config set as Node is broken or gone | Choose another, or set it back to Auto |

**I want to see what is actually happening:**

```sh
logread -e zirgozar
cat /tmp/log/zirgozar.log
/usr/libexec/zgz-rules status
```

The last one says whether the firewall rules really loaded and how much traffic
they have taken.

Support and contact: [t.me/routekernel1](https://t.me/routekernel1)

---

## 🗑️ 8. Uninstall

```sh
/etc/init.d/zirgozar-server stop
/etc/init.d/zirgozar stop
apk del luci-app-zirgozar 2>/dev/null || true
apk del zirgozar
```

On 24.10 and 23.05 write `opkg remove` instead of `apk del`.

That removes the service, the core and the web pages, and takes the scheduled
jobs out of the router's crontab. Your settings are left behind **on purpose**.
To erase those too, including the routing data, the kept subscriptions and the
traffic history:

```sh
rm -rf /etc/config/zirgozar /etc/config/zirgozar_server /etc/zirgozar
```

Nothing else is touched: no firewall zone, no other package's configuration.
The routing rules exist only while the tunnel is up.

---

If you want to know in more detail what was checked, what was wrong and how
each thing was confirmed — and what is still not covered by a test — see
[AUDIT.md](AUDIT.md).

---

## ⚖️ 9. Licence

GNU AGPL, version 3 or any later version (AGPL-3.0-or-later) — the full text is in [LICENSE](LICENSE). Xray-core is licensed by its own authors under MPL-2.0.

If you run a modified version on a router whose web page other people use over the network, the AGPL asks you to offer them the source of that version.

---

## 🙏 10. Thanks

Thanks to **Tuhin Garai (nightcodex7)** for developing and publishing [luci-app-client-manager](https://github.com/nightcodex7/luci-app-client-manager). Zirgozar’s User Management section adapts that project under the Apache-2.0 license.

Thanks to [patterniha](https://github.com/patterniha) for developing
[their Xray-core build](https://github.com/patterniha/Xray-core) and
[PattN](https://github.com/patterniha/PattN). Zirgozar supports this core and
reads configuration parameters from PattN links thanks to these projects.

The default subscription uses [Patterniha-F](https://github.com/patterniha/Free-Configs).
Thanks to [@Raydikalx](https://t.me/raydikalx) for publishing and maintaining
the public **TOP 100** list bundled in earlier versions. The Iranian routing data is
[FDeghy/Iran-v2ray-rules](https://github.com/FDeghy/Iran-v2ray-rules), a fork of
[Chocolate4U/Iran-v2ray-rules](https://github.com/Chocolate4U/Iran-v2ray-rules).
The Geoview page uses [Geoview](https://github.com/snowie2000/geoview). WARP configs are
carried by [warp-plus](https://github.com/bepass-org/warp-plus). This project
runs no servers of its own: it measures what those lists offer and picks
whichever answers fastest from where you are. Without them there would be
nothing here to measure. Thank you.

---

## 💚 11. Support

If Zirgozar has been useful to you, you can support it with Tether:

**USDT — BEP20 (BSC) network only**

```
0x56daaa6b76d88ee0c8dba8042121f4b77de0a813
```

> [!WARNING]
> This address is for USDT on the BEP20 (BSC) network only. Any other coin, or USDT sent over any other network, is lost.
