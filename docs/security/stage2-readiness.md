# OpenSSF Silver and Gold: stage-two audit

Audit date: 2026-12-16. Source baseline: merged master
`5916429477de7e42af98930e61a577503ff00467` ([PR #111](https://github.com/dreamboxone/zirgozar/pull/111)).
The live [project 17989 JSON](https://www.bestpractices.dev/en/projects/17989.json)
was retrieved and compared with the current
[Passing](https://www.bestpractices.dev/en/criteria/0?details=true),
[Silver](https://www.bestpractices.dev/en/criteria/1?details=true) and
[Gold](https://www.bestpractices.dev/en/criteria/2?details=true) definitions.
The table below covers every non-Met/non-N/A Best Practices status returned by
that snapshot. `?` means unknown in the live assessment. Homepage/report URL
fields are included as metadata. No official assessment answers were changed.
An evidence candidate is not an attestation of compliance.

## Verified merged evidence

[Run 49760858609](https://github.com/dreamboxone/zirgozar/actions/runs/49760858609)
completed successfully for PR #111 head `84d08ce9c1dc86962d8e5c43b16ad1728267fbd6`.
GitHub records approvals by `0iprogrammer` and `routekernel` on that head.
Those are review records, not proof of unrelated employers or independent
release capability. The resulting source is now merged into the baseline.

The [coverage job](https://github.com/dreamboxone/zirgozar/actions/runs/49760858609/job/153295292186)
measured Go 606/668 statements (90.72%), Python build-tool statements 1132/1245
(90.92%) and branches 499/592 (84.29%), and LuCI statements 9162/9917 (92.38%)
and branches 6081/7540 (80.64%). The same job passed caller-controlled Go debug
symbol checks and supplemental linker/version/debug regression checks. These
are measured scopes, not a whole-project percentage or Go branch coverage.

The [source-security job](https://github.com/dreamboxone/zirgozar/actions/runs/49760858609/job/153295128719)
inventoried 289 tracked source candidates, with zero missing SPDX or copyright
headers, and reported zero new/unreviewed language findings (154 retained,
reviewed findings). Existing upstream notices are preserved. Header presence
does not prove correct ownership, comprehensive file classification, bundled
asset provenance or license compatibility. Configuration and patch inventories
remain separately reviewable under [source notice instructions](../development.md#source-notices).

## Remaining Best Practices criteria

| Criterion | Live status | Audit finding and next required evidence |
| --- | --- | --- |
| homepage_url | ? | Repository homepage is `https://github.com/dreamboxone/zirgozar`; owner can confirm this metadata. |
| report_url | ? | Public bug reports use `https://github.com/dreamboxone/zirgozar/issues`; private security reports follow SECURITY.md. |
| test_most | Unmet | PR #111 substantially improves measured Go/Python/LuCI coverage. Shell/ucode branches and all input fields/functionality are not comprehensively mapped. Keep Unmet until a feature/branch/input inventory supports the actual criterion. |
| crypto_pfs | Unmet | Modern WireGuard and ECDHE HTTPS provide PFS. Optional provider envelopes, inline IKEv2 proposals and static-key/legacy profiles retain limits; see the crypto review below. |
| crypto_weaknesses | Candidate, pending CI | Review is the shipped default; provider envelope requires explicit Compatibility and the importer flag. Denial precedes provider-key processing and account generation. [Default-mechanism audit](crypto-defaults.md) maps controls and limitations. Optional legacy cryptography is unchanged. |
| crypto_used_network | Unmet (recorded assessment) | [Network transport remediation](network-transport-audit.md) documents authenticated DNS defaults, Direct DoT, bootstrap, no downgrade, domestic resolver isolation, explicit HTTP compatibility, management boundaries and preserved settings. Local socket and QEMU checks are evidence candidates; warm reboot, real provider interruption, native WAN IPv6 and physical ARM verification remain deployment gates. No badge answer is changed by this draft. |
| crypto_certificate_verification | Met in candidate audit | Project-managed curl calls ignore startup files and retain CA/hostname verification; Go Amnezia keeps standard chain/hostname checks; packaged SSTP enforces TLS 1.2+, peer and hostname verification, including when --cert-warn is passed. Third-party engine defaults retain verification; imported-profile bypasses are explicit per-profile choices, and Aether bypass is policy-gated. Negative live tests cover curl and Amnezia; isolated QEMU SSTP tests cover trusted, untrusted, wrong-host, expired and TLS-version cases. Evidence: [cryptography review](cryptography.md#tls-certificate-verification), [SSTP QEMU results](sstp-tls-validation.md), test/test-crypto-hardening.py, tools/amnezia/main_test.go, test/test-config.sh, and test/test-aether.sh. |
| crypto_verification_private | Development branch | [Private HTTP headers and TLS](cryptography.md#private-http-headers-and-tls) documents verification before transmission, redirect and mirror restrictions, and live plain, direct and SOCKS5 route tests. |
| hardened_site | ? | Live HTTPS HEAD checks on repository and release pages returned HSTS (one year, includeSubdomains, preload), CSP default-src none, frame-ancestors none, X-Frame-Options deny and nosniff. Check redirected raw/download asset hosts and all project-controlled sites before a project-wide claim. Hosting controls belong to GitHub. |
| build_reproducible | ? | Same-host matrix comparisons are distinct from independently reproducing the complete release. Pin/retain authenticated inputs and reproduce packages plus supplemental cores on another host. [Build review](repeatable-builds.md). |
| dco | Unmet | New DCO 1.1 process and trusted target-branch trailer checker are implemented. Adoption, required-status configuration and genuine certifications for nontrivial existing contributions remain; no retroactive sign-offs were created. |
| access_continuity | Met in current assessment | routekernel accepted the custodian role in Issue #114 and [reported completion of recovery and release operations](https://github.com/dreamboxone/zirgozar/issues/114#issuecomment-7774721290). Private recovery arrangements cannot be independently checked from the public record. |
| bus_factor | Met in current assessment | dreamboxone and routekernel are the documented maintainer and custodian. The [development rehearsal](https://github.com/dreamboxone/zirgozar/issues/114#issuecomment-7771725896) and final continuity report support the two-person claim; repeat the rehearsal after access changes. |
| accessibility_best_practices | Unmet | Metrics and row reordering support keyboard activation with visible focus; navigation places focus in replaced content. [Audit checklist](../accessibility.md) lists unresolved forms, screen-reader, contrast, reflow, motion and real-browser checks. |
| coding_standards_enforced | ? | gofmt, ShellCheck, ESLint, Ruff and no-new/unreviewed-warning gates run. They enforce selected correctness/convention rules, not every documented style recommendation; review AWK/ucode tooling and remaining style scope before claiming full enforcement. |
| build_standard_variables | ? | Go flags and supplemental helper fixtures pass; caller RUSTFLAGS are preserved. Actual Aether ARM/native dependency compiler/linker propagation remains unverified. |
| build_preserve_debug | Unmet | Merged CI proves requested helper/supplemental Go symbols survive the tested builds. Final debug APK/IPK installation and native/Aether dependency debug preservation still need verification. No stripping policy is weakened. |
| build_repeatable | ? | Integrated package comparisons and authenticated SDK inputs are implemented. Supplemental core/source resolution and complete release repeatability remain open; see build review. |
| installation_development_quick | ? | One-command smoke setup and clean Ubuntu-container rehearsal are merged and passed in the referenced run. Full SDK/core/privileged integration setup still needs a clean rehearsal; smoke setup scope is documented. |
| external_dependencies | ? | CycloneDX inventory, optional engine inventory and dependency manifests exist. Full transitive/installed-router/build-only inventories remain explicitly incomplete. [SBOM review](sbom.md). |
| dependency_monitoring | ? | Dependabot, HIGH/CRITICAL Trivy gate and upstream advisory monitor are merged. Verify dispositions and coverage for vendored binaries, optional engines, router packages and firmware; no comprehensive vulnerability-free claim. |
| updateable_reused_components | ? | Engines have updater paths and pinned inputs have reviewable versions. Review embedded parser/fonts/HEV/client-manager update instructions and transitive dependencies before claiming every reused component is covered. |
| interfaces_current | Unmet | [Interface inventory below](#deprecated-interface-review) distinguishes a modern clipboard path from a justified compatibility fallback and retained protocol APIs. No supported protocol is removed. |
| regression_tests_added50 | ? | [Regression audit](regression-evidence.md) maps concrete fixes to tests. It lacks a complete six-month bug-level denominator including direct commits, duplicate fixes and omissions. Do not infer the percentage from PR or assertion counts. |
| test_statement_coverage80 | ? | Go/Python/LuCI exceed 80% in the merged scoped reports. Shell/ucode statement coverage remains unmeasured; AWK function entry is not statement coverage. |
| input_validation | ? | Parser fuzzing, schema/reference checks and negative tests cover many boundaries. Complete a trust-boundary-to-validator/rejection inventory for RPC, UCI, imports, archives and engine output, including custom profiles. |
| crypto_credential_agility | ? | Separate file references exist for WireGuard server, fixed-only client and IKEv2 credentials. Amnezia account documents and other outbound profiles still mix credentials and metadata. [Storage review](credential-storage-review.md); migration requires rotation/backup/restore/rollback tests. |
| version_tags_signed | Unmet | The v5.9.23-r4 annotated tag has a valid OpenPGP signature against the approved public fingerprint in `docs/security/release-signers/fingerprints.txt`. Earlier important release tags remain unsigned, so the criterion is not yet claimed. The tag is distinct from a published release. |
| contributors_unassociated | ? | Owner must identify two significant contributors and obtain factual evidence that they are unassociated; approval records and usernames do not establish this. |
| copyright_per_file | ? | All 289 baseline source candidates have notices. Verify holder correctness and review related files/adapted sources; additions do not establish legal title. |
| license_per_file | ? | All 289 baseline source candidates have SPDX headers. Review classification and upstream license obligations for patches/configuration/embedded assets before a complete-source claim. |
| small_tasks | ? | CONTRIBUTING now identifies concrete small fixture, documentation and keyboard-testing tasks. Candidate after merge; maintain visible, accurately scoped tracker tasks as contributors pick them up. |
| require_2FA | ? | Administrator must demonstrate enforced 2FA for repository changes and private vulnerability access; public source cannot prove account settings. |
| secure_2FA | ? | Owner/custodians must confirm cryptographic factors (security key/passkey/authenticator); do not expose recovery codes. SMS alone is insufficient. |
| code_review_standards | ? | CONTRIBUTING now documents two independent human approvals, review scope, check success, change-request resolution and renewed approval after material edits. Candidate after merge. |
| two_person_review | ? | PR #111 has two approvals on the final head. Current [review rules](https://github.com/dreamboxone/zirgozar/rules/29360549) require two approvals, stale dismissal, last-push approval and no bypass actors. Audit the fraction of all proposed modifications reviewed before release; one PR is insufficient. |
| test_statement_coverage90 | ? | Merged Go/Python/LuCI statements exceed 90% in their scopes. No project-wide denominator, shell/ucode statement report or complete supplemental-source report is established. |
| test_branch_coverage80 | ? | Python/LuCI exceed 80% in their scopes. Go's native report does not measure branch coverage; AWK function entry does not substitute for branches. |
| security_review | ? | Internal threat model and assurance case are available. Record a substantive review of security requirements/boundaries within five years, reviewer competence, findings and resolutions. This implementation pass is not an independent security audit. |
| achieve_silver | Unmet | Remains blocked by the applicable Silver requirements above; do not award Gold readiness prematurely. |

## Cryptography review

The persistent Review default admits the narrow validated WireGuard allowlist
without extra approval; other profiles need exact-configuration approval.
Strict does not accept compatibility exceptions, including cached selections
and routing members. Compatibility remains an explicit administrator choice.
The tests `test/test-crypto-policy.sh` and `test/test-legacy-consent.sh` verify
these controls without modifying deployed settings or provider wire formats.

PFS, encryption and certificate verification are separate properties. TLS 1.2
ECDHE/AEAD and TLS 1.3 protect Amnezia provisioning in transit, but its inner
long-term RSA/AES envelope remains provider-controlled. WireGuard has ephemeral
session keys, but optional static-key/legacy OpenVPN and inline IKEv2 rekey
proposals do not universally provide PFS. Local-file IKEv2 modes use the stronger
proposal restrictions introduced in stage one. Changing provider exchanges or
all existing inline profiles requires coordinated endpoint changes; retain the
documented limits rather than silently breaking connectivity.

Package delivery uses authenticated HTTPS restrictions, while configured HTTP
subscriptions, HTTP connectivity probes, plaintext DNS/bootstrap and locally
deployed HTTP LuCI are distinct channels. A VPN tunnel does not by itself prove
end-to-end encryption of those channels. Stronger defaults and automatic
credential separation need a separate tested migration design, preserving
explicitly configured URLs, DNS availability, captive-network diagnostics,
rollback and every supported protocol. These are engineering blockers, not
criteria that can be satisfied by prose or disabling compatibility options.

## Deprecated interface review

The shared `copyText` implementation first uses the asynchronous Clipboard API
in a secure context. `document.execCommand('copy')` remains only as the tested
fallback for older/insecure local browser contexts; removing it would remove
copy functionality for supported LuCI deployments. Treat it as a bounded
compatibility exception and test both paths, including denied clipboard access.
Move deployments to HTTPS and retest browser support before retiring it.
`substr` and similar old JavaScript APIs should be reviewed by call semantics
before replacement; a textual search is not evidence that every API is obsolete.
Legacy VPN/provider APIs require endpoint-compatible replacements, not renaming
or deleting supported mechanisms. A complete deprecated-API inventory across
delegated engine versions is still outstanding, so `interfaces_current` remains
Unmet rather than claiming that this limited inventory covers the whole stack.

## Owner actions and genuine human participation

1. Adopt the DCO policy; require `dco` from the Contribution certification workflow
   in master rules after it exists. Keep all existing required checks and the
   verified two-approval/no-bypass rules. Obtain genuine legal attestations for
   existing nontrivial contributions through a documented, prospective process;
   never synthesize sign-offs or rewrite shared history.
2. Complete the offline [signer ceremony](signed-tags.md), independently confirm
   public fingerprints, and protect `v*` tag creation/update/deletion. There is
   no production signer in this change, and the next tag build will reject an
   empty trust policy. Keep private keys off distribution/CI systems.
3. Assign a consenting continuity custodian, arrange lawful secure recovery,
   rehearse maintenance/release capability within seven days and record the
   result. Establish actual bus factor and unassociated significant contributors.
4. Confirm 2FA and cryptographic-factor enforcement, vulnerability-report access
   and private signing custody. Public settings cannot establish these facts.
5. Arrange deployed accessibility testing, a competent security-boundary review,
   cross-host reproduction and the remaining technical inventories above.
6. Require two independent reviewer approvals and CI success for this change.
   Update project 17989 only with reviewed, merged or published evidence at the
   scope actually proven. No new package version or release is part of this work.

## Stage-two local validation

The disposable Ubuntu/WSL checkout passed the combined scoped coverage runner.
Go race-enabled statement coverage: 606/668 (90.72%). Python build-tool statements:
1128/1245 (90.60%); branches: 495/592 (83.61%). The final complete LuCI rerun after
keyboard reordering changes measured 9189/9945 statements (92.39%) and 6112/7570
branches (80.73%). All existing 90% statement/80% measured-branch gates passed
without changing their thresholds. Python fixture outcomes differ from the
recorded GitHub host; both reports retain the same denominator and pass the gates.
AWK parser regression: 257 passed, zero failed; deterministic fuzzing passed;
profile entered 130/141 functions (92.2%) over 225 invocations. Function entry
is not branch or statement coverage.

The policy fixture suite verifies author certification, rejects absent/wrong/
non-trailer sign-offs, and tests valid signed, unsigned, lightweight, renamed,
wrong-commit, unmerged-commit, unauthorized-key, empty-policy, private-key and
revoked-key cases in disposable repositories. It also checks workflow trust
boundaries. CI scope (11 tests), release-input verification (4 tests),
supplemental Go linker/debug fixtures, HTTPS download hardening, cryptography
policy and legacy-consent tests passed. The crypto policy suite reported 25
passing assertions and legacy consent 45, with zero failures. Source inventory of this
candidate: 293 tracked source candidates, zero missing license/copyright
headers. Language warning audit: 133 files, zero new/unreviewed findings,
154 retained/reviewed. Actionlint 1.7.7 accepted the three changed workflows;
local actionlint did not invoke optional shellcheck/pyflakes integrations, and
the existing dedicated language/security gates remain required.

No architecture package matrix or release was run locally. Router/browser,
native final-package debug preservation, production key custody and all
unresolved audit items remain outside these results. New policy scripts have
functional regression tests but are not part of the existing build-tool or
LuCI numerical coverage denominator. Remote CI must validate the final PR.

## Supplemental OSPS records

The same JSON also contains OSPS Baseline fields (`OSPS-*`), which are a separate
assessment from the Best Practices Passing/Silver/Gold badges. All such records
in this snapshot are unknown, except `OSPS-BR-01.02` with the raw value `0`;
none is treated as Met. They need a separately versioned OSPS criterion audit.
Access-control records need the owner's permissions/2FA evidence; build/release
records need signed provenance, reviewed trust policy and immutable inputs;
documentation/governance/legal records need adopted policies and genuine rights
evidence; quality/security-analysis/vulnerability-management records need actual
test, review, inventory and response evidence. Best Practices evidence may be
reused only after checking each OSPS requirement, not by translating a badge
score. This stage does not claim completion of that separate framework.
