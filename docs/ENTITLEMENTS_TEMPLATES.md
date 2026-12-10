# Kapasite ve şablon sözleşmesi

Nova açık kaynaktır; ücretli katman, lisans veya hak (entitlement) modeli yoktur.

## Kapasite

`Capacity` (`Sources/NovaCore/Capacity.swift`) yalnız **yeni ekleme** için teknik güvenlik sınırı uygular:

| Kota | Sınır |
| --- | ---: |
| Mod | 100 |
| Mod başına sahne | 100 |
| Health endpoint | 20 |

`canCreateMode(in:)`, `canCreateScene(in:)`, `canAddEndpoint(in:)`, `canImport(_:into:)` → `QuotaDecision` (`allowed`, `limitReached`, `invalidCount`). Mevcut sınır üstü içerik silinmez; yüklenir ve düzenlenebilir. Şablon içe/dışa aktarma, otomasyon, sahne görünümü ve Ev herkese açıktır.

## Dar şablon biçimi

`format = "nova-layout"`, `schemaVersion = 1`. Şablon tek bir modun adını/nameKey'ini, temasını, sahnelerini, seçili sahnesini, güvenli SceneAppearance değerlerini ve widget geometrisini taşır. DisplayLayout `privacyEnabled` korunur. Widget verisi `id/kind/x/y/width/height/opacity/theme` ve saat widget'larında isteğe bağlı `clock` görsel ayarlarından oluşur. Eski şablonlarda `clock` eksikse varsayılan saat tercihleri kullanılır. Şablon saat dilimini açık görsel tercih olarak taşıyabilir.

Sahne `wallpaperID` yerel fotoğraf referansıdır; export sırasında kaldırılır, import shape validation'da reddedilir. Fotoğraf, dosya yolu ve görsel içeriği şablona girmez. Karartma değeri 0…0,8 görsel tercih olarak taşınabilir. Saat formatı/saat dilimi/font/ölçek alanları typed validation'dan geçer; bilinmeyen nested saat anahtarları reddedilir.

Nova not metni, Apple Notes ID'si/kaynağı, endpoint URL/configuration, provider anahtarı, lisans, konum, namaz/rutin ayarı veya uygulama tercihi için şablonda alan yoktur. Bu içerikleri export'a dahil eden bir seçenek bulunmaz. Kullanıcının mod/sahne adları export edilir; kişisel adlarla paylaşım yapmama kararı kullanıcıya aittir. Widget aileleri korunur, imported note `text = ""`, `noteSource = .nova`, `appleNoteID = nil` olur. Şablon hiçbir sağlayıcıyı açmaz veya endpoint oluşturmaz.

Fiziksel ekran kimlikleri export edilmez. Tüm sahnelerdeki ekranların birleşimi anonim `display-1`…`display-32` yuvalarına dönüştürülür. Böylece aynı ekranın farklı sahnelerdeki ilişkisi korunur. Export da template içindeki scene/widget ID'lerini yeniler; import her seferinde mode/scene/widget ID'lerini tekrar üretir.

`LayoutTemplateCodec.decode(_:)` şu sırayla doğrular:

1. En fazla 5.000.000 byte; key tekrarı ve 512 seviyeden derin JSON reddi.
2. Schema'daki her nesne katmanında yalnız izin verilen alanlar. API URL'si/configuration veya bilinmeyen nested alan eklenmiş belge reddedilir; Codable'ın bilinmeyen alanı sessizce atması kullanılmaz.
3. Tam typed decode ve schema/format kontrolü.
4. En fazla 100 sahne, toplam 32 anonim ekran yuvası, layout başına 100 widget; benzersiz scene/widget ID'leri ve var olan selectedSceneID.
5. İsim/nameKey sınırları, sonlu ve geçerli widget geometri/opacity değerleri, SceneAppearance köşe 0…40 ve ölçek 0,8…1,4. Geçersiz import geometrisi sessizce düzeltilmez.

