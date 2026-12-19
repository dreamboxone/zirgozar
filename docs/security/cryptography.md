# Cryptography and credential handling / رمزنگاری و اطلاعات احراز هویت

## Scope and known limitations

Zirgozar orchestrates independent protocol engines, including Xray, sing-box, OpenVPN and strongSwan. Amnezia key generation uses Go's crypto/rand and X25519 implementation. The WireGuard server uses the sing-box key generation command. The application uses Math.random for interface identifiers and port suggestions and MD5 for change detection.

The WireGuard server delegates key generation and authenticated encryption to sing-box. Peer authentication uses Curve25519 public keys. The persistent client policy below distinguishes reviewed defaults from explicit compatibility choices. [WireGuard protocol](https://www.wireguard.com/protocol/) · [Formal verification](https://www.wireguard.com/formal-verification/)

Legacy compatibility modes (including PPTP, plain L2TP, static-key OpenVPN and optional certificate-verification bypass) are not appropriate for security-sensitive traffic. Prefer authenticated modern TLS, WireGuard or appropriately configured IKEv2. An upstream protocol's use of AES does not alone establish authenticated encryption, adequate key length, or forward secrecy. The Amnezia importer retains the provider's RSA PKCS#1 v1.5 and AES-CBC envelope inside certificate-validated HTTPS. It rejects HTTP endpoints and RSA envelope keys shorter than 2048 bits. TLS 1.2 is restricted to ECDHE with AEAD; Go manages TLS 1.3 suites. The inner provider envelope is not independently forward-secret and requires upstream coordination to change. The project does not claim uniform PFS, universally enforceable minimum key lengths, or independent cryptographic validation.

## Open-source cryptographic implementations

The application delegates cryptographic operations to source-available free/open-source implementations. The following upstream projects document the implementation and applicable licenses:

- [Xray-core](https://github.com/XTLS/Xray-core) and [Patterniha Xray](https://github.com/patterniha/Xray-core) (MPL-2.0).
- [sing-box](https://github.com/SagerNet/sing-box/blob/HEAD/LICENSE) and [sing-box-lx](https://github.com/Leadaxe/sing-box-lx/blob/HEAD/LICENSE) (GPL-3.0-or-later; see upstream naming terms).
- [Aether](https://github.com/CluvexStudio/Aether), [Mihomo](https://github.com/MetaCubeX/mihomo), [shadowsocks-rust](https://github.com/shadowsocks/shadowsocks-rust), [warp-plus](https://github.com/bepass-org/warp-plus) and [Vwarp](https://github.com/voidr3aper-anon/Vwarp).
- [OpenVPN](https://github.com/OpenVPN/openvpn/blob/HEAD/COPYING), [strongSwan](https://github.com/strongswan/strongswan/blob/HEAD/COPYING), [HAProxy](https://github.com/haproxy/haproxy/blob/HEAD/LICENSE), [OpenConnect](https://github.com/openconnect/openconnect), [PPP](https://github.com/ppp-project/ppp), [Tailscale client](https://github.com/tailscale/tailscale), [WireGuard tools](https://github.com/WireGuard/wireguard-tools) and [AmneziaWG Go](https://github.com/amnezia-vpn/amneziawg-go).
- [Go standard library](https://github.com/golang/go), [OpenSSL](https://github.com/openssl/openssl), [curl](https://github.com/curl/curl/blob/HEAD/COPYING) and browser Web Crypto implementations.

This is evidence about the availability of open-source implementations, not a full dependency license or binary-provenance audit. External VPN providers and control planes have separate terms and security properties. The availability of open-source source code alone does not establish protocol review, cryptographic strength, or correct deployment.

## Package delivery

The official release and core download paths use HTTPS with TLS 1.2 or newer, with HTTPS-only redirect restrictions in the core updater and delta downloader. HTTPS-origin downloads through the shared downloader cannot downgrade to HTTP. Explicit legacy HTTP subscription URLs remain supported and are outside the package-delivery guarantee. Native APK verification and signed build provenance are separate from transport security. A checksum delivered over HTTPS alone is not a digital signature.

## Forward secrecy and compatibility policy

| Mechanism | Current policy | Remaining limitation |
| --- | --- | --- |
| WireGuard server | Uses the upstream WireGuard Noise handshake, ephemeral session keys and periodic rekeying. | Security depends on the deployed engine and endpoint keys. |
| Amnezia API HTTPS | TLS 1.2 with ECDHE/AEAD or TLS 1.3, with certificate validation. | The provider-controlled inner RSA/AES envelope is unchanged; transport PFS does not make the envelope independently forward-secret. |
| IKEv2 | Strong key exchange groups; prefer AEAD and CHILD_SA proposals with DH on rekey. | Non-DH CHILD_SA proposals remain available for interoperability. Initial CHILD_SA keys derive from IKE_SA; rekey PFS is not guaranteed for every peer. |
| OpenVPN | TLS 1.2 minimum, preferred certificate profile, disabled compression for reviewed modern profiles; explicit consent for identified legacy options. | Negotiation is peer-dependent; static-key and custom profiles can lack PFS. |
| L2TP/IPsec | MODP 2048 IKE proposals; compatibility ESP proposals. | No independent CHILD_SA PFS guarantee. SHA-1 HMAC compatibility is not the same as collision resistance for SHA-1 signatures. |
| Imported proxy configurations and custom core JSON | Review requires exact-config approval outside the allowlist; Strict excludes these; Compatibility is persistent global acceptance. | No universal PFS or cipher validation in approved compatibility profiles; an imported node can use static credentials, no TLS, or certificate bypass. |

Preserving optional legacy and third-party interoperability is necessary for users whose endpoints cannot negotiate modern alternatives. Removing these options or changing provider wire protocols unilaterally would break those connections. Prefer authenticated WireGuard or modern authenticated TLS; avoid legacy modes for sensitive traffic. For OpenSSF Passing, both SHOULD criteria can be answered Unmet with justification. For `crypto_pfs`, the supported IKEv2 proposals include CHILD_SA rekey without a fresh DH exchange, and the Amnezia provisioning envelope relies on the provider’s long-term RSA key. WireGuard and the Amnezia HTTPS transport provide forward secrecy within their respective handshakes. For `crypto_weaknesses`, the Silver requirement concerns default security mechanisms. Review is the shipped default and admits only the validated WireGuard allowlist and non-cryptographic routing actions without explicit approval. Amnezia provider provisioning is disabled unless the administrator selects Compatibility; the importer also requires its explicit `-allow-provider-envelope` flag. Unapproved provisioning is rejected before parsing the provider key, generating an account identity, saving an account document or making an HTTP request. Cached profiles and local exports remain available and their subsequent tunnel selection is subject to the same policy. The optional provider envelope remains RSA PKCS#1 v1.5/AES-CBC; consent does not improve that envelope, and changing its wire format requires provider coordination. See [the default-mechanism audit](crypto-defaults.md).

## Amnezia account storage

The importer stores account documents under /etc/zirgozar/amnezia, separately from the main UCI file. The account documents still contain a mixture of private keys, provider credentials, profiles and account metadata. The account storage hardening rejects symbolic links, multiply linked files, non-regular files and files owned by another user; it repairs overly permissive modes on the account directory (0700), account documents and locks (0600) before reading. An unreadable, malformed or oversized existing account fails closed rather than silently provisioning a replacement identity. Existing valid account filenames and JSON schema are preserved. The parent of the configured cache directory must be trusted and administrator-controlled. This is access protection, not encryption at rest or project-wide credential separation. Review other credential stores, exports and runtime configuration separately.

## Server credentials

The server stores its own private key and each client's public key. The WireGuard client generates and retains its private key. The server configuration, its generated runtime file and backups that contain the router key are private to the router administrator. Backups containing settings from the former password-based server do not restore those settings.

The optional HAProxy statistics console accepts only a bcrypt verifier (`console_password_hash`, cost 12–14, with a unique salt generated by the administrator's local password tool). HAProxy checks the verifier through `userlist ... password` and serves authenticated read-only statistics on IPv4 loopback. Remote access requires an authenticated SSH local port forward. Missing, invalid or conflicting settings leave the console disabled without stopping balancing. Upgrade and backup handling remove the obsolete plaintext option. Generate a new unique password (maximum 72 bytes) and hash locally, rotate previously reused passwords, and destroy older backup copies containing the old password. Zirgozar retains outbound client credentials where required by third-party protocols.

[v5.9.21-r1](https://github.com/dreamboxone/zirgozar/releases/tag/v5.9.21-r1) ships these controls from commit `dd4788c7267930a7c42bd72efeb6a31923bfbc53`. The [release test job](https://github.com/dreamboxone/zirgozar/actions/runs/48883340666/job/150330414257) exercised inbound WireGuard and live HAProxy bcrypt authentication. The [release workflow](https://github.com/dreamboxone/zirgozar/actions/runs/48883340666) verified native APK signatures and package migrations across the architecture matrix, generated `SHA256SUMS`, and verified signed provenance for the final APK and IPK assets before publication.

## Subscription caches and settings backup

Subscription and parsed-profile caches can contain passwords, tokens and key material. Node operations use a private umask, repair existing subscription/profile-edit directory permissions to 0700 and the persistent node cache to 0600, and reject linked cache directories or non-regular/multiply linked persistent cache files. The cache parents remain trusted administrator-controlled paths. Backup staging and main-settings restoration use private 0600 temporary files and rename on the same filesystem; the factory reset also uses private replacement. Existing data formats and paths are unchanged. The archive is access-restricted, not encrypted. This does not separate every credential from UCI or establish protection of every runtime engine file. Keep backups encrypted outside the router and do not share them publicly.

## Generated configurations

The service generates main, reload and compatibility configurations through a private temporary inode with mode 0600 and renames it only after successful generation. Selected bridge and primary node files are replaced rather than writing through destination links; existing overly permissive or multiply linked selections are replaced even if contents are unchanged. Identical private selections still avoid unnecessary flash writes. This protects the specific generation paths under administrator-controlled directories; it does not guarantee that all third-party logs, exported profiles or auxiliary engine files are secret-free.

## Optional separate local credentials

See [credential storage review](credential-storage-review.md) for the administrator-managed WireGuard server key and IKEv2 EAP password modes. References cannot select arbitrary files; IKEv2 additionally binds them to the intended authentication target and requires an explicit certificate identity. These options do not automatically migrate existing accounts or weaken certificate validation or the consent policy. Separate files need separate encrypted recovery backups. The new optional IKEv2 PSK file mode binds a separately stored strong shared key to explicit local and remote identities; local-file IKEv2 profiles omit SHA-1 proposals and require a fresh DH exchange for CHILD_SA rekey. Existing inline profiles retain their compatibility negotiation and the EAP password exchange may still depend on EAP-MSCHAPv2. Other protocols still retain inline credential formats; this does not establish full project credential agility or universal forward secrecy.

## Upgrade from releases with password-based listeners

Before updating a router that uses the former inbound server, provision a WireGuard endpoint and test each replacement peer while the existing endpoint is still reachable. Use another router or a separate test environment for that rehearsal. Clients using the former Shadowsocks, Trojan, Hysteria2, or other inbound protocols need a new client configuration. A successful package migration removes the obsolete server user sections, preserves supported WireGuard settings and leaves the migrated server disabled. A deferred or unsuccessful migration preserves the original settings for manual recovery. The current service accepts only the WireGuard schema, and backup restore skips legacy inbound server settings and strips the obsolete HAProxy password before applying the other settings. The HAProxy data plane continues to work, and the optional statistics page needs a new bcrypt verifier. Plan the cutover through a separate management connection and retain an encrypted, access-restricted backup for rollback with the matching package version.

The following read-only check on a router with the published package reports whether it has an enabled legacy server or an old HAProxy console password. It prints no credential values.

```sh
if [ "$(uci -q get zirgozar_server.global.enable)" = 1 ] &&
   [ "$(uci -q get zirgozar_server.global.schema)" != wireguard ]; then
    echo 'Plan migration for the password-based inbound server.'
fi
if uci -q get zirgozar.config.console_password >/dev/null; then
    echo 'Check whether the HAProxy console needs a new bcrypt verifier.'
fi
```

## Persistent cryptography policy

Basic Settings → Main → **Cryptography policy** stores `crypto_policy` in `/etc/config/zirgozar`, a package configuration file retained across service restarts, router reboots, power loss and package upgrades. The modes are:

- **Review each unverified configuration** (`review`, the default when unset): fixed-size WireGuard configurations and non-cryptographic routing actions can run automatically. Other tunnel mechanisms require an explicit approval bound to the exact parsed configuration. This includes modern TLS profiles whose certificate/key constraints have not been independently enforced by this application; requiring review does not itself mean such a profile is insecure.
- **Strict: reviewed cryptography only** (`strict`): the same allowlist, with no exceptions. Both remembered and temporary individual approvals are ignored; new approvals are rejected. This provides a way to disable all shorter or unverified tunnel keys, including imported, cached and third-party profiles. Unknown policy values behave as strict.
- **I accept the risks: allow all configurations permanently** (`compatibility`): the administrator accepts responsibility for unverified protocols, weak cryptography and requested certificate-validation bypass throughout the client. Existing protocol support and upstream validity checks still apply. Automatic selection and connection tests no longer need individual approvals. The setting remains effective after reboot or power loss; deleting runtime approval files does not revoke it. Select Review or Strict and Save & Apply to revoke the global exception. Clearing individual approvals alone does not turn off Compatibility.

WireGuard keys must be canonical, nonzero 32-byte base64 values. The allowlist rejects unsupported settings and transport extensions. WireGuard uses Curve25519 (approximately 128-bit classical security) and 256-bit ChaCha20 keys; the [NIST SP 800-57 Part 1 Rev. 4 security-strength guidance](https://csrc.nist.gov/pubs/sp/800/57/pt1/r4/final) requires at least 112-bit security through 2030. [WireGuard's public specification](https://www.wireguard.com/protocol/) and [published protocol analyses](https://www.wireguard.com/formal-verification/) document its primitives and review. An imported key's length does not establish that it was generated unpredictably or kept confidential.

The checks run before authentication in manual/automatic selection, connection tests, helper startup and service startup from cached state. Native ACL, SOCKS, shunt, balancing and pre-proxy/landing-chain members are checked before rendering. Generated loopback bridge adapters are accepted only after the actual bridge payload is approved and the cached SOCKS adapter matches the configured local bridge port. Non-cryptographic direct/interface, loopback and block routing actions make no encryption promise.

Online Amnezia provisioning uses a provider-specific RSA PKCS#1 v1.5/AES-CBC envelope whose expert protocol review is unverified. It therefore requires global Compatibility explicitly; the standalone importer also requires `-allow-provider-envelope`. Local exported configurations and offline cache reads do not perform that exchange, and their resulting tunnel configurations are checked separately. Compatibility does not disable the importer's existing HTTPS, certificate-key-size or minimum RSA envelope-key checks.

Strict mode concerns the tunnel mechanisms selected by Zirgozar. It does not configure other router applications, remote providers, browsers, arbitrary programs launched by the administrator, or the operating system's trust store. HTTPS package downloads continue to use certificate validation and the TLS minimum documented above. This policy does not certify external endpoints or third-party implementations.

## Evidence for mandatory cryptography criteria

| Criterion | Default behavior and enforcement | Compatibility limitation |
| --- | --- | --- |
| `crypto_published` | Default automatic tunnel selection permits the reviewed WireGuard protocol; other mechanisms require explicit individual or global approval. Provider-specific provisioning is not automatic by default. | The provider envelope and arbitrary imported protocols are outside the reviewed allowlist. |
| `crypto_keylength` | Default allowlisted tunnel keys have fixed WireGuard lengths. Strict ignores every approval and excludes all other tunnel key configurations. The server independently validates WireGuard key lengths. | Review approvals and global Compatibility deliberately permit unverified delegated-engine keys. They are not strength guarantees. |
| `crypto_working` | The default allowlist uses WireGuard's modern primitives. VMess, password-based IKEv2, legacy clients and arbitrary core profiles cannot run automatically without approval. DNS/service fingerprints use SHA-256. | Optional compatibility modes retain known risks, including [VMess protocol MD5 mechanisms](https://www.v2fly.org/en_US/developer/protocols/vmess.html) and the Amnezia provider envelope. Prefer WireGuard or a suitably verified modern TLS endpoint; revoke compatibility when no longer needed. |

Regression coverage: `sh test/test-crypto-policy.sh`, `sh test/test-legacy-consent.sh`, the routing/configuration suites, and `go test -race ./...` in `tools/amnezia`. The dedicated policy suite exercises the shipped default, fixed-length keys, unsupported/duplicate settings, cached state, strict rejection of old approvals, chain and balancing checks, global acceptance without runtime approvals, and revocation. Other transport fixtures explicitly select Compatibility to exercise their supported legacy protocols.

### سیاست دائمی رمزنگاری

در تنظیمات اصلی، بخش اصلی، گزینه «سیاست رمزنگاری» ذخیره می‌شود. حالت «خطرها را می‌پذیرم: اجازه همیشگی به همه کانفیگ‌ها» برای همه کانفیگ‌های پشتیبانی‌شده پذیرش سراسری خطر است؛ اتصال خودکار و تست بدون تایید جداگانه انجام می‌شود و این انتخاب بعد از ری‌استارت یا قطع برق باقی می‌ماند. برای لغو آن، حالت بررسی یا سخت‌گیرانه را انتخاب و ذخیره و اعمال کنید. پاک کردن تاییدهای جداگانه این گزینه را خاموش نمی‌کند. این حالت اعتبارسنجی اولیه خود پروتکل‌ها را حذف نمی‌کند و تضمین اتصال یک کانفیگ خراب نیست.

پیش‌فرض، بررسی هر کانفیگ تاییدنشده است. حالت سخت‌گیرانه فقط وایرگارد با کلیدهای معتبر و مسیرهای بدون ادعای رمزنگاری را می‌پذیرد و همه تاییدهای قبلی را نادیده می‌گیرد. کانفیگ‌ها حذف نمی‌شوند. دریافت آنلاین کانفیگ امنزیا به حالت سازگاری نیاز دارد؛ وارد کردن فایل خروجی و خواندن کش جداگانه بررسی می‌شود.

[OpenSSF Passing cryptography requirements](https://www.bestpractices.dev/en/criteria/0?details=true)

## فارسی

زیرگذر برای عملیات رمزنگاری از کتابخانه‌ها و هسته‌های موجود استفاده می‌کند. سرور وایرگارد کلید خصوصی روتر و کلید عمومی هر کاربر را نگه می‌دارد. کلید خصوصی کاربر روی دستگاه خودش ساخته می‌شود و همان‌جا می‌ماند. فایل تنظیمات سرور و نسخهٔ پشتیبان آن به کلید خصوصی روتر دسترسی دارند و باید خصوصی بمانند. پروتکل‌های قدیمی کلاینت، تنظیمات غیرفعال‌سازی اعتبارسنجی گواهی و تبادل سرویس Amnezia به بررسی جداگانه نیاز دارند. برای دریافت بسته‌ها تغییر مسیر از HTTPS به HTTP در مسیرهای مشخص‌شده مسدود می‌شود. این اقدامات معادل ممیزی مستقل نیستند.

## خلاصه محرمانگی پیشرو

سرور وایرگارد از تبادل کلید موقت پروتکل WireGuard استفاده می‌کند. ارتباط HTTPS امنزیا در TLS 1.2 فقط با ECDHE و AEAD برقرار می‌شود، اما سازوکار داخلی RSA/AES سرویس تغییر نکرده است. در IKEv2 اولویت با تبادل کلید تازه برای بازکلیدگذاری CHILD_SA است، ولی گزینه سازگاری برای سرورهای قدیمی باقی می‌ماند. از این رو محرمانگی پیشرو برای تمام کانفیگ‌ها تضمین نمی‌شود. کنسول اختیاری HAProxy اکنون فقط هش bcrypt با هزینه 12 تا 14 می‌پذیرد و روی آدرس محلی روتر در دسترس است. برای دسترسی از دستگاه دیگر از انتقال پورت SSH استفاده کنید. گذرواژه قدیمی حذف می‌شود؛ نسخه‌های پشتیبان قدیمی باید جداگانه پاک شوند.

## Legacy transport consent

PPTP, L2TP without IPsec, SSTP with certificate-warning behavior, ShadowsocksR, IKEv2 password authentication, and reviewed legacy OpenVPN profile options are blocked before authentication unless the administrator explicitly accepts the warning from the Configs page. Approval is bound to the exact parsed configuration and policy revision by a SHA-256 digest; no raw credential is written to the approval store. Unchecked approval lasts until reboot; remembered approval persists for that exact configuration. Changing its payload invalidates approval. Basic Settings provides revocation of all approvals and restarts the enabled tunnel. Existing configurations remain stored. A newly covered connection requires approval before it can connect or run a connection test. Review active ShadowsocksR and IKEv2 password profiles before deploying a package with this policy.

IKEv2 password authentication can negotiate EAP-MSCHAPv2, which uses MD4 even though the authentication exchange is protected by IKEv2. IKEv2 profiles with a configured PSK are outside this password-specific check. Prefer an authenticated WireGuard or modern TLS profile where the provider supports one. [strongSwan documentation](https://docs.strongswan.org/docs/latest/interop/windowsClients.html) · [RFC 2759](https://www.rfc-editor.org/rfc/rfc2759) Arbitrary core JSON, other cipher suites, certificate policy and provider-specific exchanges require approval under Review and are excluded by Strict.

اتصال‌های PPTP، L2TP بدون IPsec، SSTP با رفتار فعلی گواهی، ShadowsocksR، احراز هویت گذرواژه‌ای IKEv2 و تنظیمات قدیمی OpenVPN فقط پس از تأیید کاربر مجاز هستند. کانفیگ‌های فعلی حفظ می‌شوند. کانفیگ‌های ShadowsocksR و IKEv2 با گذرواژه باید پیش از اولین اتصال یا آزمون در نسخهٔ جدید تأیید شوند. تایید برای محتوای همان کانفیگ است؛ بدون انتخاب ذخیره، تا راه‌اندازی مجدد روتر معتبر است. لغو تاییدها در تنظیمات اصلی انجام می‌شود. این کنترل به معنی اعتبارسنجی کامل رمزنگاری همه هسته‌ها نیست.

## Combined regression validation

Local validation on 2026-12-11:

- 1714 numbered regression assertions passed.
- Main regression runner exited successfully.
- Live HAProxy 2.8.30 rejected anonymous and incorrect
  password requests and accepted bcrypt authentication.
- WireGuard accepted registered peers, rejected unknown
  peers and blocked private destinations by default.
- Transactional migration preserved the original
  configuration after simulated UCI failures.
- Balancing and connectivity regressions passed.

These results describe the tested development branch,
not an independent audit or a verified public release.

The Amnezia helper also stages its verification challenge through the same private atomic file writer as account documents. The parent must be administrator-controlled. This avoids overwriting a link target or retaining a previous readable file mode; it is not separation of all provider credentials from account metadata.

The optional fixed-only WireGuard client reference keeps its private and optional preshared keys outside the UCI link and checks exact public configuration binding before resolving them. Automatic probing and ordinary export do not resolve this reference. A private runtime/selected configuration still contains the actual key; explicit stop/restart and coordinated peer updates are required for rotation and revocation. See [credential storage and limitations](credential-storage-review.md#optional-separate-wireguard-client-credentials).

## Connectivity probe defaults

Fresh configurations and runtime fallback values use `https://www.gstatic.com/generate_204`. The stock probe's alternate endpoint (where supported) is also HTTPS. External curl URL measurements explicitly require TLS 1.2 or newer for TLS connections, ignore curl startup configuration, and restrict redirect protocols to HTTPS. Explicitly configured HTTP probe URLs, including existing saved stock HTTP values, remain compatible; the package does not silently overwrite user settings. TCP reachability measurements and local loopback control APIs are distinct from authenticated external URL tests. Delegated engine defaults and profile overrides are covered in the TLS certificate audit below. This scoped probe change alone does not establish project-wide `crypto_used_network`, `crypto_tls12`, or `crypto_verification_private` compliance. Regression evidence: `test/test-crypto-hardening.py`, `test/test-openconnect.sh`, `test/test-connectivity.sh`, and the real-core `test/test-probe.sh`; CI and deployed-router verification are required before attestation.

## Additional transfer and credential-boundary hardening

Core and delta retrieval, shared downloads and size checks, HTTPS kernel-feed
retrieval (including the official mirror retry), ad-rule downloads, DoH
bootstrap, WAN ISP and exit metadata queries now ignore curl startup files.
The fixed HTTPS paths require TLS 1.2 or newer and disallow HTTP redirects.
Explicitly configured HTTP mirrors remain supported; signed kernel-index
verification is still mandatory. The local sing-box-lx status API carrying a
short-lived bearer token explicitly bypasses environmental proxies and curl
startup files; its HTTP transport is restricted to the existing loopback URL.

Regression coverage: `test/test-crypto-hardening.py` executes the shipped
core-download flag prefix against local trusted and untrusted TLS servers,
a wrong-hostname case and a plaintext redirect trap with a synthetic
Authorization header. `test/test-dns-bootstrap.sh` and
`test/test-package-install.sh` verify the relevant call-site restrictions.
These tests do not independently exercise every third-party engine's TLS handshake; delegated engines retain their documented verification defaults, with profile-level insecure modes treated as explicit opt-outs. They also do not establish project-wide encrypted DNS, credential separation or universal PFS. Existing
settings and protocol choices are unchanged; no release is implied.

## Network transport remediation

The [network transport audit](network-transport-audit.md) inventories the
package's network channels, DNS bootstrap trust boundaries, explicit legacy
choices, local IPC, migration and deployment evidence for `crypto_used_network`.
It builds on authenticated Direct DNS in PR #132. Direct DoT uses verified TLS
without a tunnel dependency; encrypted DNS never downgrades to plaintext.
A dedicated `ir_dns` remains confined to Iranian zones and cannot fall back to
a foreign resolver. HTTPS subscriptions and URL checks reject HTTP redirects.
All existing protocols remain selectable through their existing approval
policy. No package version or release changes are included.

The audit records outstanding warm-reboot and deployment verification honestly;
local socket fixtures and cold recovery are not evidence that every router,
upstream core or provider tunnel has passed a live interruption test.

## TLS certificate verification

Project-managed HTTPS clients validate certificates and hostnames by default. Shell and build downloads use `curl -q` so user or system curl startup files cannot silently enable insecure TLS; curl then uses its normal CA and hostname verification. Authenticated core downloads also require HTTPS redirects and TLS 1.2 or newer. The Amnezia importer uses Go's standard verified-chain and hostname checks, requires TLS 1.2 or newer, rejects undersized certificate keys, and does not follow redirects. The packaged SSTP client enables OpenSSL peer verification, loads the configured or system CA store, requires TLS 1.2 or newer, and treats certificate-chain or server-name failures as fatal even if the legacy `--cert-warn` switch is supplied. Zirgozar passes the router CA bundle and original server hostname to SSTP.

Proxy and VPN engines are third-party programs. Their reviewed/default TLS settings retain certificate verification. Imported profiles can carry an explicit per-profile insecure option for compatibility; this is a profile-level opt-out and does not change the default for other connections. Aether's insecure compatibility mode is separately gated by its policy checks.

Regression evidence: `test/test-crypto-hardening.py` exercises the shipped curl options against trusted and untrusted local TLS, a hostname mismatch, an HTTP downgrade redirect, and a hostile `.curlrc`; it also checks the SSTP enforcement patch and prevents future project curl call sites from inheriting startup-file overrides. Amnezia negative TLS tests are in `tools/amnezia/main_test.go`. SSTP certificate and protocol rejection results from isolated x86_64 QEMU systems are recorded in [sstp-tls-validation.md](sstp-tls-validation.md). These checks cover project-managed clients and documented default behavior; third-party engine implementations and physical router targets are provided by their upstream projects and are not independently exhaustively tested here.

## Private HTTP headers and TLS

In the development branch, zgz-nodes sends subscription cookies, device identifiers, custom user agents and URL credentials only to the configured HTTPS URL. Use the final URL directly. Private requests refuse redirects (including HTTPS), mirror fallback and URL expansion. Plain, direct and SOCKS5 routes use the same curl verification settings and ignore startup files and ambient proxies. Public HTTP subscriptions without these fields still work. The separate status bearer token in zgz-test is restricted to the fixed HTTP loopback endpoint with proxies disabled.

The Amnezia importer requires HTTPS and refuses redirects. Go verifies the chain and hostname before HTTP and the importer checks key sizes. SSTP 1.0.22 sets the DNS name or IP in sstp_stream_set_verify_name before the handshake. The package enables SSL_VERIFY_PEER. Aether rejects TLS bypass settings. The sing-box renderer checks merged outbound and endpoint options for verification bypasses on HTTP authentication or custom headers. OpenConnect, Hysteria2 and TrustTunnel profiles requesting insecure authentication must be corrected. Realm tokens require HTTPS. Xray import strips the obsolete allowInsecure field. Arbitrary user-supplied standalone engine configurations are outside these generated-profile controls.

[Live tests](../../test/test-crypto-hardening.py) run the shipped subscription functions against local TLS servers over all three routes. They check the server receives no HTTP request on a trust or hostname error, verify the expected private headers on success, and check redirect and mirror targets receive nothing. [Profile tests](../../test/test-openconnect.sh) check refusal during rendering. These tests use synthetic credentials and do not exercise every upstream engine on a live network. See also [SSTP validation](sstp-tls-validation.md).
