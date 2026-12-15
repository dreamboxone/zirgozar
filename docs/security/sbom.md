# Release software bill of materials (SBOM)

The release workflow generates a CycloneDX 1.6 JSON inventory, named **zirgozar.cdx.json**, from the final release files before calculating SHA256SUMS and generating signed build provenance. The existing release publication step includes it alongside the APK and IPK assets. It is not retroactive.

## Inventory scope and evidence

- All expected main APK/IPK packages (one of each format for every architecture in the CI manifest), both architecture-independent compatibility packages, and the separately published ARM soft-float core binary and source archives are recorded with SHA-256 digests of the final artifacts.
- IPK identity and declared runtime requirements are checked against the shared packaging manifest. APK identity is checked by the existing build verification; the inventory derives APK dependency declarations from the same packaging manifest, cross-checked against the corresponding IPK. This is not a separate APK metadata dependency scan.
- The shipped Amnezia helper is inspected without executing the target binary: Go build information supplies its toolchain and linked module identities. The actual IPK payload provides hashes for the helper, embedded smol-toml parser, fonts, and Psiphon data. The inventory records the HEV binary SHA-256, pinned upstream version and asset URL, MIT license, and the SHA-256 of its bundled notices. The adapted Client Manager revision and notices are recorded from the package. APK entries reference the corresponding IPK evidence; the build already checks both formats' file paths and shared UI files.
- OpenWrt packages required at installation are recorded as unresolved requirements, not as bundled libraries with invented versions. Selectable GitHub engines and utilities are now listed separately as optional runtime components using the upstream repositories declared in `zgz-cores`. Optional OpenWrt package names for VPN protocols, balancing, firewall compatibility and archive extraction are listed separately from mandatory package requirements. These records intentionally omit versions and hashes because the target router selects them later. The separately published soft-float archives still retain their actual release identities and digests. Actual installed versions, router firmware, toolchain/build-only dependencies and full transitive inventories remain outside this inventory. Unknown versions are not guessed. The CycloneDX composition is explicitly marked incomplete.

## Validation

The generator rejects missing or unexpected release packages and core archives, identity/dependency mismatches, missing recorded embedded files and unavailable Go metadata. It also checks the optional engine inventory against the complete `CORE_NAMES` declaration and fails when that list changes without a corresponding inventory review. The optional OpenWrt package list is maintained explicitly against `zgz-deps` and `zgz-cores`; dynamic and transitive package resolution is not inferred. The x86_64 build job exercises the generator and schema validation with actual normalized APK/IPK packages before a release. Unit tests cover the inventory and failure cases. The release job validates the complete release inventory against the upstream CycloneDX 1.6 JSON schemas, pinned to a Git commit with blob hashes checked before use. Schema reference resolution is local.

See [generate-sbom.py](../../build/generate-sbom.py), [schema retrieval](../../build/fetch-sbom-schema.sh), [tests](../../test/test-sbom.py) and [release CI](../../.github/workflows/release.yml).

## Development dependency monitoring

The CI-only npm dependencies are pinned in `.github/ci-lint/package-lock.json` and `.github/ci-coverage/package-lock.json`. The Ruff wheel version and SHA-256 are declared in `.github/ci-lint/requirements.txt`; installation requires the pinned hash and does not resolve extra dependencies. Dependabot checks these three manifests and GitHub Actions weekly. The security workflow runs Trivy against recognized repository dependencies on CI and on its weekly schedule, failing for HIGH or CRITICAL findings (including those without an upstream fix). Review findings against the actual affected component and deployment before resolving them; do not silently suppress a finding.

This monitoring does not yet cover every optional downloaded VPN engine, every vendored binary or router firmware package. The release inventory remains explicitly incomplete, and the Silver dependency-monitoring criterion requires additional evidence for those paths.

## Upstream engine advisory monitoring

The existing security workflow queries the GitHub public repository security-advisory endpoint for each of the ten upstream repositories derived from the runtime SBOM inventory. It runs on existing CI, manual and weekly security runs, follows pagination, records published advisory IDs, severity and affected-version information, and uploads `zirgozar-upstream-advisories.json`. An unsuccessful or malformed lookup fails the monitoring step rather than being reported as zero advisories. Published advisories are reported for manual version and applicability review, not treated automatically as vulnerabilities in Zirgozar. No upstream code or release binaries are executed, no private access token is required beyond the workflow's existing read-only token, and no new workflow is introduced.

The scope is limited to public repository advisories. Global advisory databases, upstream transitive modules, OpenWrt packages, vulnerabilities disclosed only elsewhere and installed version matching still require further evidence. A zero-advisory report does not prove security. Review reported high and critical issues against the actual selected versions and supported soft-float releases; track relevant remediation in the project issue tracker.

## Verify a published inventory

Download the inventory, SHA256SUMS and the corresponding signed provenance bundle from the same official release. Use the same trusted-repository procedure described in [release verification](verification.md).

    sha256sum --ignore-missing -c SHA256SUMS
    gh attestation verify zirgozar.cdx.json --repo dreamboxone/zirgozar --bundle release-provenance.sigstore.json

Ensure the inventory explicitly reports OK in the checksum check. A successful schema validation is not a security audit or proof of a complete dependency graph. Verify installed components and optional runtime downloads separately.

## خلاصه فارسی

فایل zirgozar.cdx.json برای نسخه‌های جدید همراه با بسته‌ها، هش و گواهی منشأ ساخت منتشر می‌شود. این فهرست بسته‌های انتشار و برخی اجزای داخل بسته را با شواهد واقعی ثبت می‌کند. نسخه وابستگی‌هایی که روی روتر نصب می‌شوند حدس زده نمی‌شود؛ فهرست وابستگی‌های گذرا و هسته‌های اختیاری هنوز کامل نیست. اعتبارسنجی قالب یا منشأ فایل جایگزین ممیزی امنیتی نیست.
