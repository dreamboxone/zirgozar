# Cryptography and credential handling / رمزنگاری و اطلاعات احراز هویت

## Scope and known limitations

Zirgozar orchestrates independent protocol engines, including Xray, sing-box, OpenVPN and strongSwan. Amnezia key generation uses Go's crypto/rand and X25519 implementation. The WireGuard server uses the sing-box key generation command. The application uses Math.random for interface identifiers and port suggestions and MD5 for change detection.

The WireGuard server delegates key generation and authenticated encryption to sing-box. Peer authentication uses Curve25519 public keys. [WireGuard protocol](https://www.wireguard.com/protocol/) · [Formal verification](https://www.wireguard.com/formal-verification/)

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
| Imported proxy configurations and custom core JSON | Existing legacy transport approval applies to its documented scope. | No universal PFS or cipher validation; an imported node can use static credentials, no TLS, or certificate bypass. |

Preserving optional legacy and third-party interoperability is necessary for users whose endpoints cannot negotiate modern alternatives. Removing these options or changing provider wire protocols unilaterally would break those connections. Prefer authenticated WireGuard or modern authenticated TLS; avoid legacy modes for sensitive traffic. For OpenSSF Passing, both SHOULD criteria can be answered Unmet with justification. For `crypto_pfs`, the supported IKEv2 proposals include CHILD_SA rekey without a fresh DH exchange, and the Amnezia provisioning envelope relies on the provider’s long-term RSA key. WireGuard and the Amnezia HTTPS transport provide forward secrecy within their respective handshakes. For `crypto_weaknesses`, administrator consent gates the documented legacy transports, but the normal Amnezia provisioning path still depends on the provider’s PKCS#1 v1.5/AES-CBC envelope. Certificate-validated HTTPS limits exposure in transit. Changing that envelope requires a compatible provider implementation. These justifications retain the existing interoperability policy.

## Server credentials

The server stores its own private key and each client's public key. The WireGuard client generates and retains its private key. The server configuration, its generated runtime file and backups that contain the router key are private to the router administrator. Backups containing settings from the former password-based server do not restore those settings.

The WireGuard server does not use inbound password verifiers. Credentials that the Zirgozar client uses to connect to somebody else's server are outbound credentials. Separately, the optional HAProxy statistics console now accepts only a bcrypt verifier (`console_password_hash`, cost 12–14, unique salt generated by the administrator's local password tool). It uses HAProxy `userlist ... password` and authenticated read-only statistics instead of cleartext `stats auth`. It binds only to IPv4 loopback; remote access requires an authenticated SSH local port forward. Missing, invalid or conflicting settings leave the console disabled without stopping balancing. Upgrade and backup handling remove the obsolete plaintext option. Administrators must generate a new unique password (maximum 72 bytes) and hash locally, rotate any previously reused password, and destroy older backup copies containing the old password. The project still stores outbound credentials where required by third-party protocols; these are distinct from inbound password verification. The [PR #48 integration job](https://github.com/dreamboxone/zirgozar/actions/runs/48791888798/job/150006835895) verified legacy server password exclusion, removal of obsolete HAProxy password settings, and live HAProxy bcrypt authentication. The latest published version at the time of this verification, [v5.9.19-r2](https://github.com/dreamboxone/zirgozar/releases/tag/v5.9.19-r2), still supports recoverable inbound server passwords and HAProxy `stats auth`. Keep `crypto_password_storage` Unmet for the published version until a release includes the verified changes.

## Upgrade from releases with password-based listeners

Before updating a router that uses the former inbound server, provision a WireGuard endpoint and test each replacement peer while the existing endpoint is still reachable. Use another router or a separate test environment for that rehearsal. The new server expects WireGuard peers with public keys. Clients using the former Shadowsocks, Trojan, Hysteria2, or other inbound protocols need a new client configuration. The package upgrade removes the obsolete server user sections and disables the former server. Its backup importer rejects the old password-based server configuration. The HAProxy data plane continues to work, but the optional statistics page needs a new bcrypt verifier. Plan the cutover through a separate management connection and retain an encrypted, access-restricted backup for rollback with the matching package version.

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

## Evidence for mandatory cryptography criteria

| Criterion | Verified scope | Remaining requirement |
| --- | --- | --- |
| `crypto_published` | [TLS 1.3](https://www.rfc-editor.org/rfc/rfc8446) and [WireGuard](https://www.wireguard.com/protocol/) have public specifications. WireGuard also publishes [formal analyses](https://www.wireguard.com/formal-verification/). | The published primitives in the Amnezia provisioning envelope do not establish expert review of the composition. Default choices for supplier-defined transports and imported configurations need documented coverage. |
| `crypto_keylength` | WireGuard uses Curve25519 and ChaCha20. The Amnezia transport restricts TLS 1.2 to ECDHE and AEAD, and checks minimum public-key sizes on the verified HTTPS certificate path. Its separate RSA envelope rejects keys below 2048 bits. IKEv2 proposals use Curve25519, NIST elliptic curves, or MODP 2048. | A strict configuration must also prevent undersized certificates and other keys through delegated engines and imported profiles, including cached configurations used at boot. |
| `crypto_working` | Application-generated DNS and service configuration fingerprints use SHA-256. Legacy transport consent already covers selected protocols. | The Amnezia gateway envelope and other compatibility paths still need evidence that they meet the criterion, or explicit opt-in with modern defaults. Review all runtime entry points before enforcing a new policy. |

[OpenSSF Passing cryptography requirements](https://www.bestpractices.dev/en/criteria/0?details=true)

## فارسی

زیرگذر برای عملیات رمزنگاری از کتابخانه‌ها و هسته‌های موجود استفاده می‌کند. سرور وایرگارد کلید خصوصی روتر و کلید عمومی هر کاربر را نگه می‌دارد. کلید خصوصی کاربر روی دستگاه خودش ساخته می‌شود و همان‌جا می‌ماند. فایل تنظیمات سرور و نسخهٔ پشتیبان آن به کلید خصوصی روتر دسترسی دارند و باید خصوصی بمانند. پروتکل‌های قدیمی کلاینت، تنظیمات غیرفعال‌سازی اعتبارسنجی گواهی و تبادل سرویس Amnezia به بررسی جداگانه نیاز دارند. برای دریافت بسته‌ها تغییر مسیر از HTTPS به HTTP در مسیرهای مشخص‌شده مسدود می‌شود. این اقدامات معادل ممیزی مستقل نیستند.

## خلاصه محرمانگی پیشرو

سرور وایرگارد از تبادل کلید موقت پروتکل WireGuard استفاده می‌کند. ارتباط HTTPS امنزیا در TLS 1.2 فقط با ECDHE و AEAD برقرار می‌شود، اما سازوکار داخلی RSA/AES سرویس تغییر نکرده است. در IKEv2 اولویت با تبادل کلید تازه برای بازکلیدگذاری CHILD_SA است، ولی گزینه سازگاری برای سرورهای قدیمی باقی می‌ماند. از این رو محرمانگی پیشرو برای تمام کانفیگ‌ها تضمین نمی‌شود. کنسول اختیاری HAProxy اکنون فقط هش bcrypt با هزینه 12 تا 14 می‌پذیرد و روی آدرس محلی روتر در دسترس است. برای دسترسی از دستگاه دیگر از انتقال پورت SSH استفاده کنید. گذرواژه قدیمی حذف می‌شود؛ نسخه‌های پشتیبان قدیمی باید جداگانه پاک شوند.

## Legacy transport consent

Full Xray profiles require explicit approval because they supply their own cryptographic settings. Set the UCI option `zirgozar.config.crypto_strict` to `1` to enable the restrictive tunnel policy. The policy refuses compatibility approvals and permits only native WireGuard records with recognized fields and 32-byte key material on the reviewed tunnel-selection, startup, configuration generation and measurement paths. Other tunnel protocols and opaque helper configurations are blocked in this optional mode, not deleted. Turn strict mode off to use the normal compatibility policy. Direct split-routing traffic is not converted into encrypted traffic by this setting.

PPTP, L2TP without IPsec, SSTP with certificate-warning behavior, ShadowsocksR, Shadowsocks with RC4, single DES, or an unencrypted mode, IKEv2 password authentication, and reviewed legacy OpenVPN profile options are blocked before authentication unless the administrator explicitly accepts the warning from the Configs page. Approval is bound to the exact parsed configuration and policy revision by a SHA-256 digest; no raw credential is written to the approval store. Unchecked approval lasts until reboot; remembered approval persists for that exact configuration. Changing its payload invalidates approval. Basic Settings provides revocation of all approvals and restarts the enabled tunnel. Existing configurations remain stored. A newly covered connection requires approval before it can connect or run a connection test. Review active ShadowsocksR and IKEv2 password profiles before deploying a package with this policy.

IKEv2 password authentication can negotiate EAP-MSCHAPv2, which uses MD4 even though the authentication exchange is protected by IKEv2. IKEv2 profiles with a configured PSK are outside this password-specific check. Prefer an authenticated WireGuard or modern TLS profile where the provider supports one. [strongSwan documentation](https://docs.strongswan.org/docs/latest/interop/windowsClients.html) · [RFC 2759](https://www.rfc-editor.org/rfc/rfc2759) Arbitrary core JSON, other cipher suites, certificate policy and provider-specific exchanges remain open review items.

اتصال‌های PPTP، L2TP بدون IPsec، SSTP با رفتار فعلی گواهی، ShadowsocksR، احراز هویت گذرواژه‌ای IKEv2 و تنظیمات قدیمی OpenVPN فقط پس از تأیید کاربر مجاز هستند. کانفیگ‌های فعلی حفظ می‌شوند. کانفیگ‌های ShadowsocksR و IKEv2 با گذرواژه باید پیش از اولین اتصال یا آزمون در نسخهٔ جدید تأیید شوند. تایید برای محتوای همان کانفیگ است؛ بدون انتخاب ذخیره، تا راه‌اندازی مجدد روتر معتبر است. لغو تاییدها در تنظیمات اصلی انجام می‌شود. این کنترل به معنی اعتبارسنجی کامل رمزنگاری همه هسته‌ها نیست.

## Additional default and composite-path controls (PR #52 follow-up)

Online Amnezia provisioning uses a provider-defined RSA PKCS#1 v1.5/AES-CBC composition. Public code and the 7ASecurity threat-model report are not equivalent to independent cryptographic review of that composition. Online enrollment and renewal now require an explicit administrator opt-in (`zirgozar.config.amnezia_gateway_consent=1`); the native executable also defaults to refusing the provider envelope. Cached usable configurations and local native imports do not need that envelope. Strict mode does not pass the opt-in flag. The HTTPS and minimum RSA-key checks remain. This is not a claim that every optional transport has been independently reviewed.

The consent check now also identifies explicit TLS verification bypass, obsolete TLS version overrides, identified short/broken TLS suites, custom ECH outbounds, and additional legacy Shadowsocks cipher names. The same record-level check is applied before native ACL/SOCKS, per-rule shunt with pre-proxy, and balancing assembly, and before stored-outbound generation and current-node measurement. It preserves the exact-record approval mechanism and strict-mode rejection. Existing main selection and helper checks remain. Tests exercise blocked and approved overrides and direct composite paths. The original full-profile test must explicitly approve the fixture; it also checks rejection before approval.

These are additional configuration-level controls, not evidence that delegated engines enforce minimum sizes throughout negotiated TLS certificates, SSH host keys, or imported cryptographic material. More complete review of engine negotiation and the isolated release migration/rollback rehearsal remain required. Do not mark the mandatory criteria Met based solely on this change.

The Basic Settings UI exposes the strict compatibility policy and the separate default-off Amnezia provisioning opt-in in all four supported interface languages. A single legacy WireGuard user section with valid key material, direct routing and no loopback-only binding can be converted to the current schema, preserving its address, port, public peer, enable state and explicitly selected LAN-access policy. The obsolete router-stored client private key is not copied. Mixed, non-direct, incompatible or password-based listeners still require an administrator-planned cutover. Existing WireGuard peers are not converted again. Package post-install must report migration failure instead of silently ignoring it, and retains the private pre-upgrade snapshot on failure; on success the temporary snapshot is removed. Old backup files must remain restricted and be deleted after the migration and rollback window. The tests use synthetic UCI fixtures; a real signed-package installation and rollback in an isolated OpenWrt environment remains a release gate.

The additional upgrade regression exercises the actual configuration archive creation, restoration and post-migration cleanup in both package build paths using isolated filesystem fixtures. It requires the archive to survive a failed server or HAProxy migration, verifies restoration of all three configuration files, and checks that success removes the temporary archive. CI also fetches the immutable previous-release source commit `084878ae6d360bdb11bb40bbb4f19bbe55157571` and rehearses generation with legacy WireGuard, password-based HTTP and HAProxy fixtures before and after restoring the old settings. No old network listener is opened by the rollback rehearsal. These source-level checks supplement, rather than replace, a real signed-package install/downgrade test on isolated OpenWrt. The last published package remains outside the new credential-handling guarantee until the release gate passes.

Explicit key-material checks now cover Xray WireGuard records (including every peer and optional pre-shared keys), AmneziaWG records, REALITY's supplied X25519 key, and the per-method key widths of Shadowsocks 2022, including identity-key lists. These are encoded-length checks, not entropy tests or cryptographic proof of a key's validity; the engines still validate the keys. Explicit TLS cipher overrides are restricted by default to the listed AEAD suites and explicit curve overrides to reviewed modern groups. Legacy unauthenticated Shadowsocks modes and opaque native profiles also require exact approval. Strict compatibility mode rejects the approved records in this scope. Peer certificates and key-exchange properties negotiated inside independent cores cannot be inferred from these local fields; `crypto_keylength` is not claimed complete until those engine-level paths are verified or an enforceable alternative is implemented.

## Restrictive tunnel policy

Strict mode defaults off and preserves stored profiles and approvals. The allowlist intentionally excludes TLS, SSH, provider-specific envelopes, custom JSON and other tunnel types whose negotiated keys cannot yet be reliably constrained by the application. Unknown or repeated WireGuard record fields are refused before passing the record to the core. Native WireGuard peer authentication uses fixed-size X25519 keys; the core must still reject invalid key values. Cached helper files cannot be used for configuration generation or current-node measurement in strict mode. The normal compatibility policy is unchanged. This control is scoped to the tunnel record entry points; it does not establish a project-wide minimum-key guarantee for independently negotiated DNS, update connections, or all ancillary network services. Those paths require separate review before marking `crypto_keylength` Met. No change to package release status is implied.
