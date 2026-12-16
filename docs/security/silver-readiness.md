# OpenSSF Silver readiness: criterion-by-criterion evidence

For the current post-PR #111 assessment, see the [stage-two live audit](stage2-readiness.md).
The candidate descriptions below are retained as historical engineering context.

Assessment reference: [official Silver criteria](https://www.bestpractices.dev/en/criteria/1). This table is an engineering checklist for the integrated PR, not the official form or a new score. The source definitions distinguish MUST, SHOULD and SUGGESTED. Passing-level and Gold-level entries must not be mistaken for additional Silver criteria. A candidate means evidence exists or is proposed, not that the assessor has marked it Met. Review the current default branch and published artifacts before updating the assessment.

| Silver criterion | Evidence and remaining work |
| --- | --- |
| achieve_passing | Previously recorded Passing badge at 100%; verify live badge before submission. |
| contribution_requirements | CONTRIBUTING and development standards; candidate after adoption. |
| dco | Legal attestation requires real contributor authorization; no retroactive sign-off fabricated. |
| governance | GOVERNANCE.md; maintainer must adopt. |
| code_of_conduct | CODE_OF_CONDUCT.md; maintainer must adopt. |
| roles_responsibilities | GOVERNANCE.md identifies roles; verify actual assignments. |
| access_continuity | Outstanding: recovery arrangements with an authorized successor or equivalent documented legal/technical plan. |
| bus_factor | Outstanding: actual independent capability, not a document alone. |
| documentation_roadmap | ROADMAP.md; confirm one-year commitments. |
| documentation_architecture | architecture.md; review against implementation. |
| documentation_security | threat-model.md, cryptography.md, SECURITY.md; verify requirements and limits. |
| documentation_quick_start | README first-connection instructions; rehearse fresh install. |
| documentation_current | Verify current release behavior and track known documentation defects. |
| documentation_achievements | Verify front-page links and timing of actual awards. |
| accessibility_best_practices | Server status semantics and UI regression; actual keyboard, assistive technology and RTL assessment outstanding. |
| internationalization | English/Persian i18n dictionaries and tests; verify remaining strings and localization. |
| sites_password_security | Determine whether any project-operated site stores external-user passwords; do not assume N/A from application password handling. |
| maintenance_or_update | Upgrade and backup regression suites; verify supported upgrade paths and published instructions. |
| report_tracker | GitHub Issues; verify enabled public reporting. |
| vulnerability_report_credit | Review actual resolved reports from preceding 12 months; N/A only if none qualify. |
| vulnerability_response_process | SECURITY.md; verify documented procedure is current. |
| coding_standards | CONTRIBUTING and development guide; candidate after adoption. |
| coding_standards_enforced | ShellCheck, ESLint, Ruff and proposed gofmt gate; AWK style enforcement and retained findings need review. |
| build_standard_variables | Main Go helper and three supplemental Go builders have caller flag tests. The stage-one candidate applies a documented patch to Aether's pinned Linux transport builds to use the same caller-controlled Go flags while retaining vendoring. Actual ARM cross-build and native cross-compiler flag propagation still need verification. |
| build_preserve_debug | Proposed symbol regression for caller flags; verify actual packages when debug flags requested. |
| build_non_recursive | Review actual cross-dependencies and supplemental builders. |
| build_repeatable | Run #1032 passed the full 30-architecture matrix including same-host signed APK/IPK repeatability, using authenticated public inputs and disposable test keys. Independent cross-host reproduction and immutable supplemental inputs remain open. |
| installation_common | apk and opkg installation/uninstallation; package migration evidence. |
| installation_standard_variables | SDK install staging and package-manager roots; verify conventions. |
| installation_development_quick | One-command Ubuntu smoke setup and a clean-container CI rehearsal added; confirm successful run and elapsed time. Complete integration environment (SDK, cores and privileged networking tests) still needs a clean rehearsal. |
| external_dependencies | SBOM generation and actual package smoke; published release inventory and optional downloaded core transitive dependencies still need review. |
| dependency_monitoring | Dependabot, Trivy and existing security scans; audit coverage of runtime/downloaded/vendored components and vulnerability dispositions. |
| updateable_reused_components | Core updater and build inputs; review vendored component update paths. |
| interfaces_current | Review obsolete API inventory; preserve necessary interoperability with justification. |
| automated_integration_testing | Existing CI scope and exact-tree reuse gate; verify current runs. |
| regression_tests_added50 | [Initial regression evidence audit](regression-evidence.md) identifies concrete tests in reviewed merged fixes, including an installer regression candidate. Complete the six-month history and bug-level denominator before asserting Met. |
| test_statement_coverage80 | Run #1035 measured Go statements at 84.5%, Python build-tool statements at 767/1133 (67.7%), combined Python statement/branch coverage at 65%, AWK function entry 129/141 (91.49%), and 18 of 28 LuCI modules with attributable full-source evaluations. The stage-one WSL candidate `a07aa8dc` measured LuCI 9162/9917 statements (92.38%) and 6081/7540 branches (80.64%), with all 33 modules evaluated. The candidate adds minimum LuCI thresholds and a combined coverage invocation. Subsequent WSL runs at `352ff79` (Python 1128/1245 statements, 90.60%; 495/592 branches, 83.61%) and `a4c0d7e` (Go 90.7% statements, race tests passed) meet the measured-language targets. Go and Python gates are added to the combined runner. Integrated CI confirmation remains pending. Whole-project statement coverage is not established. |
| test_policy_mandated | CONTRIBUTING requires tests for major functionality. |
| tests_documented_added | CONTRIBUTING change instructions require accompanying tests. |
| warnings_strict | Run #1035 reported zero new warnings: 239 retained POSIX/Bash ShellCheck, 23 BusyBox-target findings, and 159 reviewed JavaScript/Python findings, down from 197. Remaining findings are not automatically certified safe. |
| implement_secure_design | Threat model, assurance case and actual controls; verify all relevant boundaries. |
| crypto_weaknesses | Silver concerns default behavior. Review defaults to the fixed-size WireGuard allowlist and explicit approval for other tunnel mechanisms. New local-file IKEv2 profiles exclude SHA-1 proposals and require CHILD_SA DH; native WireGuard rejects noncanonical and zero keys. Audit remaining network defaults, EAP-MSCHAPv2 and the provider-controlled Amnezia envelope; existing inline interoperability is preserved. |
| crypto_algorithm_agility | Multiple protocols and upstream algorithms are available; review actual ability to switch algorithms safely. |
| crypto_credential_agility | Run #1032 passed tests for separate WireGuard server key, IKEv2 EAP and identity-bound PSK modes. The fixed-only WireGuard client reference passed the integrated CI suite in run #1035; live tunnel interoperability still needs verification. Automatic and chained WireGuard profiles, Amnezia provider documents and other outbound credentials still need safe separation and recovery; no project-wide Met claim. |
| crypto_used_network | Review default network transports and explicitly enabled legacy routes. |
| crypto_tls12 | Review actual TLS support and upstream engines, not transport names alone. |
| crypto_certificate_verification | Audit all default TLS verification paths including third-party engines and redirects. |
| crypto_verification_private | Verify authentication headers are sent only after certificate verification, including fallback paths. |
| signed_releases | Published native APK signing and signed provenance verification; confirm private key custody and all intended artifacts. |
| version_tags_signed | Suggested; inspect actual signature status of important tags. |
| input_validation | Parser and credential-reference regression tests; review remaining untrusted input paths. |
| hardening | Private storage, fail-closed checks, runtime mitigations; review applicable hardening options. |
| assurance_case | assurance-case.md, threat-model.md and architecture.md; review actual evidence. |
| static_analysis_common_vulnerabilities | CodeQL, ShellCheck, go vet and language checks; verify current reports. |
| dynamic_analysis_unsafe | Determine applicability to project-produced memory-unsafe code versus third-party binaries; document rather than assume N/A. |

## Validation and decisions

PR #86 integrates the tested PRs #81–#85. Integrated run #1025 and subsequent run #1028 passed; the latter had 41 successful jobs, one skipped release job and no failures. Run #1032 completed with 41 successful jobs, one skipped release job, and no failures. It includes the signed SDK manifest check, local PSK mode, full package matrix, expanded coverage and warning reduction. See the [run evidence](https://github.com/dreamboxone/zirgozar/actions/runs/49270787783). Run #1033 also passed all 30 package builds and all required jobs (41 successful, one skipped release). Run #1035 passed 41 jobs, including all 30 package builds, with one skipped release job and no failures. The tests-only candidate requires its own CI; reuse of prior package evidence depends on the exact-tree scope gate. This table is a working checklist, not proof of the official assessment; no official status has been edited. Maintain one review path and retain branch protection. The public assessment must not be updated solely because candidate documentation exists. Do not claim a criterion without evidence at the reviewed revision, deployed settings or actual project process. No new release or version bump is implied.

See [credential review](credential-storage-review.md), [repeatable builds](repeatable-builds.md), [testing coverage](../testing-coverage.md), and [development guide](../development.md).
