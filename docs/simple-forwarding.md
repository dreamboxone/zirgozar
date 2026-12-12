# Transparent forwarding for local SOCKS bridges

The service still validates the generated Xray configuration on startup.
Ordinary Xray Shadowsocks nodes and sing-box keep their existing paths.
For a single compatible loopback SOCKS bridge the service can avoid keeping
a second routing process in memory.

* A Shadowsocks-Rust client advertising transparent redirection can serve
  IPv4 TCP and UDP TPROXY and loopback SOCKS in one process.
* Other eligible SOCKS bridges can use an installed
  `/usr/bin/hev-socks5-tproxy`. The service does not download the binary.
  The adapter uses the loopback node SOCKS port or the private bridge port
  when the node listener is disabled.
* Missing support or a configuration requiring the full engine selects the
  existing path before startup. A listener failure is a startup error.

Country splitting must be off. The simplified path also requires TCP TPROXY,
DNS mode off, DNS hijacking off, and no IPv6 proxy, ACL,
custom routing, filtering, chained proxy or additional public listeners.
The complete eligibility checks are in `prepare_forwarder`. No saved settings
are changed. Keep DNS protection enabled when the router depends on it.
The simple path cannot recover a hostname from a poisoned address. It drops
TCP and UDP to the filtering subnet before the private address exemption.

The status card shows the routing row when country splitting is selected.
Use `/var/run/zirgozar/core.info` to identify the actual forwarding program
even when this row is hidden. Native WireGuard uses the existing kernel
interface and still depends on the configured transparent front end.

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
counters, and the reported process. Enable DNS handling and restart.
Verify that Xray returns, the previous forwarder is gone and both transports
still work. Do not change DNS protection on a production router for this test.
