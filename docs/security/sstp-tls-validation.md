# SSTP TLS validation evidence

Date: 2026-12-18

Package: sstp-client 1.0.22-r3
Architecture: x86_64
Environment: isolated OpenWrt QEMU virtual machines.

| OpenWrt | Test | TLS | HTTP request | Result |
| --- | --- | --- | --- | --- |
| 25.12.6 | valid | True | True | PASS |
| 25.12.6 | untrusted | False | False | PASS |
| 25.12.6 | wrong-host | False | False | PASS |
| 25.12.6 | expired | False | False | PASS |
| 25.12.6 | TLS1.0 | False | False | PASS |
| 25.12.6 | TLS1.1 | False | False | PASS |
| 25.12.6 | TLS1.2 | True | True | PASS |
| 25.12.6 | TLS1.3 | True | True | PASS |
| 24.10.6 | valid | True | True | PASS |
| 24.10.6 | untrusted | False | False | PASS |
| 24.10.6 | wrong-host | False | False | PASS |
| 24.10.6 | expired | False | False | PASS |
| 24.10.6 | TLS1.0 | False | False | PASS |
| 24.10.6 | TLS1.1 | False | False | PASS |
| 24.10.6 | TLS1.2 | True | True | PASS |
| 24.10.6 | TLS1.3 | True | True | PASS |

## Package and repository verification

- Native APK and IPK builds completed on x86_64.
- Six native signed-feed checks passed.
- Actual signed IPK installation completed successfully.
- Existing PPP chap-secrets checksum remained unchanged.
- No production signing keys were used in the feed tests.

## Scope and limitations

The earlier IPK hostname test used the matching hostname
for its negative case. The corrected test used
mismatch.invalid and correctly rejected the certificate.

The positive HTTP cases reached the laboratory HTTP endpoint.
The endpoint intentionally returned a non-200 response.
Full SSTP/PPP tunnel establishment was not tested.
Physical routers and other architectures remain unverified.
Production feed publication and automatic dependency
installation remain separate validation requirements.

## Authenticated dependency installation

Native installation using the integrated SSTP installer succeeded
on x86_64 OpenWrt 25.12.6 and 24.10.6 QEMU snapshots.

- Exact package version 1.0.22-r3 verified.
- TLS policy marker verified.
- Existing PPP chap-secrets checksum preserved.
- Trusted key and repository file checksums unchanged.
- Already-installed secure package accepted.
- Eighteen version-policy tests passed.
- Two unsafe-fallback regression tests passed.
- Twelve package-verification tests passed.
- Four native router verification tests passed.
- Eight authenticated staging tests passed.

Disposable laboratory signing keys and local package fixtures
were used. Production HTTPS delivery, upgrade from an older
installed package, and full PPP tunnel establishment remain
separate validation requirements.

## Native upgrade validation

Actual package upgrades succeeded on both isolated x86_64
OpenWrt QEMU snapshots:

| OpenWrt | Previous version | Secure version | Result |
| --- | --- | --- | --- |
| 25.12.6 | 1.0.22-r2 | 1.0.22-r3 | PASS |
| 24.10.6 | 1.0.20-r1 | 1.0.22-r3 | PASS |

Both old clients were rejected by the TLS policy gate before
upgrade. The integrated authenticated installer successfully
upgraded both packages.

The original PPP chap-secrets checksum and trusted repository
and key file checksums remained unchanged.

During preparation of the old official IPK, opkg reported
a conffile difference and retained the proposed defaults as
chap-secrets-opkg. The active credentials remained unchanged.

No force-overwrite or signature-verification bypass was used.
Production feed delivery and full PPP tunnel establishment
remain unverified.

## Certificate enforcement in the packaged client

The security patch applies to upstream sstp-client 1.0.22 and is packaged as
1.0.22-r3. It requires TLS 1.2 or newer, enables OpenSSL peer verification,
and loads either the explicitly configured CA bundle or the system trust store.
Failure to configure trust stops the connection. Certificate-chain and server
name verification failures are fatal even when the legacy `--cert-warn` option
is supplied.

Zirgozar invokes `sstpc` with `/etc/ssl/certs/ca-certificates.crt` and the
original server hostname. It does not pass `--cert-warn`. The current patched
25.12.6 x86_64 APK was rebuilt and its package name, version and architecture
metadata were verified. The QEMU matrix above records the certificate and
protocol-version rejection cases.