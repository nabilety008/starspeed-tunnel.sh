[English](README.md) | فارسی

# StarSpeed Tunnel

ابزار تعاملی و ایمن برای ساخت تونل چندلاین Reverse SSH از طریق سرور ایران به
Inboundهای موجود Xray/3x-ui. این ابزار HAProxy، لاین‌های SSH و سرویس‌های systemd
را مدیریت می‌کند و کانفیگ Xray/3x-ui را تغییر نمی‌دهد.

## قابلیت‌های اصلی

- چهار لاین مستقل Reverse SSH برای هر سرور خارج.
- توزیع Round-robin و Failover توسط HAProxy.
- مدیریت چند تونل مستقل از یک سرور خارج ثابت به سرورهای ایرانِ متغیر.
- اعتبارسنجی و Backup زمان‌دار پیش از تغییر HAProxy.
- اجرای مجدد، تعمیر محدود، حذف کامل منابع سمت خارج و پاک‌سازی بقایا.
- بررسی سخت‌گیرانه Host Key و Setup Code بدون اطلاعات محرمانه.
- ثبت خودکار کلید، راه‌اندازی Laneها و کنترل آماده‌بودن با Retry محدود.
- رابط CLI فقط انگلیسی برای نمایش صحیح در ترمینال SSH.

## نصب و اجرای سریع

### Install & Run (curl — Recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/nabilety008/starspeed-tunnel.sh/main/install.sh | sudo bash
```

### Install & Run (wget — Alternative)

```bash
wget -qO- https://raw.githubusercontent.com/nabilety008/starspeed-tunnel.sh/main/install.sh | sudo bash
```

### Run Only (Already Installed)

```bash
sudo /usr/local/sbin/starspeed-tunnel
```

نصب‌کننده ابتدا دانلود کامل را اعتبارسنجی و سپس فایل را به‌صورت اتمیک در
`/usr/local/sbin/starspeed-tunnel` نصب می‌کند. نصب مجدد فقط فایل اجرایی را به‌روز
می‌کند و تنظیمات `/etc/starspeed-tunnel` حفظ می‌شوند.
برای آپدیت، همان دستور Install & Run بالا را دوباره اجرا کنید؛ نصب‌کننده
سرویس‌ها و کانفیگ تونل‌های فعال را جایگزین نمی‌کند.

## سیستم‌عامل‌های پشتیبانی‌شده

- Ubuntu 22.04 LTS
- Ubuntu 24.04 LTS
- Ubuntu 26.04 LTS

پیش‌نیازها Bash، systemd، OpenSSH و HAProxy هستند. پکیج‌های Runtime مفقود را
می‌توان با APT نصب کرد. ابزار قوانین UFW، nftables یا iptables را تغییر نمی‌دهد.

## نحوه کار

```text
Client -> Iran public frontend -> HAProxy -> 4 reverse-SSH lanes
       -> Foreign server -> existing Xray inbound
