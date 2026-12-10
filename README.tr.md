<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="112" alt="Nova simgesi">
</p>

<h1 align="center">Nova</h1>

<p align="center">
  <b>MacBook'unun çentiği sonunda işe yarıyor.</b><br>
  Canlı çentik paneli, masaüstü widget'ları ve sakin bir bekleme ekranı tek bir yerel macOS uygulamasında. Ücretsiz ve açık kaynak.
</p>

<p align="center">
  <a href="README.md">English</a> · <b>Türkçe</b>
</p>

<p align="center">
  <a href="https://github.com/hasaneks/nova-mac/releases/latest"><img alt="Son sürüm" src="https://img.shields.io/github/v/release/hasaneks/nova-mac?label=s%C3%BCr%C3%BCm&color=black"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-black">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/lisans-MIT-blue"></a>
</p>

<p align="center">
  <a href="https://github.com/hasaneks/nova-mac/releases/latest"><b>⬇ Nova 1.0.1'i indir</b></a>
  &nbsp;·&nbsp; imzalı ve notarize &nbsp;·&nbsp; macOS 15+ · Apple Silicon
</p>

<p align="center">
  <a href="https://youtu.be/q68a6u_GPIk"><img src="https://img.youtube.com/vi/q68a6u_GPIk/maxresdefault.jpg" width="820" alt="Nova · Çentik filmi"></a><br>
  <sub>▶ Filmler: <a href="https://youtu.be/q68a6u_GPIk">Çentik</a> · <a href="https://youtu.be/qTmkrcQTBWI">Müzik</a> · <a href="https://youtu.be/aLUgp6v3Vjw">Akıllı Ev</a></sub>
</p>

---

## İçindekiler

