# Regression-test evidence (initial review)

Assessment window: 2026-06-16 through 2026-12-16. The criterion requires evidence at the **bug** level, not a percentage of pull requests. The following reviewed merged changes are a starting inventory, not the complete denominator. Test changes that merely adjust formatting or fixtures are not counted as new regression evidence.

| Merged PR | Defect or security behavior reviewed | Regression evidence in the change |
| --- | --- | --- |
| [#94](https://github.com/dreamboxone/zirgozar/pull/94) | Public installer signing-key download timeout | No test added in the original diff. Stage-one candidate now exercises actual `fetch_asset` with local command fixtures; verifies package/key call sites and checksum check retention. WSL at `e9019a6`: `python3 test/test-deps-install.py` passed, including the asset API path, timeout, missing assets and download failure. |
| [#91](https://github.com/dreamboxone/zirgozar/pull/91) | Missing GNU stat dependency | `test/test-deps-install.py`: both SDK and release dependencies include coreutils-stat. |
| [#89](https://github.com/dreamboxone/zirgozar/pull/89) | Tagged release publication skipped | `test/test-ci-scope.py`: release job explicitly depends on scope, build and package feed and checks successful dependencies. |
| [#64](https://github.com/dreamboxone/zirgozar/pull/64) | Native forwarding and split-rule behavior | `test/test-simple-forwarding.sh`, `tools/amnezia/relay_linux_test.go`, `test/test-country-routing.sh`: forwarder selection, loopback scope and disabled-country-set checks. Multiple fixes; split individually in full audit. |
| [#54](https://github.com/dreamboxone/zirgozar/pull/54) | WireGuard settings preservation and inbound authentication | `test/test-server-wireguard.py`, `test/test-balancing-worker.sh`: fixture settings and worker preparation. Multiple fixes; split individually in full audit. |
| [#50](https://github.com/dreamboxone/zirgozar/pull/50) | Weak Amnezia HTTPS key sizes | `tools/amnezia/main_test.go`: actual TLS connections using strong and weak leaf/root keys. |
| [#49](https://github.com/dreamboxone/zirgozar/pull/49) | Configuration fingerprint hardening | `test/test-dns.sh`: SHA-256 digest used for split DNS file. Other changes need separate review. |
| [#47](https://github.com/dreamboxone/zirgozar/pull/47) | Redeclared UI variables | `test/test-amnezia-ui.js`: import field belongs to current modal; reopening creates a fresh field. |
| [#46](https://github.com/dreamboxone/zirgozar/pull/46) | LuCI import binding and diagnostics | `test/test-language-warnings.py` changed; inspect each defect and assertion before counting. |
| [#44](https://github.com/dreamboxone/zirgozar/pull/44) | BusyBox version-check variable leakage | `test/test-versions.sh`: caller selection and package manager preserved. |
| [#42](https://github.com/dreamboxone/zirgozar/pull/42) | Direct DNS tuple validation | `test/test-encrypted-dns.sh`: malformed addresses/ports rejected and leading-zero ports produce valid JSON. |
| [#41](https://github.com/dreamboxone/zirgozar/pull/41) | Shell argument handling | `test/test-core-check.sh`: path remains one argument; `test/test-dns.sh`: invalid split DNS input rejected; `test/test-nodes-reload.sh`: invalid identifiers rejected. Multiple fixes; split individually in full audit. |

The initial review examined the merged PR file diffs. The remaining review must enumerate all bug fixes in the period, including direct commits, identify duplicate reports and multiple fixes within one PR, map each to an automated regression assertion, and retain missing-test cases in the denominator. The test command and a successful run at the reviewed revision are also required. No percentage or official OpenSSF status is asserted from this incomplete inventory.
