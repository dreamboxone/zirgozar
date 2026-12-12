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
| OpenVPN | TLS 1.2 minimum, preferred certificate profile, bounded TLS groups and disabled compression for reviewed modern profiles. Weak or unreviewed groups require consent and are rejected by strict blocking. | Negotiation is peer-dependent; static-key and custom profiles can lack PFS. |
| L2TP/IPsec | MODP 2048 IKE proposals; compatibility ESP proposals. | No independent CHILD_SA PFS guarantee. SHA-1 HMAC compatibility is not the same as collision resistance for SHA-1 signatures. |
| Imported proxy configurations and custom core JSON | Existing legacy transport approval applies to its documented scope. | No universal PFS or cipher validation; an imported node can use static credentials, no TLS, or certificate bypass. |

Preserving optional legacy and third-party interoperability is necessary for users whose endpoints cannot negotiate modern alternatives. Removing these options or changing provider wire protocols unilaterally would break those connections. Prefer authenticated WireGuard or modern authenticated TLS; avoid legacy modes for sensitive traffic. For OpenSSF Passing, both SHOULD criteria can be answered Unmet with justification. For `crypto_pfs`, the supported IKEv2 proposals include CHILD_SA rekey without a fresh DH exchange, and the Amnezia provisioning envelope relies on the provider’s long-term RSA key. WireGuard and the Amnezia HTTPS transport provide forward secrecy within their respective handshakes. For `crypto_weaknesses`, administrator consent gates the documented legacy transports, but the normal Amnezia provisioning path still depends on the provider’s PKCS#1 v1.5/AES-CBC envelope. Certificate-validated HTTPS limits exposure in transit. Changing that envelope requires a compatible provider implementation. These justifications retain the existing interoperability policy.

## Server credentials

The server stores its own private key and each client's public key. The WireGuard client generates and retains its private key. The server configuration, its generated runtime file and backups that contain the router key are private to the router administrator. Backups containing settings from the former password-based server do not restore those settings.