- [Nova nedir?](#nova-nedir)
- [Çentik paneli](#çentik-paneli)
  - [Çentik modülleri](#çentik-modülleri)
- [Masaüstü widget'ları](#masaüstü-widgetları)
- [Yerel macOS widget'ları](#yerel-macos-widgetları)
- [Modlar, sahneler ve otomasyon](#modlar-sahneler-ve-otomasyon)
- [Bekleme ve ekran koruyucu](#bekleme-ve-ekran-koruyucu)
- [Araçlar](#araçlar)
- [Kurulum](#kurulum)
- [Gizlilik ve izinler](#gizlilik-ve-izinler)
- [SSS](#sss)
- [Yol haritası](#yol-haritası) · [Katkı](#katkı) · [Geliştirme](#geliştirme) · [Lisans](#lisans)

## Nova nedir?

Nova Mac'ine üç yüzey ekler. Her biri her monitörde bağımsız çalışır; yalnız istediğini açarsın.

| | Yüzey | Ne işe yarar |
| --- | --- | --- |
| <img src="docs/media/tr/notch-overview.jpg" width="260" alt="Çentik paneli"> | **Çentik paneli** | Kamera çentiğinin etrafında yaşar. Kameranın yanında canlı etkinliği, altında kısa uyarıları, imleci getirince de modüllerle dolu bir paneli gösterir. |
| <img src="docs/media/tr/widgets-dark.jpg" width="260" alt="Masaüstü widget'ları"> | **Masaüstü widget'ları** | Her biri birkaç stille 13 widget ailesi; her monitöre ayrı yerleşim, açık, koyu veya mat görünüm. Yerel macOS widget'ları da dahil. |
| <img src="docs/media/tr/standby.jpg" width="260" alt="Bekleme"> | **Bekleme** | Masadan kalkınca tam ekran saat, namaz, hava ve takvim. macOS ekran koruyucusu olarak da kullanılabilir. |

Bütün özellikler ücretsiz. Hesap yok, analiz yok, izleme yok.

---

## Çentik paneli

Çentik paneli Nova'nın kalbidir. **Fiziksel çentiğe bağlı tek bir yüzeydir**: kompakt hâl, uyarılar ve açılan panel kamera yuvasından tek parça hâlinde büyür; arada boşluk ya da havada süzülen kart yoktur. Kamera alanının içine hiçbir şey çizilmez.

<p align="center">
  <img src="docs/media/tr/notch-compact.jpg" width="49%" alt="Müzik çalarken kompakt çentik">
  <img src="docs/media/tr/notch-overview.jpg" width="49%" alt="Açık çentik paneli, genel bakış">
</p>

### Kompakt hâl

Panel kapalıyken kameranın iki yanındaki "kanatlar" o an olup biteni gösterir. Kanatları aynı anda tek bir etkinlik kullanır:

| Öncelik | Kanatlarda görünen |
| --- | --- |
| 1 | Çalışan rutin: pomodoro, odak sayacı, nefes; göz dinlendirme ve su, bitişe yakın ya da kısa aralıklarla |
| 2 | Çalan müzik: kapak ve canlı ses seviyesi göstergesi |
| 3 | Süren bir tarayıcı indirmesi (isteğe bağlı) |
| 4 | Uyarı: çöken bir servis ya da seni bekleyen bir yapay zekâ ajanı |
| 5 | Uyanık tut, başka hiçbir şey yokken |

Gösterecek bir şey yoksa çentik düz siyah kalır.

### Kısa uyarılar

Kısa olaylar birkaç saniyeliğine çentiğin altından açılıp geri katlanır. Önceliğe göre sıraya girerler; doğrudan geri bildirim önce gelir, hiçbiri üst üste binmez.

| Uyarı | Ne görürsün |
| --- | --- |
| **Şarj** | Şarj aleti takıldı, pil seviyesi doluyor |
| **Şarj doldu** | Pil tamamen dolu |
| **Cihazlar** | Bluetooth kulaklık ve hoparlörlerin bağlanması ya da kopması, pil halkasıyla |
| **Ses göstergesi** | Sistemin ses göstergesi yerine çentikte seviye çubuğu; ekran karartma da aynı şekilde görünür |
| **Müzik** | Şarkı değişimi |
| **Rutinler** | Pomodoro aşamaları, göz dinlendirme, nefes ve su hatırlatmaları |
| **Yapay zekâ ajanları** | Kodlama ajanları için "onay bekliyor" ve "bitti" bildirimleri (hepsi, yalnız onaylar ya da kapalı) |
| **Servisler** | Bir uç noktanın çökmesi ve geri gelmesi |
| **Namaz** | Vakitten önce ve vakit girince hatırlatma |
| **Geliştiriciler** | Yeni satış, dağıtım bitti veya başarısız (Metrikler modülü, isteğe bağlı) |
| **Pano** | Ekran görüntüsü eklendi |

<p align="center">
  <img src="docs/design/gallery/v4/notch-peek-charger.jpg" width="32%" alt="Şarj uyarısı">
  <img src="docs/design/gallery/v4/notch-peek-device.jpg" width="32%" alt="Cihaz bağlandı uyarısı">
  <img src="docs/design/gallery/v4/notch-peek-hud.jpg" width="32%" alt="Çentikte ses göstergesi">
</p>

<p align="center">
  <img src="docs/media/tr/notch-ai-approval.jpg" width="820" alt="Çentikte yapay zekâ onay bildirimi">
</p>

### Açık panel

- **Üzerine gel, kısa görünüm; tıkla, aç.** İmleci çentikte tutunca canlı etkinliğin kontrolleriyle tek satırlık bir görünüm açılır; istersen bir an sonra tam panelin açılmasını seçebilirsin.
- **Tıklama** paneli açar, sabitler ya da müziği oynatıp duraklatır; seçim senin. Sabitlenmemiş panel, belirlediğin süre sonunda kendiliğinden kapanır.
- **Genel bakış** her modül için tek satırlık bir kartı aynı sayfada toplar; her kart kendi modülünü açar.
- **Kaydır**, modüller (ya da şarkılar) arasında geç; isteğe bağlı dokunsal geri bildirim ve ters yön seçeneğiyle.
- **Sayfayı hatırla:** belirli bir süre içinde yeniden açarsan son modül geri gelir.
- **Ayrıntıları gizle** şarkı adlarını, proje adlarını ve diğer özel metinleri gizler; sunum ve ekran paylaşımı için.
- **Tam ekran odakta gizle:** çentik tam ekran yazı, sunum ve video sırasında çekilir; imleç kameraya ulaşınca yine açılır.

### Sekme çubuğu düzenleri

| Düzen | Modül simgelerinin yeri |
| --- | --- |
| **Üstte** | Kameranın yanındaki başlık satırında |
| **Alt çubuk** | Panelin içinde, alt kenar boyunca bir kapsül |
| **Ayrık** | Aynı kapsül, panelin hemen altında ayrı durur |

### Boyut ve monitörler

- **Ayarlanabilir boyut:** kapalı bant genişliği ve yüksekliği (Küçük, Orta, Büyük hazır boyutları ya da özel), açık panel genişliği ve en fazla yüksekliği.
- **Monitöre göre:** tüm monitörler için tek boyut ya da her birine ayrı boyut.
- **Çentiği olmayan Mac'ler** dahili ekranın üst kenarına bağlı ince bir panel alır; varsayılan olarak açıktır.
- **Harici monitörler** aynı üst paneli alabilir; her monitör için sen açana kadar kapalıdır.

<p align="center">
  <img src="docs/media/tr/notch-music.jpg" width="49%" alt="Çentikte müzik">
  <img src="docs/media/tr/notch-ai.jpg" width="49%" alt="Çentikte yapay zekâ ajanları">
</p>

### Çentik modülleri

İstediğin modülleri seç, sürükleyerek sırala, her birini kendi ayarlarından düzenle. Müzik, AI oturumları, Servisler, Namaz, Süreler, Ses, Raf ve Sistem varsayılan olarak açıktır; Yapılacaklar, Takvim, Pano, Ev, Metrikler ve Saat isteğe bağlıdır.

#### Müzik

- Apple Music, Spotify ve Safari, Chrome, Brave, Edge ya da Arc'ta çalan YouTube veya YouTube Music.
- Kapak, başlık, ilerleme, oynat/duraklat, önceki ve sonraki.
- Otomatik kaynak ya da sabit bir oynatıcı.
- Tarayıcıda çalan müzik için tarayıcıda "Apple Events'ten JavaScript'e izin ver" açık olmalı; Nova adımları gösterir.

#### Yapay zekâ ajanları

- **Claude Code, Codex, Cursor ve Antigravity** oturumlarının canlı durumu: çalışıyor, onayını ya da cevabını bekliyor, yanıt bitti, başarısız.
- **Kur ve bağlan** Nova gözlemcisini aracın hook ayarlarına ekler; mevcut ayarlar korunur ve yedeklenir. Elle kurulum rehberi de var.
- **Kullanım:** Claude Code bağlam oranı ve 5 saatlik / 7 günlük limitler (status line üzerinden) ile Codex plan limitleri, araç bildirdiğinde.
- **Geçmiş:** 30 günlük etkinlik; seri, tur, adım ve token sayılarıyla.
- **Yerel sunucular:** Mac'inde dinleyen geliştirme sunucularını listeler, tek tıkla açar.
- Nova yalnız durumu gösterir. Ajan adına asla onay vermez, engellemez ya da komut göndermez.
- Yalnız kısa bir oturum başlığı tutulur (ilk istemin ilk satırı, en çok 60 karakter); istemlerin tamamı, komutlar, araç çıktıları ve konuşma kayıtları asla saklanmaz. Ayrıntı: [docs/AI_INTEGRATION.md](docs/AI_INTEGRATION.md).

#### Namaz vakitleri

<img src="docs/media/tr/notch-prayer.jpg" width="420" align="right" alt="Çentikte namaz vakitleri">

- Dünyanın her şehri ya da bulunduğun konum için vakitler; günü şehrin kendi saat dilimi belirler.
- Sonraki vakte geri sayım.
- Her vakit için kaç dakika önce hatırlatılacağını ayrı ayarla; istersen vakit girince de hatırlatsın.
- Her vakit için bildirim, çentik ve ses ayrı ayrı açılıp kapanır.
- **Namaz takibi:** kılındı, kaçırıldı ya da kaza edildi diye işaretle; haftalık görünüm ve gün serisi; vakit çıkmadan isteğe bağlı "Kıldın mı?" hatırlatması.

<br clear="right">

#### Rutinler

- Çalışma, kısa mola ve uzun molayla **Pomodoro**.
- Süre cetveli ya da kronometreyle **odak sayacı**.
- **20-20-20 göz dinlendirme**, **nefes** ve **su** hatırlatmaları.
- Her rutin için uyarı biçimi: kart, tam ekran seans ya da sessiz.
- Sessiz saatler, erteleme ve atlama, "yazarken bekle".
- Her rutin için bildirim, çentik ve ses kanalları.

<p align="center"><img src="docs/media/tr/notch-routines.jpg" width="820" alt="Çentikte rutinler"></p>

#### Yapılacaklar

- Saati anlayan hızlı ekleme ("Yeni görev · yarın 15:00").
- Hazır seçenekli hatırlatmalar (15 dakika sonra, 1 saat sonra, bu akşam) ve varsayılan hatırlatma saati.
- Gecikenler için işaret, sıralama, tamamlananları gizleme ya da otomatik temizleme.

<p align="center"><img src="docs/media/tr/notch-todo.jpg" width="820" alt="Çentikte yapılacaklar"></p>

#### Takvim

- Bugün kalanlar, şu anki toplantı ve sıradaki.
- "5 dakika sonra toplantı" uyarısı ve toplantı bağlantıları için **Katıl** düğmesi.
- Mac'indeki takvimleri kullanır; İnternet Hesapları'na eklediğin Google hesapları da dahil.

#### Pano geçmişi

- Metin, bağlantı, görsel ve dosyalar; arama ve kısayolla.
- Öğeleri sabitle; istersen yalnız sabitlenenler kalıcı olsun.
- Geçmişi 24 saat, 7 gün, 30 gün ya da sınırsız tut.
- Ekran görüntüleri otomatik eklenebilir; Quick Look ve Finder'da göster ile.
- Uygulamaların gizli ya da geçici olarak işaretlediği kopyaları (parola yöneticileri), gizli anahtarları ve hariç tuttuğun uygulamaları kaydetmez.

#### Raf

<img src="docs/media/tr/notch-shelf-drop.jpg" width="420" align="right" alt="Dosyaları rafa bırakmak">

- Dosyaları çentiğe sürükle, elinin altında dursun; sonra istediğin yere geri sürükle.
- Paylaş, hepsini AirDrop'la gönder, Finder'da göster.
- **Dönüştür:**
  - Görseller: kalite ayarıyla HEIC, JPEG, PNG ya da WebP'ye, yeniden boyutlandır, arka planı kaldır.
  - PDF'ler: birleştir, küçült.
  - Video: MP4 ya da MOV'a, 1080p veya 720p'ye küçült, kırp, GIF yap.
  - Dosyaları zip'le ya da arşivleri aç.

<br clear="right">

#### Ses ve cihazlar

- Çıkış cihazı ve ses seviyesi.
- Sessize alma ve üç bantlı ekolayzırla **uygulama başına ses**.
- Eşleşmiş **Bluetooth** cihazları; pil durumu, bağlan ve bağlantıyı kes.
- Her monitör için yazılımla karartma.

<p align="center"><img src="docs/design/gallery/v4/notch-expanded-audio.jpg" width="820" alt="Çentikte ses ve cihazlar"></p>

#### Servis kontrolü

<img src="docs/media/tr/notch-health.jpg" width="420" align="right" alt="Çentikte servis durumu">

- Kendi HTTP/HTTPS uç noktalarını izle: yöntem, beklenen durum kodu aralığı, aralık ve zaman aşımı.
- Özel başlıklar; gizli değerler Anahtar Zinciri'nde saklanır.
- Bir servis çöktüğünde bir kez, geri geldiğinde bir kez haber verir.
- Mac uykudayken ya da çevrimdışıyken servis çökmüş değil, duraklatılmış görünür.

<br clear="right">

#### Akıllı ev

Evini çentikten yönet. Nova cihazlarınla doğrudan yerel ağ üzerinden konuşur.

| Uyumlu | |
| --- | --- |
| **Home Assistant** | Favori olarak işaretlediğin varlıklar, odalara göre: ışıklar, anahtarlar, prizler, iklimlendirme, perdeler, fanlar, kilitler, medya oynatıcılar, sahneler ve betikler. Home Assistant'ın https adresiyle uzaktan erişim desteklenir. |
| **Philips Hue** | Işıklar ve odalar; köprünün düğmesiyle eşleşir |
| **Shelly · Elgato · WLED · Nanoleaf · ESPHome** | Prizler ve röleler, Key Light'lar, LED şeritler, paneller ve DIY cihazlar |

- **Cihazları ağında otomatik bul** ya da IP adresiyle ekle.
- **Dokun, aç/kapat**; parlaklık, renk sıcaklığı, renk, konum ya da hız için kutucuğu aç.
- **Favoriler ve odalar** çentikte neyin görüneceğini belirler; yerel **Ev widget'ları** bunları masaüstüne ve Bildirim Merkezi'ne taşır.
- Jetonlar ve parolalar Anahtar Zinciri'nde kalır.

<p align="center">
  <img src="docs/media/tr/notch-home.jpg" width="49%" alt="Çentikte akıllı ev kutucukları">
  <img src="docs/media/tr/notch-home-detail-color.jpg" width="49%" alt="Bir lamba için parlaklık ve renk">
</p>

#### Metrikler

Uygulama ve servis geliştirenler için. İsteğe bağlı; anahtarlar Anahtar Zinciri'nde.

| Sağlayıcı | Gösterdikleri |
| --- | --- |
| **RevenueCat · Adapty** | Bugün, 7 ya da 28 gün için gelir (brüt, mağaza payı sonrası ya da net), MRR, abonelikler ve denemeler; yeni satış uyarısı |
| **Google Analytics 4** | Son 30 dakikadaki aktif kullanıcılar, en çok görüntülenen sayfalar ve ülkeler |
| **Railway** | Proje başına dağıtım durumu; biten ve başarısız dağıtım uyarıları |

#### Sistem

- CPU, GPU, baskı ve takas alanıyla bellek, disk, ağ indirme/yükleme.
- Pil seviyesi, sağlığı, kapasitesi ve dolma ya da bitme süresi; ısı durumu.
- En çok bellek kullanan uygulamaları kapat ya da zorla kapat.

---

## Masaüstü widget'ları

<p align="center"><img src="docs/media/tr/widgets-light.jpg" width="820" alt="Masaüstü widget'ları, açık"></p>

Her biri kendi stilleriyle **13 widget ailesi**:

| Aile | Stiller |
| --- | --- |
| Saat | Dijital, İsviçre, Minimal, Flip, Kelime, Dünya |
| Not | Kâğıt, Yapışkan, Liste (Nova notları ya da salt okunur Apple Notlar) |
| Sistem | Halkalar, Grafik, Pil |
| Servis kontrolü | Liste, Izgara |
| Namaz | Silüet, Halka, Liste, Minimal |
| Hava | Sahne, Kart, Minimal, Haftalık |
| Müzik | Kapak, Plak, Kompakt |
| Yapay zekâ | Oturumlar |
| Pomodoro | Domates, Halka |
| Göz dinlendirme | Göz, Halka |
| Nefes | Çiçek, Halka |
| Su | Dalga, Halka |
| Ev | Kutular, Liste, Odalar |

- **Stüdyo** düzenleyici: her monitör için canlı tuval; widget galerisi, katmanlar, hizalama kılavuzları ve geri alma.
- **Üç görünüm:** açık cam, koyu cam ve mat; sahneye göre, vurgu rengi, arka plan, köşeler ve yazı boyutuyla.
- **Monitöre göre:** her monitör kendi düzenini korur. Monitör çıkarılınca düzen saklanır, geri takılınca döner; bir düzeni başka monitöre kopyalayabilirsin.
- Saat seçenekleri: 12/24 saat, saniye, yazı tipi, kalınlık, saat dilimi ve dünya şehirleri.
- Hava durumu Open-Meteo'dan (ücretsiz, anahtarsız); isteğe bağlı hareketli hava görselleriyle. Kendi WeatherKit profilinle imzaladığın derlemeler WeatherKit kullanır.
- Varsayılan olarak kapalı; Ayarlar › Widget'lar'dan aç.

<p align="center">
  <img src="docs/media/tr/widgets-dark.jpg" width="49%" alt="Masaüstü widget'ları, koyu">
  <img src="docs/media/tr/widgets-matte.jpg" width="49%" alt="Masaüstü widget'ları, mat">
</p>

## Yerel macOS widget'ları

Masaüstü ve Bildirim Merkezi için WidgetKit widget'ları:

| Widget | Boyutlar | Etkileşim |
| --- | --- | --- |
| Saat | K · O · B | |
| Namaz | K · O · B | |
| Hava | K · O | |
| Sistem | K · O | |
| Yapılacaklar | K · O · B | Görevleri işaretle |
| Rutinler | K · O | Başlat ve duraklat |
| Ev | K · O · B | Favorileri aç/kapat |
| Ev cihazı | K | Tek cihazı aç/kapat |
| Ev odası | O · B | Odanın cihazlarını aç/kapat |
| Ev sahneleri | K · O | Sahneleri çalıştır |

<sub>K: küçük · O: orta · B: büyük</sub>

## Modlar, sahneler ve otomasyon

- **Modlar** bütün düzenini saklar: her monitördeki yerleşimler ve sahneleri. İstediğin kadar oluştur (İş, Odak, Akşam…).
- **Sahneler** bir modun içindeki görünümlerdir; **sahne döngüsü** onları belirli aralıklarla değiştirebilir.
- **Otomasyon kuralları** modları değiştirir:
  - **Takvim:** haftanın günleri, başlangıç ve bitiş saati, saat dilimi.
  - **Güç:** adaptöre takılıyken ya da pildeyken.
  - Elle yaptığın seçim kuralları bir süreliğine geçersiz kılar.
- **Kestirmeler:** "Nova modunu seç" ve "Beklemeyi aç" eylemleri.
- **Şablonlar:** bir düzeni dosya olarak dışa aktar, yeni mod olarak içe aktar. Şablonlar yerleşimi ve görünümü taşır; notlarını ya da diğer verilerini taşımaz.

## Bekleme ve ekran koruyucu

<p align="center">
  <img src="docs/media/tr/standby-night.jpg" width="49%" alt="Gece bekleme ekranı">
  <img src="docs/media/tr/standby-weather.jpg" width="49%" alt="Bekleme ekranında hava">
</p>

- **Sayfalar:** Saat, Saat + Namaz, Namaz sahnesi, Hava, Takvim, Akıllı yığın, Fotoğraf ve Sahne. Sırala ve zamanlayıcıyla döndür.
- **Saat yüzleri:** Dijital, Flip, İsviçre, Kelime.
- **Açılış:** elle (⌃⌥⌘S ya da Kestirmeler), boştayken ya da yalnız şarjda boştayken.
- Kendi başlangıç ve bitiş saatiyle **gece modu**.
- Ana monitör ya da tüm monitörler; şarjdayken ekranı açık tutabilir.
- **Ekran koruyucu:** bekleme saatini gerçek bir macOS ekran koruyucusu olarak kur.
- Bekleme bir Nova penceresidir, macOS kilit ekranı değildir. Mac'ini güvenceye almaz.

## Araçlar

| | |
| --- | --- |
| 🧹 **Depolama temizliği** | Uygulama ve geliştirici önbelleklerini, Xcode DerivedData ve arşivlerini, iPhone yedeklerini, eski indirmeleri, büyük dosyaları ve Çöp Sepeti'ni tarar. Çöp'e neyin gideceğini sen seçersin. |
| 🗑 **Uygulama kaldırıcı** | Bir uygulamayı *ve* `~/Library` ile `/Library` altında bıraktığı dosyaları kaldırır: destek dosyaları, önbellekler, tercihler, kapsayıcılar, günlükler, başlatma ajanları ve yardımcılar. Her şey Çöp'e gider, yani geri alınabilir. |
| ⌨️ **Başlatıcı** | ⌥Boşluk (ya da ⇧⌘Boşluk) çentikten bir arama açar: uygulamalar, dosyalar, hesap makinesi, birim çevirme ("5 km to mi", "3 saat dakika") ve modlar, rutinler, uyanık tut, bekleme gibi Nova eylemleri. |
| 🔒 **Nova Kilidi** | Özel içeriği ve Ayarlar'ı Touch ID, parola ya da yüzle açmanın arkasına alır, seçtiğin uygulamaların önüne perde çeker. Belirli bir boşta kalma süresinden sonra ya da uykuda yeniden kilitlenir. |
| 🙂 **Yüzle aç** | İsteğe bağlı. Modeli bir kez indirir; yüz verisi bu Mac'in Anahtar Zinciri'nde kalır. Face ID değildir; Touch ID ve parola her zaman çalışır. |
| 🎹 **Klavye sesi** | Tıklamalı, Thock, Dokunsal ve Daktilo ses paketleri; oda yankısı, görüşmede sessize alma ve seçtiğin uygulamalarda sessizlik. |
| ☕ **Uyanık tut** | Mac'i belirli bir süre, bir saate kadar ya da süresiz uyanık tutar. |
| ▤ **Menü çubuğu ayırıcı** | Menü çubuğu simgelerini açıp kapatabildiğin bir ayırıcının arkasına gizler. |

<p align="center">
  <img src="docs/media/tr/settings-apps.jpg" width="49%" alt="Uygulama kaldırıcı">
  <img src="docs/media/tr/settings-storage.jpg" width="49%" alt="Depolama temizliği">
</p>

---

## Kurulum

### İndir

**[Nova 1.0.1'i indir](https://github.com/hasaneks/nova-mac/releases/latest)**, DMG'yi aç ve Nova'yı Uygulamalar klasörüne sürükle. Uygulama imzalı ve notarize edilmiştir.

### Kaynaktan derle

```bash
git clone https://github.com/hasaneks/nova-mac.git && cd nova-mac && make install
```

Release sürümünü derler ve `/Applications/Nova.app` olarak kurar. Kendi Apple takımınla imzalamak için [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

### Gereksinimler

| | |
| --- | --- |
| Çalıştırma | macOS 15 veya üstü, Apple Silicon (M1 ve sonrası) |
| Derleme | Xcode 26, Swift 6, Python 3 |
| Diller | Türkçe, İngilizce |

### İlk açılış

1. **Karşılama:** Nova'yı en çok ne için kullanacağını seç (kod, tasarım, ders, toplantı, namaz vakitleri, sağlıklı molalar). Nova çentik modülleri ve rutinler önerir, yalnız bunların gerektirdiği izinleri ister.
2. **Ayarlar** (menü çubuğu simgesi › dişli): istediğini aç.
   - *Çentik*: modüller, davranış, boyut ve monitörler.
   - *Widget'lar*: masaüstü widget'ları (varsayılan kapalı).
   - *Bekleme*: bekleme ekranı ve ⌃⌥⌘S kısayolu (varsayılan kapalı).
3. **İmleci çentiğe getir**, panel açılsın; modüller arasında kaydırarak geç.

## Gizlilik ve izinler

- Her şey Mac'inde çalışır. Hesap yok, analiz yok, izleme yok.
- API anahtarları, jetonlar ve parolalar macOS Anahtar Zinciri'nde tutulur.
- Ağ yalnız açtığın özellikler için kullanılır: namaz vakitleri, hava durumu, metrikler, kendi servis kontrollerin ve akıllı ev cihazların.
- Her izin, yalnız onu gerektiren bir özelliği açtığında istenir:

| İzin | Ne için |
| --- | --- |
| Otomasyon | Müzik oynatıcıları ve tarayıcılar, Apple Notlar |
| Erişilebilirlik | Ses tuşları ve çentik ses göstergesi; klavye sesi |
| Girdi İzleme | Klavye sesi (Erişilebilirlik yerine) |
| Ses kaydı | Uygulama başına ses |
| Bluetooth | Eşleşmiş cihazları listelemek ve bağlamak |
| Takvimler | Takvim modülü |
| Konum | Bulunduğun yerin namaz vakitleri (ya da şehri elle yaz) |
| Bildirimler | Rutin, namaz, yapılacak ve servis uyarıları |
| Yerel ağ | Akıllı ev cihazları |
| Kamera | Yüzle aç, yalnız tarama sırasında; görüntüler Mac'ten çıkmaz ve saklanmaz |
| Masaüstü, Belgeler, İndirilenler | Dönüştürülen raf dosyalarını kaydetmek, depolama taraması, indirme ilerlemesi |
| Tam Disk Erişimi (isteğe bağlı) | Kaldırıcıda ve depolama taramasında tüm artık dosyaları bulmak |

## SSS

**Nova gerçekten ücretsiz mi?**
Evet. Bütün özellikler ücretsiz, kod MIT lisanslı.

**Mac'imde çentik yok. Çalışır mı?**
Evet. Nova onun yerine ekranın üst kenarına bağlı ince bir panel gösterir; dahili ekranda varsayılan olarak, harici monitörlerde sen açarsan.

**Intel Mac'lerde çalışır mı?**
Hayır. Nova, Apple Silicon ve macOS 15 veya üstünü gerektirir.

**Nova yapay zekâ ajanlarının isteklerini benim yerime onaylayabilir mi?**
Hayır. Durumu gösterir ve bir ajan seni beklediğinde haber verir. Karar her zaman sende.

**Bekleme bir kilit ekranı mı?**
Hayır. Bir Nova penceresidir. Mac'ini güvenceye almak için macOS kilit ekranını kullan.

**Hangi diller destekleniyor?**
Türkçe ve İngilizce. Çevirilere açığız, [Katkı](#katkı) bölümüne bak.

## Yol haritası

Sırada ne var: [ROADMAP.tr.md](ROADMAP.tr.md) · [English](ROADMAP.md). Sürüm notları [CHANGELOG.md](CHANGELOG.md) dosyasında.

## Katkı

Herkes katkı verebilir. Hata bildirimleri, özellik fikirleri, pull request'ler ve çeviriler memnuniyetle karşılanır. [CONTRIBUTING.md](CONTRIBUTING.md) ile başla ve lütfen [Davranış Kuralları](CODE_OF_CONDUCT.md)'na uy. Güvenlik açıkları için [SECURITY.md](SECURITY.md).

## Geliştirme

Derleme komutları, proje yapısı, kendi Apple takımınla imzalama (`NOVA_TEAM_ID` / `NOVA_BUNDLE_ID`), ekran dışı galeri ve izin notları için [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). Ürün kapsamı: [docs/PRODUCT.md](docs/PRODUCT.md). Tasarım dili: [docs/design/README.md](docs/design/README.md). Pull request açmadan önce `make test` geçmelidir.

## Lisans

[MIT](LICENSE) © Hasan Ekşi. Bütün özellikler ücretsizdir.
