# Security architecture

Status: high-level design description for maintainer review. Implementation details and security properties vary by configuration and release.

## Components and data flow

```text
Administrator browser
    | OpenWrt LuCI authentication / rpcd ACL
    v
LuCI views and RPC handlers ---> UCI configuration / local state / backups
    | validated administrative operations
    v
Privileged service and helpers (procd, shell, ucode, parsers)
    |                     |                         |
    v                     v                         v
Firewall / policy         DNS handling              Core configuration
routing (nftables)        and resolver              / service control
    |                     |                         |
LAN devices ----------> selected traffic ----------> tunnel / proxy engine
    |                                               |
    +---- explicitly direct traffic ----------------+---- WAN / remote services
```

The diagram is conceptual; it is not a packet-by-packet description of every routing mode. Some traffic is originated by the router rather than LAN clients. Native interfaces and transparent proxy engines have different paths.

| Component | Source location / purpose |
| --- | --- |
| LuCI frontend and access configuration | [LuCI package](../../package/luci-app-zirgozar/): administration, views, ACLs and menu registration. |
| Privileged RPC and orchestration | [Main package files](../../package/zirgozar/files/): rpcd handlers, init services, parsing, configuration generation and runtime management. |
| Routing and DNS | Main package helpers including zgz-rules, zgz-dns, zgz-dns-local, zgz-clients-firewall and tunnel-specific helpers. |
| Cryptographic policy and protocol integration | zgz-crypto-policy, native protocol helpers and external engines; see [cryptographic policy](cryptography.md). |
| Amnezia importer | [Go helper](../../tools/amnezia/): provider-specific configuration import. |
| Package build and distribution | [Build scripts](../../build/), [release workflow](../../.github/workflows/release.yml), [package feed](package-feed.md). |
| Test and analysis | [Regression tests](../../test/), [fuzzing](fuzzing.md), [coverage](../testing-coverage.md), [verification](verification.md). |

## Deployment and updates

Zirgozar operates on OpenWrt with elevated privileges and relies on the firmware's network stack, access control, package manager, kernel and service management. The main package includes the UI. Starting with 5.9.26-r4, separate compatibility package publication is discontinued; older updaters that require it must use the documented installation script. Optional engines may be installed or selected separately. Package contents and runtime-installed components must be distinguished in any dependency inventory.

Distribution uses APK and IPK packages. Native APK verification, authenticated package feed indexes and signed release provenance are distinct mechanisms. Review [verification instructions](verification.md) before installation and updates.

## Design review

Changes crossing trust boundaries need explicit review of authorization, input validation, secret handling, routing behavior during transitions, and upgrade compatibility. See [threat model](threat-model.md) for boundaries and requirements and [assurance case](assurance-case.md) for evidence and outstanding work.

## خلاصه فارسی

رابط LuCI از طریق rpcd با بخش دارای دسترسی مدیریتی ارتباط دارد. تنظیمات، مدیریت سرویس، قوانین مسیریابی، DNS و هسته‌های تونل اجزای جداگانه هستند. امنیت کل سامانه علاوه بر زیرگذر به OpenWrt و هسته‌ها و سرویس‌های بیرونی وابسته است.
