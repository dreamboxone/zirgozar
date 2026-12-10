# Security and release verification / امنیت و اعتبارسنجی

## Evidence

- [Build and tests](https://github.com/dreamboxone/zirgozar/actions/workflows/release.yml): regression tests and package checks, including firewall, DNS, IPv6 transport and configuration behavior.
- [Security checks](https://github.com/dreamboxone/zirgozar/actions/workflows/security.yml): ShellCheck errors, Gitleaks secret detection, and Trivy critical known vulnerabilities for recognized dependencies. The release workflow calls these checks before building.
- [CodeQL](https://github.com/dreamboxone/zirgozar/actions/workflows/codeql.yml): separate static analysis of supported languages; success means the analysis ran, not that alerts are absent. Review the [Security tab](https://github.com/dreamboxone/zirgozar/security).
- [OpenSSF Scorecard](https://scorecard.dev/viewer/?uri=github.com/dreamboxone/zirgozar): assessment of repository practices, not a certification.
- [AUDIT.md](../../AUDIT.md): historical internal testing, not an independent security audit.

## Verify a release

Download the package and SHA256SUMS from the same official release. In the directory containing the files:

```sh
sha256sum --ignore-missing -c SHA256SUMS
```

Check that the exact file you intend to install reports OK. A checksum alone cannot prove publisher identity.

For new releases that publish GitHub build provenance, use GitHub CLI on a computer:

```sh
gh attestation verify ./PACKAGE --repo dreamboxone/zirgozar
```

Replace PACKAGE with the actual downloaded file. For releases that include release-provenance.sigstore.json, download it from the same release and add the option `--bundle release-provenance.sigstore.json` to verify against that signed bundle. The release workflow verifies each APK and IPK against the bundle before publishing. Attestations are not retroactive and do not replace package-manager signatures. Verify the trusted APK public key separately. Never bypass package signature verification to resolve a trust error.

## Limits

These checks do not constitute a penetration test. Trivy covers recognized dependencies, not all downloaded or bundled binaries. ShellCheck and CodeQL cannot prove correct routing, privacy, or leak prevention. Runtime testing on physical routers, an independent audit, signed APK/IPK verification and upstream core integrity checks remain separate requirements. No claims are made about the absence of all vulnerabilities.

## راهنمای فارسی

نتایج واقعی بررسی سورس، آزمون‌ها و امتیاز OpenSSF از لینک‌های بالا قابل مشاهده است. فایل SHA256SUMS را از همان ریلیز دریافت و مقدار هش فایل نصب را بررسی کنید. برای ریلیزهای جدید دارای گواهی منشأ ساخت، دستور gh attestation verify را با نام واقعی فایل اجرا کنید. گواهی منشأ ساخت جایگزین امضای بسته یا اعتماد به کلید معتبر نیست.

اسکن خودکار امنیت کامل، نبود نشت DNS/IPv6 یا ممیزی مستقل را اثبات نمی‌کند. نتیجه آزمایش‌های عملی باید به نسخه، معماری و شرایط آزمون مشخص محدود شود. برای گزارش مشکل از [سیاست امنیتی](../../SECURITY.md) استفاده کنید.

## Package signing and branch protection

GitHub's signed provenance covers the final release files, including the package checksums. It does not replace the native OpenWrt APK signature or an authenticated IPK package feed. The v5.9.19-r2 source includes native APK signing in the release build using the existing matching private key, kept outside the public repository. Do not treat the repository's public key as proof of the signature of a specific downloaded asset. Do not rotate or replace the trusted key without a documented migration. Repository branch protection must be configured by the repository administrator.
