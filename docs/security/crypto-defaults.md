<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
<!-- Copyright (C) 2026 Zirgozar contributors -->
# Default cryptographic mechanisms

The Silver crypto_weaknesses criterion applies to default security mechanisms:
https://www.bestpractices.dev/en/criteria/1#crypto_weaknesses

## Default paths and controls

| Path | Default mechanism and enforcement | Evidence |
| --- | --- | --- |
| Tunnel selection | Review policy; only validated WireGuard configurations and non-cryptographic routing actions pass without approval. Imported, custom and legacy configurations require exact-payload approval. Strict ignores approvals. | zgz-crypto-policy; test/test-crypto-policy.sh; test/test-legacy-consent.sh |
| Amnezia provisioning | Disabled unless Compatibility is selected and the importer receives -allow-provider-envelope. Go denies unapproved calls before parsing a provider key. Resolution denies renewal before account identity generation or account-document writes. | tools/amnezia/main.go; TestProviderEnvelopeRequiresExplicitApproval; TestProviderEnvelopeDeniedBeforeKeyParsing; TestUnapprovedProvisioningLeavesNoAccount |
| Router importer wrapper | Passes the opt-in flag only for Compatibility. Review, Strict, invalid policy and revocation omit it. | test/test-crypto-policy.sh |
| Amnezia HTTPS | TLS 1.2 ECDHE/AEAD or TLS 1.3, chain and hostname validation, RSA certificate keys at least 2048 bits. | tools/amnezia/main.go and main_test.go |
| WireGuard server | WireGuard handshake and authenticated session encryption delegated to sing-box. | docs/security/cryptography.md; test/test-server-wireguard.py |
| Package delivery | HTTPS plus native package signatures and release provenance verification. | docs/security/verification.md |
| Local statistics authentication | bcrypt verifier; missing or invalid verifier disables the optional console. | docs/security/cryptography.md |

The MD5 change detector does not authenticate data or protect secrets. Interface
identifiers and port suggestions are not cryptographic keys. Cryptographic key
generation uses the engine's key generator or Go crypto/rand and X25519.

## Compatibility and migration

RSA PKCS#1 v1.5/AES-CBC provisioning, PPTP, static-key OpenVPN and unreviewed
third-party profiles remain explicit compatibility features. This assessment
does not claim those features have been cryptographically repaired or that
every optional engine configuration is secure. Turning Compatibility off
revokes the provider-envelope flag on the next importer invocation.
Previously cached Amnezia profiles can still be read; tunnel-selection approval
is separate from provisioning approval. No account format, provider protocol,
stored credential, backup format or existing administrator policy is migrated.

## Validation

Run go test -race ./... in tools/amnezia and the shell suites
test/test-crypto-policy.sh and test/test-legacy-consent.sh. The Go compatibility
fixtures exercise the provider wire exchange with explicit approval. The default
denial tests use no provider endpoint and require no network request to occur.
A Met entry must reference the public revision and successful CI results.