```

هر ایران Frontend عمومی و تخصیص Laneها را نگه می‌دارد. سرور خارج ثابت برای هر
ایران شناسهٔ محلی مستقلی می‌سازد که مالک State، کلید، Host Key پین‌شده و چهار
سرویس systemd همان تونل است.

## راهنمای پیکربندی

1. روی ایران تازه، دستور نصب یا اجرای عادی را اجرا و ابتدا `1) Iran server`،
   سپس `1) Setup Iran Server` را انتخاب کنید. فقط تعداد سرورهای خارج و برای
   هرکدام یک پورت عمومی Tunnel را وارد کنید؛ پورت‌های Lane خودکار تخصیص داده می‌شوند.
2. روی خارج ثابت، در اجرای اول `2) Foreign server` و سپس
   `1) Create New Tunnel` را انتخاب کنید؛ IP/hostname ایران، Setup Code
   یک‌بارمصرف و پورت واقعی Inbound پنل Xray همین سرور خارج را وارد کنید.
   کد پس از ده دقیقه منقضی می‌شود و به Node،
   پورت‌ها و هویت SSH همان سرور ایران متصل است. شناسهٔ محلی خارج مستقل است؛
   ایران بعدی می‌تواند دوباره Slot شمارهٔ ۱ داشته باشد.
3. ابزار هویت SSH را رمزنگاری‌شده بررسی می‌کند و کلید اختصاصی Lane را از طریق
   forced-command بدون دسترسی Shell ثبت می‌کند،
   فقط Laneهای همان Node را بالا می‌آورد و Reverse Listenerها، HAProxy، Frontend،
   TCP و در صورت تشخیص WebSocket را کنترل می‌کند.
4. گزینه `3) Delete Tunnel Completely` منابع همان تونل را روی خارج حتی بدون
   دسترسی به ایران حذف می‌کند: سرویس‌ها، پردازش‌ها، State، کلید و Host Pin.
   حذف فایل‌های روی ایرانِ غیرقابل‌دسترس ممکن نیست. گزینه ۶ بقایای محلی را پاک می‌کند.

پورت کنترل SSH و چهار Lane به‌صورت خودکار مدیریت می‌شوند. اگر پورت عمومی اشغال
باشد، ورودی دوباره پرسیده می‌شود. کدهای v2 قدیمی با پورت Xray داخلی همچنان
پذیرفته می‌شوند؛ کدهای v3 جدید انتخاب آن را به خارج می‌سپارند.
Setup جدید ایران در صورت امکان از کنترل SSH روی ۴۴۳ استفاده می‌کند یا Listener
کلیدمحور جدا می‌سازد؛ SSH اصلی ۲۲ و `ssh.socket` را بازپیکربندی نمی‌کند.
Inbound مربوط به Xray باید از قبل ساخته شده و در حال Listen باشد. Setup Code
حاوی Credential موقت Pairing است؛ آن را خصوصی نگه دارید. لینک اشتراک پنل باید
**IP و پورت عمومی ایران** را نشان دهد، نه پورت واقعی Xray خارج؛ اسکریپت لینک
3x-ui را ویرایش نمی‌کند.

## استفاده پیشرفته

| منوی سرور خارج | عملکرد |
| --- | --- |
| `1` | Create New Tunnel |
| `2` | List All Tunnels |
| `3` | Delete Tunnel Completely، فقط منابع سمت خارج |
| `4` | Tunnel Status، بررسی مسیر واقعی و Listenerها |
| `5` | Repair Tunnel |
| `6` | Cleanup Orphaned Services |
| `7` | Exit |
| `8` | Uninstall StarSpeed Tunnel روی سرور خارج |

نصب‌کننده روی هر دو سرور یک اسکریپت را اجرا می‌کند. سرور تازه ابتدا نقش
Iran/Foreign را می‌پرسد و سپس منوی همان نقش را نشان می‌دهد؛ انتخاب نقش به‌تنهایی
تنظیمی را تغییر نمی‌دهد. نقش ثبت‌شدهٔ نصب‌های قبلی حفظ می‌شود و گزینهٔ
`--iran-menu` برای منوی قدیمی ایران باقی است. اگر SSH پورت ۲۲ از خارج در دسترس
نبود، کد جدید در صورت وجود کنترل SSH روی ۴۴۳ خودکار از آن استفاده می‌کند؛
`SST_IRAN_SSH_PORT=443` همچنان انتخاب صریح است. Listener جدید کنترل ۴۴۳ فقط کلیدهای اختصاصی تونل را می‌پذیرد،
`/run/sshd` را پیش از هر شروع می‌سازد و به `ssh.socket` یا SSH اصلی ۲۲ دست نمی‌زند.
بازکردن پورت ۴۴۳ در فایروال بیرونی بر عهدهٔ مدیر سرور است.

گزینه‌های کاربردی:

```bash
sudo /usr/local/sbin/starspeed-tunnel --status
sudo /usr/local/sbin/starspeed-tunnel --setup-code 1
sudo /usr/local/sbin/starspeed-tunnel --role
sudo /usr/local/sbin/starspeed-tunnel --help
sudo env SST_IRAN_SSH_PORT=443 /usr/local/sbin/starspeed-tunnel --iran-menu
```

رابط CLI فقط انگلیسی است. `--lang en` عادی کار می‌کند؛ `--lang fa` برای سازگاری
قدیمی پذیرفته می‌شود، پیام انگلیسی کوتاهی نشان می‌دهد و منوی انگلیسی را باز می‌کند.

فایل‌های مدیریت‌شده زیر `/etc/starspeed-tunnel` قرار دارند و سرویس Laneها با الگوی
`starspeed-tunnel-f<N>-lane<M>.service` ساخته می‌شوند. اطلاعات SSH خارج در
`/root/.ssh/starspeed-tunnel_*` قرار می‌گیرد. Xray/3x-ui فقط‌خواندنی باقی می‌ماند.
جزئیات Laneها در وضعیت عادی مخفی است؛ فقط برای عیب‌یابی پیشرفته از دستور
`sudo env SST_ADVANCED_STATUS=1 /usr/local/sbin/starspeed-tunnel --status` استفاده کنید.
Setup Code یک Credential موقت است؛ آن را خصوصی منتقل و سریع استفاده کنید. هر کد
فقط همان کلید Lane را ثبت می‌کند و Retry همان کلید به‌شکل idempotent امن است.

## عیب‌یابی

1. ابتدا گزینه `4) Tunnel Status` را اجرا کنید. وضعیت `TRANSPORT READY`
   عبور مسیر را ثابت می‌کند، نه احراز هویت VLESS؛ تست کامل به کلاینت مجاز نیاز دارد.
2. اگر HAProxy یا Frontend مشکل دارد، کانفیگ را اعتبارسنجی کنید:

   ```bash
   sudo haproxy -c -f /etc/haproxy/haproxy.cfg
   ```

3. گزینه `5) Repair Tunnel` می‌تواند Unit مدیریت‌شده را از State
   بازسازی یا Backup سالم را بازیابی کند.

خطاهای رایج:

- `nothing is listening on 127.0.0.1:<port>`: Inbound خارجی Listen نیست؛ ابزار آن
  را نمی‌سازد یا تغییر نمی‌دهد.
- `Lane N: DOWN`: سرویس systemd همان Lane را روی سرور خارج بررسی کنید.
- `Iran SSH port 22 is unreachable`: اگر ۴۴۳ ایران آزاد است، Listener کنترل
  اختصاصی را فعال و کد Pairing تازه بسازید.
- `Missing privilege separation directory: /run/sshd`: نسخهٔ ۱.۲.۰ این مسیر
  را پیش از هر Start سرویس کنترل می‌سازد.
- `host key not pinned`: اثرانگشت SHA256 نمایش‌داده‌شده را خارج از مسیر SSH تأیید
  کنید؛ کلید ناشناخته یا تغییریافته خودکار پذیرفته نمی‌شود.
- `automatic SSH authorization failed`: کلید مدیریتی مجاز ایران را داخل
  `ssh-agent` بارگذاری کنید، موقتاً `SST_ADMIN_IDENTITY=/secure/key/path` بدهید یا
  از Prompt یک‌باره رمز OpenSSH استفاده کنید؛ اطلاعات ورود ذخیره نمی‌شود.

تست‌ها در Sandboxهای موقت اجرا می‌شوند:

```bash
bash tests/run-tests.sh
bash tests/syntax-check.sh
```

## مجوز

MIT — متن کامل در [LICENSE](LICENSE) موجود است.
