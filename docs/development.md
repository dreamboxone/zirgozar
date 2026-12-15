# Development, coding and testing

## Quick setup on Linux

The CI reference host is Ubuntu 24.04. Install Git, Go (a supported release as selected by the workflows), Node.js, Python 3 and the system test tools. On Ubuntu:

    sudo apt update
    sudo apt install git golang-go nodejs python3 python3-coverage python3-jsonschema gawk busybox-static shellcheck fakeroot openssl

A distribution Go package may be older than the toolchain selected by CI. Compare `go version` to the actual workflow report before investigating differences. Use the CI build instructions for the pinned OpenWrt SDK, ucode, core binaries and networking tools required by integration tests.

From a checkout, run:

    (cd tools/amnezia && go test ./... && go vet ./...)
    sh test/test-package.sh
    node test/test-ui.js
    node test/test-server-ui.js
    python3 test/test-sbom.py

These commands exercise the development checkout without installing a package onto a router. The complete integration environment is defined by the [release workflow](../.github/workflows/release.yml), [coverage workflow](../.github/workflows/coverage.yml) and [security workflow](../.github/workflows/security.yml). Do not run network namespace, firewall or router migration experiments on a production router. Use the existing isolated test harness. A full single-command setup including all core fixtures is not yet demonstrated.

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

The standard package build defaults to stripped binaries when no caller flags are supplied. The supplemental Aether cross-build preserves caller RUSTFLAGS while appending the required musl configuration; its cross-compiler and target remain fixed for ARM compatibility. The Sing-box-lx, Warp-plus and Vwarp supplemental builds use `build/go-softfloat-build.sh` to retain required version and compatibility linker flags. Other GOFLAGS are respected; the builder rejects an ambiguous GOFLAGS linker setting unless the caller explicitly supplies ZGZ_GO_LDFLAGS. Set `ZGZ_GO_LDFLAGS=''` to retain symbols, or provide extra linker flags in that variable. Ordinary uncustomized release builds remain stripped. The generated Warp source archive includes the same helper. Aether's upstream Go helper build scripts and Rust/C cross-build flags still require separate review; the fixed cross-target is not replaced. The package builders copy the resulting executable rather than strip it again. The OpenWrt package installation uses its SDK staging root, while the standalone builders produce package archives for installation through apk or opkg. No standalone make install interface is claimed.

Run `sh test/test-softfloat-go-flags.sh` to verify the flag policy using a local Go fixture, including release stripping, debug symbols, required version metadata and explicit overrides. This is not a full upstream cross-build test.

## Coverage and accessibility

Inspect the coverage artifact for separately scoped statement, branch and observed-function measures. Do not average different denominators. For interface changes, verify keyboard focus, accessible names, form errors, status announcements and English/Persian layout on an actual LuCI installation. Node-based harnesses cover selected behaviors only; they do not prove conformance with WCAG.
