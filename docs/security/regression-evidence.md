# Regression-test evidence

## First-parent reconciliation follow-up

The recorded inventory now contains **130 covered-recorded rows out of 242
distinct defects (53.72%)**, with 112 unverified defects and 14 duplicate
rows among 256 raw entries. The five additional defects below were absent
from the previous inventory. The earlier 127/237 figure accurately recounted
that earlier ledger but did not establish history completeness.

A subject cross-check of the 537 first-parent commits found 35 fix-labelled
subjects whose hashes were not directly present in the ledger. Several are
merges already represented by PR numbers, release-only version changes or
test/documentation maintenance. The changes reviewed here add these defects:

| ID | Fix | Distinct defect | Regression evidence |
| --- | --- | --- | --- |
| F01 | `baff9fe` | JSON strings emitted by awk could lose backslash/quote escaping on OpenWrt | The current Aether FinalMask round-trip assertion passes, but the same fixture also passed against the pre-fix parser with the available WSL BusyBox. The affected awk behavior has not been reproduced here. Unverified for the numerator. |
| F02 | `9650877` | A pending connectivity recheck could be displayed as connection establishment instead of a separate check state | `test/test-connectivity.sh` checks the checking/failed distinction and `test/test-status-ui.js` asserts the corresponding badge labels. Both passed in WSL. |
| F03 | `9650877` | A transient failed country lookup or connectivity recheck could erase the same connection's verified exit country | `test/test-connectivity.sh` checks country retention while rechecking; `test/test-exit-cache.sh` checks failed-refresh retention and prevents inheritance by a new connection. Passed in WSL. |
| F04 | `9650877` | An existing stale connectivity lock could prevent dispatch of the worker responsible for reclaiming it | `test/test-connectivity.sh` asserts a worker is still scheduled when the lock exists. Passed in WSL. |
| F05 | `76248ca` | Update progress text could repeat the installing/updating prefix and leave the application name untranslated in Persian | Existing progress-percentage assertions do not directly check these messages. Unverified. |

The WSL connectivity and exit-cache runs passed 17 and 9 checks respectively;
the status UI suite also passed. The full fixture-engine Aether suite then
completed in WSL with 84 passed and 0 failed (`RIG_ROOT=/tmp/zgz-census-aether
sh test/test-aether.sh`). This is not live provider authentication. F01 stays
unverified: a fixture passing on both old and new code is insufficient to
establish the platform-specific regression.

`b50a4da` only brackets the same shell variable expansions and changes the
executable bit; no independent cipher-selection failure was established.
Release-only commits `2deff0c` and `677d1e5` publish changes already represented
by their implementation commits. These do not add another defect count.
The remaining commit/PR reconciliation and assertion review are still open.

## December 21 arithmetic correction

The earlier 149/238 (62.61%) result is withdrawn. A row-by-row recount of
the recorded evidence yields **127 covered-recorded rows out of 237 distinct
defects (53.59%)**, with 110 unverified rows. This is a conservative recount
of the existing inventory, not final proof that the history census and every
assertion mapping are complete. OpenSSF status must remain Unmet pending
that final review.

The [machine-readable ledger](regression-census.csv) gives every raw row a
stable ID, an evidence statement and a classification. It originally had
251 rows; the follow-up above expands it to 256.
`covered_recorded` means the inventory explicitly records a passing relevant
assertion; `unverified` does not count in the numerator. The historical
E/P/Q/R tables have 60 such covered rows, rather than the previously claimed
82. The unsupported extra 22 cannot be counted as covered.

There are 14 duplicate rows. R04 is now grouped with D11: `c5119fb` avoided
the leaking reload path, while `af90f64` added the rpcd descriptor-inheritance
fix for the same reload leak. A mitigation and the later underlying fix do
not create two distinct defects. All duplicate targets are explicit in the
ledger; none points to another duplicate.

## December 20 follow-up

Window: June 20 through December 20, 2026 UTC. The public default-branch
snapshot was `92888dfef78bbba56bff77069c2f9e76aaf6c9e7`. Git lists
865 reachable commits in the window, including 537 first-parent commits.
These counts include merges, releases and automated download-count updates.
They are history counts and cannot be used as the bug denominator.

The following inventory records distinct defects checked against their test
assertions. The named test files all passed on a clean export of the snapshot
in WSL. Count the two node-selection defects separately because a saved manual
selection and a saved subscription selection enter different reload paths.
Count the WireGuard report and its fix once. Its other reported router
configuration changes are not counted as merged fixes.

