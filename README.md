<div dir="rtl">

<p align="center">
  <img alt="Zirgozar" src="package/luci-app-zirgozar/root/www/luci-static/resources/zirgozar/logo.png" width="200">
</p>

<h3 align="center">فیلترشکن سراسری برای روتر OpenWrt</h3>

<p align="center">
  <a href="https://github.com/dreamboxone/zirgozar/releases/latest"><img alt="release" src="https://img.shields.io/github/v/release/dreamboxone/zirgozar?style=for-the-badge&color=0b3d91&label=release&cacheSeconds=300"></a>
  <a href="https://github.com/dreamboxone/zirgozar/releases"><img alt="downloads" src=".github/badges/downloads.svg"></a>
  <img alt="OpenWrt" src="https://img.shields.io/badge/OpenWrt-23.05%20%7C%2024.10%20%7C%2025.12-00B5E2?style=for-the-badge&logo=openwrt&logoColor=white">
  <img alt="Xray" src="https://img.shields.io/badge/core-Xray-7c3aed?style=for-the-badge">
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-AGPL--3.0-16a34a?style=for-the-badge"></a>
  <a href="https://t.me/routekernel1"><img alt="Telegram" src="https://img.shields.io/badge/Telegram-routekernel1-26A5E4?style=for-the-badge&logo=telegram&logoColor=white"></a>
</p>

<p align="center">
  <a href="https://github.com/dreamboxone/zirgozar/releases/latest">⬇️ <b>دانلود آخرین نسخه</b></a> ·
  <a href="README.md">🇮🇷 <b>فارسی</b></a> ·
  <a href="README.en.md">🇬🇧 <b>English</b></a> ·
  <a href="README.zh.md"><b>简体中文</b></a> ·
  <a href="README.ru.md"><b>Русский</b></a> ·
  <a href="https://t.me/routekernel1">💬 <b>پشتیبانی در تلگرام</b></a>
</p>

<p align="center">
  <a href="https://github.com/dreamboxone/zirgozar/actions/workflows/release.yml"><img alt="Build and security checks" src="https://github.com/dreamboxone/zirgozar/actions/workflows/release.yml/badge.svg?branch=master"></a>
  <a href="https://github.com/dreamboxone/zirgozar/actions/workflows/codeql.yml"><img alt="CodeQL analysis" src="https://github.com/dreamboxone/zirgozar/actions/workflows/codeql.yml/badge.svg?branch=master"></a>
  <a href="https://securityscorecards.dev/viewer/?uri=github.com/dreamboxone/zirgozar"><img alt="OpenSSF Scorecard" src="https://api.securityscorecards.dev/projects/github.com/dreamboxone/zirgozar/badge"></a>
</p>

[سیاست امنیتی](SECURITY.md) · [راهنمای اعتبارسنجی ریلیز و محدودیت اسکن‌ها](docs/security/verification.md)

## آموزش‌های ویدیویی زیرگذر

