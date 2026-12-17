# Test coverage and limitations / پوشش آزمون‌ها

Current merged evidence: [PR #111 coverage job](https://github.com/dreamboxone/zirgozar/actions/runs/49760858609/job/153295292186)
passed Go 606/668 statements (90.72%), Python build-tool statements 1132/1245
(90.92%) and branches 499/592 (84.29%), and LuCI statements 9162/9917 (92.38%)
and branches 6081/7540 (80.64%). These supersede the older scoped baselines
below. Shell/ucode coverage and a project-wide branch/input/functionality map
remain incomplete; `test_most` is not marked Met from these numbers alone.

The [Test coverage workflow](../../actions/workflows/coverage.yml) measures separate, explicitly scoped metrics on pull requests and pushes to master. Its job summary and `zirgozar-test-coverage` artifact contain the actual results. The release workflow continues to run its existing regression, fuzzing and live integration checks independently.

| Area | Metric | Evidence |
| --- | --- | --- |
| Amnezia Go importer | Statement coverage | Go's native race-enabled coverage profile; per-function text and HTML reports |
| AWK configuration parser | User-defined functions entered at least once | GNU awk profiles of the real parser under the configuration and deterministic fuzz suites; denominator includes all declared parser functions |
| LuCI JavaScript | Istanbul statement coverage and separate V8-observed function records | Full-source Node harnesses. The statement report includes every LuCI module in scope, with zero coverage for modules the harnesses did not load |
| Python build tools | Statement and branch coverage | coverage.py over the build directory using SBOM, CI scope, warning-policy and package-feed-index tests; other modules remain in the denominator |
| Shell, ucode, firewall and routing integration | Behavioral checks | Existing release and security workflows; no numerical source coverage is claimed |

The metrics have different denominators and must not be averaged into a single project percentage. Go statement coverage is not branch coverage. Parser function entry does not prove that every branch was exercised. The parser coverage run has no external cores; the ordinary release workflow retains its actual core checks. LuCI tests that evaluate extracted source fragments cannot be attributed reliably by this collector; even for full-source evaluations V8 may omit nested functions that were never compiled or reached. Browser rendering and actual OpenWrt hardware paths remain distinct.

The coverage workflow writes `luci-statements.json` using Istanbul and its locked dependencies in `.github/ci-coverage`. The V8 and Istanbul runs are separate so instrumentation does not change the V8 source offsets. Source fragments evaluated by some harnesses receive no statement credit. The new helper capture path evaluates the complete module, instruments exact original bytes before inserting a test-only callback, and preserves the original return. The callback has no counters and receives no V8 source attribution. The statement artifact also reports branch and function coverage with the same full-source denominator, and lists the original source ranges of uncovered statements and branch outcomes for every module. The consolidated suite includes BPF import, node loading, node selection and save fixtures, and the XDRIVE UI/parser regression with external-core startup disabled; the ordinary live integration checks remain independent. GNU awk is needed for the local parser fixture. Run the same suite as CI locally with `sh test/run-luci-coverage.sh /tmp/zirgozar-luci-coverage`. The local WSL run of candidate commit `a07aa8dc1e4d1752d832a89cab9da313e270654f` completed with 9,162/9,917 statements (92.38%) and 6,081/7,540 branches (80.64%). All 33 modules have attributable full-source evaluations. The runner now enforces the 90% statement and 80% branch minimums using integer counts; CI confirmation of the candidate is still required. These thresholds apply to LuCI. Separate Go and Python gates apply to their explicitly measured scopes.

## Combined local invocation

Run `bash test/run-coverage.sh /tmp/zirgozar-coverage` from the checkout. The coverage workflow invokes this same command. It runs race-enabled Go tests, Python build-tool tests, AWK parser profiling and the complete LuCI suite. Use `--backend-only` to refresh only Go, Python and AWK reports; that mode does not refresh or certify LuCI results. The release/security workflows continue to provide privileged, live-core and package integration checks separately. Install prerequisites using the development guide. The script resets the Python coverage data in the selected output directory on each invocation, so earlier coverage does not count toward the new report.

## Linux evidence for PR #93

The [first Linux run](https://github.com/dreamboxone/zirgozar/actions/runs/49358008862) passed all 41 applicable jobs. Its coverage artifact reports 58.3% Go statement coverage and 898 of 1,146 Python build-tool statements (78.4%).

The [expanded Linux coverage job](https://github.com/dreamboxone/zirgozar/actions/runs/49360774656/job/151907079304) reports 80.4% Go statement coverage, 937 of 1,146 Python build-tool statements (81.8%), and 1,739 of 9,436 LuCI statements (18.42%) for the 28 top-level modules. The collector now includes all 33 modules, including the five nested Users views. With the full-source updater, profile-link and Wi-Fi tests, the local Linux suite measures 2,189 of 9,917 LuCI statements (22.07%). The denominator includes files with zero observed execution. AWK is still reported using function entry.

## Functionality evidence

| Functionality | Existing automated checks (examples) |
| --- | --- |
| Link and subscription parsing, malformed inputs | `test/test-config.sh`, `test/test-parser-fuzz.py`, `test/test-sources.sh` |
| DNS protection, encrypted DNS, routing, firewall | `test/test-dns.sh`, `test/test-encrypted-dns.sh`, `test/test-rules.sh`, `test/test-country-routing.sh` |
| Client transports and security consent | `test/test-transport.sh`, `test/test-legacy-consent.sh`, `test/test-ikev2.sh`, `test/test-openvpn-live.sh` |
| Inbound WireGuard and HAProxy | `test/test-server-wireguard.py`, `test/test-haproxy-console.py` |
| Load balancing, ACL and independent tunnels | `test/test-balancing.sh`, `test/test-balancing-worker.sh`, `test/test-acl-l2tp.sh` |
| UI fields, translation and settings | `test/test-ui.js`, `test/test-i18n.js`, `test/test-subs-ui.js` |
| Package installation and migration, backup | `test/test-package.sh`, `test/test-package-install.sh`, `test/test-backup.sh` |

The [coverage job for the v5.9.21-r1 release commit](https://github.com/dreamboxone/zirgozar/actions/runs/48883340487/job/150330412826) measured 71.3% of Go importer statements and entered 130 of 141 AWK parser functions (92.2%). It attributed full-source execution to 12 of 28 LuCI modules. The suites exercise the features listed above. Evidence for most code branches, input fields, and functionality across the project is still incomplete. The OpenSSF `test_most` criterion remains Unmet. Passing accepts Unmet for this SUGGESTED criterion.

## اجرای محلی

از ریشه مخزن، با نصب Go، Node.js، Python 3، GNU awk و BusyBox:

```sh
out="$(mktemp -d)"
(cd tools/amnezia && go test -race -covermode=atomic -coverprofile="$out/amnezia.out" ./... && go tool cover -func="$out/amnezia.out")
python3 test/coverage-parser.py "$out"
mkdir -p "$out/v8"
NODE_V8_COVERAGE="$out/v8" node --require ./test/coverage-luci.cjs test/test-ui.js
python3 test/coverage-luci.py "$out/v8" "$out"
```

گزارش Go درصد پوشش دستورها را نشان می‌دهد. گزارش AWK تعداد تابع‌های اجراشده و گزارش LuCI تابع‌های مشاهده‌شده در ارزیابی کامل فایل‌ها را مشخص می‌کند. این اعداد قابل جمع یا میانگین‌گیری به عنوان پوشش کل زیرگذر نیستند. آزمون‌های واقعی هسته‌ها و روتر جداگانه بررسی می‌شوند.

## Verified integrated run #1032

[Coverage evidence](https://github.com/dreamboxone/zirgozar/actions/runs/49270787783/job/151588341764): Go 84.5% statements; Python build tools 667/1133 statements (58.9%), combined statement/branch report 57%; AWK 129/141 functions entered (91.49%); full-source LuCI attribution 13/28 modules. These are distinct metrics. The latest candidate adds full-source behavioral checks for clients, QR and node loading, plus a real temporary Git history for warning-report regression and private challenge-file replacement tests. The expected increase must be measured by CI. It is not a project-wide 80% statement-coverage claim.


## Verified integrated run #1033

[Coverage evidence](https://github.com/dreamboxone/zirgozar/actions/runs/49274088227/job/151599667805): Go statement coverage 84.5%, Python build-tool statements 720/1133 (63.5%), combined statement/branch coverage 61%, AWK function entry 129/141 (91.49%), and 16 of 28 LuCI modules with attributable full-source evaluations. The next candidate adds full-source status and navigation evaluation, native-language report tests with simulated compiler outcomes, and fixed-only WireGuard key rotation and cache tests. These new fixtures require a successful CI result; no whole-project coverage percentage is asserted.


## Verified integrated run #1035

[Coverage evidence](https://github.com/dreamboxone/zirgozar/actions/runs/49280502839/job/151621853168): Go statements 84.5%, Python build-tool statements 767/1133 (67.7%), combined statement/branch coverage 65%, AWK function entry 129/141 (91.49%), and 18 of 28 LuCI modules with attributable full-source evaluations. The next tests-only candidate exercises complete log rendering and ACL validation, historical JavaScript/Python warning reports and CI scope outputs. These additions do not change production code or packaging inputs. Their coverage improvement and the checks-only CI path require validation. These are scoped metrics, not whole-project statement coverage.

## Stage-one backend baseline

The WSL backend-only run at `57f87ed` passed the Go race-enabled tests (84.3% statements), Python build-tool tests (1014/1245 statements, 81.45%; 439/592 branches, 74.16%), and AWK regression (257 passed, zero failed) and parser fuzz tests. GNU awk profiling entered 130/141 functions (92.2%) over 225 invocations. The next candidate adds offline feed orchestration and advisory-report fixtures, plus local Go failure-path checks. External feed commands are simulated only in the orchestration unit tests; the existing native signed-feed integration tests remain independent. New coverage must be measured, not inferred from the test count.

The subsequent WSL run at `352ff79` passed Go race tests (86.2% statements), Python build-tool coverage (1128/1245 statements, 90.60%; 495/592 branches, 83.61%) and the same AWK regression and fuzz suites. The offline Python fixtures reached the scoped targets without changing the coverage denominator. The Go follow-up exercises loopback domain resolution, incomplete handshakes, local UDP failure, account persistence errors and redirect rejection; its measured coverage is pending.

The subsequent WSL Go race-enabled run at `a4c0d7e519e6362a61ca282f8f299c3dee719c74` passed with **90.7% statement coverage**. Together with the earlier scoped WSL results (LuCI 92.38% statements and 80.64% branches; Python 90.60% statements and 83.61% branches), this meets the engineering targets for these measured languages. The combined runner now enforces Go 90% statements and Python 90% statements / 80% branches using unrounded counts, in addition to the LuCI gates. Go branch coverage is not measured by this profile. AWK function entry, skipped live-core checks and the absence of statement coverage for the full shell/ucode runtime remain separate limitations. The integrated PR must pass CI before these local results are represented as default-branch evidence.
