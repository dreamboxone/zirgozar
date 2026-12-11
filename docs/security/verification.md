# Security and release verification / امنیت و اعتبارسنجی

## Evidence

- [Build and tests](https://github.com/dreamboxone/zirgozar/actions/workflows/release.yml): regression tests and package checks, including firewall, DNS, IPv6 transport and configuration behavior.
- [Security checks](https://github.com/dreamboxone/zirgozar/actions/workflows/security.yml): ShellCheck errors, a no-new-warning gate and warning inventory, Go vet, JavaScript/Python syntax checks, Gitleaks secret detection, and Trivy critical known vulnerabilities for recognized dependencies. The release workflow calls these checks before building.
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

## Warning policy

All tracked POSIX shell and Bash scripts identified by their shebang or .sh extension are checked at error severity, as before. In addition, the same source scope is scanned at warning severity using ShellCheck's JSON diagnostics. Errors are never grandfathered. A new warning (including additional occurrences of an existing warning) fails CI. The comparison uses the trusted pull request base or the previous pushed revision; manual and scheduled runs use the recorded initial baseline. Findings are matched by file, diagnostic code, message and the reported source line, not by line number alone. An existing warning that moves without changing its line can therefore be recognized; edits to that line require renewed review. The inventory includes both retained and new findings, with locations, in the `zirgozar-shell-warnings` artifact.

This is a ratchet for existing warning debt, not a blanket suppression or a claim that existing warnings are safe. Do not add general ShellCheck exclusions to get a green build. Inspect each finding and fix it or document a narrow, justified exception in the source. Go vet is a separate hard gate; JavaScript and Python syntax checks complement CodeQL and regression tests, but are not comprehensive linters. The project still needs to review the initial inventory and stricter practical lint options for AWK, ucode, JavaScript and Python before claiming the OpenSSF `warnings_strict` criterion is met.

### راهنمای فارسی

خطاهای ShellCheck همچنان مانع عبور آزمون می‌شوند. هشدارهای جدید نیز نسبت به شاخه مبنا مانع تایید خواهند شد و هشدارهای قدیمی با شماره خط و کد در گزارش قابل دانلود ثبت می‌شوند. این روش برای جلوگیری از افزایش هشدارها است؛ هشدارهای قبلی باید بررسی و اصلاح شوند. آزمون Go vet و بررسی نحو JavaScript و Python نیز اضافه شده‌اند. این بررسی‌ها جایگزین آزمون عملی یا تحلیل کامل امنیت نیستند.

### Initial warning inventory

The first successful warning-level CI run on PR #40 checked 100 shell scripts and reported 295 retained findings, with no new findings. Of these, 182 were SC3043 (the `local` extension to POSIX sh, supported by the target OpenWrt BusyBox ash), 65 were SC2034 (apparently unused variables, including variables consumed by sourced helpers and test fixtures), and 48 were other diagnostics. See [the recorded workflow run](https://github.com/dreamboxone/zirgozar/actions/runs/48760250635). These are diagnostic counts, not counts of confirmed defects. The cleanup prioritizes actual argument-boundary bugs, DNS parsing and validation of RPC fields, then reviews portability and sourced-variable findings in context. No global exclusion of these diagnostic codes is introduced. CI must report the new retained count before any reduction is claimed.

### Warning cleanup follow-up

PR #41's passing CI reported 262 findings (181 SC3043, 63 SC2034, 18 other diagnostics) and zero new findings, down from 295. See [CI evidence](https://github.com/dreamboxone/zirgozar/actions/runs/48766579698). The second cleanup focuses on literal direct-DNS tuple handling in the generated Xray configuration and node measurement, scoped node DNS variables, and genuinely redundant assignments. It does not remove shared variables consumed by sourced helpers, test stubs or generated code merely because standalone ShellCheck cannot see their consumers. OpenWrt ash supports `local` and `-nt`; their POSIX portability warnings do not by themselves establish runtime defects. No broad warning-code exclusion or change to the warning baseline is included. The new warning count must be confirmed by CI.
