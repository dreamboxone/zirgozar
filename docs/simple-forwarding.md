# Transparent forwarding for local SOCKS bridges

For a fixed eligible node, the service validates the chosen transport and
starts the transparent listener without starting Xray. Automatic node
benchmarking still uses the configured core. Ordinary Xray Shadowsocks
nodes and sing-box keep their existing paths.

* A Shadowsocks-Rust client advertising transparent redirection can serve
  IPv4 TCP and UDP TPROXY and loopback SOCKS in one process.
* Other eligible SOCKS bridges can use the bundled HEV 2.15.0 adapter.
  Release builds verify its architecture-specific SHA-256 before packaging.
  It lives under `/usr/libexec/zirgozar` and leaves system copies alone.
  The adapter uses the loopback node SOCKS port or the private bridge port
  when the node listener is disabled.
* Kernel WireGuard, OpenVPN and PPP devices can use the installed HEV
  adapter with a local SOCKS endpoint. The bundled helper binds outgoing
  IPv4 connections to the selected device. It also binds the UDP sockets
  used for SOCKS5 UDP associations.
* Missing support or a configuration requiring the full engine selects the
  existing path before startup. A listener failure is a startup error.

Country splitting must be off. The simplified path also requires TCP TPROXY,
IPv4, and no IPv6 proxy, ACL,
custom routing, filtering, chained proxy or additional public listeners.
The complete eligibility checks are in `prepare_forwarder`. No saved settings
are changed. Keep DNS protection enabled when the router depends on it.
The simple path cannot recover a hostname from a poisoned address. It drops
TCP and UDP to the filtering subnet before the private address exemption.

The status card shows the routing row when country splitting is selected.
Use `/var/run/zirgozar/core.info` to identify the actual forwarding program
even when this row is hidden. Native WireGuard uses the existing kernel
interface and the status card identifies it as the tunnel.

## DNS

For TCP remote DNS with a literal IPv4 server and UseIPv4, the isolated
dnsmasq sends queries to a loopback listener. The listener opens a SOCKS5
connection to the selected upstream through the tunnel. It has no direct
fallback. The resolver filters AAAA records and rejects the filtering
subnet. Device tunnels require DNS hijacking and router proxying. SOCKS
bridges also support configurations where both DNS and hijacking are off.

Encrypted DNS, custom DNS hosts, direct DNS detours, FakeDNS and custom
node resolvers retain their configured engine. TCP REDIRECT also keeps
the full engine. Changing the country switches alone may therefore leave
a core running for other services.

## Traffic counters

With usage reporting enabled, the simple path requires nftables socket
support. The router counts IPv4 packets at the client side of the transparent
proxy, including IP headers. The native sslocal path also counts local TCP
SOCKS calls. HEV shares its SOCKS port with the adapter, so its loopback
traffic is excluded to avoid counting the same flow twice. Direct SOCKS
requests on that shared port are consequently absent from these totals.
The normal engine handles configurations requiring separate direct routes.

## Verification

Run `sh test/test-simple-forwarding.sh` and `node test/test-status-ui.js`.
On an isolated OpenWrt router, use a test server supporting TCP and UDP.
Check a transparent HTTP request, UDP echo, local SOCKS request, firewall
counters, and the reported process. Enable country routing and restart.
Verify that Xray returns, the previous forwarder is gone and both transports
still work. Do not change DNS protection on a production router for this test.

## Installation and upgrades

Both package formats declare the base OpenWrt dependencies. After the
transaction, a background job checks for missing packages required by saved
profiles and enabled features. It also checks the configured engine and the
last selected transport. Starting a selected node checks its transport again.
Third-party engines use their own release sources and checksum checks.
They need free storage and connectivity to the upstream release service.

The standalone installer and in-app package operations can retry network
failures against `https://mirror-03.infra.openwrt.org`. The temporary feed
list includes only OpenWrt distribution paths, preserving the release,
architecture and kernel ABI. The router's feed settings stay in place.
An invalid signature, certificate or digest cannot trigger mirror fallback.
The mirror cannot repair an incompatible kernel or supply missing storage.

For a new installation use `install.sh` to get this fallback before the
package is unpacked. A direct installation from LuCI or the firmware's
package manager must resolve the initial dependencies before the
post-install worker can run. Check `/var/run/zirgozar/deps-install.log`
and `/var/run/zirgozar/deps-result` for package failures.
