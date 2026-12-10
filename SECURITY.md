# Security policy / سیاست امنیتی

Zirgozar runs with elevated privileges on OpenWrt. Security is an ongoing process, not a guarantee of absence of vulnerabilities.

## Reporting vulnerabilities

Use [Report a vulnerability](https://github.com/dreamboxone/zirgozar/security/advisories/new) on GitHub to submit a confidential report over HTTPS. Do not disclose vulnerability details in public issues. If the private reporting form is unavailable, request a private contact channel from the maintainer without disclosing the details publicly. Please include the affected version, OpenWrt version, architecture, minimal reproduction and impact. Remove credentials, subscription URLs, private keys and IP addresses from logs. Do not test against routers you do not own or have permission to test.

The latest stable release is the primary target for fixes. No response or fix deadline is guaranteed.

See [Security and verification](docs/security/verification.md) for what is checked and what is not.

## گزارش آسیب‌پذیری

برای گزارش محرمانه آسیب‌پذیری از فرم [Report a vulnerability](https://github.com/dreamboxone/zirgozar/security/advisories/new) در گیت‌هاب استفاده کنید. جزئیات آسیب‌پذیری را در Issue عمومی منتشر نکنید. اگر فرم در دسترس نبود، بدون افشای جزئیات از توسعه‌دهنده راه ارتباط خصوصی بخواهید. نسخه زیرگذر، نسخه OpenWrt، معماری، روش بازتولید و اثر مشکل را ارسال کنید. رمزها، لینک اشتراک، کلید خصوصی و نشانی‌های حساس را از گزارش حذف کنید. آزمایش فقط روی تجهیزات خودتان یا با مجوز انجام شود.

اولویت اصلاح با آخرین نسخه پایدار است. هیچ نشان یا نتیجه اسکن به معنای تضمین امنیت کامل نیست.

## Vulnerability triage and release disclosure

Review private reports, public security advisories, code-scanning results and dependency alerts. Record the affected versions, confirmation date, severity and remediation status. Aim to acknowledge vulnerability reports within 14 days; prioritize critical findings immediately and aim to release fixes for publicly known medium-or-higher vulnerabilities within 60 days. When a release fixes an issue with an already public CVE or equivalent identifier, include that identifier in its release notes. Do not publish confidential report details before coordinated disclosure. Targets are not guarantees; track exceptions explicitly. Public issue closure or a successful scanner run does not by itself establish that a vulnerability has been fixed.

## اولویت‌بندی و اطلاع‌رسانی اصلاحات امنیتی

گزارش‌های محرمانه، هشدارهای تحلیل سورس و وابستگی‌ها و اطلاعیه‌های عمومی را بررسی کنید. نسخه آسیب‌دیده، شدت، تاریخ تایید و وضعیت اصلاح ثبت شود. هدف، پاسخ اولیه ظرف ۱۴ روز، اولویت فوری موارد بحرانی و انتشار اصلاح آسیب‌پذیری عمومی با شدت متوسط یا بیشتر ظرف ۶۰ روز است. شناسه عمومی CVE یا شناسه مشابهِ آسیب‌پذیری اصلاح‌شده در یادداشت انتشار درج شود. این اهداف تضمین زمانی نیستند و موارد استثنا باید ثبت شوند.
