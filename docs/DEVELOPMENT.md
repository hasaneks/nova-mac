# Developing Nova

[English](#english) · [Türkçe](#türkçe)

Contributing (workflow, project rules, pull requests): [CONTRIBUTING.md](../CONTRIBUTING.md) · Katkı: [CONTRIBUTING.md](../CONTRIBUTING.md#türkçe)

## English

### Requirements

Apple Silicon, macOS 15+ to run; Xcode 26 / Swift 6 to build; Python 3 (project generation and the AI hook observer).

### Commands

| Command | What it does |
| --- | --- |
| `make project` | Regenerates `Nova.xcodeproj` from the sources (`scripts/generate_project.py`) |
| `make test` | NovaCore tests (`swift test`) |
| `make build` / `make run` | Debug build / build and open |
| `make release` | Release build |
| `make install` | Installs the Release build as `/Applications/Nova.app` and opens it |
| `make clean` | Removes build output (never user data) |

The Xcode project is generated; do not edit it by hand. New Swift files are picked up by `make project`.

### Building with your own team

The App Group and signing identity are chosen when the project is generated; the defaults are the upstream values:

```bash
NOVA_TEAM_ID=ABCDE12345 NOVA_BUNDLE_ID=com.example.nova make install
```

The App Group becomes `<NOVA_TEAM_ID>.<NOVA_BUNDLE_ID>`; the app and the widget extension read it from the `NovaAppGroup` Info.plist key. `scripts/sign_local.py` signs with your Apple Development identity when one exists (stable privacy grants across rebuilds), otherwise ad-hoc.

### Layout

| Path | Contents |
| --- | --- |
| `Sources/NovaCore` | Pure models and rules (no AppKit), fully unit-tested |
| `Sources/NovaMac` | The app: surfaces (notch, desktop, standby), Settings, Studio, providers |
| `Sources/NovaWidgets` | Native WidgetKit extension (reads a snapshot from the App Group) |
| `Sources/NovaSaver` | macOS screen saver, embedded in the app |
| `Resources/Localizable.xcstrings` | The single TR/EN string catalog (`scripts/add_strings.py`) |
| `docs/` | Product overview, design language, AI integration |
| `promo/` | The promo video, rendered from a web page |

User data: `~/Library/Application Support/NovaMac/layouts.json` (modes, scenes, display layouts, preferences). API secrets live in the Keychain.

### Offscreen gallery

`Nova --render-gallery <folder>` renders every surface and settings page to PNGs with fixture data (nothing from the Mac it runs on), `--settings-only` limits it to Settings, `--gallery-language en` renders English (default Turkish), `--render-motion <folder>` writes notch motion contact sheets. `scripts/render_widgets.sh` renders the native widgets.

### Music permissions

- **Notifications:** Spotify and Music post public distributed notifications on play/track changes; title, artist and state need no permission.
- **Automation (per app):** artwork, position, controls and browsers need System Settings › Privacy & Security › Automation › Nova for each player. The row in Settings › Music asks; if refused, "Open Settings" goes there.
- **Browser JavaScript:** YouTube / YouTube Music state and controls need "Allow JavaScript from Apple Events" (Chrome/Brave/Edge: View › Developer; Safari: Develop menu).
- **Signing:** Automation grants are tied to the signature. Ad-hoc Debug builds may reset them; reset a stuck grant with `tccutil reset AppleEvents com.limoncreatif.nova`.

## Türkçe

### Gereksinimler

Apple Silicon, macOS 15+ (çalışma), Xcode 26 / Swift 6 (derleme), Python 3 (proje üretimi ve AI hook gözlemcisi).

### Komutlar

| Komut | İş |
| --- | --- |
| `make project` | `Nova.xcodeproj`'u kaynaklardan yeniden üretir |
| `make test` | NovaCore testleri |
| `make build` / `make run` | Debug derler / derleyip açar |
| `make release` | Release derler |
| `make install` | Release'i `/Applications/Nova.app` olarak kurar ve açar |
| `make clean` | Derleme çıktılarını siler (kullanıcı verisine dokunmaz) |

#### Kendi takımınla derleme

App Group ve imza kimliği proje üretilirken seçilir; varsayılanlar upstream değerleridir:

```bash
NOVA_TEAM_ID=ABCDE12345 NOVA_BUNDLE_ID=com.example.nova make install
```

App Group `<NOVA_TEAM_ID>.<NOVA_BUNDLE_ID>` olur; widget eklentisi ve uygulama bunu Info.plist'teki `NovaAppGroup` anahtarından okur.

Kullanıcı verisi: `~/Library/Application Support/NovaMac/layouts.json` (modlar, sahneler, ekran düzenleri, tercihler). API sırları Keychain'de tutulur.

### Müzik izinleri

- **Bildirimler:** Spotify ve Müzik, çalma/parça değişiminde herkese açık dağıtık bildirim yayınlar. Başlık, sanatçı ve durum bunlardan izinsiz gelir.
- **Otomasyon (uygulama başına):** Kapak, konum, kontroller ve tarayıcılar için Sistem Ayarları › Gizlilik ve Güvenlik › Otomasyon › Nova altında her oynatıcı ayrı açılır. Ayarlar › Müzik'teki satırdan "İzin ver" sistem sorusunu açar; reddedildiyse "Ayarları aç" bu sayfaya gider. Nova bir oynatıcı başladığında izin belirsizse uygulama açılışı başına en fazla bir kez sorar.
- **Tarayıcı JavaScript ayarı:** YouTube / YouTube Music çalma durumu ve kontrolleri için tarayıcıda JavaScript izni gerekir.
  - Chrome, Brave, Edge: Görünüm › Geliştirici › Apple Events'tan JavaScript'e izin ver.
  - Safari: Ayarlar › İleri Düzey › Web geliştiricileri için özellikleri göster, sonra Geliştir › Apple Events'tan JavaScript'e İzin Ver.
  - Kapalıyken yalnız sekme başlığı okunur; satırda "JavaScript kapalı" görünür.
- **İmza ve sıfırlanma:** Otomasyon izni uygulamanın imzasına bağlıdır. Debug derlemeleri ad-hoc imzalıdır; her yeniden derleme izinleri sıfırlayabilir. `make install`, Apple Development kimliği varsa `scripts/sign_local.py` ile kalıcı imza kullanır. Takılan bir izni sıfırlamak için: `tccutil reset AppleEvents com.limoncreatif.nova`.
- Betikler Nova'nın kendi sürecinde (OSAKit) çalışır; izin ve olaylar doğrudan Nova'ya aittir.