`LayoutTemplateCodec.read(from:)` regular file ve resource size preflight yapar; dosya sonradan büyüse bile en fazla limit + 1 byte okur. JSON haricinde script, arşiv, HTML veya sağlayıcı request'i çalıştırmaz. Export encoding sonunda aynı byte sınırını uygular; destination seçimi/yazımı bundan sonra gerçekleşir.

## Root uygulama entegrasyonu

`@MainActor LayoutTemplateIO.chooseImport() async throws -> LayoutTemplate?` ve `chooseExport(mode:) async throws -> Bool` yalnız açık kullanıcı buton eyleminden çağrılır. Cancel sırasıyla nil/false döndürür. `NSOpenPanel`/`NSSavePanel` `.json` dosyası seçtirir; export önerisi `Nova.novalayout.json`. IO AppStore'a erişmez ve hiçbir document mutation yapmaz. Parse/read/encode/write MainActor dışındadır. Security-scoped resource erişimi açık scope boyunca tutulup kapatılır; erişim false dönerse normal dosya erişimi sonucuna göre hata/success belirlenir, izin başarısı uydurulmaz.

Root'un import işlemi:

1. Panelden alınan doğrulanmış template için `displaySlots` gösterilir. Kullanıcı her yuva için açık hedef ekran seçer; varsayılan/ilk ekran eşlemesi yapılmaz.
2. Kullanıcı onaylarken **güncel** belgeye karşı `policy.canImport` yeniden kontrol edilir. Panel beklerken belge veya entitlement değişmiş olabilir.
3. `template.instantiate(displayBindings:)` her yuvanın tam olarak bir hedefe bağlanmasını ister. Eksik/fazla binding, tekrarlanan hedef, boş/control karakterli/256 karakterden büyük hedef reddedilir. API ekran seçmez; seçimin UI'da açık yapılmış olması root'un sorumluluğudur.
4. Yeni Mode ve son mod seçimi yalnız candidate document kopyasına eklenir. Candidate `validate()` ve repository'nin gerçek pretty-printed encoder/5 MB kontrolü başarılı olmalıdır. Recovery gerekiyorsa önce eski kaynak korunur; candidate atomik biçimde diske yazıldıktan sonra tek undo işlemiyle AppStore'a uygulanır. Yazma hatası belleği/undo'yu değiştirmez. Hata/cancel halinde mevcut belge korunur. Hard safety ve ticari quota ayrı kontrol edilir.

Root dil kataloğu anahtarları: `template.import`, `template.export`. Hak durumları ve limit hata UI'sını root katalogda sağlar; bu dosyalar katalog veya ortak modelleri değiştirmez.

## Doğrulama

Swift 6/macOS 15 isolated typecheck, tüm NovaCore + gerçek Localization.swift + LayoutTemplateIO.swift ile geçti. Ayrı geçici SwiftPM paketinde yeni **10 EntitlementTemplateTests** gerçekten çalıştı; Free sınırları, validated/beta ayrımı ve süre sonu, mevcut aşırı kota içeriğin korunması, tüm widget aileleri/temalar/monitörler, not/ID redaksiyonu, import ID yenileme ve seçili sahne, explicit binding redleri, bilinmeyen/root/nested alanlar, duplicate ID/JSON key, schema/geometri redleri, 5 MB file/data sınırı ve import kota kontrolü kapsanır. Test fixture'ları yalnız sahte sabit metin ve example.com etiketi kullanır; ağ request'i yoktur. Testler gerçek app user preferences'e veya belge dizinine erişmedi.

Gerçek native panel etkileşimi, sandboxtaki dosya yetkisi ve AppStore undo/save entegrasyonu root'un GUI kabulünde açık kalır. Herhangi bir gerçek lisans, backend veya ödeme testi yapıldığı iddia edilmez.

Public API dayanakları: Apple [NSOpenPanel](https://developer.apple.com/documentation/appkit/nsopenpanel), [NSSavePanel](https://developer.apple.com/documentation/appkit/nssavepanel), [startAccessingSecurityScopedResource()](https://developer.apple.com/documentation/foundation/nsurl/startaccessingsecurityscopedresource()).
