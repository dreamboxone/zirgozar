# Threat model and security requirements

Status: maintainer review required; design and test evidence, not independent validation.
Scope: Zirgozar packages and their integration with OpenWrt, not an assurance of the complete router firmware, remote providers or upstream protocol implementations.

## Assets and adversaries

Protect VPN credentials, private keys, subscription URLs, routing and DNS policy, client identity and traffic metadata, administrative sessions, configuration backups, and the integrity of packages and executable cores. Availability and correct routing matter, particularly where unintended direct traffic may expose a user to monitoring.

Consider hostile LAN clients without administrative authorization, remote network observers and active interception, compromised or malicious subscription servers and VPN endpoints, malformed imported configurations, compromised upstream downloads and dependencies, and failures during network or service transitions. An administrator with root access, a compromised OpenWrt kernel, or physical access with unrestricted access to storage is outside the isolation guarantees. An authorized administrator may still be deceived into importing unsafe content.

## Trust boundaries

| Boundary | Trust assumption and concern |
| --- | --- |
| Browser / LuCI / rpcd | OpenWrt authentication and ACLs must restrict privileged operations; browser input and RPC parameters are untrusted. |
| RPC / privileged scripts / UCI | Shell arguments, URLs, paths, generated JSON and imported values cross into root-capable code; validate and preserve argument boundaries. |
| LAN / router firewall / WAN | Distinguish locally originated traffic, client traffic, explicitly direct routes and traffic intended for a tunnel. |
| Local resolver / remote DNS / VPN endpoint | Resolver and VPN provider have distinct visibility; direct DNS, bootstrap and policy exceptions may expose metadata. |
| Router / subscription or configuration service | Treat downloaded content as untrusted even over authenticated HTTPS. |
| Router / package repository and core sources | Verify native package signatures and available provenance; separately verify external core downloads and routing data. |
| On-disk configuration / logs / backups | Protect secrets against unauthorized readers and accidental disclosure; backups may contain private credentials. |
| CI / release signing / public distribution | Restrict release permissions and protect keys; a compromise of build infrastructure or signing authority can affect all users. |

## Security requirements and limits

- SR1: Require authorized administration for changes to service, firewall, users and credentials. Reject invalid input and avoid interpreting untrusted data as shell commands. This is a requirement, not proof that every RPC method is secure.
- SR2: For traffic selected for tunneling, avoid unintended direct IPv4, IPv6 and DNS egress, including during startup, failure, reconnection and firewall reload where protection is configured. Explicit direct and split-routing exceptions are not anonymous. Validate behavior per engine, protocol and operating mode; do not assume the kill switch protects every configuration.
- SR3: Protect credentials and keys against unauthorized disclosure in normal operation, logging and export. Use restricted permissions for private material; warn that configuration exports and backups can contain secrets. A router administrator can access router-held secrets.
- SR4: Use authenticated modern cryptography by default in accordance with the documented Review/Strict policy. Explicit compatibility exceptions can reduce privacy or security; they must not be interpreted as endorsement of a weak protocol.
- SR5: Authenticate distributed packages and verify integrity before installation; do not bypass native trust checks. Distinguish signed release provenance from signatures on packages and from verification of optional external cores.
- SR6: Keep configuration migration and service recovery predictable; test failure paths without silently changing unrelated OpenWrt settings.
- SR7: Support coordinated reporting, remediation and regression tests for security issues. Never publish real user secrets as test fixtures.

## Non-goals

Zirgozar cannot guarantee anonymity, resistance to all traffic analysis or blocking, the honesty of remote providers, security of end-user devices, protection from a malicious root administrator, or uninterrupted connectivity. It does not provide end-to-end encryption for otherwise plaintext applications merely by forwarding their traffic to a VPN endpoint. No badge or scanner guarantees absence of vulnerabilities.

See [architecture](architecture.md), [assurance case](assurance-case.md), [cryptography](cryptography.md), [release verification](verification.md) and [security reporting](../../SECURITY.md).

## خلاصه فارسی

هدف، حفاظت از تنظیمات، کلیدها، اطلاعات کاربران و یکپارچگی بسته‌ها و جلوگیری از خروج ناخواسته ترافیک مشمول تونل است. مدیر روتر، سیستم‌عامل، ارائه‌دهنده تونل و منابع دانلود مرزهای اعتماد متفاوتی دارند. مسیر مستقیمِ عمدی، حالت سازگاری و خرابی یا تغییر وضعیت تونل باید جداگانه بررسی شوند. این سند بیان الزامات و محدودیت‌هاست و به معنی اثبات امنیت کامل یا ممیزی مستقل نیست.
