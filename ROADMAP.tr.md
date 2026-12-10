# Yol haritası

[English](ROADMAP.md) · **Türkçe**

Nova'nın bugünkü durumu ve sıradaki yönü. Yol haritası tarihe göre değil temaya göre düzenlenir. Öncelikler geri bildirim ve katkılarla değişebilir; buradaki her madde tartışmaya açıktır.

| Durum | Anlamı |
| --- | --- |
| **Planlandı** | Yön belli; sıradaki iş tasarım veya uygulama. |
| **Araştırılıyor** | Umut verici, ancak karar öncesi deneme veya API doğrulaması gerekiyor. |
| **Katkı bekleniyor** | Kapsamı net; katkı için iyi bir başlangıç noktası. |

---

## 1.0 — Yayında

### Çentik paneli
- Fiziksel çentiğe bağlı tek ve kesintisiz yüzey: boşta kompakt zarf, kısa uyarılar, üzerine gelince açılan panel ve genişletilmiş modüller. Çentiği olmayan ekranlarda üst kenara bağlı ince panel.
- Modüller: müzik (Apple Music, Spotify, tarayıcıda YouTube), AI ajanları (Claude Code, Codex, Cursor, Antigravity), namaz vakitleri, rutinler, yapılacaklar, takvim, pano geçmişi, raf, ses ve cihazlar, servis sağlığı, akıllı ev, metrikler, sistem.
- Şarj, cihaz, ses göstergesi, ajan onayı ve tamamlanması, rutinler ve servis kesintileri için kısa uyarılar.
- Üç sekme çubuğu yerleşimi, ekran başına boyut, hareketler, dokunsal geri bildirim ve **Ayrıntıları gizle** gizlilik modu.

### Masaüstü ve sistem widget'ları
- Birden fazla stile sahip 13 masaüstü widget ailesi; ekran başına yerleşim, mod ve sahne olarak kayıt.
- Saate ve güç kaynağına göre mod otomasyonu; Kestirmeler eylemleri. Paylaşılabilir düzen şablonları.
- Native WidgetKit widget'ları: saat, namaz, hava, sistem, yapılacaklar, rutinler ve ev.

### Bekleme
- Elle veya boşta kalınca başlayan, dönen bir listede tam ekran sayfalar (saat yüzleri, namaz, hava, takvim, fotoğraflar, yığınlar) ve gece modu.
- Bekleme saati macOS ekran koruyucusu olarak.

### Akıllı ev
- Yerel ağ üzerinden Home Assistant, Philips Hue, Shelly, Elgato, WLED, Nanoleaf ve ESPHome; otomatik keşif, favoriler ve odalar.

### Araçlar
- Depolama temizliği, uygulama kaldırıcı, başlatıcı (⌥Space), cihaz üzerinde yüz tanımalı Nova kilidi, klavye sesleri.

### Temeller
- Açık, koyu ve mat görünümler; macOS 26'da Liquid Glass, macOS 15'te standart malzemeler.
- Tek metin kataloğundan İngilizce ve Türkçe.
- Tasarım gereği yalnız yerel: hesap yok, analitik yok; sırlar Keychain'de.

---

## Sırada

### Çentik
| Madde | Durum |
| --- | --- |
| **Bildirim aynası.** Gelen macOS bildirim afişlerini belgelenmiş Erişilebilirlik API'si ile çentikte göstermek; uygulama sunuyorsa satır içi yanıtla. Bir deneme aracı mevcut: `scripts/AXBannerProbe` (`make ax-probe`). | Araştırılıyor |
| **Daha fazla kısa uyarı**: takvim hatırlatmaları, biten zamanlayıcılar, tamamlanan indirmeler, Odak değişiklikleri gibi. | Planlandı · Katkı bekleniyor |
| **Modül genişletme API'si.** Çekirdek yüzeye dokunmadan çentik modülü eklemek için kararlı ve belgelenmiş bir yol. | Araştırılıyor |
| **Üçüncü taraf modüller.** Bu API ile yazılmış topluluk modüllerini korumalı ve isteğe bağlı olarak yüklemek. | Araştırılıyor |
| Moda göre çentik modül setleri. | Araştırılıyor |

### Widget'lar
| Madde | Durum |
| --- | --- |
| Mevcut widget aileleri için daha fazla stil. | Katkı bekleniyor |
| Daha fazla native WidgetKit widget'ı (müzik, AI ajanları, servis sağlığı). | Planlandı |
| Daha fazla etkileşimli WidgetKit kontrolü (ev anahtarları zaten var). | Araştırılıyor |

### Akıllı ev
| Madde | Durum |
| --- | --- |
| Daha fazla yerel sağlayıcı (örneğin Tasmota, LIFX, deCONZ). | Katkı bekleniyor |
| Doğrudan Matter ve Apple Ev kontrolü (keşfedilen cihazlar bugün Apple Ev veya Home Assistant üzerinden yönetiliyor). | Araştırılıyor |
| Sensör ve iklim kutucukları (sıcaklık, nem, termostat). | Planlandı |

### Bekleme
| Madde | Durum |
| --- | --- |
| Yeni sayfalar: akıllı ev, çalan müzik, AI ajanları. | Planlandı |
| Ekran başına farklı bekleme sayfaları (bugün: tüm ekranlar veya ana ekran). | Planlandı |
| Gerçek kilit ekranı yüzeyi; yalnız resmî API'ler ve doğrulanmış gizlilik davranışıyla. | Araştırılıyor |

### Dağıtım
| Madde | Durum |
| --- | --- |
| Her GitHub sürümüne imzalı ve notarize edilmiş derleme. | Planlandı |
| Otomatik güncellemeler. | Planlandı |
| Homebrew cask. | Katkı bekleniyor |
| Sürekli entegrasyon: her pull request'te derleme ve `make test`. | Katkı bekleniyor |

### Yerelleştirme
| Madde | Durum |
| --- | --- |
| Yeni diller. Tüm metinler `Resources/Localizable.xcstrings` içinde; çevirmenlere kapımız açık. | Katkı bekleniyor |
| Gelecekteki diller için sağdan sola düzen kontrolleri. | Planlandı |

### Erişilebilirlik ve performans
| Madde | Durum |
| --- | --- |
| Çentik modülleri ve Ayarlar genelinde tam VoiceOver ve klavye geçişi. | Planlandı · Katkı bekleniyor |
| Referans Mac'lerde yayımlanmış enerji ve bellek ölçümleri, gerileme kontrolleriyle. | Planlandı |
| Düzenli sorgulama yapan sağlayıcılarda (sistem metrikleri, servis sağlığı) daha düşük boşta maliyeti. | Katkı bekleniyor |

---

## Katkı

**Katkı bekleniyor** olarak işaretli herhangi bir maddeyi seçebilir veya yeni bir öneri için [tartışma](https://github.com/hasaneks/nova-mac/discussions) açabilirsiniz. Kurulum için [CONTRIBUTING.md](CONTRIBUTING.md) dosyasına bakın. Büyük işlerde yaklaşım üzerinde anlaşmak için önce bir issue açın.