| Fix | Defect | Automated assertion checked |
| --- | --- | --- |
| [#142](https://github.com/dreamboxone/zirgozar/pull/142) | A landing node could depend on itself | `test/test-transport.sh` checks that the original first hop remains and the self-loop is absent. |
| [#142](https://github.com/dreamboxone/zirgozar/pull/142) | An unsupported OpenVPN landing could add a chain dependency | `test/test-transport.sh` checks that the original node is retained and no chain dependency is added. |
| [#140](https://github.com/dreamboxone/zirgozar/pull/140), [report #125](https://github.com/dreamboxone/zirgozar/issues/125) | Anonymous UCI WireGuard peers were dropped | `test/test-server-wireguard.py` checks the generated mixed named/anonymous peer list and backup validation. |
| [#128](https://github.com/dreamboxone/zirgozar/pull/128) | DCO checker did not recognize a verified dependency update with metadata before its sign-off | `test/test-contribution-policy.py` checks the verified bot case with a dependency metadata block. |
| [#126](https://github.com/dreamboxone/zirgozar/pull/126) | A saved manual choice that was not active could fail to reapply | `test/test-nodes-reload.sh` checks that the saved/active mismatch queues a reload and a match avoids a duplicate. |
| [#126](https://github.com/dreamboxone/zirgozar/pull/126) | Re-selecting a saved, inactive subscription node could skip reload | `test/test-nodes-reload.sh` checks that the subscription retry is accepted and queues a reload only when inactive. |
| [#94](https://github.com/dreamboxone/zirgozar/pull/94), later test in [#111](https://github.com/dreamboxone/zirgozar/pull/111) | Installer public signing-key download timed out | `test/test-deps-install.py` exercises the asset lookup and timeout path with local fixtures and checks the public-key call site. |
| [#91](https://github.com/dreamboxone/zirgozar/pull/91) | Build dependency list omitted GNU stat | `test/test-deps-install.py` checks both the SDK and release dependency lists. |
| [#89](https://github.com/dreamboxone/zirgozar/pull/89) | Tag publication could skip required jobs | `test/test-ci-scope.py` checks tag publication prerequisites and successful dependency results. |
| [#75](https://github.com/dreamboxone/zirgozar/pull/75) | An exact PR validation could not be found without the run's PR association | `test/test-ci-scope.py` checks the matching marker and rejects mismatched base, source or tree. |
| [#47](https://github.com/dreamboxone/zirgozar/pull/47) | Amnezia import modal could use a stale field | `test/test-amnezia-ui.js` checks that the field belongs to the displayed modal and reopening creates a fresh one. |
| [#44](https://github.com/dreamboxone/zirgozar/pull/44) | Version checking clobbered the caller's selection and package manager variables | `test/test-versions.sh` asserts both variables retain their caller values. |
| [#44](https://github.com/dreamboxone/zirgozar/pull/44) | Failed package-manager discovery could still trigger a refresh | `test/test-versions.sh` checks the failure result and an empty package-call log. |
| [9f2d896](https://github.com/dreamboxone/zirgozar/commit/9f2d896) | An IKEv2 IP endpoint could require an unnecessary explicit identity | `test/test-ikev2-ca.py` checks derived identities for IP and domain endpoints and explicit overrides. |
| [73b8ada](https://github.com/dreamboxone/zirgozar/commit/73b8ada) | IKEv2 failed to load complete certificate chains | `test/test-ikev2-ca.py` checks multiple PEM certificates, DER, system roots and missing bundle handling. |
| [cd487b2](https://github.com/dreamboxone/zirgozar/commit/cd487b2) | DNS protection prevented tunnel endpoint lookup | `test/test-tunnel-endpoints.sh` checks the local DNS fallback for IPv4 and IPv6 and the result when both resolvers fail. |
| [3810b90](https://github.com/dreamboxone/zirgozar/commit/3810b90) | Long split-DNS lines could omit configured domains | `test/test-dns.sh` checks that all 180 long-domain fixtures retain a direct upstream. |
| [13698b6](https://github.com/dreamboxone/zirgozar/commit/13698b6) | Delayed RPC registration could trigger an unnecessary service restart | `test/test-rpcd-reload.py` checks reload, readiness polling and restart behavior. |

### Additional verified fixes

The following assertions also passed on the clean snapshot in WSL. The
multi-server importer is counted once despite exercising both candidate
generation and source assignment. The initial Sweden spelling change and
the broader follow-up are grouped under the same translation defect.

| Fix | Defect | Automated assertion checked |
| --- | --- | --- |
| `d75d425` | CI path matcher treated literal dots as wildcards | `test/test-ci-scope.py` distinguishes runtime paths from lookalikes. |
| `95d3302` | A quoted balancing subscription reference with spaces could be split | `test/test-balancing.sh` preserves whole references and Persian labels. |
| `e0d9519` | Automatic Xray selection reused the stale bundled Patterniha path | `test/test-core-check.sh` checks Auto, explicit Patterniha and an unrelated custom path. |
| `5c412a6` | Split DNS prevented normal resolution of the bundled meedc.net entry | `test/test-dns.sh` checks the apex exception and preservation of subdomain routing. |
| `e872b8e` | BusyBox awk failed to import working share links and encoded subscriptions | `test/test-config.sh` imports a VLESS link and a base64 subscription with BusyBox. |
| `db12afa` | A selected multiline WireGuard outbound could be lost | `test/test-config.sh` checks that the primary WireGuard outbound survives config generation. |
| `db12afa` | Package checks could run while a package transaction held the lock | `test/test-versions.sh` checks that a blocked check reports the lock and skips opkg. |
| `e3be589` | ARM routers without the required floating-point support could select an incompatible warp-plus binary | `test/test-core-check.sh` checks the CPU-feature requirements and soft-float fallback. |
| `af90f64` | The dashboard could display stale connection status as current | `test/test-status-freshness.js` checks expired, malformed and recovering RPC responses. |
| `6c1f7c3` | IKEv2 rejected imported CA certificates encoded as unpadded URL-safe base64 | `test/test-ikev2-ca.py` checks unpadded URL-safe PEM and DER inputs. Passed in WSL. |
| `4bdf157` | IKEv2 servers that omitted a common intermediate could not complete their certificate chain offline | `test/test-ikev2-ca.py` checks the loaded issuer and system-root trust boundary; `test/test-ikev2-intermediates.py` checks shipped issuer hashes, validity and staging. Passed in WSL. |
| `10e6f69`, test in `8ec8df5` | Multi-server file import lost candidates or put them in the wrong source | `test/test-profile-nodes.sh` checks both profile records and their separate source alongside an ordinary node. |
| `8d21f41` | Staged node import duplicate checks used the wrong scope | `test/test-node-save.js` checks the RPC scope and duplicate and failed-save feedback. |
| `a5fe396` | A failed kernel feed blocked the installation of available dependencies | `test/test-deps-install.py` checks that the available dependency is installed and the error does not stay stale. |
| `085b7d0` | The updater could offer an older sing-box-lx prerelease as an upgrade | `test/test-versions.sh` and `test/test-update-check.js` exercise LX release ordering and selection. |
| `db2cb2d` | Pasted Aether URLs with query spacing did not open the structured editor | `test/test-aether-ui.js` checks form import and round-trip of the pasted options. |
| `075770f` | An active IKEv2 URL test could be intercepted by localhost rules | `test/test-ikev2.sh` checks temporary pause, resume and lock cleanup. |
| `c9f36a2` | Dependency installation could lose the outcome or failure detail | `test/test-deps-install.py` validates exit status, visible result and retained log details. |
| `24088dc`, `fdb604d` | Persian translations used inconsistent spelling for Sweden | `test/test-i18n.js` asserts the required spelling and its exception to normalization. |
| `31d0b68` | Equivalent version strings could trigger repeated page loading | `test/test-ui.js` exercises both revision spellings with an unchanged fingerprint. |
| `8175f0b` | A late exit lookup could publish another connection's IP or country | `test/test-exit-cache.sh` checks connection identity and discards late results. |
| `6236e7b` | Missing subscription candidates could leave the tunnel without its eligible manual fallback | `test/test-sources.sh` checks fallback, retained source preference and subscription recovery. |
| `6236e7b` | A changed candidate list could retain rejection tags from the previous list | `test/test-sources.sh` checks rejection state for unchanged, changed and empty lists. |
| `681985c` | Generated balancing routes could omit the selected member or fallback | `test/test-config-modes.sh` generates configurations and runs `test/test-config-modes.js` on them. |
| `681985c` | Recursive virtual-node references could hang config generation | `test/test-config-modes.sh` checks cycles, empty partial output and survival of an unrelated valid member. |
| #50 | Amnezia HTTPS accepted leaf or root keys below the supported security strength | `tools/amnezia/main_test.go` makes real TLS connections with weak and acceptable key fixtures. `go test ./...` passed in WSL. |
| #42 | Direct DNS tuple parsing could expand wildcard characters or accept malformed fields into generated configuration | `test/test-encrypted-dns.sh` checks literal parsing, wildcard rejection, IPv6 brackets, and valid/invalid ports. Passed in WSL. This is distinct from the DNS service-ordering check in R28. |
| #64 | Disabled country splitting could still emit nftables country rules | `test/test-country-routing.sh` checks all eight enabled-country combinations, including the all-off state. Passed in WSL. |

The first two tables contain **46 distinct covered defects**. The three
nearby fixes with incomplete evidence are included in the denominator below,
but not the covered count:

| Fix | Remaining evidence |
| --- | --- |
| `77e19ef` | The downloader still has retry options. The SDK verification tests do not simulate an interrupted transfer followed by a successful retry. |
| `fe02233` | `test/test-delta.py` passed and checks that the production downloader writes a progress record. The reviewed UI tests take a precomputed percentage. Evidence is still needed for the RPC calculation combining assembled and partially downloaded bytes. |
| `1a47a7a` | The update UI tests handle a failed HTTPS capability result. Evidence is still needed for the RPC recheck after the shorter failure-cache interval. |

These rows form the first part of the census. The later sections decompose
release commits and nested merges, then add all remaining bug candidates
without passing regression evidence.

### Decomposed merges and releases

The rows below are additional to the 46 above. The release commit
`1bef42e` and its merge #126 represent the same change. The two
selection regressions from that merge were already counted above.
The switch to a single package and the signed feed alternate source
are distribution changes and are excluded from this bug list.

| Change | Distinct defect | Evidence |
| --- | --- | --- |
| #126 | Updating with stale package indexes could leave new dependencies unresolved | `test/test-unified-update.py` checks refresh ordering and rejects a failed refresh before dependency resolution or the package transaction. Passed in WSL for APK and IPK. |
| #126 | An unsatisfied dependency could reach the install transaction | `test/test-unified-update.py` checks dependency preflight failure and that the transaction is never started. Passed in WSL for both package managers. |
| #126 | A successful package command could be reported as a successful update while the old version remained installed | `test/test-unified-update.py` checks the stale-version failure. Passed in WSL for both package managers. |
| #126 | Progress could reach completion before installation succeeded | `test/test-update-check.js` checks the preparation, install, restart and finalization states and the completed download before installation. Passed in WSL. |
| #123 | Endpoint discovery could be treated as a working tunnel before the data path was ready | `test/test-aether-scan-lifecycle.js` checks that the endpoint is not applied while awaiting the tunnel or the HTTPS check. Passed in WSL. |
| #121 | Transparent routing could intercept router-local management sessions | `test/test-rules.sh` invokes the packet-level test for REDIRECT and TPROXY. IPv4, IPv6 and SSH/HTTP/HTTPS are cases of the same interception defect. Both modes passed in WSL network namespaces. |
| #138 | A failed migration could damage settings during upgrade | `test/test-package.sh` asserts settings recovery with both package hooks. Passed in WSL. |
| `13698b6` | Reopening the update page mislabeled installation and finalization as downloading | `test/test-update-check.js` checks phase labels after reopening. Passed in WSL. The RPC restart defect from this release was already counted above. |
| `13698b6` | Completion or failure left an update phase in the run directory | `test/test-unified-update.py` checks that the phase is cleared. Passed in WSL. |
| `af90f64`, following `c5119fb` | A registered RPC object could remain visible but fail real requests | `test/test-rpcd-reload.py` drives broken execution, validates repair and checks unchanged schema preserves the running service. Passed in WSL. |
| `af90f64` | A reload could retain descriptors in the next rpcd process | `test/live/rpc-health.sh` has an OpenWrt mode that checks descriptor stability across 20 reloads. That mode was not run in WSL. |
| `af90f64` | An older failed RPC response could overwrite a newer successful dashboard response | `test/test-status-freshness.js` checks response races. Passed in WSL. The stale cached display defect was already counted above. |
| `1d8e129` | Startup could continue after the user switched off the tunnel | `test/test-start-cancel.sh` checks termination, idle status and firewall cleanup across supported startup paths. Passed in WSL. Earlier stop fixes are not counted again for this symptom. |
| `e3be589` | Xray could reject fallback configuration without a JSON suffix | Existing config tests check configurations without geographic rules. The specific production fallback filename contract still needs a matching assertion. The ARM archive selection defect was counted above. |

### Review of the compound 5.7.24-r4 release

The release note and runtime diff for `b856d1a` yield the following
individual behaviors. The two startup and switching issues are tracked by
failure mode rather than by number of affected protocols or config types.

| Defect | Evidence found |
| --- | --- |
| DHCP-provided resolvers could bypass the tunnel | Current DNS tests exercise guarded startup and interception. The exact configured DHCP resolver case needs confirmation. |
| Leading-zero schedule fields could disable scheduled work | A matching clock fixture was not identified in the schedule test reviewed. |
| Subscription fetch ignored proxy versus direct selection | The reviewed fetch fixture verifies publication, with route selection still to check. |
| A login or error page could replace the saved subscription list | The reviewed source assertions do not establish preservation for an HTTP success containing an HTML error page. |
| A refused plain HTTP request could exclude a working candidate | Current probe tests exercise responsiveness. The exact rejected-request condition still needs to be matched. |
| Automatic switching could use a candidate measured against a stale list | Health tests check confirmation of the alternative and stale current route fingerprints. Coverage of the stale candidate-list condition needs confirmation. |
| An account-only replacement could skip a restart | `test/test-health.sh` asserts one restart when only the L2TP account changes. Passed in WSL with the locally installed Xray supplied as `RIG_XRAY`; the initial run without it failed before exercising replacement. |
| QUIC blocking missed IPv6 | The firewall test generates an IPv6 proxy configuration with QUIC enabled. The precise IPv6 rule assertion still needs to be checked. |
| A non-default direct-DNS port could be ignored | Later direct-DNS validation tests cover port parsing. End-to-end use of the supplied port still needs a matching assertion. |
| Escaped JSON Unicode could lose a name or password | The named config test currently supplies literal Unicode. An escaped input fixture is needed to establish direct coverage of this defect. |
| A sing-box Hysteria 1 import became Hysteria 2 and lost the password | `test/test-config.sh` checks the original protocol and authentication value. Passed in WSL. |
| Clearing traffic history could recount old bytes | A test that isolates this reset condition was not verified. |
| Traffic already recorded today could be overwritten by zero after reboot | `test/test-stats.sh` exercises initializing from the persisted daily row. Passed in WSL. |
| A core restart could lose bytes when counters reset | `test/test-stats.sh` exercises the counter reset and accumulation. Passed in WSL. |
| Hostname-based destinations could bypass the disabled server LAN-access setting | Older inbound server implementation was retired. An automated assertion for the original hostname path was not identified. |
| Concurrent selection operations could interfere | A matching lock-contention assertion for this fix was not verified. |
| A stopped selection could continue | Grouped with the later startup cancellation case above for the conservative count. |

These two tables add 30 distinct rows to the audit after the duplicate
cancellation row is removed. Sixteen have assertions verified in WSL,
one has an automated assertion requiring an OpenWrt run, and thirteen
require stronger or more direct evidence.

### Early-history inventory

The project shipped as ovpn before it was named Zirgozar. The following
bugs are from that ancestry and stay in the window. An unverified entry
is a counted defect with an open test-evidence check. Follow-up fixes are
grouped when they address the same failure.

| ID | Fixes | Distinct defect | Regression evidence |
| --- | --- | --- | --- |
| E01 | `cc00f83` | Installing with OpenWrt's xray-core failed on the shared binary path | Unverified. |
| E02 | `05879e9` | Starting the service blocked procd while probing candidates | Unverified. |
| E03 | `05879e9` | The UI showed disconnected while the requested selection was in flight | Unverified. |
| E04 | `19690e4` | Disconnect remained clickable during candidate measurement | Unverified. |
| E05 | `7d6b06e` | Release verification could accept packages missing LuCI files | The staged-package assertions check required modules and views in `test/test-package.sh`. Passed in WSL. |
| E06 | `ba41f30` | Installation or removal could hang behind a stranded procd lock | Unverified. |
| E07 | `941601d` | The first full probe batch waited for the long-lived core to exit | `test/test-probe.sh` exercises a full batch on a running core. Run and assertion review pending. |
| E08 | `dc6a16a` | LAN DNS bypassed the tunnel resolver | The redirect position and isolated DNS path have current firewall assertions. Trace the old code path before counting coverage. |
| E09 | `dc6a16a` | The transparent proxy let IPv6 leave untunnelled | Unverified for the original default IPv6 case. |
| E10 | `dc6a16a` | Reply traffic was intercepted again | `test/test-rules.sh` checks the generated reply-direction return. Passed in WSL. |
| E11 | `dc6a16a` | The shared bypass mark was ignored | `test/test-rules.sh` checks that the core mark is matched under the shared-byte mask. Passed in WSL. |
| E12 | `681b82f`, `2514ac3` | Rules could direct traffic to an unavailable tunnel | Group startup and cleanup variants pending comparison with the later Kill Switch behavior. |
| E13 | `7f9a7f3` | The DNS outbound used UDP on servers that could only carry TCP | Unverified for the original DNS outbound path. |
| E14 | `7f9a7f3` | Reboot erased the chosen server from tmpfs | Unverified. |
| E15 | `7f9a7f3` | Interrupted probes left a test instance holding the ports | Unverified. |
| E16 | `7f9a7f3` | The firewall proceeded when policy route setup failed | Unverified. |
| E17 | `7f9a7f3` | A false tail condition under `set -e` ended LAN-device collection | Inspect the paired loop changes before closing the count. |
| E18 | `7f9a7f3` | Connect repeated the measurement just completed on page open | Unverified. |
| E19 | `4d79de8` | An all-failed survey showed a green Ready progress bar | Unverified. |
| E20 | `4d79de8` | Starting a new background survey briefly displayed the previous failure | Unverified. |
| E21 | `c2462de` | The startup hook waited for a listening process before procd could launch it | Unverified. |
| E22 | `4a67010` | A live listener could be missed by the single IPv4 procfs check | Unverified. |
| E23 | `89abd3c` | The UI reported connected when the core ran but interception rules were absent | The package check exercises the current failure path. Confirm equivalence with the original status predicate before counting coverage. |
| E24 | `89abd3c`, `3472554` | QUIC blocking failed because its rule ran in the wrong hook | Group the invalid reject and later unreachable forward rule under the same switch failure. `test/test-rules.sh` checks prerouting placement before interception and verifies the forward rule is absent. Passed in WSL. |
| E25 | `89abd3c` | The autostart setting did not update the boot symlink | Unverified. |
| E26 | `19a0747` | Core validation lacked the configured geo asset path, preventing startup with the country split | `test/test-core-check.sh` supplies the expected asset directory to the validation stub. Passed in WSL. |
| E27 | `3472554`, `6335a51` | An inactive competing proxy still triggered a warning | Group the empty table and stale stored warning until their current checks can be matched separately. |
| E28 | `6335a51` | The theme overrode the transparent background of traffic rings | Unverified. |
| E29 | `563f4c2` | Numeric Xray counters were interpreted as permanent zeroes | `test/test-stats.sh` checks quoted and numeric values. Passed in WSL. |
| E30 | `563f4c2` | The download helper overwrote the installer's temporary path | `test/test-package.sh` verifies that the called download helper leaves the caller's path and URL variables intact. Passed in WSL. |
| E31 | `9214e6f` | The live list CI check still used the path from before the project rename | Unverified. The step's original failure was masked by its optional network-check status. |
| E32 | `1a153fa` | After fresh installation, rpcd could return success before registering the interface | `test/test-rpcd-reload.py` checks delayed registration and controlled recovery. Group with the already counted `13698b6` registration/restart defect for the conservative count. |
| E33 | `0747731`, `31abf3d` | Bounded router operations silently did nothing when timeout was unavailable or a broken BusyBox link | `test/test-package.sh` checks both absence and broken-applet cases, including watchdog execution. Passed in WSL. |
| E34 | `ad10024` | Clash and Hysteria YAML files were treated as link lists and produced no nodes | `test/test-config.sh` passes YAML profiles into the parser. Passed in WSL. |
| E35 | `6826548` | Release verification still targeted the replaced LuCI Status page | The current package check asserts shipped views. Group with E05 for the conservative count until the independent old path assertion is identified. |
| E36 | `f21d7e4` | Browser and touch combinations could not reorder routing rows using the drag handle | A current keyboard reordering test is insufficient to establish the pointer regression. |
| E37 | `f58a91c` | An already cached resolver address matched the LAN reservation and stayed outside the desired routing path | `test/test-acl.sh` checks the special reserved-range redirect. Passed in WSL. |
| E38 | `8f1dded` | Saving an unrelated setting restarted an active tunnel | Locate the config reload classification and runtime assertion. |
| E39 | `8f1dded` | Generated package hooks substituted away the watchdog's runtime arguments | The current generated postinstall test verifies shell syntax and RPC verification. A fixture for argument preservation is still needed. |
| E40 | `5f638f6` | Xray refused trial configuration files named with a non-JSON suffix, so saves did not apply | Group with the filename-contract issue in `e3be589` if both paths use a shared validator. They are separate call paths in the fixes reviewed so far. |
| E41 | `9424153` | When version probing yielded an empty version, core selection lost the executable path | The commit documents a historical failing test. Locate the exact test and check current applicability. |
| E42 | `048bd8a` | An older Xray stable build was offered as an update to a newer prerelease | Current version tests check ordering. The original stable/prerelease scenario still needs a direct match. |
| E43 | `604cf51` | Browsers kept incompatible UI scripts after an update | `test/test-ui.js` covers fingerprint-based refresh, including a one-time reload for an update. Passed in WSL. Keep separate from equivalent-version reload loops. |
| E44 | `5676501` | Installing sing-box could exhaust RAM while holding its archive and unpacked binary | Unverified. |
| E45 | `5676501` | MIPS could receive a sing-box archive that required an unavailable hardware FPU | Unverified for MIPS. Existing ARM soft-float tests are different. |
| E46 | `5676501`, `72fe0b5` | The GitHub API could prevent core release discovery for routers on a shared exit | Group release discovery fallback while tracing both sites and tests. |
| E47 | `c7f1949`, `2d9d1d2` | The DNS selector lost a custom address after choosing another address | The DNS-form test covers custom DoH retention and selection. Check the original plain-DNS path separately. |
| E48 | `9f23627` | The core tile labeled the running LX engine as official sing-box | Unverified for the original runtime marker. |
| E49 | `f8cf07b` | Removing a DNS item could remove a built-in or the manual-entry option | Unverified for built-in choices. |
| E50 | `04dc215` | WireGuard profile generation could require kernel TUN support on routers using userspace WireGuard | Unverified for startup on a kernel without TUN. |
| E51 | `077aa0c` | A TCP test failure was presented for a usable UDP-only node | Unverified. The later WireGuard latency display change does not add another bug to this count. |
| E52 | `46a1a2b` | sing-box installation selected a 64-bit glibc archive on musl-based OpenWrt routers and failed to execute | `test/test-core-check.sh` checks ARM floating-point fallbacks but not the sing-box 64-bit musl archive mapping. Uncovered. GitHub issue [#3](https://github.com/dreamboxone/zirgozar/issues/3) reports the installation failure and points to the 2.0.36 fix. |
| E53 | `a78584f` | A test-core failure partway through a large measurement could leave partial results looking like a valid server ranking | No regression test kills the test core mid-measurement and asserts the partial ranking is rejected or clearly marked untrustworthy. Uncovered. |
| E54 | `aad2f73` | A configuration path containing spaces could be split into multiple core command arguments | Current core tests use paths without spaces and do not assert argument boundaries. Uncovered. |
| E55 | `2c936b2` | Resolver and service configuration fingerprints used MD5, allowing a changed configuration to be mistaken for an unchanged one under a collision | `test/test-dns.sh` checks the split-file SHA-256 name, but does not check the resolver watcher and procd service fingerprints. Uncovered for those call sites. |

The initial source and packaging commits (`f4984a4`, `4cd084b`) are
baseline implementations. The net diff of `29b2b5d` is decomposed below;
its runtime defects are deduplicated against this early-history table.

### Passwall+ and Zirgozar transition releases

| ID | Fixes | Distinct defect | Regression evidence |
| --- | --- | --- | --- |
| P01 | `61f259e`, `b856d1a` | Restarting the router replaced the current day's persisted totals with zero | Duplicate of the reboot case listed under 5.7.24-r4. |
| P02 | `89abd61` | A read-only LuCI grid cell prevented node test buttons from rendering | Current node UI tests need to be matched to the cell rendering case. |
| P03 | `4f239e2` | Clearing the runtime log fell back to the system log and showed the old lines again | `test/test-ui.js` checks the clear action; the empty-log fallback assertion is still needed. |
| P04 | `3e7db39` | Bundled obsolete Xray was preferred and failed large XHTTP transfers | Current core checks exercise preference and successful config probes, with the original transfer failure still to verify. |
| P05 | `b4da8b5` | A WebP logo was served as a download instead of rendering on the router | The feature was later replaced with a static logo. An automated assertion for the defect has not been located. |
| P06 | `34e087f` | File selection inserted profile text without marking the input changed, so Save did nothing | Need an assertion for the file-selection-to-save path; file parser fixtures alone do not exercise it. |
| P07 | `b0484b7` | Passing an OpenVPN profile through BusyBox and shell pipelines flattened certificate/key line breaks | The original translation path was later replaced. Need to match the current profile renderer's assertions to preservation of multiline PEM blocks. |
| P08 | `622e41e` | AmneziaWG profiles were treated as ordinary WireGuard, losing protocol parameters and failing to connect | Locate the exact importer and generated-outbound assertions across the later AmneziaWG follow-ups. |
| P09 | `46a1a2b` | The updater chose a dynamically linked sing-box build that could not execute on OpenWrt | Architecture tests alone do not establish the static archive selection for these architectures. |
| P10 | `46a1a2b` | ACL rules for interface names unknown to netifd or the base firewall had no effect | `test/test-acl.sh` includes the interface-only match and routing-jump assertions. Passed in WSL. |
| P11 | `46a1a2b` | Router-local proxy rules intercepted Tailscale's own marked traffic | Need a matching local output-chain marker test. |
| P12 | `46a1a2b` | Manual subscription fetch appeared to do nothing when manual-only mode hid all fetched nodes | Need a test of the user action and source mode together. |
| P13 | `004f672`, `16f0fb5` | The node page was missing from an OpenWrt package build path | `test/test-package.sh` checks the node view in the staged package. Passed in WSL; the shunt page below is a different missing file. |
| P14 | `004f672` | Add navigated away before a node section existed | Current Add flow later changed again. Need to match a regression that exercises Add with no pre-existing section. |
| P15 | `b37aed3` | Use changed only the measured choice, so a fixed configured node overrode it | `test/test-nodes-reload.sh` checks that choosing a subscription node saves the original node and requests reload. Passed in WSL. |
| P16 | `1066f91` | A candidate tag collision marked the first list row in use instead of the selected node | The current runtime identity tests do not alone prove that the rendered candidate row is correct. |
| P17 | `753e236` | A subscription choice resolved to the first look-alike instead of the exact selected variant | `test/test-sources.sh` checks that the choice reference contains the resolving fingerprint. Resolution when multiple candidates share display fields still needs direct evidence. |
| P18 | `8491b8a` | Applying a node twice could queue multiple reloads | Already counted with #126's same-active-selection path. |
| P19 | `8491b8a` | Default remote DNS could fail through nodes using the affected Cloudflare transport | Configuration defaults have since changed. Need an assertion that exercises the default resolver route with this transport. |
| P20 | `a91b74d` | When a chosen subscription entry disappeared, fallback could take an unusable variant | Distinct from P17, which concerns an existing exact candidate. Need automated tied-candidate fallback evidence. |
| P21 | `c3e67b6`, `604cf51` | Cached browser scripts could survive a router-side UI update | Duplicate of E43. The later fingerprint path expanded the fix to edits that did not bump the version. |
| P22 | `2185227` | A table refresh could erase a pending measurement before the result arrived | Need a test that refreshes between request dispatch and reply. |
| P23 | `994c4f3` | An older Zirgozar build was presented as an application update | `test/test-versions.sh` rejects a larger revision of an older version. Passed in WSL. Separate from Xray's release-list issue. |
| P24 | `de68cd0`, `e0d9519` | Automatic Xray selection preferred Patterniha over official Xray | Already counted under the later stale Patterniha path. The current core check confirms the official preference and permitted fallback. |
| P25 | `3142610` | A TPROXY rule without a listening core let matched traffic leave directly | `test/test-rules.sh` verifies every generated TPROXY rule has a matching drop guard. Passed in WSL. Separate from E12's rules that stranded traffic in a dead tunnel. |
| P26 | `04ba976` | Vwarp rejected registration when supplied an empty noize preset | `test/test-config.sh` verifies off-mode Vwarp arguments omit noize; the registration invocation needs a direct match. |
| P27 | `1f27b52` | Probing always used Xray, even when the tunnel used sing-box | `test/test-probe.sh` asserts actual sing-box execution with a configured sing-box binary. This case was not rerun here. |
| P28 | `1f27b52` | Parser failed to carry a valid REALITY verification parameter or omit an invalid one | `test/test-config.sh` checks the valid and invalid parameter cases. Passed in WSL. |
| P29 | `b4c5adb` | Imported OpenVPN profiles omitted the legacy cipher fallback required for an explicitly approved old server | `test/test-config.sh` checks the generated cipher offer and fallback after explicit approval. Passed in WSL. |
| P30 | `b4c5adb` | Removed or platform-specific directives made OpenVPN reject imported profiles | `test/test-config.sh` checks removal of unsupported directives and retention of the supported certificate name check. Passed in WSL. |
| P31 | `b4c5adb` | OpenVPN endpoint lookups depended on the tunnel being started | `test/test-config.sh` verifies each OpenVPN endpoint is routed to the direct resolver. Passed in WSL. |
| P32 | `c87268d` | The Nodes and Subscriptions RPCs returned invalid JSON before lists existed | `test/test-package.sh` calls both RPC handlers and checks exact empty JSON, then tests an existing list. Passed in WSL. Both handlers failed for the same missing-input-file mechanism. |
| P33 | `c87268d` | A slash following the port stopped supported link types opening in the structured editor | Need exact structured editor assertions for the affected Hysteria2 and Shadowsocks URLs. |
| P34 | `16f0fb5` | The shunt view was missing from both packaging paths while referenced by the LuCI menu | `test/test-package.sh` checks the staged shunt view and the menu entry. Passed in WSL. |
| P35 | `a3d640d`, `2c50408`, `6995d45` | Config form failed to render when optional node or checkbox lists were empty | `test/test-ui.js` covers missing and empty checkbox choices and normal populated choices. Passed in WSL. Count the upstream fix, merge follow-up and release once for the checkbox rendering failure. |
| P36 | `71b4e82` | Creating a shunt rule with a Persian display name failed the identifier restriction | `test/test-complete-forms.js` drives the actual Add action, checks the generated safe ID, and retains the Persian display name. Passed in WSL. |
| P37 | `548accd` | Update comparison did not recognize a newer package revision with the same base version | `test/test-versions.sh` checks same-base revision ordering. Passed in WSL; P23 covers the separate older-base case. |
| P38 | `a3d640d` | The Persian shunt heading showed the bilingual title in the wrong direction | `test/test-shunt-view.js` verifies RTL heading and separately directed core names. Passed in WSL. This is separate from Persian names on newly created rules. |

### 5.7.19–5.7.24 follow-ups

| ID | Fixes | Distinct defect | Regression evidence |
| --- | --- | --- | --- |
| Q01 | `eab6494`, `6236e7b` | Switching off every subscription could leave no candidates even with enabled manual configurations | Group with the manual fallback defect already counted under `6236e7b`. |
| Q02 | `eab6494` | A removed source could survive in the previous candidate files | Group with Q06 where the observable failure is stale disabled or removed entries. Do not group with the independent stale rejection-tag defect. |
| Q03 | `e3f212b` | Turning off Aether fragmentation passed an unsupported switch and stopped the core | `test/test-aether.sh` rejects the old switch, runs the configured core, and checks the supported disable mechanism. Passed in WSL. |
| Q04 | `e3f212b` | Turning off the bundled Psiphon server list sent an unsupported core option | `test/test-aether.sh` rejects the old switch and exercises disabled bundled-list launch. Passed in WSL. Count separately because independently selecting this setting could break launch. |
| Q05 | `013f128` | Visiting Basic Settings could request a page reload before the first version fingerprint was established | Group with `31d0b68` only if the diff shows the same version refresh fault; check the initial-visit case separately in the meantime. |
| Q06 | `4e875b3`, `eab6494` | Disabled subscription candidates remained selectable because the list was rebuilt before the configuration commit | Need an assertion for the save/commit/rebuild order, beyond tests that start with an already-disabled subscription. |
| Q07 | `4e875b3`, `678e37e` | Out-of-space feedback appeared on the home page and outlived the failed update instead of clearing with the install row | Need matching error-channel assertion. The two releases address the same feedback issue. |
| Q08 | `9abb3c2` | The automatic Xray update could offer a prerelease | `test/test-update-check.js` includes prerelease candidates and checks that automatic Xray updates expose stable releases only. Passed in WSL. Distinct from P23's older Zirgozar app offer. |
| Q09 | `9abb3c2` | sing-box without Geoview silently lost configured geo routing or ad blocking | Verify dependency bootstrap and resulting active configuration. |
| Q10 | `9abb3c2` | Installing a selected Xray version did not make it the configured/running executable | Need the version-install-to-path-to-running-core assertion. This differs from Q20, which loses the UI dropdown value before installation. |
| Q11 | `5598576` | A DoH endpoint without a supplied IP depended on itself for DNS bootstrap | `test/test-encrypted-dns.sh` rejects a hostname-only endpoint without calling direct bootstrap. Passed in WSL with Xray and sing-box. |
| Q12 | `c2e5aaf`, `87816b2` | Dependency failure showed a raw package manager message instead of identifying incompatible firmware or missing kernel feed | `test/test-package-install.sh` checks both the index failure diagnostic and the missing kernel feed path while still trying available packages. Passed in WSL. Group the diagnostic follow-ups for this failure. |
| Q13 | `721f65d` | Missing kmods feed stopped installs even when the matching official feed was available | `test/test-package-install.sh` exercises missing/commented/stale feed repair and refuses an untrusted repair. Passed in WSL. |
| Q14 | `78dd287` | A truncated sing-box stream could be accepted as a binary and abort installation | Need a failed first download and validated retry for the sing-box streaming path. This is separate from the SDK retry. |
| Q15 | `cfd71be` | Sniffing rewrote destination addresses by default even when names were needed only for routing | `test/test-config.sh` checks the default routing-only behavior. Passed in WSL. |
| Q16 | `3f55527`, `c34a738` | Default BitTorrent filtering could drop misclassified unrelated UDP traffic | `test/test-config.sh` checks absence by default and the block rule when explicitly enabled. Passed in WSL. Count the fix and release once. |
| Q17 | `3b25b57`, `f5d40ee` | Some TCP traffic using the original default interception mode stalled in affected apps | `test/test-config.sh` checks REDIRECT is the unset/default TCP mode and TPROXY is generated only when explicitly selected. Passed in WSL. |
| Q18 | `f5d40ee` | A stale firewall check blocked publication after the default changed to REDIRECT | `test/test-acl.sh` checks filtering-range TCP routing for the supported modes in place of assuming only TPROXY. Passed in WSL. This is a pipeline fault rather than another app traffic failure. |
| Q19 | `d7308d4` | Applying a supported config failed when only the existing running core was tested | Core checks exercise fallback selection; a live reload regression linking rejected running core to accepted alternate still needs confirmation. |
| Q20 | `b5a5942` | Re-rendering the core update row reset the selected Xray version | `test/test-update-check.js` changes the Xray version, rerenders the row, and checks the requested version persists. Passed in WSL. |
| Q21 | `ca316fb` | Entering the same manual node twice added duplicates | `test/test-sources.sh` checks duplicate detection within the permitted actual node scope. Passed in WSL. |
| Q22 | `ca316fb` | Entering the same subscription URL twice duplicated the subscription | The import-file suite deduplicates URLs. Need to check coverage of the original direct add path separately. |
| Q23 | `289afa2` | Package upgrade replaced a manually installed Xray version | Match package upgrade fixture to existing selected binary preservation. |
| Q24 | `289afa2` | Update buttons could remain active before the backend job became visible | `test/test-update-check.js` checks the button is disabled immediately after click and remains disabled on a redraw before the job appears. Passed in WSL. |
| Q25 | `2cfadf4` | Stale PPP routing state after a power loss could prevent the next L2TP/PPTP/SSTP connection | Need stale-versus-live route cleanup test. |
| Q26 | `6de87eb`, `d5c07e3`, `0d97b5f` | Tunnel restart temporarily removed DNS protection | Group resolver drop-in, client redirect, and direct-to-tunnel variants under the same restart lifecycle defect. Check restart assertions for each mode and backend. |
| Q27 | `d5c07e3`, `0d97b5f` | A forwarding exception could bypass the guard for an upstream resolver on WAN | Group public and private-on-WAN variants of the same forwarding-exception flaw. Need a rule assertion that distinguishes actual LAN reachability from address scope. |
| Q28 | `d5c07e3` | Failed dnsmasq restart left the drop-in on disk but did not activate it or cause a retry | Match retry and runtime resolver identity checks in the current DNS fixture. |
| Q29 | `d5c07e3` | Updating the iptables DNS policy temporarily removed its protection | Need an assertion over the chain update sequence; inspecting the final chain does not observe the transient. |
| Q30 | `0d97b5f` | DNS-over-TCP worker processes caused a spurious dnsmasq restart | Match a fixture with primary procd process plus disposable worker to the unchanged guard case. |
| Q31 | `031c32c` | An established DNS connection could survive the addition of a redirect and continue on the previous path | Need the connection-lifecycle case. A fresh socket test cannot cover this. |
| Q32 | `00c856d` | Installing a required strongSwan plugin did not make it available to an already-running daemon | `test/test-deps-install.py` now runs the production install function with an active and inactive charon fixture and checks restart happens only for an active VICI socket. Passed in WSL. |
| Q39 | `e487312` | Backup creation could time out or exhaust router memory while compressing large routing data | `test/test-backup.sh` exercises creation, restoration of current and packed legacy backups, and inclusion of routing and Aether data. Passed in WSL. |

### Release-note cross-check: 5.8–5.9

I compared the non-English and English release notes against the underlying
release commits and the current tests. Repeated release notes describe the
same fix and are grouped here. New features and layout-only changes are not
bugs. Rows that refer to a defect already listed above are marked as
duplicates and do not increase the denominator.

| ID | Fix | Distinct defect | Regression evidence |
| --- | --- | --- | --- |
| R01 | `5d35721` | Save & Apply could leave the All nodes cache stale, including with a fixed node or disabled service | `test/test-nodes-reload.sh` checks rebuild after add/delete for enabled and disabled service. Passed in WSL. |
| R02 | `5d35721` | Deleting the last node left a stale non-zero count | `test/test-nodes-ui.js` checks an empty list resets the count in both languages. Passed in WSL. |
| R03 | `15328e7` | Missing Russian and Chinese JavaScript modules made the installed interface return 404 | `test/test-package.sh` checks every application module in the staged package; `test/test-i18n.js` checks both catalogs. Passed in WSL. |
| R04 | `c5119fb` | Repeated rpcd reloads leaked file descriptors until requests returned Unknown error | Duplicate of D11 (`af90f64`): avoiding reloads and closing inherited descriptors address the same reload leak. The live OpenWrt assertion has not been run for this audit. |
| R05 | `6c1f7c3` | IKEv2 import rejected unpadded URL-safe CA encoding | Duplicate of the corrected `6c1f7c3` row in Additional verified fixes. |
| R06 | `4bdf157` | Common IKEv2 intermediate issuers were unavailable offline when the remote server omitted them | Duplicate of the added `4bdf157` row in Additional verified fixes. |
| R07 | `ca25636` | A remote DNS response could expose an excluded/private address instead of dropping poisoned answers | `test/test-encrypted-dns.sh` runs Xray against clean, poisoned and mixed answer fixtures. Passed in WSL. |
| R08 | `4c586a1` | DNS interception did not cover plain DNS over IPv6 | `test/test-dns.sh` checks the IPv6 LAN redirect and router output guard. Passed in WSL. |
| R09 | `4c586a1` | IPv6 node DNS endpoints and custom ports were parsed incorrectly | `test/test-encrypted-dns.sh` checks IPv6 DNS endpoints and both default and custom ports. Passed in WSL. |
| R10 | `4c586a1` | Lease names lost the search domain of their own dnsmasq instance | `test/test-dns.sh` checks imported DHCP names keep the correct instance domain. Passed in WSL. |
| R11 | `4c586a1` | sing-box remote DNS generation lost a configured per-resolver query strategy | `test/test-encrypted-dns.sh` checks the emitted strategy for both resolver classes. Passed in WSL. |
| R12 | `4c586a1` | sing-box remote DNS generation omitted the configured EDNS Client Subnet | `test/test-encrypted-dns.sh` checks the generated client-subnet rule and exercises it through real sing-box. Passed in WSL. |
| R13 | `4c586a1` | sing-box did not filter an excluded address returned by the encrypted resolver | `test/test-encrypted-dns-live.py` checks poisoned and mixed answers through real sing-box. Passed in WSL. |
| R14 | `3440d2e` | Standalone sing-box generation used a DNS schema incompatible with current sing-box | `test/test-encrypted-dns.sh` validates generated fields and runs sing-box `check` for TLS, DoH, DoQ and HTTP/3. Passed in WSL. |
| R15 | `db12afa` | A multiline or leading-blank WireGuard outbound could break Xray startup | Duplicate of the selected WireGuard outbound row in Additional verified fixes. |
| R16 | `db12afa` | An invalid selected outbound could reach tunnel startup without a clear preflight rejection | Parser tests reject invalid outbounds but do not assert selected-outbound preflight. Uncovered for the audit percentage. |
| R17 | `db12afa` | A core configuration failure could omit the underlying error from status | `test/test-core-check.sh` retains the core error text, but does not assert the selected-node UI status. Uncovered for the audit percentage. |
| R18 | `db12afa` | A failed enabled-tunnel start could remove DNS isolation | DNS startup failure tests cover resolver failures, not a core-start failure in the same lifecycle. Uncovered for the audit percentage. |
| R19 | `db12afa` | On-demand package-index refresh could contend with an active package installation | Package transaction tests cover lock refusal but not the refresh-versus-install race. Uncovered for the audit percentage. |
| R20 | `effd203` | A sing-box-lx 1.14 upgrade could misconvert saved compatibility settings | `test/test-lx-config.py` checks saved options convert to the current 1.14 output. Passed in WSL. |
| R21 | `v5.9.18-r2` | Selecting a balancing node could leave the previous tunnel active | `test/test-balancing.sh` checks worker cleanup when returning to ordinary nodes, but does not assert balancing-node selection retires the prior tunnel. Uncovered for the audit percentage. |
| R22 | `v5.9.19-r1` | Package-managed OpenVPN and HAProxy reinstalls could fail or omit progress | `test/test-package-install.sh` covers OpenVPN dependency failure, not successful OpenVPN and HAProxy reinstall flows. Uncovered for the audit percentage. |
| R23 | `effd203` | A package upgrade could replace administrator-added DNS rebind exceptions with the built-in list | No upgrade fixture asserts that pre-existing custom exceptions survive. Uncovered for the audit percentage. |
| R24 | `v5.9.19-r1` | IKEv2 could report ready after session setup without verified traffic, and did not retry a silent first session | `test/test-ikev2.sh` checks a silent first session reconnects and requires incoming traffic. Passed in WSL. |
| R25 | `v5.9.29-r2` | With no saved client encrypted-DNS policy, the effective default could diverge from traffic rules | No assertion for the unset-policy behavior was identified. Uncovered for the audit percentage. |
| R26 | `v5.8.19-r2` | Concurrent manual IKEv2 URL tests could fail immediately instead of waiting for the active tunnel test | `test/test-ikev2.sh` holds the test lock and checks the documented wait result for the competing URL test. Passed in WSL. |
| R27 | `v5.9.12-r1` | Editing a local DNS record did not reload the isolated resolver instance | `test/test-dns.sh` changes a local CNAME and checks the resolver instance updates without stopping its watcher. Passed in WSL. |
| R28 | `v5.9.12-r1` | An invalid DNS port could be applied before DNS or DHCP validation rejected it | `test/test-dns.sh` checks invalid resolver and core ports are rejected before any DNS or DHCP action. Passed in WSL. |
| R29 | `v5.8.13-r4` | Opening a mobile router theme menu could be intercepted as application navigation and reload the LuCI document | `test/test-navigation.js` checks menu hash changes do not reload or remount the view. Passed in WSL. |
| R30 | GitHub issue [#14](https://github.com/dreamboxone/zirgozar/issues/14) | The dashboard could report site checks failed while the tunnel was usable | `test/test-status-ui.js` checks URL response rendering, but does not combine a connected tunnel with the reported failure. Uncovered. |
| R31 | GitHub issue [#18](https://github.com/dreamboxone/zirgozar/issues/18) | Saving a configured WireGuard server through the form could appear to do nothing | The current form suite does not exercise the server form's Save and Apply path. Uncovered. |
| R32 | `v5.8.12-r6` | Locating imported nodes repeatedly reparsed profile files and delayed navigation on routers | `test/test-navigation.js` checks navigation and polling behavior, but does not assert profile parsing is cached or bounded. Uncovered. |

### Compound security merge #54

The merge `9be7a54` includes the server migration changes from `ac89f64`.
These are separate failure cases in the legacy WireGuard migration and
runtime schema guard. Its migration tests are part of
`test/test-server-wireguard.py`, which passed in the reviewed WSL suite.

| Fix | Distinct defect | Regression evidence |
| --- | --- | --- |
| `ac89f64` | Moving from legacy server settings to the current schema could lose valid WireGuard server and client peer settings | `test/test-server-wireguard.py` checks the migrated address, keys, port, LAN policy and generated peer. Passed in WSL. |
| `ac89f64` | A failed UCI migration could partially replace or destroy the original server configuration | `test/test-server-wireguard.py` injects UCI set, commit and read failures and checks the original file and temporary directory state. Passed in WSL. |
| `ac89f64` | Multiple legacy WireGuard servers could be resolved ambiguously during migration | `test/test-server-wireguard.py` checks migration refusal and preservation of all legacy settings. Passed in WSL. |
| `ac89f64` | Invalid legacy WireGuard keys could be committed into the new server configuration | `test/test-server-wireguard.py` checks invalid keys prevent migration and preserve the original configuration. Passed in WSL. |
| `ac89f64` | A retired or unknown server schema could still be used to generate a running server configuration | `test/test-server-wireguard.py` checks retired and unknown schema values are rejected. Passed in WSL. |

### Compound rewrite merge #1

I reviewed the net diff of `29b2b5d` and its seven topic commits. The
status predicate defect is already represented by E23; its current RPC
regression is exercised by `test/test-connectivity.sh`. Server selection,
Iran split routing, and the traffic accounting page are features of the
rewrite, not additional fixed bugs. Two independent regressions remain in
the census:

| Fix | Distinct defect | Regression evidence |
| --- | --- | --- |
| `7e36a80` | A start with no chosen server waited for the full startup timeout and logged a misleading tunnel failure | No test invokes `service_started` with no opened instance and checks that it returns immediately. Uncovered. |
| `7e36a80` | The UI RPC's hard-coded version could disagree with the version in the built package | `test/test-package.sh` checks package metadata and the UI build fingerprint, but not the RPC-reported version. Uncovered. |
| `7e36a80` | The progress bar changed meaning between the handshake prefilter and URL-test pass without identifying which measure was running | `test/test-probe.sh` checks both measurement passes but no UI assertion verifies the phase label and denominator stay aligned. Uncovered. |
| `a78584f` | A failed probe-core process could leave only early responses, falsely implying the remaining servers were unreachable | No test simulates the probe core exiting mid-batch and checks that the partial server results are not silently trusted. Uncovered; grouped with E53 in the denominator. |

The earlier **113 covered** figure was incorrect and has been retired.
The corrected arithmetic is recorded after the source and issue cross-checks
below; unresolved regression assertions stay in the denominator.

### GitHub issue cross-check

I also queried issues created and closed in the assessment window. These
reports do not add a second count when they describe a fix already in the
tables. Closed requests that were feature requests, user configuration
questions, or reports without enough information to establish a distinct
fixed defect are identified below rather than silently treated as bugs.

| Issue | Finding | Census treatment |
| --- | --- | --- |
| [#2](https://github.com/dreamboxone/zirgozar/issues/2) | ACL omitted an interface used by a direct routing rule, reported for Tailscale | Same fix family as P11 (`46a1a2b`); the current ACL tests do not assert that an ACL-only interface enters firewall input matching. P11 remains uncovered. |
| [#3](https://github.com/dreamboxone/zirgozar/issues/3) | sing-box installation failed; the close comment points to version 2.0.36, whose changes include 64-bit musl artifact selection | Counted as E52. The architecture selection fix is identifiable, but its 64-bit sing-box mapping lacks an assertion. |
| [#4](https://github.com/dreamboxone/zirgozar/issues/4) | Subscription nodes were fetched but hidden because the configured source policy was manual-only | Excluded: maintainer reply identified the active setting; no product defect was established. |
| [#5](https://github.com/dreamboxone/zirgozar/issues/5), [#11](https://github.com/dreamboxone/zirgozar/issues/11) | Two reports about importing complex XHTTP/REALITY share links; #11 reopens the same report with MLDSA and XHTTP settings | One report sequence, not two bugs. `test/test-config.sh` exercises BusyBox imports, long REALITY verification keys and XHTTP settings. Mapped to the parser coverage in `e872b8e`; no additional denominator row. |
| [#13](https://github.com/dreamboxone/zirgozar/issues/13) | All nodes stayed stale after deleting a node | Duplicate of R01/R02. |
| [#14](https://github.com/dreamboxone/zirgozar/issues/14) | Dashboard site checks showed failure while the tunnel was usable | Counted as R30; the specific connected-tunnel regression remains uncovered. |
| [#16](https://github.com/dreamboxone/zirgozar/issues/16) | Long generated Iran DNS rules made dnsmasq reject the resolver configuration | Duplicate of `3810b90`; `test/test-dns.sh` checks the long-domain case. |
| [#18](https://github.com/dreamboxone/zirgozar/issues/18) | Saving a WireGuard server form appeared to do nothing | Counted as R31; current tests do not exercise that UI save path. |
| [#19](https://github.com/dreamboxone/zirgozar/issues/19) | Hysteria2 connected to the provider but stalled in Zirgozar; the reply attributes resolution to DNS | Duplicate of the tunnel-endpoint DNS protection defect `cd487b2`; its local fallback and failure cases are checked in `test/test-tunnel-endpoints.sh`. |
| [#20](https://github.com/dreamboxone/zirgozar/issues/20) | Turning off the main switch during tunnel startup blocked stop behind procd and left services reconnecting | Duplicate of the startup cancellation row in Decomposed merges and releases; `test/test-start-cancel.sh` passed in WSL. |
| [#21](https://github.com/dreamboxone/zirgozar/issues/21) | Aether share-link import allegedly leaked DNS | Maintainer could not reproduce the report; no distinct fix was identified. Excluded from the fixed-defect denominator. |
| [#22](https://github.com/dreamboxone/zirgozar/issues/22) | Share-link and subscription parsing failed on OpenWrt with “nothing that looks like a server link” | Duplicate of the BusyBox awk import defect `e872b8e`; current parser tests cover BusyBox share links and subscriptions. |
| [#23](https://github.com/dreamboxone/zirgozar/issues/23) | A request links to a Telegram post; the reply says version 5.9.17 | The linked post describes upstream Aether MASQUE SNI filtering and gives another SNI as a workaround. It is not a Zirgozar defect and is excluded. |
| [#125](https://github.com/dreamboxone/zirgozar/issues/125) | Anonymous WireGuard peers were omitted from the server config; the report also describes client egress bypassing Xray | Peer omission is duplicate of the #140 row. The separately described direct egress remains configured as `direct` in the reviewed server config and is not counted as a fixed bug. |

Issue #14 is counted as R30 because it reports a distinct dashboard failure;
its precise connected-tunnel scenario remains uncovered. The issue #125 egress behavior is not a regression candidate
for this fixed-bug census because the reviewed snapshot does not contain a
fix for it.

## Earlier review

Assessment window: 2026-06-20 through 2026-12-20. The criterion requires evidence at the **bug** level, not a percentage of pull requests. This review records the individual defects from each merged change; test-only formatting and fixture updates are not counted as new regressions.

| Merged PR | Defect or security behavior reviewed | Regression evidence in the change |
| --- | --- | --- |
| [#94](https://github.com/dreamboxone/zirgozar/pull/94) | Public installer signing-key download timeout | No test added in the original diff. Stage-one candidate now exercises actual `fetch_asset` with local command fixtures; verifies package/key call sites and checksum check retention. WSL at `e9019a6`: `python3 test/test-deps-install.py` passed, including the asset API path, timeout, missing assets and download failure. |
| [#91](https://github.com/dreamboxone/zirgozar/pull/91) | Missing GNU stat dependency | `test/test-deps-install.py`: both SDK and release dependencies include coreutils-stat. |
| [#89](https://github.com/dreamboxone/zirgozar/pull/89) | Tagged release publication skipped | `test/test-ci-scope.py`: release job explicitly depends on scope, build and package feed and checks successful dependencies. |
| [#64](https://github.com/dreamboxone/zirgozar/pull/64) | Native forwarding and split-rule behavior | The feature changes are excluded as new functionality. The disabled-country rules defect is counted at #64 above and checked by `test/test-country-routing.sh` (10 passed in WSL). |
| [#54](https://github.com/dreamboxone/zirgozar/pull/54) | WireGuard migration and server schema | Decomposed into five independently tested migration and validation defects in “Compound security merge #54”; `test/test-server-wireguard.py` passed in WSL. |
| [#50](https://github.com/dreamboxone/zirgozar/pull/50) | Weak Amnezia HTTPS key sizes | `tools/amnezia/main_test.go`: actual TLS connections using strong and weak leaf/root keys. |
| [#49](https://github.com/dreamboxone/zirgozar/pull/49) | Resolver and service configuration fingerprints | Counted as E55. The split DNS SHA-256 filename assertion passes, but resolver-watcher and procd fingerprint assertions are missing. |
| [#47](https://github.com/dreamboxone/zirgozar/pull/47) | Redeclared UI variables | `test/test-amnezia-ui.js`: import field belongs to current modal; reopening creates a fresh field. |
| [#46](https://github.com/dreamboxone/zirgozar/pull/46) | LuCI import binding and diagnostics | Reviewed net diff contains warning-check fixtures, reviewed translations and diagnostics; no separate user-facing defect fix beyond the already-counted modal fix in #47. |
| [#44](https://github.com/dreamboxone/zirgozar/pull/44) | BusyBox version-check variable leakage | `test/test-versions.sh`: caller selection and package manager preserved. |
| [#42](https://github.com/dreamboxone/zirgozar/pull/42) | Direct DNS tuple validation | Counted in Additional verified fixes; `test/test-encrypted-dns.sh` checks literal parsing, malformed values and leading-zero ports. |
| [#41](https://github.com/dreamboxone/zirgozar/pull/41) | Shell argument boundaries, DNS parsing and empty RPC inputs | The path-with-spaces defect is E54 and remains uncovered; direct DNS parsing is counted above; empty RPC lists duplicate P32. |

The merged PR review is reconciled against the first-parent history, release
notes and issue tracker. New features and reports that do not establish a
Zirgozar defect are excluded; multiple reports of one failure are deduplicated.

### Final first-parent commit cross-check

The final subject/diff pass checked the remaining fix-labelled commits and compound releases individually. README-only GitHub SSH guidance and the download badge workflow do not fix product defects. The r8 established-DNS connection regression is already Q31. The following distinct fixes add four rows:

| ID | Fix | Distinct defect | Regression evidence |
| --- | --- | --- | --- |
| E56 | `e0fa51d` | A malformed server name containing quoting or backslash characters could break the generated core configuration and node list | `test/test-config.sh` checks rejection while retaining IPv6 and underscore host cases. Passed in WSL. |
| E57 | `ab57af5` | Native LuCI theme colours made usage cards and button labels unreadable in light and dark themes | `test/test-ui.js` checks OpenWrt, Material light and Argon dark palettes. Passed in WSL. |
| E58 | `c14bb5a` | Busy actions showed LuCI's duplicate spinner beside the button label instead of indicating activity on the button icon | No direct assertion for the spinner suppression and icon state. Uncovered. |
| E59 | `f40b0d5` | Restore-defaults was styled as a persistent switch rather than a one-time confirmation checkbox | No direct settings-widget assertion. Uncovered. |

The final subject pass also reconciled `f837c72` theme/mobile changes with the theme and navigation coverage, `41fe69a` with the updater release label, `9d131e1` with Q31 and the already counted installer-button feature, and `89abd3c`/`4a67010` with E22–E24. `e549648` changes the test fixture to inspect router-local rules; it is not another product fix. The r12 layout improvements and r11 label changes do not identify additional independently fixed failures.

### Census result

At snapshot `92888dfef78bbba56bff77069c2f9e76aaf6c9e7`, the inventory has
**242 distinct defects** after removing 14 duplicate rows. **130** have a
passing automated regression assertion recorded in the inventory, and **112**
remain in the denominator without sufficient recorded automated evidence:

`130 / 242 = 53.72%`

The calculation starts with 256 defect rows: 18 in the first December table,
28 additional verified fixes, 3 nearby fixes without complete evidence, 14
decomposed release/merge fixes, 17 behaviors in the compound 5.7.24-r4
release, 162 E/P/Q/R entries, 5 defects from security merge #54, and 4
behaviors from merge #1, plus five first-parent reconciliation rows. It removes 12 E/P/Q/R duplicates (including the
R04/D11 reload-leak reconciliation), the
stopped-selection duplicate in the compound release, and the repeated
mid-measurement failure between E53 and merge #1. Duplicate rows do not
contribute to either the numerator or denominator.
The earlier claimed 82 covered E/P/Q/R entries was not
supported by the row classifications; only 60 explicitly record passing
evidence. The numerator is 46 + 16 + 5 + 60 + 3 = 130. Q01 is a duplicate of
the already counted manual-fallback defect and adds no second covered row.

The provisional recorded ratio is above 50%; final threshold compliance
still depends on the complete history and assertion review. Regression
coverage already added during
the audit remains in `test/test-update-check.js` (Q24) and
`test/test-deps-install.py` (Q32); both passed in WSL. Relevant audit tests
also passed in WSL: config 277/0, encrypted DNS 75/0, country routing 10/0,
and the server migration test. `test/test-navigation.js` and Go's Amnezia
TLS tests passed as well. This is a repository regression ratio, not an
official OpenSSF Silver result.
