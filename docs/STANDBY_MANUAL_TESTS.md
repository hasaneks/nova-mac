# Bekleme ve kilit el testleri

Otomatik bekleme yalnız gerçek Mac'te doğrulanabilir. Her adımda Ayarlar › Bekleme › Takvim'deki **Durum** satırı da kontrol edilir.
Hazırlık: `pmset -g | grep displaysleep` ve `pmset -g assertions` çıktısını not et.

| # | Koşul | Beklenen |
| --- | --- | --- |
| 1 | Tetik "Elle", 10 dk boşta | Kendiliğinden açılmaz |
| 2 | "Boştayken", 1 dk, ekran uykusu 5 dk | ~1 dk sonra açılır |
| 3 | "Boştayken", 5 dk, ekran uykusu 5 dk | ~4,5 dk'da açılır; Durum "Ekran uykusundan önce açılır" |
| 4 | Terminalde `caffeinate -d` açıkken #2 | Yine açılır (arka plan iddiası engellemez) |
| 5 | Safari'de video tam ekran değil, önde oynarken #2 | Açılmaz; Durum "Öndeki uygulama ekranı açık tutuyor" |
| 6 | Nova "Uyanık tut" açıkken #2 | Açılır |
| 7 | "Şarjda boştayken", pilde | Açılmaz; Durum "Şarj bekleniyor" |
| 8 | #7 sürerken şarja tak | Bir sonraki denetimde (≤15 sn) açılır |
| 9 | Bekleme açıkken ⌃⌘Q ile kilitle | Bekleme kapanır; "şarjda ekranı açık tut" açıksa ekran kendi süresinde kapanır (`pmset -g assertions` içinde "Nova standby" yok) |
| 10 | Ekran koruyucu bekleme süresinden önce başlarsa | Bekleme arkada açılmaz |
| 11 | Kapak kapat/aç veya uyku → uyan, sonra ⌃⌥⌘S | Açılır (askı durumu yeniden okunur) |
| 12 | Başka uygulama ⌃⌥⌘S'yi tutarken Nova'yı başlat | Kısayol satırında "Başka uygulamada" |
| 13 | İki ekran, "Ana ekran" seçili, ekranı çıkar/tak sonra aç | Yalnız menü çubuklu ekranda açılır |
| 14 | Bekleme açıkken pilden şarja geç ve tersi | Ekranı açık tutma iddiası şarjda alınır, pilde bırakılır |

Nova Mac'i hiçbir adımda kendiliğinden kilitlemez veya uyutmaz; kilit adımları elle yapılır.