The optional HAProxy statistics console accepts only a bcrypt verifier (`console_password_hash`, cost 12–14, with a unique salt generated by the administrator's local password tool). HAProxy checks the verifier through `userlist ... password` and serves authenticated read-only statistics on IPv4 loopback. Remote access requires an authenticated SSH local port forward. Missing, invalid or conflicting settings leave the console disabled without stopping balancing. Upgrade and backup handling remove the obsolete plaintext option. Generate a new unique password (maximum 72 bytes) and hash locally, rotate previously reused passwords, and destroy older backup copies containing the old password. Zirgozar retains outbound client credentials where required by third-party protocols.

[v5.9.21-r1](https://github.com/dreamboxone/zirgozar/releases/tag/v5.9.21-r1) ships these controls from commit `dd4788c7267930a7c42bd72efeb6a31923bfbc53`. The [release test job](https://github.com/dreamboxone/zirgozar/actions/runs/48883340666/job/150330414257) exercised inbound WireGuard and live HAProxy bcrypt authentication. The [release workflow](https://github.com/dreamboxone/zirgozar/actions/runs/48883340666) verified native APK signatures and package migrations across the architecture matrix, generated `SHA256SUMS`, and verified signed provenance for the final APK and IPK assets before publication.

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

## Evidence for mandatory cryptography criteria

| Criterion | Verified scope | Remaining requirement |
| --- | --- | --- |
| `crypto_published` | [TLS 1.3](https://www.rfc-editor.org/rfc/rfc8446) and [WireGuard](https://www.wireguard.com/protocol/) have public specifications. WireGuard publishes [formal analyses](https://www.wireguard.com/formal-verification/). [Amnezia publishes its gateway implementation](https://github.com/amnezia-vpn/libagw). | Expert review of the provider's RSA/AES envelope as a protocol remains unverified. Document which provider-specific and imported mechanisms can be selected automatically and which require explicit approval. |
| `crypto_keylength` | WireGuard uses Curve25519 and ChaCha20. The Amnezia transport restricts TLS 1.2 to ECDHE and AEAD, and checks minimum public-key sizes on the verified HTTPS certificate path. Its separate RSA envelope rejects keys below 2048 bits. IKEv2 proposals use Curve25519, NIST elliptic curves, or MODP 2048. | Project-wide enforcement remains unverified for certificates and keys processed by delegated engines through imported or cached profiles. Show that the defaults meet the minimums and that administrators can fully disable shorter keys. |
| `crypto_working` | Application-generated DNS and service configuration fingerprints use SHA-256. Legacy transport consent covers the protocols listed below. | The Amnezia gateway still requires its RSA PKCS#1 v1.5/AES-CBC envelope. VMess has MD5-based protocol mechanisms. Verify the default and automatic selection paths, including ACLs, chains, shunts and cached profiles, before assessing the protocol exception or expanding explicit consent. [V2Fly VMess specification](https://www.v2fly.org/en_US/developer/protocols/vmess.html) |

[OpenSSF Passing cryptography requirements](https://www.bestpractices.dev/en/criteria/0?details=true)

### Compatibility approvals in the next release

- Online Amnezia account creation and renewal require enabling **Amnezia gateway compatibility** in Basic Settings. The importer can still load a native configuration or a usable cached profile while this setting is off. The compatibility exchange uses the provider's RSA PKCS#1 v1.5 and AES-CBC protocol over certificate-validated HTTPS.
- **Router-wide security approval** is off by default. An administrator can confirm once in Basic Settings to accept the listed legacy risks for current and future profiles, including subscription updates and online Amnezia provisioning. This may expose traffic or credentials. The approval persists across reboots in the local consent directory. Strict blocking overrides it. Clear approvals removes it and all individual approvals. The separate Amnezia setting can still grant access independently.
- Plain Shadowsocks profiles using AES-128-GCM, AES-256-GCM, or ChaCha20-IETF-Poly1305 do not require TLS or legacy approval. The policy test covers imported links for both Xray and shadowsocks-rust with the legacy block enabled and disabled.
- VMess, known broken Shadowsocks cipher choices, full Xray profiles, obsolete TLS versions, and disabled certificate verification require approval for the exact configuration. This also applies to profiles used as pre-proxies, ACL targets and shunt targets. A saved primary profile is checked again on service startup.
- An IKEv2 or L2TP/IPsec pre-shared key shorter than 14 bytes requires approval. Fourteen bytes only set a lower bound on encoded length. Use a randomly generated key with at least 112 bits of entropy. **Block legacy cryptography** disables all of these approval exceptions and online Amnezia provisioning, including previously allowed configurations.

OpenVPN keeps explicitly configured groups that meet the policy. Without a group list, it uses X25519, X448, and P-256, P-384 and P-521. The OpenVPN 2.6 OpenSSL build was tested with generated profiles against a local CA: a 2048-bit RSA leaf completed the handshake, and a 1024-bit RSA leaf was rejected. This evidence covers that backend. See the [OpenVPN certificate profile and group settings](https://openvpn.net/community-docs/community-articles/openvpn-2-6-manual/).

These controls cover identifiable settings in Zirgozar and its supported profile formats. Some delegated engines negotiate keys and validate peer certificates at runtime. Evidence that they enforce the required size in every default path remains necessary for `crypto_keylength`.

در تنظیمات اصلی می‌توانید با «تأیید یک‌باره برای این روتر» خطرهای کانفیگ‌های فعلی و آینده، به‌روزرسانی اشتراک‌ها و دریافت آنلاین Amnezia را یک‌جا بپذیرید. این اجازه پس از راه‌اندازی مجدد هم معتبر است. مسدودسازی رمزنگاری قدیمی اولویت دارد. برای لغو اجازه کلی و موردی، «لغو تاییدها» را بزنید. گزینه جداگانه Amnezia مستقل است.

برای دریافت یا تمدید آنلاین پروفایل Amnezia، گزینه سازگاری با درگاه Amnezia را در تنظیمات اصلی فعال کنید. پروفایل آماده یا ذخیره‌شده تا زمانی که معتبر است بدون این گزینه کار می‌کند. اتصال‌های VMess، برخی روش‌های قدیمی Shadowsocks، TLS قدیمی، پروفایل کامل Xray و کلید ازپیش‌مشترک کوتاه IPsec به تایید کانفیگ نیاز دارند. کلید IPsec را به‌صورت تصادفی با دست‌کم ۱۱۲ بیت آنتروپی بسازید. گزینه مسدودسازی رمزنگاری قدیمی استثناهای تاییدشده و دریافت آنلاین پروفایل Amnezia را غیرفعال می‌کند.

## فارسی

زیرگذر برای عملیات رمزنگاری از کتابخانه‌ها و هسته‌های موجود استفاده می‌کند. سرور وایرگارد کلید خصوصی روتر و کلید عمومی هر کاربر را نگه می‌دارد. کلید خصوصی کاربر روی دستگاه خودش ساخته می‌شود و همان‌جا می‌ماند. فایل تنظیمات سرور و نسخهٔ پشتیبان آن به کلید خصوصی روتر دسترسی دارند و باید خصوصی بمانند. پروتکل‌های قدیمی کلاینت، تنظیمات غیرفعال‌سازی اعتبارسنجی گواهی و تبادل سرویس Amnezia به بررسی جداگانه نیاز دارند. برای دریافت بسته‌ها تغییر مسیر از HTTPS به HTTP در مسیرهای مشخص‌شده مسدود می‌شود. این اقدامات معادل ممیزی مستقل نیستند.

## خلاصه محرمانگی پیشرو

سرور وایرگارد از تبادل کلید موقت پروتکل WireGuard استفاده می‌کند. ارتباط HTTPS امنزیا در TLS 1.2 فقط با ECDHE و AEAD برقرار می‌شود، اما سازوکار داخلی RSA/AES سرویس تغییر نکرده است. در IKEv2 اولویت با تبادل کلید تازه برای بازکلیدگذاری CHILD_SA است، ولی گزینه سازگاری برای سرورهای قدیمی باقی می‌ماند. از این رو محرمانگی پیشرو برای تمام کانفیگ‌ها تضمین نمی‌شود. کنسول اختیاری HAProxy اکنون فقط هش bcrypt با هزینه 12 تا 14 می‌پذیرد و روی آدرس محلی روتر در دسترس است. برای دسترسی از دستگاه دیگر از انتقال پورت SSH استفاده کنید. گذرواژه قدیمی حذف می‌شود؛ نسخه‌های پشتیبان قدیمی باید جداگانه پاک شوند.

## Legacy transport consent

PPTP, L2TP without IPsec, SSTP with certificate-warning behavior, ShadowsocksR, IKEv2 password authentication, and reviewed legacy OpenVPN profile options are blocked before authentication unless the administrator explicitly accepts the warning from the Configs page. Approval is bound to the exact parsed configuration and policy revision by a SHA-256 digest; no raw credential is written to the approval store. Unchecked approval lasts until reboot; remembered approval persists for that exact configuration. Changing its payload invalidates approval. Basic Settings provides revocation of all approvals and restarts the enabled tunnel. Existing configurations remain stored. A newly covered connection requires approval before it can connect or run a connection test. Review active ShadowsocksR and IKEv2 password profiles before deploying a package with this policy.

IKEv2 password authentication can negotiate EAP-MSCHAPv2, which uses MD4 even though the authentication exchange is protected by IKEv2. IKEv2 profiles with a configured PSK are outside this password-specific check. Prefer an authenticated WireGuard or modern TLS profile where the provider supports one. [strongSwan documentation](https://docs.strongswan.org/docs/latest/interop/windowsClients.html) · [RFC 2759](https://www.rfc-editor.org/rfc/rfc2759) Arbitrary core JSON, other cipher suites, certificate policy and provider-specific exchanges remain open review items.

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
