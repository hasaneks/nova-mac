# Nova design language

**English** · [Türkçe](#türkçe)

Nova has three surfaces: the **notch panel**, **desktop widgets** and **standby**. The notch is the headline. Everything else follows the same rules for type, material, motion and copy.

<p align="center">
  <img src="../media/en/notch-overview.jpg" width="820" alt="The Nova notch panel, expanded">
</p>

## Principles

| Principle | In practice |
| --- | --- |
| **Show, don't explain** | Short labels, familiar SF Symbols, grouped controls, selected states and live previews. No help paragraphs under controls. |
| **Text stays readable** | Copy is cut, never shrunk. Dense information uses hierarchy, not smaller type. |
| **Accessible by default** | Every icon-only control keeps an accessibility label. Keyboard focus order, VoiceOver, Increase Contrast, Reduce Transparency and Reduce Motion are all honoured. |
| **Quiet when idle** | Surfaces show the minimum until asked. Hidden or closed surfaces do no work and draw no animation. |
| **Honest states** | Missing permission, data or connection reads as missing, never as sample data or success. |
| **Private on demand** | Each surface can hide sensitive details (titles, project names, notes) without hiding its structure. |

## The notch: one continuous surface

The notch panel is drawn as an extension of the physical notch, not as something placed near it.

- **Attached, never floating.** Alerts and the panel grow out of the notch's own edges. No gap between hardware and panel, no detached cards.
- **The camera area stays empty.** Content sits beside and below the camera housing, never inside it.
- **Real geometry.** Size comes from the display's reported safe area and notch insets, not from a list of Mac models.
- **Displays without a notch** get the same behaviour as a slim panel attached to the top edge. It is on by default on a notchless built-in display and opt-in on external displays.
- **This is Nova's own surface.** System notifications keep their native macOS appearance.

### States

The notch moves through four states. Each one grows from the previous one, so the shape never jumps.

| State | Trigger | What it shows |
| --- | --- | --- |
| **Idle** | Nothing happening | A compact envelope hugging the notch: at most a small leading glyph (artwork, agent mark) and a trailing indicator. No permanent clock. |
| **Peek** | An event | A short alert that grows down from the notch, then settles back: charging, a device connecting, volume, an agent waiting for approval, a routine, an endpoint going down or recovering. |
| **Hover** | Pointer over the notch | The panel opens (or peeks first, per setting) after a short, configurable delay. |
| **Expanded** | Click, scroll or swipe | Full modules: music, AI agents, prayer, routines, to-dos, calendar, clipboard, shelf, audio and devices, health checks, smart home, metrics, system. |

<p align="center">
  <img src="../media/en/notch-compact.jpg" width="820" alt="Idle: compact envelope around the notch">
</p>

<p align="center">
  <img src="gallery/v4/notch-peek-charger.jpg" width="49%" alt="Peek: charger connected">
  <img src="gallery/v4/notch-peek-device.jpg" width="49%" alt="Peek: device connected">
  <img src="gallery/v4/notch-peek-hud.jpg" width="49%" alt="Peek: volume HUD">
  <img src="gallery/v4/notch-peek-ai-notice-1.jpg" width="49%" alt="Peek: an agent waiting for approval">
</p>

<p align="center">
  <img src="../media/en/notch-music.jpg" width="49%" alt="Expanded: music">
  <img src="../media/en/notch-ai.jpg" width="49%" alt="Expanded: AI agents">
  <img src="../media/en/notch-prayer.jpg" width="49%" alt="Expanded: prayer times">
  <img src="../media/en/notch-shelf.jpg" width="49%" alt="Expanded: shelf">
</p>

Rules for modules:

- One module per tab. Order and visibility are the user's; the panel remembers the last tab for a few minutes.
- Peeks queue and never stack. A peek that no longer applies (approval resolved, routine snoozed, endpoint recovered) is withdrawn.
- Nova never acts for the user in other apps: an agent waiting for approval is shown, not approved.
- With **Hide details** on, a module keeps its shape and icons but replaces titles with neutral text.

<p align="center">
  <img src="gallery/v4/notch-peek-music-private.jpg" width="49%" alt="Peek with details hidden">
  <img src="gallery/v4/notch-expanded-music-private.jpg" width="49%" alt="Expanded module with details hidden">
</p>

### Tab bar layouts

The user picks where module tabs live (Notch › Tab bar):

| Layout | Placement |
| --- | --- |
| **Top strip** | An icon row in the header, beside the camera housing. |
| **Bottom bar** | A centred capsule inside the panel, along its bottom edge. |
| **Detached bar** (default) | The same capsule just below the panel. |

The detached bar is the **one documented exception** to the single-surface rule. It is drawn in the same window as the panel, and pointer tracking and close timers treat it as part of the panel, so moving between them never closes anything. When the modules don't fit, the rest open in a second row from a "more" button, in the user's order.

## Appearances

Three appearances, plus **System** which follows macOS light/dark:

| Light | Dark | Matte |
| --- | --- | --- |
| <img src="../media/en/widgets-light.jpg" alt="Light appearance"> | <img src="../media/en/widgets-dark.jpg" alt="Dark appearance"> | <img src="../media/en/widgets-matte.jpg" alt="Matte appearance"> |

- **Light** and **Dark** use glass over the desktop.
- **Matte** is opaque frosted paper with a fine rim and no refraction.
- The notch itself is always black, matching the hardware.
- Accent colours are adjusted per surface to keep at least 4.5:1 contrast against the tint behind them, without changing hue.

## Materials

| Condition | Finish |
| --- | --- |
| macOS 26 and later | Liquid Glass on controls and as the backdrop of glass cards. Content always sits on a scrim tinted to the chosen appearance, so text never flips with the wallpaper. |
| macOS 15 | Standard system materials (popover / HUD) with the same scrim. |
| Matte appearance | Opaque paper finish. |
| Reduce Transparency or Increase Contrast | Fully opaque surfaces with a clear border. |

## Typography, spacing and motion

- **Type:** the system font. SF Pro Rounded for numerals and headline values (clocks, countdowns, levels); monospaced digits wherever numbers update in place. Serif and monospaced faces only in specific widget styles.
- **Spacing:** a small, consistent scale (2, 4, 6, 8, 10, 12 pt) and continuous rounded corners. Grouped rows instead of nested cards.
- **Motion:** one shared vocabulary.
  - The notch shell resizes with a quick, damped spring with no wobble.
  - Content enters after its container has room, staggered by a few milliseconds per row, and leaves before the container shrinks.
  - Small "pop" springs for glyphs (charging bolt, device symbol); smooth fills for levels.
- **Reduced motion:** with Reduce Motion or Low Power Mode, transitions become simple fades and continuous animation (rain, stars, flip clocks) stops.
- **Hidden surfaces don't animate.** Occluded windows, closed panels and turned-off routines stop their timers and animation.

## Desktop widgets

- 13 widget families (clock, note, system, health, prayer, weather, music, AI, pomodoro, eye rest, breathing, water, home), each with several styles and sizes.
- Layouts are per display and per **mode**. Each mode holds one or more **scenes**.
- Widgets snap to a grid with alignment guides and avoid overlapping. Resize from the corner, or use the inspector and arrow keys.
- Native WidgetKit widgets reuse the same visual language for Notification Center and the desktop.

<p align="center">
  <img src="gallery/v4/styles-clock-light.jpg" width="49%" alt="Clock widget styles, light">
  <img src="gallery/v4/styles-clock-dark.jpg" width="49%" alt="Clock widget styles, dark">
</p>

## Standby

Standby is a full-screen Nova window for when you step away: clock, prayer and weather pages, started manually or after idle time. It is **not** the macOS lock screen and is never presented as one. The same clock ships as a real macOS screen saver.

<p align="center">
  <img src="gallery/v4/standby-clock.jpg" width="32%" alt="Standby clock">
  <img src="gallery/v4/standby-prayerScene.jpg" width="32%" alt="Standby prayer scene">
  <img src="gallery/v4/standby-weather.jpg" width="32%" alt="Standby weather">
</p>

## Routines

Routine sessions (breathing, eye rest, water) are calm, full-attention moments the user starts or accepts. They respect quiet hours and full-screen apps, and turned-off routines create no surface and no timer.

<p align="center">
  <img src="gallery/v4/routine-session-breathing.jpg" width="49%" alt="Breathing session">
  <img src="gallery/v4/routine-session-eye.jpg" width="49%" alt="Eye rest session">
</p>

## Localisation

- All user-facing text, including plurals and accessibility labels, lives in a single string catalog: `Resources/Localizable.xcstrings`.
- Shipping languages: **English** and **Turkish**. The system language is the default, with an in-app override and English as fallback.
- Dates, times and numbers use the system formatters. A location's time zone (for prayer times, world clocks) is independent of the interface language.
- Layouts must survive the longer of the two languages without truncation.

## Brand

<p align="center">
  <img src="../brand/presence.svg" width="160" alt="Nova mark">
</p>

The Nova mark ships as SVG in [`docs/brand/`](../brand/): `presence.svg` (colour), `presence-white.svg`, `presence-black.svg`, `presence-symbol.svg` (symbol only) and `favicon.svg`. Keep clear space around the mark and don't recolour, stretch or add effects.

---

## Türkçe

Nova'nın üç yüzeyi vardır: **çentik paneli**, **masaüstü widget'ları** ve **bekleme ekranı**. Ürünün merkezinde çentik durur; diğer yüzeyler de yazı, malzeme, hareket ve metin için aynı kuralları izler.

### İlkeler

| İlke | Uygulamada |
| --- | --- |
| **Anlatma, göster** | Kısa etiketler, tanıdık SF Symbols ikonları, gruplanmış kontroller, seçili durumlar ve canlı ön izlemeler. Kontrollerin altında açıklama paragrafı yok. |
| **Metin okunur kalır** | Metin kısaltılır, küçültülmez. Yoğun bilgi küçük yazıyla değil hiyerarşiyle çözülür. |
| **Varsayılan olarak erişilebilir** | Yalnız ikonlu her kontrolün erişilebilirlik etiketi korunur. Klavye odağı, VoiceOver, kontrastı artır, saydamlığı azalt ve hareketi azalt desteklenir. |
| **Boştayken sessiz** | Yüzeyler istenene kadar en azı gösterir. Gizli veya kapalı yüzey iş yapmaz, animasyon çizmez. |
| **Dürüst durumlar** | Eksik izin, veri veya bağlantı eksik olarak görünür; örnek veri veya başarı gibi gösterilmez. |
| **İstenince gizli** | Her yüzey yapısını bozmadan hassas ayrıntıları (başlık, proje adı, not) gizleyebilir. |

### Çentik: tek ve kesintisiz yüzey

- **Bağlı, asla yüzen değil.** Uyarılar ve panel çentiğin kendi kenarlarından büyür. Donanımla panel arasında boşluk, ayrık kart yoktur.
- **Kamera alanı boş kalır.** İçerik kamera yuvasının yanına ve altına yerleşir, içine asla.
- **Gerçek geometri.** Ölçüler Mac modeli listesinden değil, ekranın bildirdiği güvenli alan ve çentik boşluklarından gelir.
- **Çentiği olmayan ekranlar** aynı davranışı üst kenara bağlı ince bir panelle alır. Çentiksiz dahili ekranda varsayılan açık, harici ekranlarda isteğe bağlıdır.
- **Bu Nova'nın kendi yüzeyidir.** Sistem bildirimleri macOS görünümünü korur.

| Durum | Tetikleyici | Gösterdiği |
| --- | --- | --- |
| **Boşta** | Olay yok | Çentiği saran kompakt zarf: en fazla küçük bir öncü simge ve sağda bir gösterge. Sürekli saat yok. |
| **Kısa uyarı** | Bir olay | Çentikten aşağı büyüyüp geri dönen kısa uyarı: şarj, cihaz bağlanması, ses, onay bekleyen ajan, rutin, servis kesintisi veya düzelmesi. |
| **Üzerine gelme** | İşaretçi çentikte | Kısa, ayarlanabilir gecikmeden sonra panel açılır (ayara göre önce kısa uyarı). |
| **Genişletilmiş** | Tıklama, kaydırma | Tam modüller: müzik, AI ajanları, namaz, rutinler, yapılacaklar, takvim, pano, raf, ses ve cihazlar, servis sağlığı, akıllı ev, metrikler, sistem. |

- Her sekmede bir modül; sıra ve görünürlük kullanıcınındır.
- Kısa uyarılar sıraya girer, üst üste binmez. Geçerliliğini yitiren uyarı (onay verildi, rutin ertelendi, servis düzeldi) geri çekilir.
- Nova başka uygulamalarda kullanıcı yerine işlem yapmaz: onay bekleyen ajan gösterilir, onaylanmaz.
- **Ayrıntıları gizle** açıkken modül biçimini ve ikonlarını korur, başlıkları nötr metinle değiştirir.

**Sekme çubuğu** (Çentik › Sekme çubuğu): **üst şerit** (kameranın yanında ikon satırı), **alt çubuk** (panelin alt kenarında ortalı kapsül) ve **ayrık çubuk** (varsayılan; aynı kapsül panelin hemen altında). Ayrık çubuk tek yüzey kuralının **belgelenmiş tek istisnasıdır**: panelle aynı pencerede çizilir; işaretçi takibi ve kapanma zamanlayıcıları onu panelin parçası sayar. Modüller sığmadığında kalanlar "daha fazla" düğmesiyle ikinci satırda, kullanıcının sırasıyla açılır.

### Görünümler ve malzemeler

- **Açık**, **Koyu** ve **Mat**; ayrıca macOS'u izleyen **Sistem**. Çentiğin kendisi donanımla uyumlu olarak hep siyahtır.
- macOS 26 ve sonrasında Liquid Glass kontrollerde ve cam kartların arka planında kullanılır; içerik her zaman seçili görünüme göre renklendirilmiş bir perde üzerinde durur.
- macOS 15'te standart sistem malzemeleri, Mat görünümde opak kâğıt dokusu, saydamlığı azalt veya kontrastı artır açıkken net kenarlı tamamen opak yüzeyler kullanılır.
- Vurgu renkleri, tonu değişmeden arka planına karşı en az 4.5:1 kontrast sağlayacak şekilde ayarlanır.

### Yazı, boşluk ve hareket

- Sistem yazı tipi; saat, geri sayım ve değerlerde SF Pro Rounded, yerinde güncellenen sayılarda sabit genişlikli rakamlar.
- Küçük ve tutarlı boşluk ölçeği (2, 4, 6, 8, 10, 12 pt), sürekli yuvarlatılmış köşeler; iç içe kart yerine gruplanmış satırlar.
- Çentik kabuğu hızlı ve sönümlü bir yayla boyutlanır; içerik kabuk yer açınca sırayla girer, kabuk küçülmeden çıkar.
- Hareketi azalt veya Düşük Güç Modu açıkken geçişler sade solmaya döner, sürekli animasyonlar (yağmur, yıldız, kayan saat) durur.
- Gizli yüzeyler animasyon üretmez; kapalı rutinler zamanlayıcı kurmaz.

### Masaüstü widget'ları ve bekleme

- 13 widget ailesi, her biri birden fazla stil ve boyutla. Düzenler ekran ve **mod** başınadır; her mod bir veya daha fazla **sahne** içerir. Izgara, hizalama kılavuzları ve çakışma önleme desteklenir.
- Native WidgetKit widget'ları Bildirim Merkezi ve masaüstü için aynı görsel dili kullanır.
- Bekleme, uzaklaştığınızda açılan tam ekran Nova penceresidir (saat, namaz, hava). macOS kilit ekranı **değildir** ve öyle sunulmaz. Aynı saat gerçek bir macOS ekran koruyucusu olarak da gelir.

### Yerelleştirme

- Çoğullar ve erişilebilirlik etiketleri dahil tüm metinler tek katalogda: `Resources/Localizable.xcstrings`.
- Diller: **İngilizce** ve **Türkçe**. Varsayılan sistem dilidir; uygulama içinden değiştirilebilir, yedek dil İngilizcedir.
- Konumun saat dilimi (namaz vakitleri, dünya saatleri) arayüz dilinden bağımsızdır.
- Düzenler iki dilin uzun olanında da kesilmeden çalışmalıdır.

### Marka

Nova işareti [`docs/brand/`](../brand/) altında SVG olarak bulunur: `presence.svg`, `presence-white.svg`, `presence-black.svg`, `presence-symbol.svg` ve `favicon.svg`. İşaretin çevresinde boşluk bırakın; yeniden renklendirmeyin, germeyin, efekt eklemeyin.
