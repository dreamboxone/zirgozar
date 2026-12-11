# Cryptography and credential handling / رمزنگاری و اطلاعات احراز هویت

## Scope and known limitations

Zirgozar orchestrates independent protocol engines, including Xray, sing-box, OpenVPN and strongSwan. Amnezia key generation uses Go's crypto/rand and X25519 implementation. The WireGuard server uses the sing-box key generation command. The application uses Math.random for interface identifiers and port suggestions and MD5 for change detection.

The WireGuard server delegates key generation and authenticated encryption to sing-box. Peer authentication uses Curve25519 public keys. [WireGuard protocol](https://www.wireguard.com/protocol/) · [Formal verification](https://www.wireguard.com/formal-verification/)

Legacy compatibility modes (including PPTP, plain L2TP, static-key OpenVPN and optional certificate-verification bypass) are not appropriate for security-sensitive traffic. Prefer authenticated modern TLS, WireGuard or appropriately configured IKEv2. An upstream protocol's use of AES does not alone establish authenticated encryption, adequate key length, or forward secrecy. The Amnezia importer implements the provider's existing RSA PKCS#1 v1.5 and AES-CBC exchange using Go library primitives; that composition and its HTTP endpoint require further protocol-specific review. The project does not claim uniform PFS, universally enforceable minimum key lengths, or independent cryptographic validation.

## Open-source cryptographic implementations

The application delegates cryptographic operations to source-available free/open-source implementations. The following upstream projects document the implementation and applicable licenses:

- [Xray-core](https://github.com/XTLS/Xray-core) and [Patterniha Xray](https://github.com/patterniha/Xray-core) (MPL-2.0).
- [sing-box](https://github.com/SagerNet/sing-box/blob/HEAD/LICENSE) and [sing-box-lx](https://github.com/Leadaxe/sing-box-lx/blob/HEAD/LICENSE) (GPL-3.0-or-later; see upstream naming terms).
- [Aether](https://github.com/CluvexStudio/Aether), [Mihomo](https://github.com/MetaCubeX/mihomo), [shadowsocks-rust](https://github.com/shadowsocks/shadowsocks-rust), [warp-plus](https://github.com/bepass-org/warp-plus) and [Vwarp](https://github.com/voidr3aper-anon/Vwarp).
- [OpenVPN](https://github.com/OpenVPN/openvpn/blob/HEAD/COPYING), [strongSwan](https://github.com/strongswan/strongswan/blob/HEAD/COPYING), [HAProxy](https://github.com/haproxy/haproxy/blob/HEAD/LICENSE), [OpenConnect](https://github.com/openconnect/openconnect), [PPP](https://github.com/ppp-project/ppp), [Tailscale client](https://github.com/tailscale/tailscale), [WireGuard tools](https://github.com/WireGuard/wireguard-tools) and [AmneziaWG Go](https://github.com/amnezia-vpn/amneziawg-go).
- [Go standard library](https://github.com/golang/go), [OpenSSL](https://github.com/openssl/openssl), [curl](https://github.com/curl/curl/blob/HEAD/COPYING) and browser Web Crypto implementations.

This is evidence about the availability of open-source implementations, not a full dependency license or binary-provenance audit. External VPN providers and control planes have separate terms and security properties. The availability of open-source source code alone does not establish protocol review, cryptographic strength, or correct deployment.

## Package delivery

The official release and core download paths use HTTPS, with HTTPS-only redirect restrictions in the core updater and delta downloader. HTTPS-origin downloads through the shared downloader cannot downgrade to HTTP. Explicit legacy HTTP subscription URLs remain supported and are outside the package-delivery guarantee. Native APK verification and signed build provenance are separate from transport security. A checksum delivered over HTTPS alone is not a digital signature.

## Server credentials

The server stores its own private key and each client's public key. The WireGuard client generates and retains its private key. The server configuration, its generated runtime file and backups that contain the router key are private to the router administrator. Backups containing settings from the former password-based server do not restore those settings.

This design does not use inbound password verifiers. Credentials that the Zirgozar client uses to connect to somebody else's server are outbound credentials.

## فارسی

زیرگذر برای عملیات رمزنگاری از کتابخانه‌ها و هسته‌های موجود استفاده می‌کند. سرور وایرگارد کلید خصوصی روتر و کلید عمومی هر کاربر را نگه می‌دارد. کلید خصوصی کاربر روی دستگاه خودش ساخته می‌شود و همان‌جا می‌ماند. فایل تنظیمات سرور و نسخهٔ پشتیبان آن به کلید خصوصی روتر دسترسی دارند و باید خصوصی بمانند. پروتکل‌های قدیمی کلاینت، تنظیمات غیرفعال‌سازی اعتبارسنجی گواهی و تبادل سرویس Amnezia به بررسی جداگانه نیاز دارند. برای دریافت بسته‌ها تغییر مسیر از HTTPS به HTTP در مسیرهای مشخص‌شده مسدود می‌شود. این اقدامات معادل ممیزی مستقل نیستند.

## Legacy transport consent (initial scope)

PPTP, L2TP without IPsec, SSTP with certificate-warning behavior, and reviewed legacy OpenVPN profile options are blocked before authentication unless the administrator explicitly accepts the warning from the Configs page. Approval is bound to the exact parsed configuration and policy revision by a SHA-256 digest; no raw credential is written to the approval store. Unchecked approval lasts until reboot; remembered approval persists for that exact configuration. Changing its payload invalidates approval. Basic Settings provides revocation of all approvals and restarts the enabled tunnel. Existing configurations remain stored, but covered legacy connections require consent after upgrading. This policy does not provide complete cryptographic validation of arbitrary core JSON, all cipher suites, key lengths, certificate contents, or provider-specific exchanges; these remain open review items. The OpenSSF cryptographic criteria are not marked Met by this change alone.

در مرحله اول، اتصال‌های PPTP، L2TP بدون IPsec، SSTP با رفتار فعلی گواهی و تنظیمات قدیمی OpenVPN فقط پس از پذیرش خطر مجاز هستند. تایید برای محتوای همان کانفیگ است؛ بدون انتخاب ذخیره، تا راه‌اندازی مجدد روتر معتبر است. لغو تاییدها در تنظیمات اصلی انجام می‌شود. این کنترل به معنی اعتبارسنجی کامل رمزنگاری همه هسته‌ها نیست.
