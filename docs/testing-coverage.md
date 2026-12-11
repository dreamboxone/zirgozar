# Test coverage and limitations / پوشش آزمون‌ها

The [Test coverage workflow](../../actions/workflows/coverage.yml) measures separate, explicitly scoped metrics on pull requests and pushes to master. Its job summary and `zirgozar-test-coverage` artifact contain the actual results. The release workflow continues to run its existing regression, fuzzing and live integration checks independently.

| Area | Metric | Evidence |
| --- | --- | --- |
| Amnezia Go importer | Statement coverage | Go's native race-enabled coverage profile; per-function text and HTML reports |
| AWK configuration parser | User-defined functions entered at least once | GNU awk profiles of the real parser under the configuration and deterministic fuzz suites; denominator includes all declared parser functions |
| LuCI JavaScript | V8-observed function records | Exact full-source evaluations through the existing Node test harness, with uncovered observed functions and unmeasured modules listed |
| Shell, ucode, firewall and routing integration | Behavioral checks | Existing release and security workflows; no numerical source coverage is claimed |

The metrics have different denominators and must not be averaged into a single project percentage. Go statement coverage is not branch coverage. Parser function entry does not prove that every branch was exercised. The parser coverage run has no external cores; the ordinary release workflow retains its actual core checks. LuCI tests that evaluate extracted source fragments cannot be attributed reliably by this collector; even for full-source evaluations V8 may omit nested functions that were never compiled or reached. Browser rendering and actual OpenWrt hardware paths remain distinct.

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

This is a representative test inventory, not a claim that all functionality or input fields are covered. Review the CI logs for skips and failures. The initial workflow establishes a baseline without an arbitrary minimum threshold; use measured gaps to prioritize additional regression tests. The [PR #48 coverage job](https://github.com/dreamboxone/zirgozar/actions/runs/48791889131/job/150006836945) measured 71.0% of Go importer statements and called 130 of 141 AWK parser functions (92.2%). It attributed full-source execution to 12 of 28 LuCI modules. The associated regression, parser fuzzing, and integration jobs provide evidence across the functionality listed above. Keep the OpenSSF `test_most` recommendation Unmet until the evidence establishes that the suites exercise most branches, input fields, and functionality across the project. OpenSSF Passing accepts an Unmet answer for this SUGGESTED criterion.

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
