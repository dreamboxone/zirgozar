# Development, coding and testing

## Quick setup on Linux

The CI reference host is Ubuntu 24.04. From a Git checkout, install the development smoke-test tools and run the first local build and tests with one command:

    sh test/dev-quickstart.sh --install

On an already provisioned Ubuntu development host, run the checks without installing packages:

    sh test/dev-quickstart.sh --check

The installation mode uses Ubuntu's normal signed apt repositories and prompts for sudo when necessary. It is intended for a Linux development host or disposable WSL distribution, not an OpenWrt router. The smoke checks build the local Go helper in a private temporary directory, run Go tests and vet, package consistency checks, LuCI tests, SBOM tests and archive normalization checks. The Go checks disable automatic toolchain and module downloads. The script does not install Zirgozar on the host. A clean Ubuntu container rehearsal in the existing coverage workflow records the elapsed time and tests the installation instructions when they change or coverage is manually dispatched.

A distribution Go package may be older than the toolchain selected by CI. Compare the reported version to CI and use a supported toolchain if needed. The smoke environment is not the full integration environment: pinned OpenWrt SDKs, ucode, downloaded engine fixtures, firewall tests, signing and cross-architecture builds are defined by the [release workflow](../.github/workflows/release.yml), [coverage workflow](../.github/workflows/coverage.yml) and [security workflow](../.github/workflows/security.yml). Do not run network namespace, firewall or router migration experiments on a production router. A clean rehearsal of the complete integration setup remains outstanding.

## Required coding conventions

- Shell: POSIX shell for portable scripts and BusyBox ash for the documented OpenWrt runtime. Use [ShellCheck](https://www.shellcheck.net/) and the repository warning ratchet. Do not add a blanket suppression. Use quoted expansions, bounded input validation and private temporary files.
- AWK: follow the [POSIX awk specification](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html); test parser changes with the actual supported awk implementations, the existing configuration tests and fuzz fixtures.
- JavaScript: follow the LuCI module conventions, use the configured ESLint rules and avoid exposing secrets in the interface or logs. Test bilingual labels, keyboard operability and status semantics.
- Python: follow [PEP 8](https://peps.python.org/pep-0008/) where practical and the repository Ruff rules. Test invalid data and errors, not only successful inputs.
- Go: follow [Effective Go](https://go.dev/doc/effective_go) and [gofmt](https://pkg.go.dev/cmd/gofmt); run gofmt and go vet before proposing a change.

The CI checks enforce selected rules and reject new warning debt. They are not a guarantee of every style-guide recommendation. AWK behavioral tests and fuzzing do not establish comprehensive style enforcement. Retained warning inventories must be reviewed separately.

## Compiler flags

The Go helper is built with CGO disabled. C/C++ compiler/linker flags do not apply to this build path. The builder respects GOFLAGS and supports an explicit ZGZ_GO_LDFLAGS override; an explicitly empty value retains debugging symbols. For example:

    ZGZ_GO_LDFLAGS='' sh build/build-amnezia.sh x86_64

The standard package build defaults to stripped binaries when no caller flags are supplied. The supplemental Aether cross-build preserves caller RUSTFLAGS while appending the required musl configuration; its cross-compiler and target remain fixed for ARM compatibility. The Sing-box-lx, Warp-plus and Vwarp supplemental builds use `build/go-softfloat-build.sh` to retain required version and compatibility linker flags. Other GOFLAGS are respected; the builder rejects an ambiguous GOFLAGS linker setting unless the caller explicitly supplies ZGZ_GO_LDFLAGS. Set `ZGZ_GO_LDFLAGS=''` to retain symbols, or provide extra linker flags in that variable. Ordinary uncustomized release builds remain stripped. The generated Warp source archive includes the same helper. Aether 2.5.0 is built from upstream commit `88393a60b4976f334446ce59f125fa7426fa4ec7`. Its Cargo release profile sets `strip = true`; callers can request Rust debugging information with Cargo profile environment overrides (for example `CARGO_PROFILE_RELEASE_DEBUG=2 CARGO_PROFILE_RELEASE_STRIP=none`), but actual cross-build preservation still needs testing. For the pinned Aether revision, `build/aether-transport-flags.patch` routes the Linux Lyrebird and Psiphon Go builds through the same flag helper. Psiphon retains mandatory vendoring and appends `-mod=vendor` to the effective caller flags. Uncustomized releases remain stripped; caller debug options are retained. The source archive includes the original revision, local patch, helper and application instructions. The actual ARM cross-build still needs validation. The OpenWrt cross-compilers and CMake toolchain are deliberately fixed; propagation of C/C++ and linker flags through native dependencies still needs verification. Upstream source and licensing are retained; only the two Linux build invocations are patched in the disposable build checkout. The package builders copy the resulting executable rather than strip it again. The OpenWrt package installation uses its SDK staging root, while the standalone builders produce package archives for installation through apk or opkg. No standalone make install interface is claimed.

Run `sh test/test-softfloat-go-flags.sh` to verify the flag policy using a local Go fixture, including release stripping, debug symbols, required version metadata and explicit overrides. This is not a full upstream cross-build test.

## Coverage and accessibility

Run all scoped source-coverage suites with `bash test/run-coverage.sh /tmp/zirgozar-coverage` (the same command CI uses). Install GNU awk, BusyBox, Go with a C compiler for race tests, Node/npm, Python coverage and jsonschema, GnuPG, OpenSSL, zip and unzip as needed. For backend-only measurement append `--backend-only`. Run the complete standalone LuCI suite and generate coverage reports with `sh test/run-luci-coverage.sh /tmp/zirgozar-luci-coverage`. The script installs locked test-only npm dependencies and does not change router packages. Inspect the coverage artifact for separately scoped statement, branch and observed-function measures. Do not average different denominators. For interface changes, verify keyboard focus, accessible names, form errors, status announcements and English/Persian layout on an actual LuCI installation. Node-based harnesses cover selected behaviors only; they do not prove conformance with WCAG.

## Source notices

Preserve each existing copyright notice and license identifier, including the original upstream notices of vendored and adapted components. For new first-party project source, identify the actual copyright holders or the Zirgozar contributors collectively and use the applicable SPDX license identifier. Do not assign new rights holders to third-party files. Run `python3 test/source-notices.py /tmp/zirgozar-source-notices.json` to inventory tracked source headers and identify missing identifiers or notices. The report lists patches and configuration files separately for further review; its classification is an initial conservative inventory, not a legal determination or a complete license-compliance proof. Existing license text and third-party notices must be retained.

The stage-one inventory at `1e095ad` identified 289 tracked source candidates, of which 15 lacked an SPDX header and 106 lacked a copyright notice (including those 15). The candidate supplies the missing project notices and preserves existing upstream notices and file modes. `--check` now enforces header presence in the existing source-security job. The updated inventory and CI results must be checked before claiming completion. The 16 separately classified configuration files and two patches still require scope and provenance review; this header check does not resolve license obligations for bundled assets or external components.