- [آموزش جامع زیرگذر](https://www.youtube.com/watch?v=uj5KoTtG9Eo)
- [آموزش نصب اتر روی زیرگذر](https://www.youtube.com/watch?v=lqiDbsb49Zc)
- [آموزش لودبالانسینگ در زیرگذر](https://www.youtube.com/watch?v=NYmpwVU2oNg)
- [آموزش استفاده از دو کانفیگ همزمان در زیرگذر](https://www.youtube.com/watch?v=tDGaicL_eNs&pp=0gcJCagIAYcqIYzv)
- [آموزش نصب زیرگذر](https://www.youtube.com/watch?v=xsK641thmBk)
- [قابلیتهای جدید زیرگذر (اتر، مدیریت کاربران و...)](https://www.youtube.com/watch?v=JtmbwzFZ0Ew)

## ✨ ویژگی‌ها

<p dir="rtl" align="right">۱. <strong>پشتیبانی از هسته‌ها</strong></p>

<table dir="rtl" width="100%">
  <tr>
    <td dir="ltr"><a href="https://github.com/Leadaxe/sing-box-lx">Sing-Box-LX</a></td>
    <td dir="ltr"><a href="https://github.com/SagerNet/sing-box">Sing-Box</a></td>
    <td dir="ltr"><a href="https://github.com/patterniha/Xray-core">Xray (Patterniha)</a></td>
    <td dir="ltr"><a href="https://github.com/XTLS/Xray-core">Xray</a></td>
    <td dir="ltr"><a href="https://github.com/bepass-org/warp-plus">Warp+</a></td>
    <td dir="ltr"><a href="https://github.com/voidr3aper-anon/Vwarp">VWARP</a></td>
  </tr>
  <tr>
    <td dir="ltr"><a href="https://github.com/OpenVPN/openvpn">OpenVPN</a></td>
    <td dir="ltr"><a href="https://github.com/CluvexStudio/Aether">Aether</a></td>
    <td dir="ltr"><a href="https://github.com/haproxy/haproxy">HAProxy</a></td>
    <td dir="ltr"><a href="https://github.com/shadowsocks/shadowsocks-rust">ss-rust</a></td>
    <td dir="ltr"><a href="https://github.com/MetaCubeX/mihomo">Mihomo</a></td>
    <td dir="ltr">&nbsp;</td>
  </tr>
</table>

<p dir="rtl" align="right">۲. <strong>پشتیبانی از پروتکل‌ها و انواع کانفیگ</strong></p>

<table dir="rtl" width="100%">
  <tr>
    <td dir="ltr">WIREGUARD</td>
    <td dir="ltr">TROJAN</td>
    <td dir="ltr">VMESS</td>
    <td dir="ltr">VLESS</td>
    <td dir="ltr">AnyTLS</td>
  </tr>
  <tr>
    <td dir="ltr">IKEv2</td>
    <td dir="ltr">OpenVPN</td>
    <td dir="ltr">AMNEZIAWG (All)</td>
    <td dir="ltr">ShadowQUIC</td>
    <td dir="ltr">MASQUE</td>
  </tr>
  <tr>
    <td dir="ltr">SSR</td>
    <td dir="ltr">Aether</td>
    <td dir="ltr">TUIC</td>
    <td dir="ltr">HYSTERIA1,2</td>
    <td dir="ltr">HTTP</td>
  </tr>
  <tr>
    <td dir="ltr">Socks</td>
    <td dir="ltr">TailScale</td>
    <td dir="ltr">OpenConnect</td>
    <td dir="ltr">NaiveProxy</td>
    <td dir="ltr">Snell</td>
  </tr>
  <tr>
    <td dir="ltr">WARP</td>
    <td dir="ltr">SSH</td>
    <td dir="ltr">L2TP</td>
    <td dir="ltr">SSTP</td>
    <td dir="ltr">PPTP</td>
  </tr>
  <tr>
    <td dir="ltr">ShadowSocks</td>
    <td dir="ltr">Balancing</td>
    <td dir="ltr">Shunt</td>
    <td dir="ltr">Custom config</td>
    <td dir="ltr">MIERU</td>
  </tr>
</table>

<p dir="rtl" align="right">۳. انتخاب هوشمند سریع‌ترین کانفیگ</p>

<p dir="rtl" align="right">۴. تفکیک کامل ترافیک ایران، چین و روسیه</p>

<p dir="rtl" align="right">۵. نمایش آمار مصرف روزانه، هفتگی و ماهانه</p>

<p dir="rtl" align="right">۶. مدیریت جداگانهٔ هر کاربر و دستگاه، با امکان محدود کردن سرعت آپلود و دانلود و مسدودسازی دسترسی</p>

<p dir="rtl" align="right">۷. اتصال مستقیم یا دسترسی سفارشی برای هر دستگاه</p>

<p dir="rtl" align="right">۸. استفادهٔ هم‌زمان از دو کانفیگ برای دو دستگاه جداگانه</p>

<p dir="rtl" align="right">۹. توزیع بار (لود بالانسینگ)</p>

<p dir="rtl" align="right">۱۰. به‌روزرسانی زیرگذر و همهٔ هسته‌ها از داخل برنامه</p>

<p dir="rtl" align="right">۱۱. پشتیبانی از ۳۰ معماری مختلف</p>

<p dir="rtl" align="right">۱۲. بسته‌های <code>ipk</code> برای نسخه‌های پشتیبانی‌شدهٔ OpenWrt ۲۴ و پایین‌تر و بسته‌های <code>apk</code> برای OpenWrt ۲۵ و بالاتر</p>

---

## 💾 ۱- فضای لازم برای نصب

زیرگذر به‌خودی‌خود برنامه‌ای بسیار کوچک است، اما هسته‌های مرتبط حجم زیادی دارند. در حالت حداقلی، برای اجرا به ۶۴ مگابایت رم و ۶۴ مگابایت فضای ذخیره‌سازی نیاز دارید. با نصب همهٔ هسته‌ها و فایل‌های مسیریابی، به ۳۶۲ مگابایت فضای ذخیره‌سازی روی روتر نیاز دارید و ۱۲۸ مگابایت رم درگیر خواهد بود. با توجه به قابلیت‌های روتر، میزان رم و فضای آزاد، امکانات زیرگذر را انتخاب کنید. برای دیدن فضای آزاد و مصرف فعلی، این دستورها را اجرا کنید.

<div dir="ltr">

```sh
df -h /overlay /tmp
du -sh /usr/libexec/zirgozar /etc/zirgozar /www/luci-static/resources/zirgozar
```

</div>

---

## 📦 ۲. نصب

### ۱. نصب از طریق رابط گرافیکی OpenWrt

در LuCI به **<bdi dir="ltr">System → Software</bdi>** بروید، **Upload Package…** را بزنید و فایل مناسب روتر را بارگذاری کنید. [دانلود آخرین نسخه](https://github.com/dreamboxone/zirgozar/releases/latest)

برای اولین نصب APK از طریق LuCI، ابتدا [کلید امضای زیرگذر را ثبت کنید](docs/guide.fa.md#کلید-امضای-apk).

### ۲. نصب روی روتر با SSH

> مخصوص OpenWrt ۲۵.۱۲ و جدیدتر (APK).

<div dir="ltr">

```sh
installer="$(mktemp)" && wget -4 -O "$installer" https://raw.githubusercontent.com/dreamboxone/zirgozar/master/install.sh &&
sh "$installer" apk
```

</div>

> مخصوص OpenWrt ۲۴.۱۰ و ۲۳.۰۵ (IPK).

<div dir="ltr">

```sh
installer="$(mktemp)" && wget -4 -O "$installer" https://raw.githubusercontent.com/dreamboxone/zirgozar/master/install.sh &&
sh "$installer" opkg
```

</div>

### ۳. نصب از فایل‌های داخل `/tmp`

فایل بستهٔ متناسب با معماری روتر را به `/tmp` منتقل کنید.

**OpenWrt ۲۵.۱۲ و جدیدتر (APK)**

<div dir="ltr">

```sh
installer="$(mktemp)" && wget -4 -O "$installer" https://raw.githubusercontent.com/dreamboxone/zirgozar/master/install.sh &&
sh "$installer" apk --from-tmp
```

</div>

**OpenWrt ۲۴.۱۰ و ۲۳.۰۵ (IPK)**

<div dir="ltr">

```sh
installer="$(mktemp)" && wget -4 -O "$installer" https://raw.githubusercontent.com/dreamboxone/zirgozar/master/install.sh &&
sh "$installer" opkg --from-tmp
```

</div>

---

## ۳. جزئیات گزینه‌ها

[بیشتر](docs/guide.fa.md)

---

## حذف برنامه

<div dir="ltr">

```sh
/etc/init.d/zirgozar-server stop
/etc/init.d/zirgozar stop
apk del luci-app-zirgozar 2>/dev/null || true
apk del zirgozar
```

</div>

روی ۲۴.۱۰ و ۲۳.۰۵ به‌جای `apk del` بنویسید `opkg remove`.

---

## ⚖️ مجوز

GNU AGPL، نسخه ۳ یا هر نسخه بعدی (AGPL-3.0-or-later) — متن کامل در [LICENSE](LICENSE). مجوز Xray-core را نویسندگان خودش تحت MPL-2.0 داده‌اند.

اگر نسخه تغییریافته‌ای را روی روتری اجرا می‌کنید که دیگران از راه شبکه از صفحه وب آن استفاده می‌کنند، AGPL از شما می‌خواهد کد منبع همان نسخه را در اختیارشان بگذارید.

---

## 🙏 تشکر از نویسندگان هسته‌ها

از نویسندگان و نگه‌دارندگان [هسته‌های زیرگذر](#-ویژگیها) برای توسعه و نگه‌داری این پروژه‌ها سپاسگزاریم.

از **Tuhin Garai (nightcodex7)** برای توسعه و انتشار [luci-app-client-manager](https://github.com/nightcodex7/luci-app-client-manager) سپاسگزاریم. بخش مدیریت کاربران زیرگذر با اقتباس از این پروژه با مجوز Apache-2.0 توسعه یافته است.

داده‌های مسیریابی ایران از پروژهٔ FDeghy تهیه می‌شوند. از سازندهٔ این پروژه برای گردآوری و نگه‌داری این داده‌ها سپاسگزاریم. [FDeghy/Iran-v2ray-rules](https://github.com/FDeghy/Iran-v2ray-rules)

موقعیت‌یاب از [Geoview](https://github.com/snowie2000/geoview) استفاده می‌کند.
کانفیگ‌های وارپ را [warp-plus](https://github.com/bepass-org/warp-plus) اجرا می‌کند.
این پروژه هیچ سروری ندارد: چیزی را که این فهرست‌ها ارایه می‌دهند اندازه می‌گیرد و هر
کدام را که از جای شما سریع‌تر جواب بدهد انتخاب می‌کند. بدون آن‌ها اینجا چیزی برای
اندازه‌گیری نبود. سپاس.

---

## 💚 حمایت

اگر زیرگذر به کارتان آمده، می‌توانید با واریز تتر از این پروژه حمایت کنید:

**USDT (تتر) — فقط شبکه BEP20 (BSC)**

<div dir="ltr">

```
0x56daaa6b76d88ee0c8dba8042121f4b77de0a813
```

</div>

> [!WARNING]
> این آدرس فقط برای واریز تتر در شبکه BEP20 (BSC) است. واریز ارز دیگر یا از شبکه دیگر به این آدرس از دست می‌رود.

[کانال تلگرام](https://t.me/routekernel1) · [کانال یوتیوب](https://www.youtube.com/@routekernel)

</div>
