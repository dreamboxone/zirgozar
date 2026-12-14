# Software bill of materials: scope and implementation plan

Status: planned; no claim that a complete release SBOM is currently published.

A release inventory must distinguish the software shipped inside each APK/IPK from OpenWrt packages resolved at install time, optional external engines downloaded after installation, and build-only tools.

## Inventory requirements

- Identify each final release package by name, version, architecture, format and SHA-256 digest.
- Include shipped components (including the Go importer, embedded or adapted third-party code, fonts, data and their available license and version evidence).
- Record declared OpenWrt runtime package dependencies as requirements rather than inventing the resolved versions; actual versions depend on firmware and package repositories.
- Record optional runtime download sources and version/integrity policy separately. They are not necessarily included in the release packages.
- Distinguish build-only tools and their versions from shipped dependencies.
- Produce machine-readable SPDX or CycloneDX output from build/package evidence. Mark incomplete inventories and unresolved versions explicitly; never infer that absent scanner results mean absent dependencies.
- Validate the generated document against its schema and test package/dependency completeness. Generate before final SHA256SUMS and release provenance; include the inventory in both.
- Publish with each new release; verify the inventory digest and provenance using [release verification](verification.md).

## Current evidence sources

[Shared packaging manifest](../../build/packages.inc.sh), [APK builder](../../build/build-apk.sh), [IPK builder](../../build/build-ipk.sh), [Go importer](../../tools/amnezia/go.mod), [release workflow](../../.github/workflows/release.yml), [client-manager notice](../../package/zirgozar/files/client-manager/NOTICE) and [cryptographic upstreams](cryptography.md).

The build should not fetch additional untrusted code solely to produce an inventory. If a scanner cannot identify an embedded component, use reviewed package metadata and source notices, and document the limitation.

## Acceptance checks

A release inventory is complete enough for publication only when its scope is explicit, every expected package is accounted for, declared dependencies match package metadata, unknown versions remain unknown, and the inventory is included in the release's authenticated evidence. A broader inventory of a running router is separate and must not collect VPN credentials, subscription URLs or private keys.
