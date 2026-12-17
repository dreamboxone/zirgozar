# Repeatable build evidence

The [repeatability test](../../test/test-repeatable-amnezia.sh) copies the same Go importer source and build script into two independent directories, disables network module resolution, uses separate Go build caches and compares the resulting x86_64 and ARM helper binaries byte for byte. It records the actual Go version and SHA-256 values. The test uses the same installed toolchain for both builds; it is not an independent-party reproduction or a test of every architecture.

Run locally from the repository root with the supported Go toolchain:

    sh test/test-repeatable-amnezia.sh

The coverage workflow exercises the test on changes requiring runtime validation. A passing result is evidence about the Go helper only.

## IPK archive repeatability

The IPK builder normalizes tar ordering, timestamps, owner/group metadata and gzip headers, using SOURCE_DATE_EPOCH (zero by default). The independent IPK comparison test builds x86_64 and ARM packages twice from separate source and cache directories, using identical synthetic Psiphon input, and compares the final normalized IPKs. Run `sudo -E sh test/test-repeatable-ipk.sh` in the supported Linux build environment. The test uses the same host toolchain and filesystem and is not independent-party verification. Installed-Size may depend on the underlying filesystem. Confirm CI results before claiming success.

## Signed APK repeatability

The APK builder sets SOURCE_DATE_EPOCH and normalizes staged file and script timestamps before apk mkpkg. The APK repeatability test uses two independent source roots and build caches, the same SDK apk binary and a fresh disposable RSA key shared only by the two test builds. It verifies all signatures after package normalization, compares main and compatibility packages byte for byte for x86_64 and ARM, and checks that the noarch packages match. The real release key is never passed into this test. The x86_64 build job runs it using the already downloaded SDK; no second SDK download or additional workflow is required.

    sudo -E sh test/test-repeatable-apk.sh /path/to/sdk/staging_dir/host/bin/apk

This test must pass before claiming this scoped result. Signed comparison with one test key does not establish independent third-party reproducibility, cross-toolchain equivalence or byte-identical provenance bundles.

## Remaining release inputs

Complete package repeatability has not yet been established. Review the following before claiming it:

- Confirm IPK repeatability across different build hosts, real authenticated data inputs, and all supported architectures.
- Confirm APK repeatability across different build hosts, real authenticated data inputs, and all supported architectures.
- Exact Go and OpenWrt SDK versions and verified download inputs, rather than mutable version selection.
- Downloaded Psiphon server entries: retain an authenticated, identified input for both comparison builds.
- Supplemental core source revisions, submodules, toolchains, dependency resolution, archives and timestamps.
- Build provenance and release metadata: attestations intentionally contain run-specific information.

The next acceptance test must build the same complete package inputs twice in clean environments, preserve existing verification and upgrade checks, compare artifacts by digest and document every difference. Do not remove signature checks or pin an obsolete security dependency merely to make bytes equal. Do not mark the Silver build_repeatable criterion Met based on these scoped tests alone.

## Expanded matrix comparison

The integrated revision replaces the CI-only two-architecture synthetic package comparisons with `test/test-repeatable-packages.sh` in each existing build matrix job. Each job uses the already authenticated public Psiphon input and existing SDK, a disposable RSA key, two independent source roots and Go caches, and compares the helper and all four normalized APK/IPK outputs. This reuses the same cache between the two package formats within each root and avoids separate redundant helper/IPK comparisons in the coverage job. The earlier scripts remain available for focused local checks. The IPK Installed-Size uses logical file lengths rather than filesystem-dependent directory allocation sizes. The new comparison does not compare the differently signed compatibility APKs across matrix jobs, or independently reproduce supplemental cores/provenance. Confirm the full matrix result before recording any claim. The toolchain and real-data digests are recorded; independently pinning all inputs and cross-host reproduction remain open.

## SDK download integrity

Before extraction or execution, the package workflow obtains the official OpenWrt SHA-256 manifest over HTTPS, selects exactly one entry for the SDK filename, verifies the archive bytes and records the digest. Missing, duplicate or malformed matching entries and mismatches fail the build. HTTPS-only redirects apply to the manifest and archive requests. The workflow now also requires the detached sha256sums.asc signature over the manifest before accepting the archive digest. It uses a fresh isolated GnuPG home, never fetches a key from the archive origin, and requires the pinned primary fingerprint `8A8BC12F46B836C0F9CDB36F1D53D1877742E911` (signing subkey `92C561DE55AE6552F3C736B82B0151090606D1D9`). The vendored public key is from the OpenWrt [official keyring](https://github.com/openwrt/keyring/blob/master/gpg/0x1D53D1877742E911.asc); upstream documented the fingerprint in its [keyring commit announcement](https://lists.infradead.org/pipermail/lede-commits/2023-May/018385.html). A key rotation requires reviewed trust-anchor updates. This is signature verification plus archive integrity, not a permanently pinned archive hash; independent cross-host reproduction and immutable input locking remain follow-up work. The separate package-feed workflow already pins exact archive hashes. The new signature gate requires successful live CI with the real release manifest.

The matrix comparison runs for each selected architecture. Representative PRs may exercise five architectures; manual full runs, package/build changes, runtime integration on master and release tags retain the full matrix. A representative run alone is not evidence for the other architectures. See the [CI tiers](verification.md#ci-tiers-and-architecture-coverage).

## Supplemental archive normalization

The ARM soft-float builders use `build/archive-softfloat.sh` for their generated tar.gz and ZIP archives. GNU tar orders members and fixes timestamps and ownership; gzip omits original names and timestamps. ZIP entries retain executable permissions, omit extra fields, and use UTC timestamps normalized to SOURCE_DATE_EPOCH (clamped to the ZIP epoch). The builders use a fixed umask. The Aether source archive continues to use Git's commit archive. Run `sh test/test-repeatable-softfloat-archives.sh` to compare archives from two independent fixture roots with different creation orders and modification times, verify extracted contents and permissions, and check that invalid inputs leave the prior archive intact. This is a deterministic archive-format test, not yet proof that the upstream compilers produce identical binaries or that all source/dependency inputs are independently reproducible.

The Aether source archive includes the pinned, unmodified upstream Git tree plus the reviewed build patch, Go flag helper and application instructions under `zirgozar-build/`. The tar normalization uses the existing deterministic archive helper. This records the actual local build modifications; it does not establish independent binary reproduction.

The WSL checks at `3d69d2a` passed `test/test-softfloat-go-flags.sh` and `test/test-repeatable-softfloat-archives.sh`. This confirms the local Go symbol/metadata fixtures and deterministic archive fixtures, including rejection of invalid SOURCE_DATE_EPOCH. Neither test runs the complete upstream ARM cross-build or compares independently built release binaries.

### Single-package layout (5.9.26-r4)

The current comparison requires exactly one APK and one IPK per architecture
in each independent build root. Historical comparisons of separate
compatibility artifacts above apply to earlier layouts. Signing, signature
verification, input authentication and byte-for-byte comparison are retained.
