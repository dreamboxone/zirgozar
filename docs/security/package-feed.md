# Native package feed / مخزن بسته‌های زیرگذر

## Status

The signed package feed is public at
https://dreamboxone.github.io/zirgozar/ as of 2026-12-13.
The first published snapshot contains v5.9.21-r3.
Clean installation and upgrade of the actual release packages have been
validated from the signed candidate on isolated x86_64 OpenWrt virtual
machines. Public HTTPS and signature verification results are recorded below.
Existing release downloads and in-app updates remain unchanged.

## Public feed

Select the release family and architecture matching the installed firmware.
Replace `<arch>` with the value of `DISTRIB_ARCH` from
`/etc/openwrt_release`. Keep the official OpenWrt dependency feeds.

| OpenWrt family | Native repository |
| --- | --- |
| 25.12 (APK) | `https://dreamboxone.github.io/zirgozar/openwrt-25.12/<arch>/packages.adb` |
| 24.10 (IPK) | `https://dreamboxone.github.io/zirgozar/openwrt-24.10/<arch>` |

Verify the downloaded public key against its pinned SHA256 before adding it
to the package manager's trust store. The production keys are:

| Public key | SHA256 |
| --- | --- |
| [zirgozar.pem](https://dreamboxone.github.io/zirgozar/zirgozar.pem) | `5da71a56564279056d6ebe70f6faae3629eb206185ab35efa7d11aafc6ecd4e5` |
| [zirgozar-usign.pub](https://dreamboxone.github.io/zirgozar/zirgozar-usign.pub) | `3fe78a04cab32718175e46488c3386151483a1256b48ed9a3c93b7a3d4df3bc0` |

For APK, use the existing key import procedure in the README and retain
the existing trusted keys. For IPK, the usign fingerprint is
`993e47c0a35d38ee`; the key must be verified before trust is established.
Do not use untrusted-package overrides or disable index signature checks.
The IPK dnsmasq-full prerequisite and rollback precautions below still apply.
Use the existing installation procedure for general installation and updates.
The published snapshot version is available in
[release-tag.txt](https://dreamboxone.github.io/zirgozar/release-tag.txt).

### Public deployment verification (2026-12-13)

The protected publication workflow succeeded with `publish=true` in
[run 49132422062](https://github.com/dreamboxone/zirgozar/actions/runs/49132422062).
The signing and Pages deployment environments were independently approved.
The maintainer retrieved release-tag.txt (v5.9.21-r3), both public keys,
the x86_64 APK index and the x86_64 IPK compressed index and signature
over public HTTPS; all five key/index requests returned HTTP 200.

- IPK: the downloaded public key matched its pinned SHA256. The native
  usign verification of the decompressed Packages file against Packages.sig
  returned OK.
- APK: the downloaded public key matched its pinned SHA256. Native apk
  accepted the public HTTPS index in an isolated x86_64 OpenWrt 25.12.6
  package database, fetched both v5.9.21-r3 packages and verified both
  signatures. No packages were installed in the active router system.

These observations verify public retrieval and the stated cryptographic
checks on x86_64. The clean-install and upgrade tests below used the earlier
signed local candidate; they are not new installations from the public
endpoint. Other architectures and physical routers were not independently
tested against the public endpoint. Publication does not by itself establish
recognition by the OpenSSF Scorecard Packaging check.

## Single-package release layout (5.9.26-r4)

Each architecture directory contains one application package and its native
signed repository metadata. The application package contains the complete
LuCI interface. No new `luci-app-zirgozar` compatibility artifact is built or
published. Earlier snapshots and historical verification results are unchanged.
For an older updater that requires a separate UI asset, upgrade using the
installation script in the README without first removing the existing package.
The current build and feed checks reject unexpected package assets. Native
migration and signed installation checks remain required before publication.

## Maintainer prerequisites

Use the host apk executable from an authenticated OpenWrt 25.12 SDK and
usign, ipkg-make-index.sh and mkhash from an authenticated OpenWrt 24.10
SDK. Put the SDK host tools required by the index script on PATH.
Use a recent GitHub CLI with access to the project's build attestations.

Keep the existing release APK signing key and its checked-in public key.
For IPK, create a separate long-lived usign key pair on a trusted
administrator machine:

```sh
umask 077
usign -G -s zirgozar-usign.key -p zirgozar-usign.pub
usign -F -p zirgozar-usign.pub
sha256sum zirgozar-usign.pub
```

Generate the production key only once. Keep the private key in restricted
secret storage, with a protected offline backup. Do not commit it, put it
in release assets, paste it into issue comments, or share it through logs.
Publish the authenticated public key and its independently verifiable
fingerprint after review.

## Build and verification

The builder takes a directory containing the official release packages,
SHA256SUMS and zirgozar.pem. Supply the exact release version and every
architecture from the release build matrix using repeated --arch options.
Run:

```sh
python3 build/build-package-feed.py --help
```

Use absolute paths to the authenticated SDK tools and the private/public
key files. The output directory must not exist. The builder verifies the
manifest's release-workflow attestation, package checksums, the APK key
and package signatures, then builds an APK index for each architecture
and a usign-authenticated IPK index. Existing output is not overwritten.

## CI scope and release coverage

The complete OpenWrt architecture list is maintained in
`build/ci-architectures.json`. Release builds and signed feed publication
use the same manifest. A release must have an artifact for every
architecture; a partial build is not publishable.

The CI scope job compares the actual Git trees with a NUL-delimited raw
diff. Ordinary Markdown documentation changes do not rebuild packages.
Changes limited to LuCI JavaScript, CSS or JSON resources run the full
runtime tests and build representative x86_64, ARM32, ARM64 and MIPS
packages. Other changes, including changes to CI or package construction,
run the full architecture matrix. Manual dispatch and release triggers
always select the full scope. Unknown changes select the full scope.

A non-release master push may reuse runtime and package validation only
when the associated successful same-repository pull request has the
matching base and source revisions, an identical merged Git tree and all
expected successful jobs. The scope job records a SHA256 marker of the
PR number, base revision, source revision and actually checked-out merge
tree in a successful step. Master verifies this marker through the Jobs
API; it does not depend on the optional workflow run pull_requests array,
which may be empty after merging. If the marker or any other evidence is
missing or mismatched, CI runs the normal checks instead. Source-security and CodeQL scans remain active on ordinary
PR and master runs. Required test, coverage and fuzz job names are
preserved; their summaries explicitly record documentation-only or verified
prior validation rather than claiming new runtime coverage.

## Native integration test (disposable keys)

The unified Build and release packages workflow calls Package feed staging,
which includes a native integration job on an
isolated runner, downloading the OpenWrt 25.12.5 and 24.10.6 x86/64 SDKs
from the official target directories and checking fixed SHA256 digests
before extraction. It uses disposable signing keys and requires no production
secrets. The CI cache contains only downloaded SDK and rootfs archives,
not extracted tools, keys or signed packages. Each archive is verified
against its pinned SHA256 before use; a missing or invalid cached archive
is fetched again and verified. The signing workflow uses fresh downloads.
The release job also requires the package-feed job to pass.

On an isolated Linux build host with the authenticated SDKs available, put
the OpenWrt 24.10 SDK host tools (including mkhash) on PATH and run:

```sh
python3 test/test-package-feed-native.py \
  --apk /absolute/path/to/25.12-sdk/staging_dir/host/bin/apk \
  --usign /absolute/path/to/24.10-sdk/staging_dir/host/bin/usign \
  --ipkg-index /absolute/path/to/24.10-sdk/scripts/ipkg-make-index.sh
```

The test builds harmless fixture packages for x86_64 and
arm_cortex-a7_neon-vfpv4 with temporary keys, generates both native index
formats, retrieves APK files from the local repository, compares their
bytes with the originals, installs the harmless APK fixtures and their
dependency into isolated roots, and checks rejection of incorrect signing
keys, altered packages and invalid APK repository indexes. Only the external GitHub attestation request is
substituted inside the fixture test; production verification is unchanged.
Do not pass production key files to this test. The CI job also passes an
authenticated OpenWrt 24.10.6 x86/64 rootfs using --opkg-rootfs. It verifies
native opkg install, upgrade, conffile preservation and rejection of an
untrusted index or altered package in isolated chroots. The fixture tests
passed in [run 49109177829](https://github.com/dreamboxone/zirgozar/actions/runs/49109177829).
APK fixture upgrades also preserve a locally modified configuration on
x86_64 and arm_cortex-a7_neon-vfpv4, as verified in
[run 49111923211](https://github.com/dreamboxone/zirgozar/actions/runs/49111923211).
These fixture tests alone do not establish physical-router compatibility or
an APK upgrade with existing production configuration.

Do not deploy until the native tools have been tested with fixture keys,
including wrong-key and tampered-index rejection. Confirm clean installs
and configuration-preserving upgrades using both OpenWrt release families.
The hosting and atomic deployment mechanism must be reviewed separately.
These prerequisites were completed before the initial public deployment; see the deployment verification above.

## Actual release validation (2026-12-13)

The protected publication workflow completed a candidate build with
`publish=false` in [run 49117459265](https://github.com/dreamboxone/zirgozar/actions/runs/49117459265).
No Pages deployment was performed. The signed-package-feed archive (artifact
16678015952, 236829947 bytes) was downloaded and checked against its
SHA256 digest:

```text
e1e85f31ac99d3351a82a9dc8b0452bdfdb272137906ee9281724fe2afac294a
```

The maintainer's QEMU validation used this candidate and the actual release
packages (not the disposable fixture packages). The APK public key matched
the checked-in release key at v5.9.21-r3. The IPK public key matched the
independently retained key and its usign fingerprint, `993e47c0a35d38ee`.
Both package managers accepted the signed local feed with signature
verification enabled.

| OpenWrt (x86_64) | Operation | Observed result |
| --- | --- | --- |
| 25.12.6 | APK clean install of 5.9.21-r3 | Both package signatures verified; dependency simulation and real installation succeeded; RPC health and integrity checks passed; LuCI and DNS services running. |
| 25.12.6 | APK upgrade from 5.9.19-r2 to 5.9.21-r3 | Signed feed accepted; installed version and RPC checks passed. UCI comparison preserved existing settings except the intentional retirement of the legacy plaintext console_password option. |
| 24.10.6 | IPK clean install of 5.9.21-r3 | Signed index accepted; DNS prerequisite installed; original DHCP file checksum unchanged after the prerequisite replacement; package installation and RPC checks passed; LuCI and DNS services running. |
| 24.10.6 | IPK upgrade from 5.9.21-r2 to 5.9.21-r3 | Previous release packages independently verified using GitHub build attestations (source commit bfce56447935b32ed02abc93f5ac183f790335fa); upgrade from signed feed succeeded; checksums of zirgozar, zirgozar_server and zirgozar_clients configuration files unchanged; test setting and disabled main switch preserved; RPC, LuCI and DNS checks passed. |

### Installation prerequisites and observations

- On a fresh IPK system, stock dnsmasq and dnsmasq-full conflict.
  Prepare dnsmasq-full before installing Zirgozar from the feed. Use the
  existing [installation procedure](../../README.en.md) and its DNS/DHCP
  backup and offline rollback mechanism: download the authenticated
  replacement, dependencies and rollback package before removing the old
  provider, preserve /etc/config/dhcp, and restore the old provider if
  replacement fails. Do not bypass package signature checks or overwrite
  conflicting files. APK resolved the provider replacement in a single
  transaction in the clean-install test.
- Keep existing OpenWrt repositories and trusted keys; add only the
  independently verified Zirgozar public key. Select the directory for
  the installed OpenWrt release family and architecture. The IPK index
  uses Packages.gz and Packages.sig; the APK index uses packages.adb.
- A modified conffile may result in a separate -opkg or .apk-new file.
  Review the proposed defaults rather than overwriting the user's active
  configuration. During the IPK upgrade preparation, a transient opkg
  lock cleared without removing the lock file or killing a process.
- The clean APK VM required a WAN interface and a DNS service restart
  before accessing official dependency repositories. Both were laboratory
  network issues preceding installation.
- These results establish package-manager installation, upgrade and
  observed service health on x86_64 virtual machines, not physical-router
  compatibility, all protocol behavior, or a working live VPN tunnel.
  A separate runtime smoke test is recorded below. The public deployment
  verification is recorded above.

### Runtime smoke test (2026-12-13)

The clean OpenWrt 25.12.6 x86_64 APK VM, installed from the signed
v5.9.21-r3 candidate, was also exercised with a live VLESS XHTTP node.
The built-in core installer installed official Xray 26.11.9 and Patterniha
26.12.8 with its normal download checksum checks. Patterniha was installed
in a temporary RAM-backed directory to conserve laboratory disk space.
The official binary remained installed. The temporary directory is not
a persistent installation recommendation.

- With Patterniha selected, the process started and reported ready.
  RPC health remained successful. The public IPv4 address was identical
  to the host's address, so it was not used as proof of tunnel traffic.
- A 1,048,576-byte HTTPS download increased the core's proxy downlink
  counter from 23,658 to 1,079,913 bytes (1,056,255 bytes), while both
  direct outbound counters remained unchanged. This demonstrates that
  the test traffic passed through the proxy.
- With the kill switch disabled, stopping the tunnel removed the
  Zirgozar nftables tables and policy-routing rules, stopped the core
  processes, and restored ordinary DNS and HTTPS connectivity.
- With the tunnel ready, a WAN capture on eth1 filtering ports 53 and
  853 during local resolver queries recorded zero packets captured and
  zero kernel drops. Public names resolved successfully. This limited
  observation is not a comprehensive DNS leak certification: forwarded
  LAN traffic, encrypted DNS over HTTPS, IPv6 and intentional direct
  routing were not independently exercised.
- Normal LuCI main-switch off/on with Save & Apply was followed by
  enabled=1, service running, tunnel ready and a running Patterniha
  process. An earlier separate manual init-script stop had removed the
  procd registration; after the switch was enabled, the service stayed
  inactive until an explicit init-script start. That recovery case
  remains a follow-up investigation. It is not evidence of a signing or
  package installation failure.

This is a runtime smoke test on one APK VM and one protocol/engine
combination, not a physical-router, all-protocol or security audit.

## Protected publication workflow

The `Prepare and publish signed package feed` workflow is manually invoked
from master. It is not part of the existing release workflow and does not
create a release or change the version. Before enabling it, the repository
administrator must:

1. Generate and back up the persistent usign key on a trusted host. Review
   and commit only its public key as `build/keys/zirgozar-usign.pub`.
2. Create the `package-feed-signing` environment. Restrict its deployment
   branch to master and require an independent reviewer where available.
   Store the private usign key in the environment secret
   `ZGZ_FEED_USIGN_KEY`. Preserve the existing `ZGZ_RELEASE_APK_KEY`.
3. Check that the repository's Pages site is dedicated to the feed and
   will not overwrite another site. In Settings > Pages, select GitHub
   Actions as the publishing source. Protect the `github-pages`
   environment with the master-only deployment policy and approval.
4. First run the workflow with `publish=false` (the default). Verify the
   artifact against the authenticated release, confirm key fingerprints,
   review the size, and test installation and upgrade on isolated routers.
   Only then explicitly run with `publish=true`.

The workflow selects the latest stable release, verifies the manifest
attestation against the release's source commit and approved release
workflow, checks the complete architecture matrix, builds signed indexes
and packages in a new directory, and enforces a 900 MB snapshot budget.
It serializes builds and checks the latest release again before a Pages
deployment. A failed validation does not deploy an incomplete snapshot.
The Pages artifact is a complete replacement site, not an incremental
upload. An older cached index can temporarily reference a package no
longer present after an update; refresh the index and retry, never disable
signature checks. Pages has a 1 GB site limit and a soft 100 GB monthly
bandwidth limit. Monitor real traffic; move the same signed layout to an
appropriate HTTPS package host if needed.

The initial public deployment succeeded as recorded above.
A valid package-manager signature authenticates the index, but does not
by itself prove freshness. Do not manually deploy older snapshots or
downgrade installed packages. Keep the existing release download and
in-app update paths available. Record production key fingerprints and
test a revocation/rotation procedure before replacing either trusted key.

## راهنمای فارسی

مخزن عمومی از ۱۳ دسامبر ۲۰۲۶ در [این نشانی](https://dreamboxone.github.io/zirgozar/) فعال است. نسخه آزمایشی امضاشده 5.9.21-r3 ساخته شده و نصب تمیز و ارتقای واقعی هر دو قالب APK و IPK روی ماشین مجازی x86_64 با موفقیت انجام شده است. در آزمون ارتقای APK فقط گزینه قدیمی رمز عبور متنی کنسول طبق سازوکار مهاجرت حذف شد. در ارتقای IPK اثر انگشت SHA256 هر سه فایل تنظیمات یکسان ماند. آزمون عملی تونل VLESS XHTTP با Patterniha روی ماشین مجازی APK موفق بود؛ شمارنده دریافت پروکسی با دانلود یک مگابایتی افزایش یافت و شمارنده مسیر مستقیم ثابت ماند. در نمونه‌برداری DNS روتر هیچ بسته‌ای روی پورت‌های ۵۳ و ۸۵۳ رابط WAN ثبت نشد. خاموش و روشن کردن عادی از LuCI نیز موفق بود. راه‌اندازی پس از توقف دستی سرویس نیازمند بررسی جداگانه است. سازگاری روتر فیزیکی، نشت DNS کلاینت‌های LAN، DoH، IPv6 و سایر پروتکل‌ها در این آزمون تأیید نشده‌اند.

در نصب تمیز IPK ابتدا باید dnsmasq-full با حفظ تنظیمات DHCP و آماده‌سازی بسته بازگشت جایگزین dnsmasq شود. در آزمون APK این جایگزینی در یک تراکنش انجام شد. روش نصب فعلی و به‌روزرسانی داخلی زیرگذر
بدون تغییر باقی می‌ماند. برای APK از کلید معتبر فعلی استفاده می‌شود.
برای IPK باید یک کلید مستقل usign در محیط مطمئن ایجاد شود. کلید خصوصی
نباید در سورس، فایل ریلیز یا گزارش‌ها منتشر شود. فقط کلید عمومی و اثر
انگشت تاییدشده آن منتشر خواهد شد.

برای انتشار، مدیر مخزن باید Environment محدود به شاخه master با نام
package-feed-signing و کلید محرمانه ZGZ_FEED_USIGN_KEY را ایجاد کند.
کلید عمومی usign پس از بازبینی در build/keys/zirgozar-usign.pub قرار می‌گیرد.
اجرای اول Workflow باید با publish=false باشد تا فقط فایل آزمایشی ساخته شود.
انتشار واقعی نیازمند بررسی ظرفیت GitHub Pages، اختصاصی بودن سایت، حفاظت
محیط github-pages و تایید جداگانه است.

آزمون‌های پیش از انتشار شامل نصب و ارتقا با ابزارهای واقعی OpenWrt،
رد کلید نامعتبر، رد بسته و فهرست دستکاری‌شده و حفظ تنظیمات کاربران بود.
پس از انتشار، کلیدهای عمومی و فهرست‌های x86_64 از HTTPS دریافت شدند؛
امضای فهرست IPK و امضای هر دو بسته APK پس از دریافت از مخزن عمومی
با موفقیت بررسی شد. آزمون نصب و ارتقای قبلی از مخزن محلی امضاشده بود
و نباید آن را نصب مجدد از نشانی عمومی تلقی کرد.

نشانی مخزن APK برای خانواده ۲۵.۱۲ به صورت
`https://dreamboxone.github.io/zirgozar/openwrt-25.12/<arch>/packages.adb`
و نشانی مخزن IPK برای خانواده ۲۴.۱۰ به صورت
`https://dreamboxone.github.io/zirgozar/openwrt-24.10/<arch>`
است. به جای `<arch>` معماری روتر را وارد کنید. اثر انگشت SHA256 کلیدها
در جدول بخش Public feed ثبت شده است. مخزن‌ها و کلیدهای رسمی OpenWrt
را حفظ کنید، اعتبارسنجی امضا را غیرفعال نکنید و برای نصب عمومی از
روش نصب فعلی استفاده کنید.

## Independent SSTP dependency lifecycle

The patched SSTP package matrix is an internal build input, not a separate
application release. Its reviewed tag, source commit, manifest digest and
signer workflow remain pinned in `build/sstp-release.json`. The app includes
the native packages in its dependency ZIPs and signed online feed.

The authenticated package matrix, corresponding source, checksums, SBOM and
provenance are stored in the dedicated `deps/sstp/<signed-tag>` Git branch.
Branches are created without force-pushing; consumers independently verify
the pinned manifest digest, original build attestation, all recorded file
hashes and the complete architecture matrix. The branch is not an update
channel for routers.

The migration workflow copies the current pinned historical SSTP release
without rebuilding or changing its assets. Verify successful migration and
a signed application release before retiring any historical SSTP releases.
Older release workflows and historical application consumers may still
require their original assets; do not remove them blindly.

Future SSTP builds retain signed `v-sstp-<version>-r<revision>` tags and the
dedicated `release-sstp.yml` workflow, but publish to the dependency branch
rather than the GitHub Releases list. Review signed provenance, manifest
digest and build-input compatibility before updating the application pin.
Changed SSTP build inputs must not be silently adopted by an application
release.

A candidate signed package-feed snapshot must pass verification before
deployment. Historical application releases remain unchanged.
