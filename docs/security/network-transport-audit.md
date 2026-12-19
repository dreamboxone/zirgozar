# Network transport audit

This remediation builds on [PR #132](https://github.com/dreamboxone/zirgozar/pull/132),
including its validation correction `c2eecb2e7a642cf6a126a078a151d8480a63f95b`.
It addresses the Silver criterion
[`crypto_used_network`](https://www.bestpractices.dev/en/criteria/1?details=true).
The recorded badge assessment is not changed by a development branch or a
successful local test. Review the final CI results and the deployment limits
below before submitting an assessment justification.

## Boundaries and inventory

| Channel / implementation | Default and enforcement | Explicit compatibility / boundary |
| --- | --- | --- |
| Direct and node bootstrap DNS: `zgz-common.sh`, `zgz-probe`, `zgz-test`, native tunnel helpers | Fresh installations use `auto_secure`: authenticated DoH with fixed bootstrap IPs; selection failure stops resolution. Generated service and measurement configurations share their DNS transport fields. | Existing empty protocol remains visibly labelled Auto Compatible. Explicit UDP remains UDP; explicit TCP now uses TCP, never BusyBox's UDP resolver. |
| Explicit Direct DoH | Cloudflare is offered first, with IPv4 and IPv6 addresses. curl verifies the provider hostname; core DoH retains the same certificate hostname with an explicit hosts-map bootstrap. | The supported fixed endpoint registry is an allowlist, not a certificate pin. Auto Secure can select another authenticated provider. Arbitrary custom DoH endpoints remain available in Remote DNS with an explicit bootstrap IP. |
| Explicit Direct DoT | Bootstrap IP, certificate name and port are separate. TLS 1.2 minimum, certificate and hostname validation enabled, marked direct socket. Xray and sing-box use equivalent transport configuration. | Requires an installed supported routing engine, as tunnel operation already does. Missing engines or invalid endpoints fail closed. No OpenSSL utility or permanent resolver daemon is installed. |
| Remote DNS: `zgz-mkconfig`, `zgz-sbconfig` | Existing TCP DNS travels inside the selected encrypted tunnel. DoH, DoT, DoQ and DoH3 retain their existing engine requirements and certificate validation. | Selecting a direct detour with UDP/TCP is an explicit plaintext choice. A tunnel protects its outer hop; it does not turn a plaintext DNS connection after the exit into end-to-end TLS. |
| Iran DNS: `ir_dns_target`, `zgz-dns-local`, core `dns-iran` | A saved `ir_dns` is scoped to Iranian domains and precedes public Direct DNS. Its query is final and excluded from fallback. The isolated resolver's UID exception remains scoped to its exact endpoint and port. | Plain domestic DNS is an explicit compatibility setting. Failure never sends those questions to a foreign fallback. Empty `ir_dns` preserves the previously selected Direct DNS policy. IPv6 domestic endpoints use the core; the isolated UDP exception is IPv4 only. |
| Bootstrap discovery: `zgz-doh-bootstrap` | Before a tunnel exists, authenticated fixed-IP Cloudflare DoH supplies A/AAAA answers. No WAN/system resolver is queried. When connected, the existing authenticated lookup through loopback SOCKS remains available. | This user-invoked discovery looks up the requested external resolver name. Manual bootstrap IP entry is available when either encrypted path is unavailable. It does not replace Iran DNS or change saved settings. |
| Subscriptions: `zgz-nodes::sub_curl` | HTTPS origins and their redirects stay HTTPS. Direct/plain acquisition in secure DoH mode pins the DoH bootstrap and protects redirect-host lookups. Direct DoT acquisition uses a temporary local SOCKS adapter backed by the selected DoT resolver. | An explicitly saved HTTP origin can use HTTP. FTP and other schemes are rejected by this subscription path. No URL or credential is rewritten during upgrade. |
| Packages, cores, delta manifests and geo lists: `zgz-cores`, `zgz-delta`, `download_checked`, `remote_size`, `zgz-geo` | Existing HTTPS-only redirect restrictions, TLS 1.2 minimum and certificate validation remain. curl startup files cannot silently disable these checks in the hardened paths. | Explicit HTTP mirrors remain an administrator choice; native package signature checks remain separate. Existing opkg/APK repository configuration belongs to the router administrator and is not rewritten. |
| Dependency HTTPS check: `zgz-deps::have_https` | Validates HTTPS with the router's trust store, TLS 1.2 minimum and HTTPS-only protocols. | It does not silently treat an HTTP response as proof that HTTPS works. |
| Connectivity / endpoint scans: `zgz-test`, `zgz-probe`, `zgz-balancing`, `zgz-router`, WARP/Aether/native VPN helpers, RPC `method_check` | HTTPS probe defaults from the earlier work remain. The two TCP reachability probes now send a TLS handshake instead of a plaintext HTTP request. Certificate errors still cannot complete a URL test. HTTPS RPC checks cannot redirect to HTTP. | Explicit HTTP test URLs remain selectable, including old saved values. A TCP reachability result proves a TCP connection, not successful TLS or VPN authentication. Aether endpoint discovery keeps its own authenticated probe and does not depend on a working exit chain. |
| Exit IP / WAN ISP: `zgz-test` | HTTPS, TLS 1.2 minimum, verified certificates and restricted protocols. WAN ISP queries bind to the WAN; exit IP queries use the selected loopback SOCKS tunnel. | A WAN ISP lookup is deliberately outside the tunnel. It must not be presented as the exit IP or sent with tunnel credentials. |
| Amnezia provisioning: `tools/amnezia` | Verified HTTPS, TLS 1.2 or newer and the existing explicit cryptography approval boundary. | The provider's inner RSA/AES envelope is unchanged. Transport security does not repair that envelope. |
| Routing engines and native tools | Xray / Patterniha, sing-box / LX, Aether, Mihomo, shadowsocks-rust, warp-plus, Vwarp, WireGuard/AmneziaWG, OpenVPN, OpenConnect, strongSwan, PPP and Tailscale retain their supported paths and protocol selection. | Imported/custom configurations, legacy authentication and provider-specific exchanges retain the existing Review/Strict and explicit compatibility controls. This audit does not certify every upstream version or every possible custom JSON field. |
| Local control: Xray API, sing-box statistics/LX API, HAProxy, helper SOCKS | Loopback IPC is distinct from an external transport. The statistics curl call now ignores startup configuration and environmental proxies. The DoT bootstrap adapter listens only on `127.0.0.1:24953`. | Loopback HTTP is not an external HTTPS claim. Do not expose these listeners on WAN/LAN. SSH forwarding supplies authenticated encrypted remote access. |
| LuCI / rpcd / uhttpd | This package adds no HTTP server, changes no management port and does not replace the administrator's uhttpd configuration. LuCI supports the router's HTTPS deployment or an SSH-forwarded loopback service. | An administrator-accessed HTTP LuCI deployment remains an explicit deployment exception. Local IPC hardening does not establish encryption of a browser-to-router HTTP connection. |
| Router DHCP, NTP and unrelated services | Existing system settings are preserved. In particular no NTP, WAN resolver, SSH or LuCI setting is silently rewritten. | Their traffic is outside the package's own transfer guarantees. A bad clock can prevent certificate validation; the application does not bypass certificates or start unauthenticated clock synchronization to work around it. |

The DNS protocols follow [RFC 8484](https://www.rfc-editor.org/rfc/rfc8484)
and [RFC 7858](https://www.rfc-editor.org/rfc/rfc7858). Cloudflare documents its
[DoH service](https://developers.cloudflare.com/1.1.1.1/encryption/dns-over-https/)
and [DoT service](https://developers.cloudflare.com/1.1.1.1/encryption/dns-over-tls/).
Cloudflare is a usable recommendation, not an assurance of reachability or
an instruction to replace a dedicated domestic resolver.

## Resolution and failure policy

`resolve_direct_all` validates literal IPv4/IPv6 input and reads a validated
transport tuple. Auto Secure and DoH use authenticated RFC 8484 messages.
TCP and DoT use the selected installed engine, with BusyBox querying only its
loopback DNS listener. Only explicitly selected UDP reaches an external
`nslookup`. The shared resolver no longer retries through `127.0.0.1:53` after
failure. IKEv2's older local-resolver retry is restricted to explicit UDP;
it is unavailable for secure DNS and TCP.

No secure path falls back to UDP or plaintext TCP. Auto Secure may retry
another authenticated DoH provider; valid negative answers do not trigger
that retry. The provider selection cache and outage cooldown are volatile. Auto selection includes the existing IPv4 providers and two Cloudflare IPv6 endpoints.
The running engine keeps its generated resolver until configuration is
regenerated; this work does not promise live provider replacement inside an
already running engine.

The temporary TCP/DoT adapter serializes bootstrap workers with the existing
kernel lock facility. It checks port ownership, checks engine startup and
query completion, and kills its engine and removes its private files on exit.
It adds no permanent process, package dependency or DNS answer cache. Its
temporary RAM peak depends on the selected engine. Default DoH keeps the
existing curl/ucode path and the existing four-worker selection limit.

## Migration and rollback

1. Retain an access-restricted backup and a separate SSH management session.
   Package upgrade preserves the installed configuration files byte for byte.
   Never infer that a saved default HTTP URL or empty DNS protocol was an
   intentional request to overwrite it.
2. Existing users keep their current protocol, resolver, test URL and domestic
   routing. Auto Compatible is explicitly described as plaintext in all four
   interface languages. It is not a silent fallback from a secure mode.
3. If domestic DNS is dedicated, record it in **Iran domain DNS** before
   opting into Auto Secure or Direct DoT. Its questions remain domestic even
   if the public encrypted resolver fails. The software does not delete the
   legacy `ir_dns` setting.
4. Choose Auto Secure, fixed Cloudflare DoH, or DoT with the correct bootstrap
   IP and certificate name. Test before closing the management session.
   Unavailable encrypted DNS produces a visible failure; it is not repaired
   by an automatic plaintext request.
5. To roll back, restore the saved package/configuration pair through the
   independent management connection, or explicitly select the former
   compatible DNS mode. No version number or release is changed here.

Shared shell transfers now apply the encrypted DNS policy before a tunnel
exists, including core/package HTTP clients and WAN metadata requests. Native
package-manager repository configuration remains an administrator-controlled
system boundary. When domestic DNS is dedicated, temporary transfer adapters
apply its domain rules to redirect hosts too. Native sing-box outbound hostname
resolution reuses loopback DNS so it cannot bypass those domestic rules.

Online Amnezia provisioning uses the same temporary resolver proxy in secure
modes; offline/cached imports allocate no engine. The standalone Go importer
rejects implicit system DNS. `ZGZ_AMNEZIA_SYSTEM_DNS=1` is an explicit legacy
choice, set by the application's saved Auto Compatible/UDP mode. Secure online
provisioning needs an installed core or an explicitly configured proxy. The
inbound WireGuard server inherits the global DNS policy; DNS changes trigger a
reload, while identical configurations avoid an unnecessary peer interruption.

## Evidence and limits

The reproducible source checks are `test/test-dns-bootstrap.sh`,
`test/test-encrypted-dns.sh`, `test/test-direct-dns-stream.py`,
`test/test-crypto-hardening.py`, `test/test-network-dns-policy.sh`, `test/test-tunnel-endpoints.sh`, the complete
`test/run.sh` runner and the existing language/security checks. The new stream
fixture runs actual Xray and sing-box processes with local TLS DNS servers;
it covers A/AAAA, IPv4/IPv6 transport, wrong certificate names, untrusted
certificates, explicit TCP and lifecycle cleanup. Existing encrypted DNS
socket tests cover unavailable upstreams, poisoning and forbidden plaintext
fallback. Iran rules are checked independently of public Direct DNS.

Local QEMU checks on OpenWrt 25.12.6 and 24.10.6 x86_64 obtained real A/AAAA
answers through authenticated Cloudflare DoH with WAN port 53 blocked. A
deliberate plaintext positive control incremented the firewall counter;
subsequent DoH and pre-tunnel bootstrap queries incremented it zero times.
The checks compared hashes of existing router configuration files, retained
SSH access and observed the same HTTP 403 response from the existing LuCI
endpoint. This proves service reachability, not an authenticated LuCI session.
No installed service scripts or saved router settings were replaced.

The 25.12 reboot rehearsal did not restore SSH within its deadline. Its
runtime disk overlay was preserved, a cold-started copy restored access using
the existing SSH host/user keys, and the original forwarded ports were
restored. A successful cold recovery is not recorded as a successful warm
reboot. The committed `test/live/test-network-crypto.py` subsequently verified a real
userspace WireGuard tunnel between OpenWrt 25.12.6 and a controlled local
fixture: requests succeeded before interruption, failed with the server down,
and succeeded after restarting the client and server. SSH and LuCI remained
reachable during the interruption. This is not a transparent LAN-firewall or
real-provider reconnection test. Native WAN IPv6 and physical ARM deployment
remain unverified deployment coverage. An ARM SDK and
user-mode emulator alone are not evidence of an ARM router network test.

Keep raw runtime disk images, configuration backups and any credentials out
of public evidence. Publish only reviewed test summaries and CI artifacts.
This candidate supplies auditable remediation and compatibility boundaries;
it does not assert an independent audit or change the project's badge answer.

## فارسی

نصب تازه از DNS رمزنگاری‌شده استفاده می‌کند. تنظیمات قدیمی بدون بازنویسی
حفظ می‌شوند و حالت «خودکار سازگار» به‌وضوح DNS معمولی معرفی می‌شود. برای
مهاجرت، اگر DNS اختصاصی ایران دارید ابتدا آن را در «DNS دامنه‌های ایران»
ثبت کنید، سپس حالت امن را انتخاب و اتصال را با باز نگه داشتن SSH آزمایش کنید.
خرابی DoH یا DoT باعث بازگشت خودکار به DNS معمولی نمی‌شود. ارتباط محلی
loopback با ارتباط خارجی متفاوت است؛ برای مدیریت راه دور از HTTPS یا
انتقال پورت SSH استفاده کنید. قطع و راه‌اندازی مجدد تونل کنترل‌شدهٔ WireGuard آزمایش شد. نتیجهٔ ناموفق
راه‌اندازی مجدد آزمایشگاه، IPv6 واقعی WAN و دستگاه ARM باید پیش از ادعای
تکمیل آزمون‌های استقرار برطرف شوند.

### Validation snapshot

PR #132's correction passed the complete public
[CI run 50340863585](https://github.com/dreamboxone/zirgozar/actions/runs/50340863585),
including security, tests, coverage and architecture builds. That run covers
PR #132, not the additional changes in this draft.

The local main regression runner completed successfully before the final DNS
scope refinements. Targeted real-core checks subsequently passed for Direct
DoT, subscription redirects, interface/family handling and domestic DNS
isolation with an unavailable domestic resolver, on Xray 26.11.9 and sing-box
1.14.8. Go race tests passed after the importer DNS guard; the WireGuard server
configuration passed sing-box validation. The shared transfer/importer policy
fixture passed 15 checks. The final draft's complete CI remains required.
No claim is made that every standalone fixture or package reproduction test
ran successfully without its required build artifacts and harness arguments.
