# Configuration fuzzing and release verification / آزمون ورودی و اعتبارسنجی انتشار

- Run `python3 test/test-parser-fuzz.py` from the checkout. The bounded mutation tests exercise synthetic share links, UTF-8, numeric ports, TSV records and JSON output with host awk and BusyBox awk when installed.
- Run `cd tools/amnezia && go test -run='^$' -fuzz=FuzzDecodeLink -fuzztime=30s` for Go coverage-guided fuzzing. The decoder tests are offline and do not request credentials or contact providers.
- The release workflow checks the final APK signature after normalization, before uploading the bytes used to generate the release manifests.
- The release workflow also verifies the cryptographically signed build provenance before publication.
- These tests are not a guarantee of security. Do not equate signed provenance with native APK trust or an authenticated IPK package feed.

این آزمون‌ها با داده‌های ساختگی و بدون ارتباط با سرویس‌دهنده VPN انجام می‌شوند. امضای بومی APK پس از آماده‌سازی نهایی بررسی می‌شود؛ گواهی منشأ ساخت جایگزین امضای بومی نیست.
