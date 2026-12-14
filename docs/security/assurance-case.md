# Security assurance case

Status: preliminary, evidence-linked argument for review; no independent audit or assertion that all requirements are fully satisfied.

The top-level objective is to reduce preventable security failures in supported Zirgozar deployments. The argument relies on scoped controls and reproducible evidence, not badge scores alone. The [threat model](threat-model.md) defines assets, adversaries, trust boundaries and requirements SR1–SR7. The [architecture](architecture.md) identifies the implementation components.

| Requirement | Design argument and available evidence | Remaining uncertainty / review needed |
| --- | --- | --- |
| SR1 | OpenWrt authorization and RPC boundaries are used; automated code checks and [parser fuzzing](fuzzing.md) cover selected input paths. | Review every privileged RPC method, ACL, shell argument boundary and input format; test unauthorized access. |
| SR2 | Routing, DNS, IPv6 and service transition behavior are exercised by selected [regression tests](../../test/) and [release CI](../../.github/workflows/release.yml). | Independently test live packet captures on representative firmware, protocols and architectures including failure and firewall reload. |
| SR3 | [Cryptography documentation](cryptography.md) describes credential and key handling, and security reporting instructs reporters to redact secrets. | Verify file permissions, export/restore, logs, temporary files, secret separation and every credential replacement path. |
| SR4 | Documented Review/Strict policy and [crypto policy tests](../../test/test-crypto-policy.sh) enforce selected defaults and explicit exceptions. | Review peer negotiation, certificate handling and optional compatibility paths; no uniform PFS claim. |
| SR5 | [Release verification](verification.md) describes signing, provenance and integrity checks; [package feed](package-feed.md) describes native distribution. | Verify actual published assets, upstream download identity, build reproducibility and complete dependency inventory. |
| SR6 | Release CI includes upgrade and migration checks and runtime smoke tests. | Exercise interruptions, rollback and representative physical routers; a successful CI run is not proof of all runtime behavior. |
| SR7 | [Security policy](../../SECURITY.md), [contribution process](../../CONTRIBUTING.md) and automated checks provide reporting and regression mechanisms. | Verify operational response, actual coverage and remediation evidence; review external components. |

## Secure design principles and common weaknesses

- Least privilege and complete mediation: use OpenWrt ACLs and narrow administrative interfaces; elevated service privileges make a comprehensive authorization review necessary.
- Fail-safe behavior: validate input, verify signatures and reject unsupported or unsafe configurations according to policy; examine each failure path for unintended routing changes.
- Defense in depth: combine policy enforcement, packet filtering, package verification, static analysis, fuzzing and regression tests.
- Minimize sensitive data exposure: limit access to credentials, redact test and support data, and review temporary storage, backups and logs.
- Avoid common implementation defects: inspect command injection, traversal, unsafe parsing, race conditions, cross-site scripting, authorization mistakes and TLS validation. ShellCheck, CodeQL, Gitleaks and other checks in [security CI](../../.github/workflows/security.yml) provide partial evidence only.
- Keep security mechanisms understandable and reviewable; document exceptions rather than silently weakening protections.

## Review and maintenance

For each release or security-sensitive change, record the exact revision, test commands, results, configuration and limitations. Track gaps privately where disclosure could put users at risk, and publish remediation evidence after coordinated disclosure. Independent reviewers should be able to reproduce findings using synthetic credentials in an isolated OpenWrt lab.

A claim is not closed solely by a green CI job or by this document. Do not mark an OpenSSF criterion satisfied until its specific required behavior and evidence have been reviewed.

## خلاصه فارسی

این سند رابطه میان الزامات امنیتی، طراحی، آزمون‌ها و محدودیت‌های باقی‌مانده را مشخص می‌کند. عبور اسکن‌ها یا ثبت مستندات به معنی اثبات نبود آسیب‌پذیری نیست. بررسی مستقل، آزمون عملی و شواهد هر نسخه همچنان لازم‌اند.
