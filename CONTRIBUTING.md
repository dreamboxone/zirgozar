# Contributing to Zirgozar / مشارکت در توسعه زیرگذر

## English

See the [governance model](GOVERNANCE.md), [code of conduct](CODE_OF_CONDUCT.md) and [roadmap](ROADMAP.md).

Download supported releases from [Releases](https://github.com/dreamboxone/zirgozar/releases). Use [GitHub Issues](https://github.com/dreamboxone/zirgozar/issues) to report bugs or propose enhancements. English and Persian reports are welcome. For security-sensitive reports, follow [SECURITY.md](SECURITY.md); never disclose credentials in public.

To propose a code change:

1. Fork the repository, create a topic branch from master, and keep the change focused.
2. Follow the [coding standards and development instructions](docs/development.md): POSIX shell and AWK, the selected ESLint and Ruff rules, and gofmt. Keep OpenWrt and BusyBox compatibility and preserve user settings during upgrades.
3. Contributions adding major new functionality must add tests to the automated test suite. Add regression tests for bug fixes. Use synthetic data, not real VPN credentials.
4. Open a pull request against master, describe the reason and impact, link related issues, and report tests run. Changes are eligible for merge only after relevant checks pass; review by others is welcome. Fix new ShellCheck warnings and review any retained warning touching your change; do not introduce blanket lint exclusions. See [warning policy](docs/security/verification.md#warning-policy).
5. For security fixes, coordinate disclosure through the security reporting process.

The automated tests live in [test/](test/) and [tools/amnezia/](tools/amnezia/). The [build workflow](.github/workflows/release.yml) records the full CI commands. Examples: `sh test/test-package.sh`, `node test/test-ui.js`, and `cd tools/amnezia && go test ./...`. Some integration tests require Linux, OpenWrt-compatible tools or additional dependencies; use the workflow as the reference environment. The build and security workflows must pass before publishing a release. Preserve license notices and contribute only material you are authorized to distribute under the applicable license. See the [attribution notice](docs/NOTICE.md) and [name and logo policy](docs/TRADEMARK.md). Do not remove required upstream notices or imply official endorsement of a derivative.

Transport fixtures explicitly use Compatibility to exercise all supported protocols. Run `sh test/test-crypto-policy.sh` and `sh test/test-legacy-consent.sh` to verify the shipped Review default and Strict enforcement. Changes to outbound execution must preserve checks on cached selections, routing members and provisioning. See the [persistent cryptography policy](docs/security/cryptography.md#persistent-cryptography-policy).

## Contribution certification and independent review

New contributions after adoption of this policy on master require the
[Developer Certificate of Origin, version 1.1](https://developercertificate.org/).
Read the complete certificate before personally certifying a contribution.
Each new commit must have a `Signed-off-by: Full Name <email>` trailer matching
its author identity. `git commit --signoff` adds that certification; it is a
legal declaration, separate from a cryptographic signature. Use an identity
you are entitled to use and an address where you can be contacted (a configured
GitHub noreply address is acceptable). Never sign for someone else or add a
certification without their authorization. Preserve upstream attribution and
existing certifications when forwarding contributions.

The `Contribution certification / dco` check validates all commits reachable
from the proposed head but absent from the target branch, including merge
commits. There are no bot or maintainer exemptions. Validation of the trailer
does not prove legal ownership. Maintainers must investigate disputed rights.
Historical commits and published tags are not rewritten. If an unsigned commit
has already been published, submit a fresh, correctly certified replacement
branch with a new commit containing the proposed change; do not force-push or
rewrite shared history. Contributors alone may make their certification.

Every change requires **two independent human reviewer approvals**, from people
other than the author, and successful relevant checks before merge. Reviewers
check correctness, security boundaries, compatibility and configuration
preservation, tests, warning reports, accessibility, licensing and provenance.
Resolve requests for changes and obtain renewed approvals after material edits.
Do not bypass branch protection. The administrator must require the DCO status
check and two approvals in master's rules. The target-branch workflow runs only
trusted code; it takes effect after merge. Adoption does not certify earlier
contributions, including the policy-adoption change itself.

Small first contributions include reproducing a documented defect with a
synthetic fixture, improving English/Persian error help, and testing keyboard
navigation using [the accessibility checklist](docs/accessibility.md). Confirm
the task in an issue before making a larger change.

## فارسی

[مدل حاکمیت پروژه](GOVERNANCE.md)، [آیین رفتار](CODE_OF_CONDUCT.md) و [نقشه راه](ROADMAP.md) را مطالعه کنید.

گزارش خطا و پیشنهاد قابلیت جدید را در بخش [Issues](https://github.com/dreamboxone/zirgozar/issues) ثبت کنید. گزارش فارسی و انگلیسی پذیرفته می‌شود. مسائل امنیتی را مطابق [سیاست امنیتی](SECURITY.md) گزارش کنید و اطلاعات محرمانه را عمومی نکنید.

برای مشارکت در سورس، مخزن را فورک کنید، شاخه‌ای از master بسازید، تغییرات متمرکز و سازگار با OpenWrt و BusyBox انجام دهید، آزمون اصلاح خطا و قابلیت‌های اصلی جدید را اضافه کنید و Pull Request بفرستید. علت تغییر، اثر آن و نتیجه آزمون‌ها را بنویسید. حفظ تنظیمات کاربران در ارتقا و رعایت مجوز کد ضروری است. انتشار نسخه جدید منوط به موفقیت آزمون‌های مرتبط است.

سیاست [نام و لوگو](docs/TRADEMARK.md) و [حقوق مؤلف و انتساب](docs/NOTICE.md) را نیز رعایت کنید. حقوق قانونی فورک و بازتوزیع تحت مجوز محفوظ است.
