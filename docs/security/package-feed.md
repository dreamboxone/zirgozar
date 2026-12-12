# Native package feed / مخزن بسته‌های زیرگذر

## Status

The package feed builder is under development. The public feed is not yet
available. Existing release downloads and in-app updates remain unchanged.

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

Do not deploy until the native tools have been tested with fixture keys,
including wrong-key and tampered-index rejection. Confirm clean installs
and configuration-preserving upgrades using both OpenWrt release families.
The hosting and atomic deployment mechanism must be reviewed separately.
No public feed URL or router installation command is claimed at this stage.

## راهنمای فارسی

مخزن عمومی هنوز فعال نیست. روش نصب فعلی و به‌روزرسانی داخلی زیرگذر
بدون تغییر باقی می‌ماند. برای APK از کلید معتبر فعلی استفاده می‌شود.
برای IPK باید یک کلید مستقل usign در محیط مطمئن ایجاد شود. کلید خصوصی
نباید در سورس، فایل ریلیز یا گزارش‌ها منتشر شود. فقط کلید عمومی و اثر
انگشت تاییدشده آن منتشر خواهد شد.

قبل از انتشار عمومی، آزمون نصب و ارتقا با ابزارهای واقعی OpenWrt،
رد کلید نامعتبر، رد بسته و فهرست دستکاری‌شده و حفظ تنظیمات کاربران
الزامی است. تا آن زمان نباید آدرس آزمایشی به کاربران معرفی شود یا
اعتبارسنجی امضا غیرفعال شود.
