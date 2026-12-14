# Security and release verification / امنیت و اعتبارسنجی

## Evidence

- [Build and tests](https://github.com/dreamboxone/zirgozar/actions/workflows/release.yml): regression tests and package checks, including firewall, DNS, IPv6 transport and configuration behavior.
- [Security checks](https://github.com/dreamboxone/zirgozar/actions/workflows/security.yml): ShellCheck errors, a no-new-warning gate and warning inventory, Go vet, JavaScript/Python syntax checks, Gitleaks secret detection, and Trivy critical known vulnerabilities for recognized dependencies. The release workflow calls these checks before building.
- [CodeQL](https://github.com/dreamboxone/zirgozar/actions/workflows/codeql.yml): separate static analysis of supported languages; success means the analysis ran, not that alerts are absent. Review the [Security tab](https://github.com/dreamboxone/zirgozar/security).
- [Parser fuzzing](../../.github/workflows/fuzz.yml) runs subscription mutation tests and exercises the Amnezia link decoder with Go fuzzing and ClusterFuzzLite.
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
gh attestation verify SHA256SUMS --repo dreamboxone/zirgozar
gh attestation verify ./PACKAGE --repo dreamboxone/zirgozar
```

Replace PACKAGE with the actual downloaded filename. To verify using the attached SLSA build provenance, download `release-provenance.intoto.jsonl` from the same release and run the following command. Replace TAG with the exact release tag, including the leading `v`.

```sh
gh attestation verify ./PACKAGE --repo dreamboxone/zirgozar \
  --signer-workflow dreamboxone/zirgozar/.github/workflows/release.yml \
  --source-ref refs/tags/TAG --bundle release-provenance.intoto.jsonl
```

New releases also include the original `release-provenance.sigstore.json` bundle for existing verification commands. For older releases with only that file, add `--bundle release-provenance.sigstore.json` to the first verification commands. The release workflow verifies the package files, supplemental archives, SBOM, APK public key and SHA256SUMS against the signed provenance before publishing. Verify the trusted APK public key and the package-manager signature separately.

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

### OpenWrt-specific analysis (third cleanup)

The passing PR #42 report contains 252 findings: 180 SC3043 (POSIX `local` portability), 58 SC2034 (apparently unused variables), four SC2120 (optional arguments and cross-file calls), three SC3013 (older POSIX `-nt` portability), three SC2154, two SC2155, one SC1090 and one SC2209. [CI evidence](https://github.com/dreamboxone/zirgozar/actions/runs/48769028501). The original POSIX/Bash scan remains a hard gate with its existing scope and historical comparison. No diagnostic codes are excluded by this change.

A separate OpenWrt-specific scan uses upstream ShellCheck v0.11.0, downloaded from the fixed release and verified against its published SHA-256 digest. The runner's packaged ShellCheck 0.9.0 does not support the BusyBox dialect. The additional profile checks shipped shell scripts in `package/zirgozar/files/`, including the six `#!/bin/sh /etc/rc.common` init scripts not selected by the original shebang matcher. Each is also parsed by `busybox ash -n` without executing the router script. CI checks the availability of `local` and `-nt` on its BusyBox installation. Existing warnings in either profile remain visible, new warnings and all errors fail independently. The second artifact, `zirgozar-busybox-warnings`, records its tool version, scope and diagnostics. Counts from different tool versions and scopes must not be subtracted to claim fixes.

Examples of cross-file or fixture variables that require context before deleting them: `ZGZ_CANDIDATES` in the shared helper is consumed by node-management scripts; package metadata variables in `build/packages.inc.sh` are consumed by package-building callers; test harnesses deliberately populate variables before loading real script fragments. These examples do not constitute a complete review of all 58 SC2034 findings. Review the additional target report before classifying remaining findings. SC2155 diagnostics in core updating and the test harness diagnostics remain under review. The BusyBox syntax checks do not replace execution on actual OpenWrt devices, and do not establish full JavaScript, Python, AWK or ucode warning coverage.

در کنار گزارش قبلی POSIX، گزارش جداگانه مخصوص BusyBox و بررسی نحو با خود ash اضافه شده است. اسکریپت‌های init نیز در گزارش جدید بررسی می‌شوند. تفاوت تعداد هشدارهای دو گزارش به معنای رفع واقعی همه آن موارد نیست. هیچ کد هشدار به صورت کلی غیرفعال نشده است.

### Review of the first BusyBox inventory

[PR #43 CI](https://github.com/dreamboxone/zirgozar/actions/runs/48771510842) checked 42 shipped scripts in the BusyBox profile and reported 26 retained warnings, with zero new findings. The separate portability profile still reported 252 findings across 100 scripts. These are different scopes and tool versions.

The 26 BusyBox findings were reviewed against the shipped sources and their consumers:

| Diagnostic | Count | Review |
| --- | ---: | --- |
| SC2034 in `zgz-common.sh` | 6 | `ZGZ_CANDIDATES`, `ZGZ_RANKED`, `ZGZ_NODE_CACHE` are consumed by `zgz-nodes`; `ZGZ_PROGRESS` is written by `zgz-probe`; `ZGZ_POISON_V4` and `ZGZ_WARP_V4` are consumed by `zgz-rules`. They are intentionally retained. |
| SC2034 in `luci.zirgozar` | 1 | `method_nodeconfig` locally clears `ZGZ_OUT_MARK`; the sourced `decorate` helper reads this dynamically scoped value to avoid including the router's mark in a standalone exported configuration. |
| SC2034 in `zgz-cores` | 1 | `ZGZ_ROOM_QUIET` is read by the shared download-space check so a per-core error does not overwrite the home-page status. |
| SC2034 in six init scripts | 14 | `START`, `STOP` and `USE_PROCD` are consumed by OpenWrt's [rc.common framework](https://github.com/openwrt/openwrt/blob/master/package/base-files/files/etc/rc.common), not by the standalone init files. |
| SC1090 in `zgz-mkconfig` | 1 | The production path is `/lib/functions.sh`; trusted local tests substitute a fixture via `ZGZ_FUNCTIONS`. The external source is not part of this repository, and the substitution remains necessary for regression tests. No warning suppression is added. |
| SC2120 in `zgz-nodes` | 1 | All `cmd_build` calls take no arguments; remove the unused forwarding of positional parameters. |
| SC2155 in `zgz-cores` | 2 | Separate package-manager discovery and reading the optional previous result from declarations. Use a subshell for the version-check function, which communicates through files and its exit status, to isolate scratch variables. A missing old result remains a normal condition; unexpected discovery failure returns failure before refresh. |

The 23 cross-file/framework or dynamic-source findings are left visible in the report. The three remaining findings are addressed by this change; the exact resulting counts and regression behavior must be confirmed by CI. This review is not an independent security audit or a claim that the whole codebase is free of warnings. No diagnostic rule, source suppression or comparison baseline is changed. The portability inventory and the warning policy for other languages still need separate review.

### JavaScript, Python, AWK and ucode checks

The passing [PR #44 CI](https://github.com/dreamboxone/zirgozar/actions/runs/48773636509) reported 242 retained portability warnings and 23 retained BusyBox warnings, with zero new findings in either profile. The 23 target findings were documented in the review above. No ShellCheck scope or baseline is changed by the following additional language checks.

- ESLint 9.39.5 checks tracked JavaScript and CommonJS files using explicit LuCI/browser and Node test globals, with rules for undefined and unused variables, duplicate keys, unreachable statements and several other correctness issues. LuCI top-level returns are valid because the loader wraps modules in a function. Inline lint overrides are not used in this scan.
- Ruff 0.15.7 checks tracked Python files using the F, E9 and B rule families. Its Linux x86-64 wheel is pinned by SHA-256. Inline noqa suppressions are ignored in this scan.
- Both reports compare the same selected rules and tools on the trusted base and current sources. New findings fail CI; syntax/tool failures fail independently. Existing diagnostics are listed with locations and require review, not blanket deletion. The selected rules are a scoped correctness policy rather than every available style or security rule.
- ESLint's direct version is fixed and install scripts are disabled. The resolved npm dependency lock is recorded with each report; transitive versions are not yet fixed by a checked-in lock. These tools run in the read-only CI environment, not on routers.
- GNU awk runs the actual parser with lint enabled against fixed synthetic inputs. The diagnostic log is retained, and a nonzero parser exit fails CI. Runtime lint findings are input-dependent; this initial inventory does not yet gate each new AWK warning.
- The already pinned ucode compiler used by the release tests compiles tracked standalone ucode scripts without executing them, preserving strict-mode shebangs. Embedded ucode fragments, scripts generated at runtime, and target-only APIs remain subject to existing behavioral tests and further review. No comprehensive ucode linter is claimed.

Artifacts `zirgozar-language-warnings` and `zirgozar-native-language-warnings` contain the scoped inventories and tool versions. The first successful execution must establish actual counts. No OpenSSF status is changed by adding the checks alone.

تحلیل ESLint و Ruff در کنار بررسی قبلی اضافه شده است؛ هشدارهای جدید این دو ابزار مانع تایید آزمون می‌شوند و موارد قبلی در گزارش باقی می‌مانند. کد مستقل ucode بدون اجرا کامپایل می‌شود و هشدارهای AWK روی ورودی آزمون ثبت می‌شوند. این ابزارها فقط در CI نصب می‌شوند، نه روی روتر.

The first JavaScript/Python lint run reported 34 parser errors caused by the initial ESLint configuration: `globalReturn` must be nested under `parserOptions.ecmaFeatures` for script source type. LuCI sources now use that documented option because LuCI wraps them in a function; CommonJS test files use `sourceType: commonjs`. Ordinary scripts do not gain that exception. CI runs real ESLint/Ruff fixtures to confirm that valid LuCI and CommonJS returns pass while genuine syntax errors, unknown names and accidental Node-only globals in LuCI still fail the appropriate checks. See [ESLint language options](https://eslint.org/docs/latest/use/configure/language-options). The 34 parser diagnostics were configuration failures, not demonstrated runtime bugs. The actual warning inventory must be measured again with the corrected parser settings.

### First JavaScript and Python inventory review

The successful [PR #45 run](https://github.com/dreamboxone/zirgozar/actions/runs/48778521735) checked 98 files and reported 502 retained diagnostics and no new findings. All seven standalone ucode files compiled successfully. The follow-up master Scorecard run also succeeded. The warning inventory consists of 269 no-undef, 212 no-unused-vars, six no-dupe-keys, three no-redeclare, nine B023, and one each B905, B007 and B904. These counts are not counts of confirmed vulnerabilities.

Of the 269 undefined-name findings, 257 refer to aliases declared by LuCI's module loader (pui, clientUI, checksites, frame, zh and ru). The earlier ESLint environment did not model those per-file imports. The [LuCI loader](https://github.com/openwrt/luci/blob/master/modules/luci-base/htdocs/luci-static/resources/luci.js) recognizes leading require directives and passes their aliases as function parameters. The CI configuration now derives the names individually from the leading strict/require directives of each snapshot file, including the default alias, rather than adding arbitrary aliases globally. The old broad LuCI module allowlist is no longer applied to shipped sources; the explicit L, E, _, N_ and browser globals remain. The test harness keeps its separate existing environment. Synthetic fixtures verify that an alias does not leak to another file and a commented-out directive does not declare it. Standard host API names getComputedStyle, DecompressionStream, structuredClone and Temporal are recognized for the appropriate browser/Node profiles; declaring a host global for lint does not guarantee its availability on older browsers. The TOML library's optional Temporal path remains unchanged.

Six duplicate translation keys are resolved by retaining their last, previously effective values. Python test fixes bind loop values to the IPv6 worker and parser helper, require equal-length zip inputs, remove an unused loop variable and explicitly chain the startup failure diagnostic. These changes do not disable lint rules or alter the historical comparison baseline. The new warning totals must be measured again, and the remaining unused-variable and redeclaration findings require review. The dependency-internal Node DEP0169 warning is separate from the resolved Node 20 runner warning; do not suppress it to claim a clean run.

### Follow-up JavaScript warning review

The successful [master run after PR #46](https://github.com/dreamboxone/zirgozar/actions/runs/48784234348) produced an inventory of 215 retained JavaScript findings: 212 no-unused-vars and three no-redeclare. There were no remaining Ruff findings in that scoped inventory, no undefined-name diagnostics and no duplicate-key diagnostics. The accompanying master CodeQL, parser fuzzing, coverage and Scorecard workflows also succeeded.

This change separates the three redeclared bindings (the Shadowsocks plugin delimiter, the shunt-group map and the BPF repair result) without altering their values or exported properties. Remove unused private UI declarations: an unused toolbar argument and its caller-side alias, an unused self binding, an uncalled status tile helper, and an unused JavaScript RPC declaration. The underlying firewall RPC method and UI block/unblock behavior are unchanged. The translation test now iterates over dictionary keys directly, and the Amnezia test checks that the actual textarea belongs to the displayed modal and that reopening creates a fresh input.

The original inventory contains 63 explicitly unused catch bindings. These and positional parameters required by LuCI callback signatures or test mocks are not bulk-deleted: catch bindings preserve the existing JavaScript syntax compatibility, and callback positions must not shift. No lint rules, inline suppressions or comparison baselines are changed. This is a focused cleanup, not a review of every remaining unused parameter. CI must confirm the new counts and existing behavioral checks. The upstream Gitleaks dependency warning DEP0169 remains a separate issue.


### Final JavaScript warning disposition and strict-warning evidence

The passing [PR #47 CI](https://github.com/dreamboxone/zirgozar/actions/runs/48787117381) reported 206 retained JavaScript findings and zero new findings; every finding was `no-unused-vars`. The current inventory was reviewed by file, line, column and binding. There were no remaining redeclaration, undefined-name, duplicate-key or Ruff diagnostics in this scoped run.

| Disposition | Count | Rationale |
| --- | ---: | --- |
| Remove genuinely redundant parameters | 9 | Five unused trailing parameters in shipped UI handlers and four in test callbacks are removed; the argument positions of values still used are unchanged. |
| Retain positional production callback parameters | 78 | LuCI validation/render/write/change methods and standard JavaScript regex/array callbacks require the earlier argument position to access the later value, index or capture. |
| Retain explicit unused catch bindings | 63 | Preserve browser syntax compatibility rather than require ES2019 optional catch binding throughout the UI; existing fallbacks are unchanged. |
| Retain positional test-mock parameters | 56 | Test doubles preserve the real API's positional argument contract. |
| Total reviewed | 206 | All findings have a disposition. |

The individual retained entries and category explanations are in [build/reviewed-js-warnings.json](../../build/reviewed-js-warnings.json), referenced to immutable commit `934c798169f5a2db3ab25535858df34311fb4b12`. CI resolves each listed location against that source, and compares current findings using path, rule, exact source line and diagnostic message with multiplicity. A duplicate occurrence, changed fingerprint or unmatched diagnostic fails the new review gate; fatal syntax failures also fail. The earlier independent trusted-base warning gate remains in force. No ESLint rule, inline warning, or global exception is disabled. Retained findings remain visible in the report; the target is zero unreviewed findings, not a misleading zero raw warnings. Do not automatically regenerate the inventory from CI output. Review the affected source and API contract before approving a new entry.

The Node 24 Gitleaks Action wrapper still emitted DEP0169 from its dependency stack. The workflow now invokes the native Gitleaks 8.30.1 executable from the official release, pins the x86-64 archive SHA-256, verifies it before extraction, and checks both a clean and synthetic positive fixture before scanning. It scans the checked-out PR merge/push range and all available history on scheduled/manual runs or an unavailable/non-ancestor base. Findings still fail CI, existing fingerprint-specific ignore entries are retained, and output is fully redacted. The scanner no longer needs the Node wrapper or a GitHub token. The pin must be reviewed when upgrading Gitleaks, since Dependabot tracks Actions but not this direct release URL. The [PR #48 security job](https://github.com/dreamboxone/zirgozar/actions/runs/48791888798/job/150006836395) verified the archive checksum and native version. The clean fixture and the PR history scan found zero leaks. The synthetic fixture produced one redacted finding and the expected nonzero exit code. The job log contains no DEP0169 diagnostic.

OpenSSF Passing criterion [warnings_strict](https://www.bestpractices.dev/en/criteria/0) recommends maximum practical strictness, rather than demanding every available warning irrespective of the target language. Evidence: independent POSIX and BusyBox ShellCheck warning gates; reviewed 23 target BusyBox findings; Go vet; ESLint and Ruff selected correctness rules with both new-warning and exact review gates; native AWK lint inventory and ucode compilation; CodeQL and independent regression/fuzz/coverage workflows. The POSIX inventory of 242 includes portability diagnostics and shared-variable/test findings; it is not a count of confirmed defects. GNU awk diagnostics are fixture-dependent, and standalone ucode compilation is not a full linter. The original warning reports remain available and no warning family is hidden to improve the score. The reviewed JavaScript dispositions do not establish full runtime security or branch coverage. The PR #48 security job checked 98 JavaScript and Python files and reported 197 reviewed JavaScript warnings, zero unreviewed JavaScript warnings, and zero new findings. This supports a Met answer for `warnings_strict` under the practical-strictness standard.

تمام ۲۰۶ هشدار جاوااسکریپت تعیین تکلیف شده‌اند: حذف ۹ پارامتر غیرضروری و ثبت دلیل حفظ ۱۹۷ مورد به تفکیک محل دقیق. گزارش اصلی حفظ می‌شود و هر هشدار بررسی‌نشده آزمون را رد می‌کند. ابزار Gitleaks مستقیما به صورت باینری اجرا می‌شود و وابستگی به Node ندارد. در آزمون درخواست ادغام ۴۸، تعداد هشدارهای بررسی‌نشده صفر بود و آزمون‌های کنترل Gitleaks موفق شدند.

## Warning debt reduction

The integrated Silver work removes unused test-double arguments by preserving the API positions through explicit rest arguments or by modeling the actual argument in the test. The original 197-warning review inventory remains immutable evidence from the reviewed revision; the gate compares the current diagnostics against that exact inventory and the trusted base. Fewer findings should be reported after the fixes, without deleting the original review or adding exclusions. Application catch bindings retained for older browser compatibility and the remaining BusyBox/POSIX inventory are still subject to the existing policy. Verify the resulting counts in CI rather than treating the edited-file count as proof.

## CI tiers and architecture coverage

The existing release workflow selects its scope from the complete Git diff. Documentation-only changes run documentation validation and the independent source-security and CodeQL jobs, without package builds. The explicit checks-only allowlist covers independent test and coverage files, not installer, packaging or architecture fixtures; those changes still run the runtime regression, coverage, fuzzing and source-security checks but need no package builds. UI and portable runtime changes on pull requests build and verify both APK and IPK on five representative architectures: x86_64, aarch64_generic, arm_cortex-a7_neon-vfpv4, mipsel_24kc and mips_24kc. Runtime changes on master, package/build/Go or dependency changes, architecture changes, unknown paths, manual dispatches and release tags select all 30 architectures. An architecture-specific mode change, symlink or ambiguous diff also selects the full suite. UI-only master pushes retain the representative scope.

For an update to a PR already validated by a successful full-matrix run, a subsequent checks-only or documentation-only delta can avoid rebuilding the unchanged package inputs. This requires the previous source to be an ancestor, the same base and PR number, an exactly reconstructed previous merge tree and its successful validation marker, and all prior full-matrix and required check jobs. If any evidence is unavailable, the ordinary cumulative-diff scope applies. The current checks still run, and a checks-only PR result cannot substitute for full validation of a runtime or packaging change on master. The exact-tree post-merge reuse gate is unchanged in strength. Release tags always require every architecture artifact and full package validation, including signing and repeatability checks. The build jobs now also wait for applicable coverage and CodeQL results, avoiding expensive matrix jobs after failed checks. No independent workflow, new warning exclusion, signing bypass, or relaxation of branch protection is introduced. CI must verify the new classifier and workflow before adoption.
