# OpenSSF Silver readiness

This checklist tracks remaining evidence against the [official Silver criteria](https://www.bestpractices.dev/en/criteria/1). It does not replace the assessment form or assert a badge score. Review each criterion against the current default branch and actual operational evidence.

| Criterion IDs | Evidence / next action |
| --- | --- |
| governance, roles_responsibilities, code_of_conduct | Review and adopt [governance](../../GOVERNANCE.md) and [code of conduct](../../CODE_OF_CONDUCT.md). |
| documentation_roadmap | Adopt and maintain the [roadmap](../../ROADMAP.md). |
| access_continuity, bus_factor | Designate a consenting successor and rehearse recovery and release within one week; not established by documentation alone. |
| documentation_architecture, documentation_security, assurance_case | Review the threat model, architecture and assurance case in this integration and verify their implementation claims. |
| external_dependencies, dependency_monitoring, updateable_reused_components | Review release SBOM output after publication; inventory runtime downloads and vendored components, monitor known vulnerabilities and record dispositions. |
| test_statement_coverage80 | [Existing coverage evidence](../testing-coverage.md) uses different metrics. Go statement coverage reached 83.5% in PR #83 before integration; neither AWK function entry nor JavaScript function metrics establish statement coverage. Obtain current scoped reports and expand real tests without manipulating denominators. |
| regression_tests_added50 | Audit bug fixes in the previous six months against regression tests and record the numerator and denominator. |
| build_repeatable | The scoped x86_64/ARM helper, IPK and signed APK comparisons passed in PR #83. Repeat on the integrated revision and evaluate remaining release inputs and architectures. Do not claim reproducibility from source checksums alone. |
| build_standard_variables, build_preserve_debug, installation_standard_variables, build_non_recursive | Review actual builders and package installation semantics; test applicable variables, dependency ordering and debug flags. |
| installation_development_quick, coding_standards, coding_standards_enforced, warnings_strict | Verify onboarding commands and language-specific style enforcement; review retained warning inventory and document practical limitations. |
| crypto_credential_agility | Account/cache/backup permissions are hardened; main UCI and imported links still contain credentials. Separate secret storage and demonstrate rotation without recompilation before claiming compliance. |
| crypto_weaknesses, crypto_used_network, crypto_certificate_verification, crypto_verification_private, crypto_tls12, crypto_algorithm_agility | Review actual default and optional policies against [cryptography documentation](cryptography.md), transport negotiation and regression evidence. Do not assume compatibility consent resolves every criterion. |
| input_validation, implement_secure_design, hardening, static_analysis_common_vulnerabilities, dynamic_analysis_unsafe | Review actual source and runtime behavior; automated security checks and assurance documents support but do not by themselves establish full compliance. |
| signed_releases, version_tags_signed | Verify published artifact signatures and provenance, private key custody and tag signature status independently. |
| dco | Assess whether the project should adopt a legal contribution attestation; do not add sign-offs to historical commits without contributor authorization. |
| vulnerability_report_credit, vulnerability_response_process | Review resolved reports from the past year, credit reporters unless anonymity was requested, and verify response records against the security policy. |
| accessibility_best_practices, internationalization | Review accessible interaction, language switching and right-to-left rendering with actual tests. |
| remaining documentation, reporting and integration criteria | Verify current README, issue tracker, installation and upgrade guides, achievement links, automated test policy and project-site authentication applicability. |

No score or status should be changed solely because this checklist exists. Record the evidence URL, exact revision and test outcome for each criterion; mark unmet or unknown where evidence is incomplete.

## Integrated validation

This change integrates the separately tested work from PRs #81–#85 without changing the release number. Individual CI successes are not proof that the combined revision passes. Validate the integrated revision through the existing release workflow; verify all package, security, migration, coverage and SBOM steps before merging. Existing review requirements remain in force. The official Silver assessment remains separate; access continuity and legal attestations require genuine maintainer decisions, and the credential-separation, cryptographic-default and project-wide coverage requirements cannot be claimed solely from this integration.
