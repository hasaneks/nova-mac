#if DEBUG
import SwiftUI
import AppKit

/// Debug-only visual check: `Nova --render-gallery <folder>` renders every widget family in the
/// three themes from a disposable document and real providers, writes PNGs and quits.
/// It never opens surfaces on screen or touches the user's layouts.
/// Debug-only: `Nova --weatherkit-probe` asks WeatherKit once and prints the outcome, then quits.
@MainActor enum WeatherKitProbe {
    static var requested: Bool { CommandLine.arguments.contains("--weatherkit-probe") }
    static func run() {
        Task { @MainActor in
            do {
                var preferences = WeatherPreferences()
                preferences.enabled = true; preferences.city = "Bursa"; preferences.latitude = 40.19; preferences.longitude = 29.06
                let value = try await WeatherProvider.live(preferences)
                print("WEATHERKIT OK", value.temperatureCelsius, value.condition)
            } catch {
                print("WEATHERKIT ERROR", String(describing: error))
            }
            exit(0)
        }
    }
}

/// Debug-only: `Nova --artwork-probe [videoID]` fetches a YouTube thumbnail through `MusicArtworkStore`
/// (the path browser tracks use), prints the decoded size, then quits.
@MainActor enum ArtworkProbe {
    static var requested: Bool { CommandLine.arguments.contains("--artwork-probe") }
    static func run() {
        let index = CommandLine.arguments.firstIndex(of: "--artwork-probe").map { $0 + 1 }
        let id = index.flatMap { $0 < CommandLine.arguments.count ? CommandLine.arguments[$0] : nil } ?? "dQw4w9WgXcQ"
        Task { @MainActor in
            guard let url = WebMediaURL.thumbnailURL(videoID: id) else { print("ARTWORK ERROR invalid id"); exit(1) }
            do {
                let artwork = try await MusicArtworkStore().fromURL(url)
                print("ARTWORK OK", artwork.image.width, "x", artwork.image.height, artwork.pngData.count, "bytes")
                exit(0)
            } catch {
                print("ARTWORK ERROR", String(describing: type(of: error)), String(describing: error))
                exit(1)
            }
        }
    }
}

/// Debug-only: `Nova --keep-awake-probe` holds the keep-awake assertion for a moment, checks that
/// macOS lists it and that stopping (and a past expiry) releases it, then quits.
@MainActor enum KeepAwakeProbe {
    static var requested: Bool { CommandLine.arguments.contains("--keep-awake-probe") }
    static func run() {
        Task { @MainActor in
            let controller = KeepAwakeController()
            let started = controller.start(.minutes(15))
            let held = controller.assertionRegistered
            controller.stop()
            let released = !controller.assertionRegistered && controller.session == nil
            // Expiry: an until-time two seconds ahead must release on its own.
            controller.start(.until(Date().addingTimeInterval(2)))
            let heldUntil = controller.assertionRegistered
            try? await Task.sleep(for: .seconds(3))
            let expired = !controller.assertionRegistered && controller.session == nil
            let ok = started && held && released && heldUntil && expired
            print(ok ? "KEEPAWAKE OK" : "KEEPAWAKE FAIL", "started=\(started) held=\(held) released=\(released) heldUntil=\(heldUntil) expired=\(expired)")
            controller.stop()
            exit(ok ? 0 : 1)
        }
    }
}

/// The track the gallery's music fixtures play: `--gallery-track "Title|Artist"` (promo films), else Nova's own sample.
enum GalleryTrack {
    static let pair: (title: String, artist: String) = {
        if let i = CommandLine.arguments.firstIndex(of: "--gallery-track"), i + 1 < CommandLine.arguments.count {
            let parts = CommandLine.arguments[i + 1].split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2 { return (parts[0], parts[1]) }
        }
        return ("Gece Yarısı Treni", "Nova Örnek")
    }()
    static var title: String { pair.title }
    static var artist: String { pair.artist }
}

@MainActor enum DevelopmentGallery {
    /// `--render-gallery <folder>` for stills, `--render-motion <folder>` for notch motion contact sheets.
    static var requestedFolder: URL? {
        for option in ["--render-gallery", "--render-motion", "--transform-selftest", ShelfFlowProbe.flag] {
            if let flag = CommandLine.arguments.firstIndex(of: option), flag + 1 < CommandLine.arguments.count {
                return URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
            }
        }
        return nil
    }

    static func run(into folder: URL) {
        if CommandLine.arguments.contains("--render-motion") { NotchMotionGallery.run(into: folder); return }
        if TransformProbe.requested { TransformProbe.run(into: folder); return }
        if ShelfFlowProbe.requested { ShelfFlowProbe.run(into: folder); return }
        Task { @MainActor in
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaGallery-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
            // The gallery's lock reads this scratch document, never the user's own lock settings.
            NovaLock.shared.attach(store)
            var appearance = store.sceneAppearance
            appearance.accent = .orange
            store.updateSceneAppearance(appearance)
            // Turkish unless `--gallery-language en` asks for English stills (README, promo).
            store.setLanguage(CommandLine.arguments.contains("en") && CommandLine.arguments.contains("--gallery-language") ? .en : .tr)
            if CommandLine.arguments.contains("--ai-only") {
                store.setTheme(.dark)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                renderAgents(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            // Settings › Storage only: the settings-storagepage-*.png set of the settings run.
            if CommandLine.arguments.contains("--storage-only") {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                await renderStorage(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            store.document.preferences.pomodoroEnabled = true
            store.document.preferences.waterEnabled = true
            store.setPresentationConsumer(UUID(), demand: .init(kinds: [.system]))
            var prayer = store.document.prayer
            prayer.enabled = true
            store.updatePrayerPreferences(prayer)
            // Real Open-Meteo data for the standby weather layout (the style boards install fixtures later).
            var weather = store.document.weather
            weather.enabled = true; weather.city = "Bursa"; weather.latitude = 40.19; weather.longitude = 29.06
            weather.timeZoneIdentifier = "Europe/Istanbul"
            store.updateWeatherPreferences(weather)
            store.updateStandbyPreferences(StandbyPreferences(layout: .weather, nightEnabled: false))
            store.refreshProviders()
            try? await Task.sleep(for: .seconds(2))
            store.routines.togglePomodoro()
            store.routines.toggleWater()
            try? await Task.sleep(for: .seconds(8))
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if CommandLine.arguments.contains("--menu-panel-only") {
                await MenuPanelGallery.render(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            if CommandLine.arguments.contains("--audio-only") {
                store.setTheme(.dark)
                renderAudioStates(store: store, folder: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            if CommandLine.arguments.contains("--settings-only") {
                await renderSettings(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            // Studio editor only: the studio-*.png set of the full run, for quick design passes.
            if CommandLine.arguments.contains("--studio-only") {
                await renderStudio(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            if CommandLine.arguments.contains("--notch-only") {
                store.setTheme(.dark)
                await renderNotch(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            if CommandLine.arguments.contains("--glass-only") {
                await renderGlassBoards(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            RoutineSessionGallery.render(into: folder)
            // Standby at the 14" MacBook's point size; night mode forced on for its own render.
            if CommandLine.arguments.contains("--styles-only") {
                if kinds(.system) {
                    // A real stretch of samples for the graph style: the provider records each reading for 20 s.
                    try? await Task.sleep(for: .seconds(20))
                }
                renderStyleBoards(store: store, into: folder)
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            store.setTheme(.dark)
            renderStandby(store: store, into: folder)
            if CommandLine.arguments.contains("--standby-only") {
                await renderWindow(StudioView(store: store, initialSurface: .standby), size: CGSize(width: 1280, height: 800),
                                   to: folder.appendingPathComponent("studio-standby-dark.png"))
                store.stopProviders()
                try? FileManager.default.removeItem(at: scratch)
                exit(0)
            }
            await renderNotch(store: store, into: folder)
            // Widget boards after the notch pass, so music and sessions have fixture content.
            for theme in [Theme.dark, .light, .matte] {
                store.setTheme(theme)
                store.now = Date()
                write(GalleryBoard(store: store).frame(width: 1440, height: 900), to: folder.appendingPathComponent("gallery-\(theme.rawValue).png"))
            }
            await renderGlassBoards(store: store, into: folder)
            renderStyleBoards(store: store, into: folder)
            for theme in [Theme.light, .dark] {
                store.setTheme(theme)
                // Light shows the widget inspector, dark the scene inspector.
                store.selectedWidgetID = theme == .light ? store.layout(for: store.selectedDisplayID).widgets.first?.id : nil
                await renderWindow(StudioView(store: store), size: CGSize(width: 1280, height: 800),
                                   to: folder.appendingPathComponent("studio-\(theme.rawValue).png"))
            }
            store.setTheme(.dark)
            store.selectedWidgetID = store.layout(for: store.selectedDisplayID).widgets.first?.id
            await renderWindow(StudioView(store: store), size: CGSize(width: 1280, height: 800),
                               to: folder.appendingPathComponent("studio-inspector-dark.png"))
            store.selectedWidgetID = nil
            await renderWindow(StudioView(store: store, initialGallery: .clock), size: CGSize(width: 1280, height: 800),
                               to: folder.appendingPathComponent("studio-gallery-dark.png"))
            await renderWindow(StudioView(store: store, initialSurface: .standby), size: CGSize(width: 1280, height: 800),
                               to: folder.appendingPathComponent("studio-standby-dark.png"))
            // Tall enough to show the notch Behavior section under the live preview.
            await renderWindow(StudioView(store: store, initialSurface: .notch), size: CGSize(width: 1280, height: 1500),
                               to: folder.appendingPathComponent("notch-settings-behavior.png"))
            await MenuPanelGallery.render(store: store, into: folder)
            store.stopProviders()
            try? FileManager.default.removeItem(at: scratch)
            exit(0)
        }
    }

    /// Settings pages in light, dark and increased contrast. The off-screen window is never key,
    /// so the switches show the inactive-window state that AppKit draws gray.
    private static func renderSettings(store: AppStore, into folder: URL) async {
        let clock = store.layout(for: store.selectedDisplayID).widgets.first { $0.kind == .clock }
        func page(_ name: String, _ view: some View, theme: Theme, contrast: ColorSchemeContrast? = nil) async {
            store.setTheme(theme)
            await renderWindow(view.toggleStyle(.nova).tint(store.sceneAppearance.accent.color)
                                .environment(\.novaContrastPreview, contrast)
                                .environment(\.locale, store.locale)
                                .background(Color(nsColor: .windowBackgroundColor))
                                .environment(\.colorScheme, theme == .dark ? .dark : .light),
                               size: CGSize(width: 720, height: 900),
                               to: folder.appendingPathComponent("settings-\(name)-\(theme.rawValue)\(contrast == .increased ? "-contrast" : "").png"))
        }
        // Fixture apps only: the Apps page must never list what is installed on the rendering Mac.
        let uninstall = AppUninstallScanner.shared
        let fixtureApps = [("Sketchpad", "com.example.sketchpad", 412_000_000), ("Notely", "com.example.notely", 96_400_000),
                           ("PixelForge", "com.example.pixelforge", 1_840_000_000), ("Tunebox", "com.example.tunebox", 233_000_000),
                           ("Waypoint", "com.example.waypoint", 58_700_000), ("Zipline", "com.example.zipline", 12_300_000)]
            .map { (UninstallApp(name: $0.0, bundleID: $0.1, teamID: "EXAMPLE123", url: URL(fileURLWithPath: "/Applications/\($0.0).app")), Int64($0.2)) }
        let sizes = Dictionary(uniqueKeysWithValues: fixtureApps.map { ($0.0.url, $0.1) })
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let leftovers = [
            Leftover(url: library.appendingPathComponent("Application Support/Sketchpad"), category: .applicationSupport, confidence: .exact, requiresAdmin: false, size: 684_000_000),
            Leftover(url: library.appendingPathComponent("Caches/com.example.sketchpad"), category: .caches, confidence: .exact, requiresAdmin: false, size: 221_000_000),
            Leftover(url: library.appendingPathComponent("Preferences/com.example.sketchpad.plist"), category: .preferences, confidence: .exact, requiresAdmin: false, size: 12_288),
            Leftover(url: library.appendingPathComponent("Saved Application State/com.example.sketchpad.savedState"), category: .savedState, confidence: .exact, requiresAdmin: false, size: 40_960),
            Leftover(url: library.appendingPathComponent("HTTPStorages/com.example.sketchpad"), category: .httpStorages, confidence: .exact, requiresAdmin: false, size: 1_200_000),
            Leftover(url: library.appendingPathComponent("Logs/Sketchpad"), category: .logs, confidence: .name, requiresAdmin: false, size: 8_400_000),
            Leftover(url: URL(fileURLWithPath: "/Library/LaunchAgents/com.example.sketchpad.updater.plist"), category: .launchAgents, confidence: .exact, requiresAdmin: true, size: 4_096)]
        for theme in [Theme.light, .dark] {
            store.setTheme(theme)
            uninstall.galleryFixture(apps: fixtureApps.map(\.0), sizes: sizes, access: .granted)
            await renderWindow(NovaSettingsView(store: store, initialSection: "apps"), size: CGSize(width: 1080, height: 740),
                               to: folder.appendingPathComponent("settings-apps-list-\(theme.rawValue).png"))
            uninstall.galleryFixture(apps: fixtureApps.map(\.0), sizes: sizes, selected: fixtureApps[0].0, leftovers: leftovers, access: .granted)
            await renderWindow(NovaSettingsView(store: store, initialSection: "apps"), size: CGSize(width: 1080, height: 740),
                               to: folder.appendingPathComponent("settings-apps-detail-\(theme.rawValue).png"))
        }
        for theme in [Theme.light, .dark] {
            await renderWindow(NovaSettingsView(store: { store.setTheme(theme); return store }()), size: CGSize(width: 1080, height: 740),
                               to: folder.appendingPathComponent("settings-general-\(theme.rawValue).png"))
            for section in ["general", "displays", "templates", "notch", "widgets", "standby", "todo", "prayer", "routines", "health", "keySound", "integrations", "home", "automation", "permissions", "security", "storage"] {
                await renderWindow(NovaSettingsView(store: store, initialSection: section), size: CGSize(width: 1080, height: 740),
                                   to: folder.appendingPathComponent("settings-v2-\(section)-\(theme.rawValue).png"))
            }
            for (name, kind, phase) in [("ask", PermissionKind.notifications, PermissionPrimerFlow.Phase.asking(.prime)),
                                        ("guide", .accessibility, .waiting), ("granted", .location, .finished(true))] {
                let model = PermissionPrimerModel(kind: kind)
                model.phase = phase
                await renderWindow(PermissionPrimerView(model: model, theme: theme, allow: {}, openSettings: {}, later: {})
                                    .padding(30).environment(\.colorScheme, theme == .dark ? .dark : .light),
                                   size: CGSize(width: 440, height: 560),
                                   to: folder.appendingPathComponent("primer-\(name)-\(theme.rawValue).png"))
            }
            for step in 0..<OnboardingView.stepCount {
                await renderWindow(OnboardingView(store: store, previewStep: step, personas: [.developer, .wellbeing]),
                                   size: CGSize(width: 760, height: 600),
                                   to: folder.appendingPathComponent("onboarding-\(step)-\(theme.rawValue).png"))
            }
            await page("keysound", KeySoundSettingsView(store: store), theme: theme)
            await page("routines", RoutineSettingsView(store: store), theme: theme)
            await page("standby", StandbySettingsView(store: store), theme: theme)
            await page("notch", NotchSettingsView(store: store), theme: theme)
            // C2: the Widgets page at the settings column's width and its add sheet.
            await page("widgetspage-off", WidgetSettingsView(store: store).frame(width: 760), theme: theme)
            store.document.preferences.desktopEnabled = true
            await page("widgetspage", WidgetSettingsView(store: store).frame(width: 760), theme: theme)
            store.document.preferences.desktopEnabled = false
            await page("widgets-sheet", WidgetAddSheet(store: store, kind: .weather, onAdd: { _ in }, onStudio: {}, onClose: {}), theme: theme)
            await page("widgets-sheet-clock", WidgetAddSheet(store: store, kind: .clock, onAdd: { _ in }, onStudio: {}, onClose: {}), theme: theme)
            if let clock { await page("clock", NotchCardSection(theme: theme) { ClockInspector(store: store, widget: clock) }.padding(20), theme: theme) }
            await HomeGallery.renderSettings(store: store) { name, view in await page(name, view, theme: theme) }
            await page("security-off", SecuritySettingsView(store: store), theme: theme)
            let savedSecurity = store.document.security
            store.setSecurityPreferences(SecurityPreferences(lockEnabled: true, shieldedApps: ["com.apple.Notes", "com.apple.MobileSMS"]))
            await page("security-on", SecuritySettingsView(store: store), theme: theme)
            store.setSecurityPreferences(SecurityPreferences(lockEnabled: true, shieldedApps: ["com.apple.Notes"], faceUnlock: true))
            await page("security-face", SecuritySettingsView(store: store), theme: theme)
            await page("security-face-consent", FaceConsentSheet { _ in }, theme: theme)
            await page("security-curtain", CurtainView(appName: "Notes", icon: NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app")), theme: theme)
            await page("security-gate", NovaLockGate { Text(verbatim: "unlocked") }, theme: theme)
            store.setSecurityPreferences(savedSecurity)
        }
        await HomeGallery.renderSettings(store: store) { name, view in await page(name, view, theme: .matte) }
        store.setSecurityPreferences(SecurityPreferences(lockEnabled: true))
        await page("security-on", SecuritySettingsView(store: store), theme: .matte)
        await page("security-gate", NovaLockGate { Text(verbatim: "unlocked") }, theme: .matte)
        store.document.preferences.desktopEnabled = true
        await page("widgetspage", WidgetSettingsView(store: store).frame(width: 760), theme: .matte)
        store.document.preferences.desktopEnabled = false
        await page("widgets-sheet", WidgetAddSheet(store: store, kind: .prayer, onAdd: { _ in }, onStudio: {}, onClose: {}), theme: .matte)
        store.setSecurityPreferences(.init())
        // The notch's face scan beat, drawn on the notch's black under a 32-pt camera band.
        let faceBeats = VStack(spacing: 24) {
            ForEach([FaceUnlock.NotchState.scanning, .recognized, .failed], id: \.self) { state in
                VStack(spacing: 0) {
                    Color.black.frame(height: 32)
                    FaceNotchRow(state: state)
                }
                .frame(width: FaceNotchRow.width)
                .background(Color.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24))
            }
        }.padding(40)
        await page("security-face-notch", faceBeats, theme: .dark)
        await page("keysound", KeySoundSettingsView(store: store), theme: .light, contrast: .increased)
        await page("keysound", KeySoundSettingsView(store: store), theme: .dark, contrast: .increased)
        await page("keysound", KeySoundSettingsView(store: store), theme: .matte)
        // Every module on: the order list marks the ones behind the floating dock's "more" button.
        let savedNotch = store.document.notch
        var crowded = savedNotch
        crowded.enabledContents = NotchContent.allCases.filter { $0 != .automatic }
        store.setNotchPreferences(crowded)
        for theme in [Theme.light, .dark] {
            await page("notch-modules", NotchSettingsView(store: store, modulesOnly: true), theme: theme)
        }
        store.setNotchPreferences(savedNotch)
        // Each Notch sub-page at the settings column's width, light and dark, with the notch on.
        let savedNotchEnabled = store.document.preferences.notchEnabled
        store.document.preferences.notchEnabled = true
        // A display without a camera notch shows the panel only as an additional display.
        store.editNotch { $0.additionalDisplayIDs.append(store.selectedDisplayID) }
        defer {
            store.document.preferences.notchEnabled = savedNotchEnabled
            store.setNotchPreferences(savedNotch)
        }
        for theme in [Theme.light, .dark] {
            for tab in NotchSettingsTab.allCases {
                store.setTheme(theme)
                await renderWindow(NotchSettingsView(store: store, initialTab: tab).toggleStyle(.nova)
                                    .tint(store.sceneAppearance.accent.color)
                                    .environment(\.locale, store.locale)
                                    .scrollContentBackground(.hidden)
                                    .background(Color(nsColor: .windowBackgroundColor))
                                    .environment(\.colorScheme, theme == .dark ? .dark : .light),
                                   size: CGSize(width: 860, height: 1100),
                                   to: folder.appendingPathComponent("settings-notchpage-\(tab.rawValue)-\(theme.rawValue).png"))
            }
        }
        // The display's own size: wide panel, short body, large band; the size card starts on that display.
        store.editNotch {
            $0.setSize(NotchSize(expandedWidth: 980, maxBodyHeight: 260, idleWidth: 210, idleHeight: 22), for: store.selectedDisplayID)
        }
        for theme in [Theme.light, .dark] {
            store.setTheme(theme)
            await renderWindow(NotchSettingsView(store: store, initialTab: .appearance).toggleStyle(.nova)
                                .tint(store.sceneAppearance.accent.color)
                                .environment(\.locale, store.locale)
                                .scrollContentBackground(.hidden)
                                .background(Color(nsColor: .windowBackgroundColor))
                                .environment(\.colorScheme, theme == .dark ? .dark : .light),
                               size: CGSize(width: 860, height: 1300),
                               to: folder.appendingPathComponent("settings-notchpage-appearance-size-\(theme.rawValue).png"))
        }
        // The Connections page at the settings column's width: as stored, then with AI and weather on.
        let savedIntegrations = store.document.integrations
        let savedWeather = store.document.weather
        for (suffix, on) in [("", false), ("-on", true)] {
            if on {
                var integrations = savedIntegrations; integrations.aiEnabled = true
                store.updateIntegrations(integrations)
                store.document.weather.enabled = true
            }
            for theme in [Theme.light, .dark] {
                store.setTheme(theme)
                await renderWindow(IntegrationSettingsView(store: store).toggleStyle(.nova)
                                    .tint(store.sceneAppearance.accent.color)
                                    .environment(\.locale, store.locale)
                                    .scrollContentBackground(.hidden)
                                    .background(Color(nsColor: .windowBackgroundColor))
                                    .environment(\.colorScheme, theme == .dark ? .dark : .light),
                                   size: CGSize(width: 860, height: on ? 1800 : 1400),
                                   to: folder.appendingPathComponent("settings-integrationspage\(suffix)-\(theme.rawValue).png"))
            }
        }
        store.updateIntegrations(savedIntegrations)
        store.document.weather = savedWeather
        await renderStorage(store: store, into: folder)
        // Each Standby sub-page at the settings column's width, light and dark.
        for theme in [Theme.light, .dark] {
            for tab in StandbySettingsTab.allCases {
                store.setTheme(theme)
                await renderWindow(StandbySettingsView(store: store, initialTab: tab).toggleStyle(.nova)
                                    .tint(store.sceneAppearance.accent.color)
                                    .environment(\.locale, store.locale)
                                    .scrollContentBackground(.hidden)
                                    .background(Color(nsColor: .windowBackgroundColor))
                                    .environment(\.colorScheme, theme == .dark ? .dark : .light),
                                   size: CGSize(width: 860, height: 1300),
                                   to: folder.appendingPathComponent("settings-standbypage-\(tab.rawValue)-\(theme.rawValue).png"))
            }
        }
    }

    /// Settings › Storage with fixture scan results, light, dark and matte, at the settings column's width.
    private static func renderStorage(store: AppStore, into folder: URL) async {
        for theme in [Theme.light, .dark, .matte] {
            store.setTheme(theme)
            await StorageGallery.render(store: store) { name, view, height in
                await renderWindow(view.toggleStyle(.nova)
                                    .tint(store.sceneAppearance.accent.color)
                                    .environment(\.locale, store.locale)
                                    .scrollContentBackground(.hidden)
                                    .background(Color(nsColor: .windowBackgroundColor))
                                    .environment(\.colorScheme, theme == .dark ? .dark : .light),
                                   size: CGSize(width: 860, height: height),
                                   to: folder.appendingPathComponent("settings-storagepage-\(name)-\(theme.rawValue).png"))
            } window: { name in
                await renderWindow(NovaSettingsView(store: store, initialSection: name), size: CGSize(width: 1080, height: 740),
                                   to: folder.appendingPathComponent("settings-v2-\(name)-\(theme.rawValue).png"))
            }
        }
    }

    /// Every standby page (and every clock face) at 16:10 and 16:9, then the night view.
    /// Real prayer and weather data; pages without data show their clock fallback.
    private static func renderStandby(store: AppStore, into folder: URL) {
        let sizes: [(suffix: String, size: CGSize)] = [("", CGSize(width: 1512, height: 982)), ("-169", CGSize(width: 1920, height: 1080))]
        func shot(_ name: String) {
            for (suffix, size) in sizes {
                write(StandbyRoot(store: store, displayID: "gallery", safeInsets: NSEdgeInsets()).frame(width: size.width, height: size.height),
                      to: folder.appendingPathComponent("standby-\(name)\(suffix).png"))
            }
        }
        for layout in StandbyLayout.allCases {
            store.updateStandbyPreferences(StandbyPreferences(layout: layout, nightEnabled: false))
            shot(layout.rawValue)
        }
        for face in StandbyClockFace.allCases {
            store.updateStandbyPreferences(StandbyPreferences(layout: .clock, nightEnabled: false, clockFace: face))
            shot("clock-\(face.rawValue)")
        }
        // Data pages whose feature is on but has nothing yet: the honest empty state.
        for source in [StandbyDataSource.prayer, .weather] {
            let size = CGSize(width: 1512, height: 982)
            write(ZStack { Color.black; StandbyEmptyPage(store: store, source: source, metrics: StandbyMetrics(size: size, safeTop: 0)) }
                    .frame(width: size.width, height: size.height).environment(\.colorScheme, .dark).environment(\.locale, store.locale),
                  to: folder.appendingPathComponent("standby-empty-\(source.rawValue).png"))
        }
        let minute = Calendar.current.component(.hour, from: Date()) * 60
        store.updateStandbyPreferences(StandbyPreferences(nightEnabled: true, nightStartMinute: minute, nightEndMinute: (minute + 120) % 1440))
        shot("night")
        store.updateStandbyPreferences(StandbyPreferences(layout: .clock, nightEnabled: false))
    }

    private static func kinds(_ kind: WidgetKind) -> Bool {
        guard let index = CommandLine.arguments.firstIndex(of: "--kinds"), index + 1 < CommandLine.arguments.count else { return true }
        return CommandLine.arguments[index + 1].split(separator: ",").contains { $0 == kind.rawValue }
    }

    /// One board per family: every style at small, medium and wide sizes, dark and light.
    private static func renderStyleBoards(store: AppStore, into folder: URL) {
        let kinds = CommandLine.arguments.firstIndex(of: "--kinds").flatMap { index in
            index + 1 < CommandLine.arguments.count ? CommandLine.arguments[index + 1].split(separator: ",").compactMap { WidgetKind(rawValue: String($0)) } : nil
        } ?? WidgetKind.allCases
        if kinds.contains(.weather) { WeatherGallery.prepare(store) }
        if kinds.contains(.ai) { installAgentFixture(store) }
        if kinds.contains(.home) { HomeGallery.prepareWidgets() }
        if store.music.snapshot == nil {
            store.music.galleryFixture(MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: "", isPlaying: true,
                                                     artworkData: nil, artworkURL: nil, position: 98, duration: 232), artwork: galleryArtwork())
        }
        var observations: [UUID: [HealthObservation]] = [:]
        if kinds.contains(.health) && store.document.healthEndpoints.isEmpty {
            // Reserved .invalid hosts; the fixture replaces checks so nothing is requested.
            let services: [(String, [HealthObservation])] = [
                ("API", [.success(statusCode: 200), .success(statusCode: 200)]),
                ("Web", [.success(statusCode: 200), .success(statusCode: 200)]),
                ("Ödeme", [.failure(statusCode: 503), .failure(statusCode: 503)]),
                ("CDN", [.success(statusCode: 204), .success(statusCode: 204)]),
                ("Auth", [.credentialsUnavailable]),
                ("Webhook", [])]
            for (index, (name, values)) in services.enumerated() {
                guard let url = URL(string: "https://service\(index).gallery.invalid/health") else { continue }
                let endpoint = HealthEndpoint(name: name, url: url)
                store.saveHealthEndpoint(endpoint)
                observations[endpoint.id] = values
            }
        }
        // The clock board also checks matte paper tones.
        for theme in kinds == [.clock] ? [Theme.dark, .light, .matte] : [Theme.dark, .light] {
            store.setTheme(theme)
            store.now = Date()
            for kind in kinds where WidgetStyleCatalog.styles(for: kind).count > 1 || kind == .ai {
                // Theme changes reconfigure the coordinator; the fixture goes in right before the draw.
                if kind == .health && !observations.isEmpty { store.health.galleryFixture(observations) }
                let rows = CGFloat(WidgetStyleCatalog.styles(for: kind).count)
                let tall = kind == .prayer || kind == .clock
                let extra: CGFloat = kind == .prayer ? 236 : kind == .ai ? 336 : 0
                write(StyleBoard(store: store, kind: kind).frame(width: kind == .clock ? 2044 : tall ? 1820 : kind == .ai ? 1420 : 1240, height: 56 + rows * (tall ? 416 : 236) + extra),
                      to: folder.appendingPathComponent("styles-\(kind.rawValue)-\(theme.rawValue).png"))
            }
            if kinds.contains(.home) {
                HomeGallery.renderStates(store: store, theme: theme) { view, name in write(view, to: folder.appendingPathComponent(name)) }
            }
        }
        if kinds.contains(.weather) { WeatherGallery.renderConditionBoards(store, into: folder) }
    }

    /// Notch states on a 14" MacBook band. Fixture media and sessions exist only in this disposable store.
    private static func renderNotch(store: AppStore, into folder: URL) async {
        let band = CGSize(width: 190, height: 32)
        LauncherGallery.render(store: store, into: folder)
        for kind in [WidgetKind.pomodoro, .eye, .breathing, .water] { RoutineDescriptor(kind: kind, store: store).reset() }
        DisplayDimmer.shared.refreshTargets()
        func shot(_ name: String, expanded: Bool, peek: Bool = false, tab: NotchTab? = nil, clock: Date? = nil,
                  notice: Bool = false, fileDrag: Bool = false, hoverTab: NotchTab? = nil, overflowOpen: Bool = false,
                  cameraBand: CGSize? = nil, size: NotchSize = .standard, screenWidth: CGFloat = 1512) {
            let interaction = NotchInteraction()
            interaction.stillFrame = true
            interaction.previewHoveredTab = hoverTab
            interaction.dockOverflowOpen = overflowOpen
            interaction.pinned = expanded
            interaction.hovered = peek
            interaction.clockOverride = clock
            interaction.showsNoticeInPreview = notice
            interaction.fileDragActive = fileDrag
            let board = NotchGalleryBoard(store: store, band: cameraBand ?? band, interaction: interaction, tab: tab,
                                          size: size, screenWidth: screenWidth)
            // The first pass measures the content; the second draws at the measured height.
            _ = ImageRenderer(content: board).nsImage
            interaction.pinned = expanded // the offscreen pass's disappearance collapses it
            interaction.hovered = peek
            write(board, to: folder.appendingPathComponent(name + ".png"))
        }
        shot("notch-compact-empty", expanded: false)
        // A 1920-wide screen without a camera housing and a custom size: wide panel, short body, large band.
        let custom = NotchSize(expandedWidth: 980, maxBodyHeight: 260, idleWidth: 210, idleHeight: 22)
        shot("notch-nohousing-compact", expanded: false, cameraBand: .zero, size: custom, screenWidth: 1920)
        shot("notch-nohousing-open", expanded: true, cameraBand: .zero, size: custom, screenWidth: 1920)
        shot("notch-nohousing-standard-compact", expanded: false, cameraBand: .zero, screenWidth: 1920)
        store.keepAwake.galleryFixture(KeepAwakeSession(.minutes(30), now: Date()))
        shot("notch-nohousing-compact-keep-awake", expanded: false, cameraBand: .zero, size: custom, screenWidth: 1920)
        shot("notch-nohousing-peek-keep-awake", expanded: false, peek: true, cameraBand: .zero, size: custom, screenWidth: 1920)
        // A closed width wider than the camera housing: wings stretch to it.
        let wideClosed = NotchSize(idleWidth: 360)
        shot("notch-housing-wide-compact-keep-awake", expanded: false, size: wideClosed)
        store.keepAwake.galleryFixture(nil)
        shot("notch-housing-wide-compact", expanded: false, size: wideClosed)
        // Keep awake alone in the wings (timed and indefinite), its peek, then off again.
        store.keepAwake.galleryFixture(KeepAwakeSession(.minutes(30), now: Date()))
        shot("notch-compact-keep-awake", expanded: false)
        shot("notch-peek-keep-awake", expanded: false, peek: true)
        store.keepAwake.galleryFixture(KeepAwakeSession(.indefinite, now: Date()))
        shot("notch-compact-keep-awake-indefinite", expanded: false)
        store.keepAwake.galleryFixture(nil)
        // A browser download in the wings and its peek; then two at once, one without a known size.
        DownloadMonitor.shared.galleryFixture([("Sunum-taslak-v3.key", 0.42)])
        shot("notch-compact-download", expanded: false)
        shot("notch-peek-download", expanded: false, peek: true)
        DownloadMonitor.shared.galleryFixture([("Sunum-taslak-v3.key", 0.42), ("macOS-Kurulum.dmg", nil)])
        shot("notch-compact-download-several", expanded: false)
        DownloadMonitor.shared.galleryFixture([])
        store.music.galleryFixture(MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: "", isPlaying: true,
                                                 artworkData: nil, artworkURL: nil, position: 98, duration: 232), artwork: galleryArtwork())
        shot("notch-compact-music", expanded: false)
        shot("notch-peek-music", expanded: false, peek: true)
        // Eye rest beside music: between pulses the wings stay with music; the pulse shows the timer.
        store.document.preferences.eyeEnabled = true
        try? await Task.sleep(for: .milliseconds(300))
        store.routines.toggleEye()
        let interval = NotchRoutineSalience.pulseInterval
        let minute = (Date().timeIntervalSince1970 / interval).rounded(.down) * interval
        shot("notch-compact-routine-pulse-off", expanded: false, clock: Date(timeIntervalSince1970: minute + 30))
        shot("notch-compact-routine-pulse-on", expanded: false, clock: Date(timeIntervalSince1970: minute + 1))
        RoutineDescriptor(kind: .eye, store: store).reset()
        installAgentFixture(store)
        shot("notch-compact-music-alert", expanded: false)
        // AI notices as the notch peek draws them: approval, done with duration, and a private notch.
        for (index, session) in store.agents.snapshots.filter({ [.awaitingApproval, .awaitingInput, .completed, .failed].contains($0.state) }).enumerated() {
            store.notchNoticeImage = AgentStyle.mark(session.provider)
            write(NotchNoticeGalleryBoard(store: store, band: band, session: session, isPrivate: false),
                  to: folder.appendingPathComponent("notch-peek-ai-notice-\(index + 1).png"))
        }
        if let session = store.agents.snapshots.first {
            store.moments.enqueue(NotchMoment(kind: .ai, key: NotchMoment.Key.ai(session.id), symbol: "sparkles",
                                              assetName: AgentStyle.mark(session.provider), title: AgentStyle.headline(session),
                                              text: AgentStyle.noticeDetail(session, locale: store.locale),
                                              privateText: AgentStyle.privateNoticeDetail(session)))
            write(NotchNoticeGalleryBoard(store: store, band: band, session: session, isPrivate: true),
                  to: folder.appendingPathComponent("notch-peek-ai-notice-private.png"))
            store.moments.clear()
        }
        store.routines.togglePomodoro()
        shot("notch-compact-routine", expanded: false)
        shot("notch-peek-routine", expanded: false, peek: true)
        // A store edit restarts real-player polling, which can replace the fixture; it goes back in once that settles.
        try? await Task.sleep(for: .milliseconds(600))
        store.music.galleryFixture(MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: "Örnek Albüm", isPlaying: true,
                                                 artworkData: nil, artworkURL: nil, position: 98, duration: 232), artwork: galleryArtwork())
        shot("notch-expanded-overview", expanded: true)
        // The header with every module on: the icon row scrolls only in this crowded case.
        let savedNotch = store.document.notch
        var allTabs = savedNotch
        allTabs.enabledContents = NotchContent.allCases.filter { $0 != .automatic }
        store.setNotchPreferences(allTabs)
        shot("notch-header-all-tabs", expanded: true, tab: .module(.calendar))
        // Tab bar placements: the header row, the bottom dock and the floating dock (default); every module on
        // shows how a crowded dock fits.
        for placement in NotchTabBarPlacement.allCases {
            var placed = savedNotch
            placed.tabBarPlacement = placement
            store.setNotchPreferences(placed)
            store.music.galleryFixture(MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: "Örnek Albüm", isPlaying: true,
                                                     artworkData: nil, artworkURL: nil, position: 98, duration: 232), artwork: galleryArtwork())
            shot("notch-tabbar-\(placement.rawValue)-overview", expanded: true)
            shot("notch-tabbar-\(placement.rawValue)-music", expanded: true, tab: .module(.music))
            placed.enabledContents = allTabs.enabledContents
            store.setNotchPreferences(placed)
            shot("notch-tabbar-\(placement.rawValue)-all-tabs", expanded: true, tab: .module(.calendar))
        }
        // The floating dock: nine tabs fit; a hovered icon names itself above the dock. Past nine, "more"
        // holds the rest: closed, open, and holding the selection of a tab in the closed row.
        var floating = savedNotch
        floating.tabBarPlacement = .floatingDock
        floating.enabledContents = [.music, .ai, .health, .prayer, .routines, .audio, .calendar, .system]
        store.setNotchPreferences(floating)
        store.music.galleryFixture(MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: "Örnek Albüm", isPlaying: true,
                                                 artworkData: nil, artworkURL: nil, position: 98, duration: 232), artwork: galleryArtwork())
        shot("notch-dock-9-tabs", expanded: true, tab: .module(.music))
        shot("notch-dock-9-tabs-hover", expanded: true, tab: .module(.music), hoverTab: .module(.prayer))
        floating.enabledContents = allTabs.enabledContents
        store.setNotchPreferences(floating)
        let lastModule = floating.enabledContents.last(where: NotchModuleRegistry.isImplemented) ?? .home
        shot("notch-dock-13-tabs", expanded: true, tab: .module(.music))
        shot("notch-dock-13-tabs-more", expanded: true, tab: .module(.music), overflowOpen: true)
        shot("notch-dock-13-tabs-more-hover", expanded: true, tab: .module(lastModule), hoverTab: .module(.calendar), overflowOpen: true)
        shot("notch-dock-13-tabs-hidden-selection", expanded: true, tab: .module(lastModule))
        store.setNotchPreferences(savedNotch)
        store.music.galleryFixture(MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: "Örnek Albüm", isPlaying: true,
                                                 artworkData: nil, artworkURL: nil, position: 98, duration: 232), artwork: galleryArtwork())
        for module in [NotchContent.music, .routines, .prayer, .ai, .health, .system] {
            shot("notch-expanded-" + module.rawValue, expanded: true, tab: .module(module))
        }
        FocusGallery.shots(store) { name, expanded, tab in shot(name, expanded: expanded, tab: tab) }
        // The slim system row with one pill opened, a running hold (closed, then its chips), and a desktop Mac.
        // A fixed laptop reading with a full minute of trend, so each opened chart shows its shape.
        let laptop = systemFixture(battery: true)
        NotchSystemModule.gallerySnapshot = laptop.snapshot
        NotchSystemModule.galleryHistory = laptop.history
        NotchMemoryApps.galleryRows = memoryAppsFixture()
        for (focus, name) in [(NotchSystemModule.Focus.cpu, "cpu"), (.network, "network"), (.memory, "memory"), (.battery, "battery"), (.brightness, "brightness")] {
            NotchSystemModule.galleryFocus = focus
            shot("notch-expanded-system-" + name, expanded: true, tab: .module(.system))
        }
        // Critical pressure tints the pill and the stat; the second app waits on its quit confirmation.
        var pressured = laptop.snapshot
        pressured.memoryPressure = .critical
        pressured.swapUsedBytes = 6_120_000_000
        NotchSystemModule.gallerySnapshot = pressured
        NotchMemoryApps.galleryConfirming = 102
        NotchSystemModule.galleryFocus = .memory
        shot("notch-expanded-system-memory-critical", expanded: true, tab: .module(.system))
        NotchMemoryApps.galleryConfirming = nil
        NotchMemoryApps.galleryRows = nil
        NotchSystemModule.gallerySnapshot = laptop.snapshot
        NotchSystemModule.galleryFocus = nil
        // Plugged in and held below full: the pill's note names the plug state instead of a time.
        var plugged = laptop.snapshot
        plugged.batteryPhase = .pluggedIn
        NotchSystemModule.gallerySnapshot = plugged
        shot("notch-expanded-system-plugged", expanded: true, tab: .module(.system))
        NotchSystemModule.gallerySnapshot = laptop.snapshot
        store.keepAwake.galleryFixture(KeepAwakeSession(.minutes(15), now: Date()))
        shot("notch-expanded-system-keep-awake", expanded: true, tab: .module(.system))
        store.keepAwake.galleryFixture(KeepAwakeSession(.until(Date().addingTimeInterval(5_400)), now: Date()))
        NotchSystemModule.galleryFocus = .keepAwake
        shot("notch-expanded-system-keep-awake-until", expanded: true, tab: .module(.system))
        NotchKeepAwakeTile.galleryChoosingUntil = true
        shot("notch-expanded-system-keep-awake-until-choices", expanded: true, tab: .module(.system))
        NotchKeepAwakeTile.galleryChoosingUntil = false
        store.keepAwake.galleryFixture(nil)
        // No battery and a warm Mac: only the disk pill follows the network and the thermal badge appears.
        NotchSystemModule.galleryFocus = nil
        let desktop = systemFixture(battery: false)
        NotchSystemModule.gallerySnapshot = desktop.snapshot
        NotchSystemModule.galleryHistory = desktop.history
        shot("notch-expanded-system-desktop", expanded: true, tab: .module(.system))
        NotchSystemModule.galleryFocus = .disk
        shot("notch-expanded-system-desktop-disk", expanded: true, tab: .module(.system))
        NotchSystemModule.galleryFocus = nil
        NotchSystemModule.gallerySnapshot = nil
        NotchSystemModule.galleryHistory = nil
        // Reduce Transparency: flat opaque cards with clear borders, no ambient glow.
        do {
            let interaction = NotchInteraction()
            interaction.stillFrame = true
            interaction.pinned = true
            let board = NotchGalleryBoard(store: store, band: band, interaction: interaction, tab: nil, reduceTransparency: true)
            _ = ImageRenderer(content: board).nsImage
            interaction.pinned = true
            write(board, to: folder.appendingPathComponent("notch-expanded-overview-reduced-transparency.png"))
        }
        // AI: plan usage beside activity-only tools, then a working lead with its running command.
        // AI: usage, approval, working lead, history, servers and the private notch (AI rows keep mark, state and time).
        renderAgentViews(store: store, fixture: store.agents.snapshots) { shot($0, expanded: true, tab: .module(.ai)) }
        store.document.notch.hideSensitiveData = true
        shot("notch-expanded-overview-private", expanded: true)
        store.document.notch.hideSensitiveData = false
        // App volume as it really is on this Mac, then the permission state, on the notch and in light panels.
        write(AppVolumeGalleryBoard(), to: folder.appendingPathComponent("notch-volume-current.png"))
        AppAudioController.shared.galleryPermissionDenied(true)
        write(AppVolumeGalleryBoard(), to: folder.appendingPathComponent("notch-volume-permission.png"))
        AppAudioController.shared.galleryPermissionDenied(false)
        let plainShot = { (name: String, expanded: Bool, peek: Bool, tab: NotchTab?, clock: Date?, notice: Bool, fileDrag: Bool) in
            shot(name, expanded: expanded, peek: peek, tab: tab, clock: clock, notice: notice, fileDrag: fileDrag)
        }
        await renderDeviceModules(store: store, shot: plainShot)
        await RevenueGallery.renderSettings(store: store, into: folder)
        renderAudioFixture(store: store, folder: folder, shot: plainShot)
    }

    /// Sound tab layout with fixture apps, meter levels, boost, EQ and outputs (gallery only;
    /// held in memory, never saved or tapped), then the real state is put back.
    /// A system reading and the minute before it, one sample a second, ending on the reading.
    /// The desktop variant has no battery and is warm, so disk and the thermal badge take part.
    private static func systemFixture(battery: Bool) -> (snapshot: SystemSnapshot, history: SystemHistory) {
        let now = Date()
        func wave(_ t: Double, _ base: Double, _ swing: Double, _ speed: Double) -> Double {
            max(0, base + swing * sin(t * speed) + swing * 0.5 * sin(t * speed * 2.7 + 1))
        }
        var history = SystemHistory()
        var last = SystemSample(date: now)
        for second in stride(from: 60, through: 0, by: -1) {
            let t = Double(60 - second)
            let burst = (38...46).contains(t) ? 4_200_000.0 : 0
            last = SystemSample(date: now.addingTimeInterval(-Double(second)),
                                cpu: min(100, wave(t, battery ? 22 : 40, 9, 0.35)), memory: battery ? 74 + t * 0.03 : 62,
                                gpu: battery ? wave(t, 12, 5, 0.5) : nil,
                                diskRead: wave(t, 600_000, 500_000, 0.6) + burst * 0.6, diskWrite: wave(t, 240_000, 180_000, 0.45),
                                networkDown: wave(t, 900_000, 600_000, 0.3) + burst, networkUp: wave(t, 70_000, 40_000, 0.5))
            history.record(last, interval: 1)
        }
        let snapshot = SystemSnapshot(cpuPercent: last.cpu, usedMemoryBytes: UInt64((last.memory ?? 0) / 100 * 34_359_738_368),
                                      totalMemoryBytes: 34_359_738_368, gpuPercent: last.gpu,
                                      diskReadRate: last.diskRead, diskWriteRate: last.diskWrite, diskFreeBytes: 612_000_000_000,
                                      diskTotalBytes: 994_662_584_320,
                                      networkDownRate: last.networkDown, networkUpRate: last.networkUp,
                                      batteryPercent: battery ? 84 : nil, isCharging: battery ? false : nil,
                                      batteryMinutes: battery ? 312 : nil, batteryHealth: battery ? "Good" : nil,
                                      batteryPhase: battery ? .onBattery : nil,
                                      thermal: battery ? .normal : .warm, memoryPressure: .normal,
                                      swapUsedBytes: battery ? 1_240_000_000 : 0, sampledAt: now)
        return (snapshot, history)
    }

    /// Gallery only: fixed apps and sizes for the memory list, with icons from the system's own app bundles.
    private static func memoryAppsFixture() -> [MemoryHogReader.Row] {
        func row(_ pid: Int32, _ name: String, _ path: String, _ bytes: UInt64) -> MemoryHogReader.Row {
            let icon = FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
            return MemoryHogReader.Row(hog: MemoryHog(pid: pid, name: name, bundleIdentifier: nil, footprintBytes: bytes, isRegularApp: true),
                                       icon: icon)
        }
        return [row(101, "Safari", "/Applications/Safari.app", 4_480_000_000),
                row(102, "Mail", "/System/Applications/Mail.app", 1_350_000_000),
                row(103, "Müzik", "/System/Applications/Music.app", 910_000_000),
                row(104, "Notlar", "/System/Applications/Notes.app", 420_000_000),
                row(105, "Önizleme", "/System/Applications/Preview.app", 236_000_000)]
    }

    private static func renderAudioFixture(store: AppStore, folder: URL,
                                           shot: (String, Bool, Bool, NotchTab?, Date?, Bool, Bool) -> Void) {
        func icon(_ path: String) -> NSImage? {
            FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
        }
        let apps = [
            AppAudioEntry(bundleID: "com.apple.FaceTime", name: "FaceTime", icon: icon("/System/Applications/FaceTime.app"),
                          pids: [1], isPlaying: false),
            AppAudioEntry(bundleID: "com.apple.Music", name: "Müzik", icon: icon("/System/Applications/Music.app"),
                          pids: [2], isPlaying: true),
            AppAudioEntry(bundleID: "com.apple.podcasts", name: "Podcast'ler", icon: icon("/System/Applications/Podcasts.app"),
                          pids: [3], isPlaying: true),
            AppAudioEntry(bundleID: "com.apple.Safari", name: "Safari", icon: icon("/Applications/Safari.app"),
                          pids: [4], isPlaying: true),
        ]
        var settings = AppVolumeSettings()
        settings.setVolume(0.7, for: "com.apple.FaceTime")
        settings.setEqualizer(Equalizer(low: 4, mid: -2, high: 3), for: "com.apple.Music")
        settings.setMuted(true, for: "com.apple.podcasts")
        settings.setVolume(1.6, for: "com.apple.Safari")
        let levels = ["com.apple.Music": 0.72, "com.apple.podcasts": 0, "com.apple.Safari": 0.93]
        AppAudioController.shared.galleryFixture((apps, levels, settings))
        let devices = [
            OutputDevice(id: 9001, uid: "gallery.builtin", name: "MacBook Pro Speakers", transport: .builtIn),
            OutputDevice(id: 9002, uid: "gallery.airpods", name: "AirPods Pro", transport: .bluetooth),
            OutputDevice(id: 9003, uid: "gallery.display", name: "LG UltraFine", transport: .displayPort),
            OutputDevice(id: 9004, uid: "gallery.airplay", name: "Salon", transport: .airPlay),
        ]
        let real = OutputDeviceController.shared.galleryFixture(devices: devices, current: 9002)
        shot("notch-expanded-audio-fixture", true, false, .module(.audio), nil, false, false)
        write(AppVolumeGalleryBoard(openEqualizer: "com.apple.Music"), to: folder.appendingPathComponent("notch-volume-fixture.png"))
        OutputDeviceController.shared.galleryFixture(devices: real.0, current: real.1)
        AppAudioController.shared.galleryFixture(nil)
        renderAudioStates(store: store, folder: folder)
    }

    /// Every Sound tab state at the notch's content width: no apps, one, six (folded and unfolded),
    /// the EQ strip, the audio permission, and the device list with Bluetooth headphones and its permission.
    static func renderAudioStates(store: AppStore, folder: URL) {
        func icon(_ path: String) -> NSImage? {
            FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
        }
        func entry(_ id: String, _ name: String, _ path: String, playing: Bool = true) -> AppAudioEntry {
            AppAudioEntry(bundleID: id, name: name, icon: icon(path), pids: [1], isPlaying: playing)
        }
        let six = [
            entry("com.apple.Music", "Müzik", "/System/Applications/Music.app"),
            entry("com.apple.Safari", "Safari", "/Applications/Safari.app"),
            entry("com.apple.podcasts", "Podcast'ler", "/System/Applications/Podcasts.app"),
            entry("com.apple.FaceTime", "FaceTime", "/System/Applications/FaceTime.app", playing: false),
            entry("com.apple.TV", "TV", "/System/Applications/TV.app"),
            entry("com.apple.QuickTimePlayerX", "QuickTime Player ile uzun bir ad", "/System/Applications/QuickTime Player.app"),
        ]
        var settings = AppVolumeSettings()
        settings.setVolume(0.7, for: "com.apple.FaceTime")
        settings.setEqualizer(Equalizer(low: 4, mid: -2, high: 3), for: "com.apple.Music")
        settings.setMuted(true, for: "com.apple.podcasts")
        settings.setVolume(1.6, for: "com.apple.Safari")
        settings.setVolume(0.35, for: "com.apple.TV")
        let levels = ["com.apple.Music": 0.72, "com.apple.Safari": 0.93, "com.apple.podcasts": 0.4, "com.apple.TV": 0.3]
        let devices = [
            OutputDevice(id: 9001, uid: "gallery.builtin", name: "MacBook Pro Speakers", transport: .builtIn),
            OutputDevice(id: 9002, uid: "gallery.airpods", name: "AirPods Pro", transport: .bluetooth),
            OutputDevice(id: 9003, uid: "gallery.display", name: "LG UltraFine", transport: .displayPort),
            OutputDevice(id: 9004, uid: "gallery.airplay", name: "Salon", transport: .airPlay),
            OutputDevice(id: 9005, uid: "gallery.soundcore", name: "soundcore Liberty 4", transport: .bluetooth),
        ]
        let peripherals = [
            BluetoothPeripheral(id: "aa-01", name: "AirPods Pro", connected: true, symbol: DeviceSymbols.available("airpodspro"),
                                battery: nil, audio: true),
            BluetoothPeripheral(id: "aa-02", name: "soundcore Liberty 4", connected: true, symbol: "earbuds", battery: 18, audio: true),
            BluetoothPeripheral(id: "aa-03", name: "Beats Pill", connected: false, symbol: DeviceSymbols.available("beats.pill"),
                                battery: nil, audio: true),
            BluetoothPeripheral(id: "aa-04", name: "Magic Mouse", connected: true, symbol: "magicmouse", battery: 64),
        ]
        OutputDeviceController.shared.galleryReadOnce()
        let real = OutputDeviceController.shared.galleryFixture(devices: devices, current: 9002)
        let bluetooth = (BluetoothController.shared.devices, BluetoothController.shared.access)
        BluetoothController.shared.galleryFixture(peripherals, access: .allowed)
        func board(_ name: String, apps: [AppAudioEntry], denied: Bool = false, eq: String? = nil,
                   devicesOpen: Bool = false, all: Bool = false) {
            AppAudioController.shared.galleryFixture((apps, levels, settings))
            AppAudioController.shared.galleryPermissionDenied(denied)
            write(NotchAudioModule(store: store, isPrivate: false, openEqualizer: eq, devicesOpen: devicesOpen, showsAllApps: all)
                    .environment(\.notchControls, NotchControlContext(previewOnly: true, stillFrame: true))
                    .frame(width: 640).padding(20).background(Color.black)
                    .environment(\.colorScheme, .dark).environment(\.locale, store.locale).tint(.orange),
                  to: folder.appendingPathComponent("notch-audio-\(name).png"))
        }
        board("empty", apps: [])
        board("one", apps: [six[0]])
        board("six", apps: six)
        board("six-all", apps: six, all: true)
        board("eq", apps: Array(six.prefix(4)), eq: "com.apple.Music")
        board("six-all-eq", apps: six, eq: "com.apple.TV", all: true)
        board("permission", apps: [], denied: true)
        board("devices", apps: six, devicesOpen: true)
        // Fill junction check: 160 % with and without a live level, 100 %, 40 %.
        var rows = AppVolumeSettings()
        rows.setVolume(1.6, for: "com.apple.Safari")
        rows.setVolume(1.6, for: "com.apple.TV")
        rows.setVolume(1.0, for: "com.apple.Music")
        rows.setVolume(0.4, for: "com.apple.podcasts")
        AppAudioController.shared.galleryFixture(([six[1], six[4], six[0], six[2]],
                                                  ["com.apple.Safari": 0.85, "com.apple.Music": 0.6, "com.apple.podcasts": 0.5],
                                                  rows))
        write(NotchAudioModule(store: store, isPrivate: false, openEqualizer: nil, devicesOpen: false, showsAllApps: true)
                .environment(\.notchControls, NotchControlContext(previewOnly: true, stillFrame: true))
                .frame(width: 640).padding(20).background(Color.black)
                .environment(\.colorScheme, .dark).environment(\.locale, store.locale).tint(.orange),
              to: folder.appendingPathComponent("notch-audio-rows.png"))
        write(AppVolumeGalleryBoard(openEqualizer: nil), to: folder.appendingPathComponent("notch-volume-rows.png"))
        BluetoothController.shared.galleryFixture(peripherals, access: .notDetermined)
        board("devices-permission", apps: six, devicesOpen: true)
        AppAudioController.shared.galleryPermissionDenied(false)
        BluetoothController.shared.galleryFixture(bluetooth.0, access: bluetooth.1)
        OutputDeviceController.shared.galleryFixture(devices: real.0, current: real.1)
        AppAudioController.shared.galleryFixture(nil)
    }

    /// Sound, shelf, calendar, HUD and device moments, privacy dots. Output devices, Bluetooth and
    /// calendar access are this Mac's real state; the shelf uses a disposable file with repo files.
    private static func renderDeviceModules(store: AppStore, shot: (String, Bool, Bool, NotchTab?, Date?, Bool, Bool) -> Void) async {
        let original = store.document.notch
        let music = (store.music.snapshot, store.music.artworkImage)
        var notch = original
        notch.enabledContents = [.music, .audio, .shelf, .calendar, .system]
        store.setNotchPreferences(notch)
        OutputDeviceController.shared.galleryReadOnce()
        BluetoothController.shared.startIfAllowed()
        CalendarProvider.shared.startIfAllowed()
        shot("notch-expanded-audio", true, false, .module(.audio), nil, false, false)
        shot("notch-expanded-system", true, false, .module(.system), nil, false, false)
        await renderMusicStates(store: store, shot: shot)
        // The shelf: empty, then two real files from this repository.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaShelf-\(UUID().uuidString).json")
        ShelfStore.shared = ShelfStore(url: scratch)
        shot("notch-expanded-shelf-empty", true, false, .module(.shelf), nil, false, false)
        shot("notch-expanded-shelf-drop", true, false, .module(.shelf), nil, false, true)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        ShelfStore.shared.add([repo.appendingPathComponent("README.md"), repo.appendingPathComponent("docs/media/en/notch-ai.jpg"),
                               repo.appendingPathComponent("docs/PRODUCT.md")])
        await ShelfStore.shared.generateThumbnailsNow(side: NotchShelfModule.thumbnail, scale: 2)
        shot("notch-expanded-shelf", true, false, .module(.shelf), nil, false, false)
        // Convert surface: a PNG (no PNG choice), a JPEG, a video, a PDF pair and a mixed selection
        // (generated clip, photo and PDFs in a scratch folder), then quality, progress and the result.
        let media = FileManager.default.temporaryDirectory.appendingPathComponent("NovaShelfMedia-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let clip = media.appendingPathComponent("Klip.mov"), pdf = media.appendingPathComponent("Sunum.pdf")
        let photo = media.appendingPathComponent("Tatil.jpg"), appendix = media.appendingPathComponent("Ek.pdf")
        await TransformProbe.writeTestMedia(movie: clip, pdf: pdf)
        TransformProbe.writeTestJPEG(width: 3024, height: 4032, to: photo)
        TransformProbe.writeTestPDF(pages: 1, to: appendix)
        ShelfStore.shared.add([clip, pdf, photo, appendix])
        await ShelfStore.shared.generateThumbnailsNow(side: NotchShelfModule.thumbnail, scale: 2)
        let byName = { (name: String) in ShelfStore.shared.items.first { $0.url.lastPathComponent == name }!.id }
        let settle = { try? await Task.sleep(for: .milliseconds(120)) }
        ShelfStore.shared.openActions(selecting: [byName("notch-ai.png")])
        await settle()
        shot("notch-expanded-shelf-actions-image", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.convertStep = .options(.format)
        shot("notch-expanded-shelf-actions-png-format", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.convertStep = .options(.shrink)
        shot("notch-expanded-shelf-actions-png-shrink", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.openActions(selecting: [byName("Tatil.jpg")])
        await settle()
        ShelfStore.shared.convertStep = .options(.format)
        shot("notch-expanded-shelf-actions-jpeg-format", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.convertStep = .confirm(.convert(.heic))
        shot("notch-expanded-shelf-actions-quality", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.openActions(selecting: [byName("Klip.mov")])
        await settle()
        shot("notch-expanded-shelf-actions-video", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.convertStep = .options(.compress)
        shot("notch-expanded-shelf-actions-video-compress", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.openActions(selecting: [byName("Sunum.pdf"), byName("Ek.pdf")])
        await settle()
        shot("notch-expanded-shelf-actions-pdf", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.openActions(selecting: [byName("notch-ai.png"), byName("Tatil.jpg"), byName("Klip.mov"), byName("Sunum.pdf")])
        await settle()
        shot("notch-expanded-shelf-actions-mixed", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.convertStep = .options(.format)
        shot("notch-expanded-shelf-actions-mixed-format", true, false, .module(.shelf), nil, false, false)
        // Progress and result (fixed states; nothing runs).
        ShelfStore.shared.openActions(selecting: [byName("notch-ai.png")])
        await settle()
        let runItems = [byName("notch-ai.png")]
        ShelfTransformer.shared.galleryFixture([runItems[0]: .running(0.4)])
        ShelfStore.shared.convertStep = .run(ShelfConvertRun(action: .convert(.jpeg), items: runItems, started: Date()))
        shot("notch-expanded-shelf-actions-running", true, false, .module(.shelf), nil, false, false)
        ShelfTransformer.shared.galleryFixture([:])
        ShelfStore.shared.convertStep = .run(ShelfConvertRun(action: .convert(.jpeg), items: runItems, started: Date(), outcome: .init(
            outputs: [repo.appendingPathComponent("docs/media/en/notch-ai-nova.jpg")], failures: [], cancelled: 0,
            sourceBytes: 1_240_000, outputBytes: 420_000, relocatedTo: nil)))
        shot("notch-expanded-shelf-actions-done", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.openActions(selecting: [byName("Klip.mov"), byName("Sunum.pdf")])
        await settle()
        ShelfStore.shared.convertStep = .run(ShelfConvertRun(action: .zip, items: [byName("Klip.mov"), byName("Sunum.pdf")],
                                                             started: Date(), outcome: .init(
            outputs: [], failures: [.cannotSave], cancelled: 0, sourceBytes: 0, outputBytes: 0, relocatedTo: nil)))
        shot("notch-expanded-shelf-actions-failed", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.actionsOpen = false
        // Tiles after a chip: working, waiting, failed; then done, and done in Downloads (fixed states; nothing runs).
        let shelfItems = ShelfStore.shared.items
        ShelfStore.shared.selection = Set(shelfItems.prefix(2).map(\.id))
        ShelfTransformer.shared.galleryFixture(Dictionary(uniqueKeysWithValues: zip(shelfItems.map(\.id),
            [ShelfTransformer.Phase.running(0.62), .running(nil), .failed(.alreadySmall)])))
        shot("notch-expanded-shelf-transform", true, false, .module(.shelf), nil, false, false)
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        ShelfTransformer.shared.galleryFixture([shelfItems[0].id: .done(relocatedTo: nil), shelfItems[1].id: .done(relocatedTo: downloads),
                                                shelfItems[2].id: .failed(.cannotSave)])
        ShelfStore.shared.selection = []
        shot("notch-expanded-shelf-transform-done", true, false, .module(.shelf), nil, false, false)
        ShelfTransformer.shared.galleryFixture([:])
        // An archive offers Extract first.
        let archive = media.appendingPathComponent("Yedek.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", appendix.path, archive.path]
        if (try? ditto.run()) != nil { ditto.waitUntilExit() }
        ShelfStore.shared.add([archive])
        ShelfStore.shared.openActions(selecting: [byName("Yedek.zip")])
        await settle()
        shot("notch-expanded-shelf-actions-archive", true, false, .module(.shelf), nil, false, false)
        ShelfStore.shared.actionsOpen = false
        try? FileManager.default.removeItem(at: media)
        shot("notch-expanded-calendar", true, false, .module(.calendar), nil, false, false)
        // Layout check with fixture events (gallery only; never shown as real data in the app).
        let now = Date()
        CalendarProvider.shared.galleryFixture(access: .allowed, events: [
            CalendarItem(id: "g1", title: "Tasarım incelemesi", start: now.addingTimeInterval(14 * 60), end: now.addingTimeInterval(44 * 60),
                         isAllDay: false, color: .systemOrange, meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")),
            CalendarItem(id: "g2", title: "Öğle yemeği", start: now.addingTimeInterval(2 * 3600), end: now.addingTimeInterval(3 * 3600),
                         isAllDay: false, color: .systemGreen, meetingURL: nil),
            CalendarItem(id: "g3", title: "Haftalık plan", start: now.addingTimeInterval(4 * 3600), end: now.addingTimeInterval(5 * 3600),
                         isAllDay: false, color: .systemBlue, meetingURL: URL(string: "https://us02web.zoom.us/j/1"))])
        shot("notch-expanded-calendar-events", true, false, .module(.calendar), nil, false, false)
        shot("notch-expanded-overview-calendar", true, false, nil, nil, false, false)
        ClipboardGallery.render(store: store, shot: shot)
        RevenueGallery.render(store: store, shot: shot)
        HomeGallery.render(store: store, shot: shot)
        TodoGallery.render(store: store, shot: shot)
        // Moments as the surface draws them: a volume HUD step and a Bluetooth connection.
        store.moments.enqueue(NotchMoment(kind: .hud, symbol: OutputDeviceController.levelSymbol(volume: 0.625, muted: false),
                                          title: "MacBook Pro Speakers", text: NotchLive.percent(62.5, locale: store.locale), level: 0.625))
        shot("notch-peek-hud", false, false, nil, nil, true, false)
        store.moments.enqueue(NotchMoment(kind: .hud, symbol: "sun.max.fill", title: "LG UltraFine",
                                          text: NotchLive.percent(70, locale: store.locale), level: 0.7))
        shot("notch-peek-hud-brightness", false, false, nil, nil, true, false)
        store.moments.clear()
        store.moments.enqueue(NotchMoment(kind: .device, symbol: "airpodspro", title: "AirPods Pro",
                                          text: L("bluetooth.connected"), privateText: "AirPods Pro", level: 0.82,
                                          tone: .positive, event: .connected))
        shot("notch-peek-device", false, false, nil, nil, true, false)
        store.moments.clear()
        store.moments.enqueue(NotchMoment(kind: .device, symbol: "magicmouse", title: "Magic Mouse",
                                          text: L("bluetooth.connected"), privateText: "Magic Mouse",
                                          level: 0.18, tone: .warning, event: .connected))
        shot("notch-peek-device-battery", false, false, nil, nil, true, false)
        store.moments.clear()
        store.moments.enqueue(NotchMoment(kind: .device, symbol: "gamecontroller", title: "DualSense Wireless Controller",
                                          text: L("bluetooth.disconnected"), privateText: "DualSense", event: .disconnected))
        shot("notch-peek-device-disconnected", false, false, nil, nil, true, false)
        store.moments.clear()
        store.moments.enqueue(NotchMoment(kind: .device, key: NotchDeviceHub.batteryKey, symbol: "battery.100percent.bolt",
                                          title: L("system.battery"), text: L("battery.charging"),
                                          level: 0.64, tone: .positive, event: .charging(from: 0.42)))
        shot("notch-peek-charger", false, false, nil, nil, true, false)
        store.moments.clear()
        store.moments.enqueue(NotchMoment(kind: .device, key: NotchDeviceHub.batteryKey, symbol: "battery.100percent.bolt",
                                          title: L("system.battery"), text: L("battery.charging"),
                                          level: 0.12, tone: .caution, event: .charging(from: nil)))
        shot("notch-peek-charger-low", false, false, nil, nil, true, false)
        store.moments.clear()
        store.moments.enqueue(NotchMoment(kind: .device, key: NotchDeviceHub.batteryKey, symbol: "battery.100percent",
                                          title: L("system.battery"), text: L("battery.full"), level: 1, tone: .positive, event: .full))
        shot("notch-peek-charger-full", false, false, nil, nil, true, false)
        store.moments.clear()
        // A Mac without a battery: Low Power Mode only, no level.
        store.moments.enqueue(NotchMoment(kind: .device, key: NotchDeviceHub.batteryKey, symbol: "leaf.fill", title: L("automation.power"),
                                          text: L("battery.lowPowerOn"), tone: .caution))
        shot("notch-peek-low-power", false, false, nil, nil, true, false)
        store.moments.clear()
        // A text-only moment sizes the peek to its content; the private notch keeps the event title out.
        let soon = L("calendar.soon")
        let calendarSoon = NotchMoment(kind: .general, key: NotchDeviceHub.calendarKey("g1"), symbol: "calendar",
                                       title: L("notch.content.calendar"), text: soon + " · Tasarım incelemesi",
                                       privateText: soon)
        store.moments.enqueue(calendarSoon)
        shot("notch-peek-calendar-soon", false, false, nil, nil, true, false)
        var hidden = store.document.notch
        hidden.hideSensitiveData = true
        store.setNotchPreferences(hidden)
        store.moments.clear()
        store.moments.enqueue(calendarSoon)
        shot("notch-peek-calendar-soon-private", false, false, nil, nil, true, false)
        // Private music: the state and the player, never the track; the open header offers the eye toggle.
        store.moments.clear()
        // A store edit restarts real-player polling, which replaces the fixture; it goes in once that settles.
        try? await Task.sleep(for: .milliseconds(600))
        store.music.galleryFixture(NotchMotionGallery.track(0), artwork: galleryArtwork())
        shot("notch-peek-music-private", false, true, nil, nil, false, false)
        shot("notch-expanded-music-private", true, false, .module(.music), nil, false, false)
        store.moments.enqueue(NotchMoment(kind: .device, symbol: "airpodspro", title: "Hasan’s AirPods Pro",
                                          text: L("bluetooth.connected"), privateText: DeviceSymbols.family("Hasan’s AirPods Pro"),
                                          level: 0.82, tone: .positive, event: .connected))
        shot("notch-peek-device-private", false, false, nil, nil, true, false)
        hidden.hideSensitiveData = false
        store.setNotchPreferences(hidden)
        store.moments.clear()
        // Dots sit after the live activity; they never replace it.
        store.music.galleryFixture(MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: "", isPlaying: true,
                                                 artworkData: nil, artworkURL: nil, position: 98, duration: 232), artwork: galleryArtwork())
        PrivacyIndicators.shared.galleryFixture(microphone: true, camera: true)
        shot("notch-compact-privacy-dots", false, false, nil, nil, false, false)
        PrivacyIndicators.shared.galleryFixture(microphone: true, camera: false)
        store.music.galleryFixture(nil, artwork: nil)
        shot("notch-compact-privacy-mic-only", false, false, nil, nil, false, false)
        store.music.galleryFixture(music.0, artwork: music.1)
        PrivacyIndicators.shared.galleryFixture(microphone: false, camera: false)
        store.setNotchPreferences(original)
        BluetoothController.shared.stop()
        CalendarProvider.shared.stop()
        try? FileManager.default.removeItem(at: scratch)
    }

    /// The music tab: playing with another source, paused Apple Music, a browser without page JavaScript,
    /// Apple Music with playlists, no track, and the seek bar mid-drag. One fixed output.
    private static func renderMusicStates(store: AppStore, shot: (String, Bool, Bool, NotchTab?, Date?, Bool, Bool) -> Void) async {
        let speakers = OutputDevice(id: 9001, uid: "nova-gallery-speakers", name: "MacBook Pro Speakers", transport: .builtIn)
        let realOutputs = OutputDeviceController.shared.galleryFixture(devices: [speakers], current: speakers.id)
        try? await Task.sleep(for: .milliseconds(600))
        let art = galleryArtwork()
        func track(playing: Bool, album: String = "Örnek Albüm", canControl: Bool = true) -> MusicSnapshot {
            MusicSnapshot(title: GalleryTrack.title, artist: GalleryTrack.artist, album: album, isPlaying: playing,
                          artworkData: nil, artworkURL: nil, position: 98, duration: 232, canControl: canControl)
        }
        store.music.galleryFixture(track(playing: true), artwork: art, player: .spotify, sources: [.spotify, .chrome])
        shot("notch-music-playing", true, false, .module(.music), nil, false, false)
        store.music.galleryFixture(track(playing: false), artwork: art, player: .appleMusic)
        shot("notch-music-paused", true, false, .module(.music), nil, false, false)
        store.music.galleryFixture(track(playing: false, album: "", canControl: false), artwork: art, javaScriptOff: .chrome)
        shot("notch-music-js-off", true, false, .module(.music), nil, false, false)
        let lists = [MusicPlaylist(id: "A1", name: "Sabah Kahvesi"), MusicPlaylist(id: "A2", name: "Yolculuk"),
                     MusicPlaylist(id: "A3", name: "Odak"), MusicPlaylist(id: "A4", name: "Akşam Yürüyüşü")]
        store.music.galleryFixture(track(playing: true), artwork: art, player: .appleMusic, sources: [.appleMusic, .spotify], playlists: lists)
        shot("notch-music-playlists", true, false, .module(.music), nil, false, false)
        NotchSeekBar.galleryDrag = 0.62
        shot("notch-music-seek-drag", true, false, .module(.music), nil, false, false)
        NotchSeekBar.galleryDrag = nil
        store.music.galleryFixture(nil, artwork: nil)
        shot("notch-music-empty", true, false, .module(.music), nil, false, false)
        _ = OutputDeviceController.shared.galleryFixture(devices: realOutputs.0, current: realOutputs.1)
        store.music.galleryFixture(track(playing: true), artwork: art)
    }

    /// A turn in progress: finished steps and a running command.
    static func agentWorkingSteps(_ now: Date) -> [AgentStep] {
        [AgentStep(kind: .search, startedAt: now.addingTimeInterval(-70), duration: 0.8),
         AgentStep(kind: .read, name: "PricingPage.tsx", startedAt: now.addingTimeInterval(-64), duration: 0.3),
         AgentStep(kind: .edit, name: "PricingPage.tsx", startedAt: now.addingTimeInterval(-58), duration: 2.4),
         AgentStep(kind: .run, name: "pnpm", startedAt: now.addingTimeInterval(-40), duration: 14, failed: true),
         AgentStep(kind: .run, name: "pnpm", startedAt: now.addingTimeInterval(-22))]
    }

    /// Fixture AI sessions (titles, tools, cost, a finished turn's length, steps) and Claude plan usage.
    private static func installAgentFixture(_ store: AppStore) {
        guard store.agents.snapshots.isEmpty else { return }
        let now = Date()
        store.agents.galleryFixture([
            AgentSnapshot(provider: .claude, sessionID: "gallery-1", label: "nova-mac", state: .awaitingApproval,
                          event: "PermissionRequest", tool: "shell", updatedAt: now,
                          usage: AgentUsage(contextUsedPercent: 34, fiveHourUsedPercent: 41, sevenDayUsedPercent: 78,
                                            fiveHourResetsAt: now.addingTimeInterval(7200), sevenDayResetsAt: now.addingTimeInterval(4 * 86400), updatedAt: now),
                          title: "Notch tasarımını düzelt", costUSD: 1.84, turnStartedAt: now.addingTimeInterval(-134),
                          steps: [AgentStep(kind: .read, name: "NotchAgents.swift", startedAt: now.addingTimeInterval(-120), duration: 0.4),
                                  AgentStep(kind: .edit, name: "Hero.swift", startedAt: now.addingTimeInterval(-90), duration: 3),
                                  AgentStep(kind: .search, startedAt: now.addingTimeInterval(-60), duration: 1.2),
                                  AgentStep(kind: .run, name: "swift", startedAt: now.addingTimeInterval(-8))],
                          model: "Opus 4.1", app: "com.apple.Terminal"),
            AgentSnapshot(provider: .claude, sessionID: "gallery-3", label: "indirimci-panda", state: .completed,
                          event: "Stop", updatedAt: now.addingTimeInterval(-160), title: "Fiyat geçmişi grafiği", costUSD: 0.62,
                          turnStartedAt: now.addingTimeInterval(-290)),
            AgentSnapshot(provider: .codex, sessionID: "gallery-2", label: "nova-site", state: .working,
                          event: "PreToolUse", tool: "shell", updatedAt: now, title: "Fiyat sayfasını yenile",
                          turnStartedAt: now.addingTimeInterval(-75), steps: agentWorkingSteps(now),
                          model: "gpt-5-codex", app: "com.apple.Terminal"),
            AgentSnapshot(provider: .cursor, sessionID: "gallery-9", label: "landing", state: .working,
                          event: "PostToolUse", tool: "files", updatedAt: now.addingTimeInterval(-20),
                          steps: [AgentStep(kind: .edit, name: "page.tsx", startedAt: now.addingTimeInterval(-24), duration: 0.2)]),
            AgentSnapshot(provider: .antigravity, sessionID: "gallery-10", label: "notes-app", state: .completed,
                          event: "Stop", updatedAt: now.addingTimeInterval(-300), turnStartedAt: now.addingTimeInterval(-420)),
            AgentSnapshot(provider: .claude, sessionID: "gallery-4", label: "Claude Code", state: .failed,
                          event: "StopFailure", updatedAt: now.addingTimeInterval(-40)),
            // Opened or interrupted sessions waiting for a message fold into one "ready" line; a closed one is gone.
            AgentSnapshot(provider: .claude, sessionID: "gallery-5", label: "Claude Code", state: .idle,
                          event: "SessionStart", updatedAt: now.addingTimeInterval(-420)),
            // An older, higher reading from another session; the freshest one above is what shows.
            AgentSnapshot(provider: .claude, sessionID: "gallery-6", label: "nova-mac", state: .idle,
                          event: "SessionStart", updatedAt: now.addingTimeInterval(-900),
                          usage: AgentUsage(fiveHourUsedPercent: 88, fiveHourResetsAt: now.addingTimeInterval(7200),
                                            updatedAt: now.addingTimeInterval(-900))),
            AgentSnapshot(provider: .codex, sessionID: "gallery-7", label: "Codex", state: .idle,
                          event: "Interrupt", updatedAt: now.addingTimeInterval(-1200)),
            AgentSnapshot(provider: .claude, sessionID: "gallery-8", label: "Claude Code", state: .ended,
                          event: "SessionEnd", updatedAt: now.addingTimeInterval(-60))], activity: agentActivityFixture(now))
        var integrations = store.document.integrations
        integrations.aiEnabled = true
        store.updateIntegrations(integrations)
        installCodexFixture(store)
    }

    /// Fixture history: about ten months of uneven work across tools, a five-day streak ending today.
    static func agentActivityFixture(_ now: Date) -> AgentActivityLog {
        var days: [String: [AgentProviderKind: AgentDayTotals]] = [:]
        let calendar = Calendar.current
        for offset in 0..<300 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let seed = (offset * 7919 + 104_729) % 97
            let weekend = calendar.isDateInWeekend(date)
            // Gaps: some quiet days, none in the last five.
            if offset >= 5 && (seed % 5 == 0 || (weekend && seed % 3 != 0)) { continue }
            let minutes = offset == 0 ? 74 : 10 + seed * 3 % 220
            var entry: [AgentProviderKind: AgentDayTotals] = [
                .claude: .init(turns: minutes / 6, steps: minutes * 2, minutes: minutes, failures: seed % 4 == 0 ? 1 : 0,
                               costUSD: Double(minutes) * 0.04, tokens: minutes * 21_000)]
            if seed % 2 == 0 || offset == 0 { entry[.codex] = .init(turns: minutes / 15, steps: minutes / 2, minutes: minutes / 3) }
            if seed % 7 == 0 { entry[.cursor] = .init(turns: 2, steps: 9, minutes: 12) }
            days[AgentActivityLog.dayKey(date)] = entry
        }
        return AgentActivityLog(days: days)
    }

    /// `--ai-only`: the AI module's views quickly, without the rest of the gallery.
    private static func renderAgents(store: AppStore, into folder: URL) {
        let band = CGSize(width: 190, height: 32)
        func shot(_ name: String) {
            let interaction = NotchInteraction()
            interaction.stillFrame = true
            interaction.pinned = true
            let board = NotchGalleryBoard(store: store, band: band, interaction: interaction, tab: .module(.ai))
            _ = ImageRenderer(content: board).nsImage
            interaction.pinned = true
            write(board, to: folder.appendingPathComponent(name + ".png"))
        }
        installAgentFixture(store)
        let fixture = store.agents.snapshots
        renderAgentViews(store: store, fixture: fixture, shot: shot)
        // The AI widget sizes with the same limit states.
        let rows = CGFloat(WidgetStyleCatalog.styles(for: .ai).count)
        for (name, install) in agentUsageStates(store, fixture: fixture) {
            install()
            write(StyleBoard(store: store, kind: .ai).frame(width: 1420, height: 56 + rows * 236 + 336),
                  to: folder.appendingPathComponent("styles-ai-\(name).png"))
        }
        installCodexFixture(store)
        store.agents.galleryFixture(fixture)
    }

    /// Codex with both windows, credits and a reset right; the read happened a minute ago.
    private static func installCodexFixture(_ store: AppStore) {
        let now = Date()
        store.codexLimits.galleryFixture(CodexRateLimits(
            plan: "pro", windows: [.init(usedPercent: 12, windowMinutes: 300, resetsAt: now.addingTimeInterval(8040)),
                                   .init(usedPercent: 64, windowMinutes: 10080, resetsAt: now.addingTimeInterval(3 * 86400 + 7200))],
            creditBalance: 60466.24, resetCreditsAvailable: 1, readAt: now.addingTimeInterval(-60)))
    }

    /// Usage states: both windows, a reset 5 h window, nearly exhausted and stale, Claude activity only (status line installed or not).
    private static func agentUsageStates(_ store: AppStore, fixture: [AgentSnapshot]) -> [(String, () -> Void)] {
        let now = Date()
        let withoutUsage = fixture.map { snapshot -> AgentSnapshot in var copy = snapshot; copy.usage = nil; return copy }
        func claude(_ usage: AgentUsage) -> [AgentSnapshot] {
            withoutUsage.map { snapshot in
                var copy = snapshot
                if snapshot.sessionID == "gallery-1" { copy.usage = usage }
                return copy
            }
        }
        return [
            ("both", {
                installCodexFixture(store)
                store.agents.galleryFixture(fixture)
            }),
            ("reset", {
                // Claude's 5 h reset 20 min ago; Codex left its 5 h window out after the reset (the real 0.154 shape).
                store.agents.galleryFixture(claude(AgentUsage(fiveHourUsedPercent: 83, sevenDayUsedPercent: 31,
                                                              fiveHourResetsAt: now.addingTimeInterval(-1200),
                                                              sevenDayResetsAt: now.addingTimeInterval(5 * 86400),
                                                              updatedAt: now.addingTimeInterval(-1500))))
                store.codexLimits.galleryFixture(
                    CodexRateLimits(plan: "pro", windows: [.init(usedPercent: 2, windowMinutes: 10080, resetsAt: now.addingTimeInterval(6 * 86400))],
                                    creditBalance: 60466.24, resetCreditsAvailable: 1, readAt: now.addingTimeInterval(-30)),
                    memory: CodexWindowMemory(resets: [300: now.addingTimeInterval(-3000)]))
            }),
            ("low", {
                store.agents.galleryFixture(claude(AgentUsage(fiveHourUsedPercent: 96, sevenDayUsedPercent: 71,
                                                              fiveHourResetsAt: now.addingTimeInterval(1500),
                                                              sevenDayResetsAt: now.addingTimeInterval(86400 + 3600), updatedAt: now)))
                store.codexLimits.galleryFixture(
                    CodexRateLimits(plan: "plus", windows: [.init(usedPercent: 100, windowMinutes: 300, resetsAt: now.addingTimeInterval(2400)),
                                                            .init(usedPercent: 91, windowMinutes: 10080, resetsAt: now.addingTimeInterval(2 * 86400))],
                                    limitReached: true, readAt: now.addingTimeInterval(-1260)))
            }),
            // Claude used from the desktop app: sessions and activity, no limits; the status line is installed.
            ("activity", {
                store.agents.galleryFixture(withoutUsage, statusLineInstalled: true)
                installCodexFixture(store)
            }),
            // The same without Nova's status line: the card offers Install.
            ("hint", {
                store.agents.galleryFixture(withoutUsage, statusLineMissing: true)
                installCodexFixture(store)
            })
        ]
    }

    /// AI module states shared by the full and the AI-only gallery.
    private static func renderAgentViews(store: AppStore, fixture: [AgentSnapshot], shot: (String) -> Void) {
        let activity = store.agents.activity
        store.agents.panelView = .usage
        for (name, install) in agentUsageStates(store, fixture: fixture) {
            install()
            shot(name == "both" ? "notch-expanded-ai-usage" : "notch-expanded-ai-usage-" + name)
        }
        installCodexFixture(store)
        store.agents.galleryFixture(fixture, activity: activity)
        store.agents.panelView = .progress
        shot("notch-expanded-ai-approval")
        store.agents.galleryFixture(fixture.filter { $0.state != .awaitingApproval })
        shot("notch-expanded-ai-working")
        store.agents.panelView = .history
        shot("notch-expanded-ai-history")
        store.agents.galleryFixture(fixture, activity: AgentActivityLog())
        shot("notch-expanded-ai-history-empty")
        store.agents.galleryFixture(fixture, activity: activity)
        store.agents.panelView = .servers
        store.agents.devServers.galleryFixture(enabled: false)
        shot("notch-expanded-ai-servers-off")
        store.agents.devServers.galleryFixture(enabled: true)
        shot("notch-expanded-ai-servers-empty")
        store.agents.devServers.galleryFixture(enabled: true, servers: [
            DevServer(port: 3000, process: "next-server", pid: 1, loopbackOnly: false),
            DevServer(port: 4000, process: "node", pid: 2, loopbackOnly: true),
            DevServer(port: 5173, process: "node", pid: 3, loopbackOnly: true),
            DevServer(port: 5432, process: "postgres", pid: 4, loopbackOnly: true),
            DevServer(port: 8000, process: "python3", pid: 5, loopbackOnly: true)
        ], probes: [3000: .init(status: 200, latency: 0.042), 4000: .init(status: 404, latency: 0.011),
                    5173: .init(status: 200, latency: 0.008), 8000: .init(status: nil, latency: nil)])
        shot("notch-expanded-ai-servers")
        store.agents.panelView = .progress
        store.document.notch.hideSensitiveData = true
        shot("notch-expanded-ai-private")
        store.document.notch.hideSensitiveData = false
        store.agents.galleryFixture(fixture.filter { $0.provider == .codex && $0.state == .working })
        shot("notch-expanded-ai-single")
        store.agents.galleryFixture(fixture, activity: activity)
    }

    /// The Studio editor renders of the full run (`--studio-only`).
    private static func renderStudio(store: AppStore, into folder: URL) async {
        let size = CGSize(width: 1280, height: 800)
        for theme in [Theme.light, .dark] {
            store.setTheme(theme)
            store.selectedWidgetID = theme == .light ? store.layout(for: store.selectedDisplayID).widgets.first?.id : nil
            await renderWindow(StudioView(store: store), size: size, to: folder.appendingPathComponent("studio-\(theme.rawValue).png"))
        }
        store.setTheme(.dark)
        store.selectedWidgetID = store.layout(for: store.selectedDisplayID).widgets.first?.id
        await renderWindow(StudioView(store: store), size: size, to: folder.appendingPathComponent("studio-inspector-dark.png"))
        // Tall enough for every inspector card of the clock and the note.
        await renderWindow(StudioView(store: store), size: CGSize(width: 1280, height: 1700), to: folder.appendingPathComponent("studio-inspector-tall-dark.png"))
        store.selectedWidgetID = store.layout(for: store.selectedDisplayID).widgets.first { $0.kind == .note }?.id
        store.setTheme(.light)
        await renderWindow(StudioView(store: store), size: CGSize(width: 1280, height: 1500), to: folder.appendingPathComponent("studio-inspector-note-light.png"))
        store.setTheme(.dark)
        store.selectedWidgetID = nil
        await renderWindow(StudioView(store: store), size: CGSize(width: 1280, height: 1300), to: folder.appendingPathComponent("studio-scene-tall-dark.png"))
        await renderWindow(StudioView(store: store, initialGallery: .clock), size: size, to: folder.appendingPathComponent("studio-gallery-dark.png"))
        await renderWindow(StudioView(store: store, initialSurface: .standby), size: size, to: folder.appendingPathComponent("studio-standby-dark.png"))
        store.setTheme(.matte)
        await renderWindow(StudioView(store: store), size: size, to: folder.appendingPathComponent("studio-matte.png"))
    }

    /// AppKit-backed controls (pickers, menus) only draw inside a real window. The window sits
    /// off every screen and is closed after one cached frame; no screen capture is involved.
    private static func renderWindow(_ view: some View, size: CGSize, to url: URL) async {
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1.5))
        hosting.layoutSubtreeIfNeeded()
        if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.orderOut(nil)
        window.close()
    }

    /// Glass needs a window: ImageRenderer draws materials and Liquid Glass flat. Cards sit on the bundled
    /// wallpaper inside one off-screen window, in every theme, the macOS 15 material path and both accessibility modes.
    private static func renderGlassBoards(store: AppStore, into folder: URL) async {
        let size = CGSize(width: 1440, height: 900)
        for theme in [Theme.dark, .light, .matte] {
            store.setTheme(theme)
            store.now = Date()
            await renderWindow(GlassBoard(store: store), size: size, to: folder.appendingPathComponent("glass-\(theme.rawValue).png"))
            if theme != .matte {
                await renderWindow(GlassBoard(store: store).environment(\.novaGlassLegacyPreview, true), size: size,
                                   to: folder.appendingPathComponent("glass-\(theme.rawValue)-macos15.png"))
            }
        }
        store.setTheme(.dark)
        await renderWindow(GlassBoard(store: store).environment(\.novaReduceTransparencyPreview, true), size: size,
                           to: folder.appendingPathComponent("glass-dark-reduce-transparency.png"))
        store.setTheme(.light)
        await renderWindow(GlassBoard(store: store).environment(\.novaContrastPreview, .increased), size: size,
                           to: folder.appendingPathComponent("glass-light-increase-contrast.png"))
    }

    static func galleryArtwork(_ colors: (CGColor, CGColor)? = nil) -> CGImage? {
        let side = 300
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let pair = colors ?? (CGColor(red: 0.94, green: 0.45, blue: 0.55, alpha: 1), CGColor(red: 0.42, green: 0.3, blue: 0.92, alpha: 1))
        let colors = [pair.0, pair.1] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
        }
        context.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.5, alpha: 0.9))
        context.fillEllipse(in: CGRect(x: 170, y: 160, width: 90, height: 90))
        return context.makeImage()
    }

    private static func write(_ view: some View, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}

/// A wallpaper strip with the notch at the top center; the dashed outline marks the camera band.
private struct NotchGalleryBoard: View {
    let store: AppStore
    let band: CGSize
    let interaction: NotchInteraction
    let tab: NotchTab?
    var size: NotchSize = .standard
    var screenWidth: CGFloat = 1512
    /// Reduce Transparency stand-in: flat cards, no glow.
    var reduceTransparency = false
    private var expandedWidth: CGFloat { NotchMetrics.expandedWidth(cutoutWidth: band.width, screenWidth: screenWidth, size: size) }
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.36, green: 0.5, blue: 0.66), Color(red: 0.79, green: 0.72, blue: 0.65)],
                           startPoint: .top, endPoint: .bottom)
            Color.black.opacity(0.18).frame(height: band.height)
            NotchSurface(store: store, cameraBand: band, displayID: "gallery", expandedWidth: expandedWidth, size: size,
                         onExpansion: { _ in }, interaction: interaction, previewOnly: true, initialTab: tab)
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .foregroundStyle(Color.red.opacity(0.7))
                .frame(width: band.width, height: band.height)
        }
        .frame(width: max(900, expandedWidth + 80), height: interaction.pinned || interaction.fileDragActive
               ? (store.document.notch.tabBarPlacement == .header ? 400 : interaction.dockOverflowOpen ? 520 : 470)
               : interaction.hovered || interaction.showsNoticeInPreview ? 120 : 90)
        .environment(\.novaReduceTransparencyPreview, reduceTransparency)
    }
}

/// The app volume section on the black notch and on light and dark panels.
private struct AppVolumeGalleryBoard: View {
    var openEqualizer: String?
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            AppVolumeView(compact: true, openEqualizer: openEqualizer)
                .frame(width: 620)
                .padding(20)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
            AppVolumeView(compact: true, openEqualizer: openEqualizer)
                .frame(width: 316)
                .padding(12)
                .background(Color(white: 0.96))
                .environment(\.colorScheme, .light)
            AppVolumeView()
                .frame(width: 420)
                .padding(16)
                .background(Color(white: 0.14))
                .environment(\.colorScheme, .dark)
        }
        .padding(24)
        .background(Color(white: 0.5))
        .tint(.orange)
    }
}

private struct StyleBoard: View {
    @Bindable var store: AppStore
    let kind: WidgetKind
    var body: some View {
        ZStack(alignment: .topLeading) {
            NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance)
            VStack(alignment: .leading, spacing: 36) {
                ForEach(WidgetStyleCatalog.styles(for: kind), id: \.self) { style in
                    HStack(alignment: .top, spacing: 24) {
                        Text(style).font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                        card(style, CGSize(width: 200, height: 200))
                        card(style, CGSize(width: 340, height: 200))
                        card(style, CGSize(width: 520, height: 200))
                        if kind == .ai {
                            card(style, CGSize(width: 140, height: 140))
                        }
                        if kind == .prayer || kind == .clock {
                            card(style, CGSize(width: 140, height: 140), variant: kind == .clock)
                            card(style, CGSize(width: 340, height: 380), variant: kind == .clock)
                        }
                        if kind == .clock {
                            card(style, CGSize(width: 200, height: 340))
                        }
                    }
                }
                if kind == .ai {
                    // Tall sizes: the session list with limits under it.
                    HStack(alignment: .top, spacing: 24) {
                        card("sessions", CGSize(width: 340, height: 300)).padding(.leading, 94)
                        card("sessions", CGSize(width: 520, height: 300))
                    }
                }
                if kind == .prayer {
                    // Every sky phase behind the silhouette, so night, dawn and sunset are checked too.
                    HStack(spacing: 12) {
                        ForEach(SkyPhase.allCases, id: \.self) { phase in
                            PrayerSilhouetteScene(sky: PrayerSky(phase: phase, sunProgress: phase.gallerySun, moonPhase: 0.3), arrived: phase == .sunset)
                                .frame(width: 228, height: 200).clipShape(RoundedRectangle(cornerRadius: 22))
                        }
                    }.padding(.leading, 94)
                }
            }.padding(28)
        }
        .environment(\.colorScheme, store.mode.theme == .dark ? .dark : .light)
    }

    /// `variant` checks the other clock settings: 12-hour with seconds and no date.
    private func card(_ style: String, _ size: CGSize, variant: Bool = false) -> some View {
        var widget = WidgetInstance(kind: kind, text: kind == .note ? "Bugün\n- [x] Tasarımı gözden geçir\n- [ ] Kısa bir yürüyüş\n- Su iç" : "")
        widget.style = style
        if kind == .clock { widget.presentation = .card }
        if variant {
            widget.clock.format = .h12; widget.clock.showSeconds = true
            if size.width < 200 { widget.clock.showDate = false }
            widget.clock.worldZones = ["Europe/London", "America/New_York", "Asia/Tokyo", "Australia/Sydney"]
        }
        return WidgetCard(widget: widget, store: store, displayID: "gallery").frame(width: size.width, height: size.height)
    }
}

private extension SkyPhase {
    var gallerySun: Double? {
        switch self {
        case .morning: 0.1
        case .day: 0.5
        case .golden: 0.88
        case .sunset: 0.99
        default: nil
        }
    }
}

/// Plain cards over the undimmed bundled wallpaper: sky, snow and dark rock behind the three rows.
private struct GlassBoard: View {
    @Bindable var store: AppStore
    private let gap: CGFloat = 28
    var body: some View {
        GeometryReader { geometry in
            let columns: CGFloat = 4, rows: CGFloat = 3
            let cell = CGSize(width: (geometry.size.width - 112 - gap * (columns - 1)) / columns,
                              height: (geometry.size.height - 112 - gap * (rows - 1)) / rows)
            NovaGlassGroup {
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        card(.clock, cell, span: 2)
                        card(.system, cell)
                        card(.health, cell)
                    }
                    HStack(spacing: gap) {
                        card(.pomodoro, cell)
                        card(.clock, cell, floating: true)
                        card(.note, cell, span: 2)
                    }
                    HStack(spacing: gap) {
                        card(.water, cell)
                        card(.system, cell, style: 1)
                        card(.clock, cell, span: 2, style: 1)
                    }
                }.padding(56)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background {
                if let url = Bundle.main.url(forResource: "NovaLandscape-v1", withExtension: "png"), let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                }
            }
        }
        .environment(\.colorScheme, store.mode.theme == .dark ? .dark : .light)
    }

    private func card(_ kind: WidgetKind, _ cell: CGSize, span: CGFloat = 1, style: Int = 0, floating: Bool = false) -> some View {
        var widget = WidgetInstance(kind: kind, text: kind == .note ? "Bugün\n- [x] Tasarımı gözden geçir\n- [ ] Kısa bir yürüyüş\n- Su iç" : "")
        let styles = WidgetStyleCatalog.styles(for: kind)
        if style < styles.count { widget.style = styles[style] }
        if kind == .clock { widget.presentation = floating ? .floating : .card }
        return WidgetCard(widget: widget, store: store, displayID: "gallery")
            .frame(width: cell.width * span + gap * (span - 1), height: cell.height)
    }
}

private struct GalleryBoard: View {
    @Bindable var store: AppStore
    private let gap: CGFloat = 24
    var body: some View {
        GeometryReader { geometry in
            let columns: CGFloat = 4, rows: CGFloat = 3
            let cell = CGSize(width: (geometry.size.width - 112 - gap * (columns - 1)) / columns,
                              height: (geometry.size.height - 112 - gap * (rows - 1)) / rows)
            ZStack(alignment: .topLeading) {
                NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance)
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        card(.clock, cell, span: 2)
                        card(.prayer, cell)
                        card(.weather, cell)
                    }
                    HStack(spacing: gap) {
                        card(.system, cell)
                        card(.pomodoro, cell)
                        card(.music, cell, span: 2)
                    }
                    HStack(spacing: gap) {
                        card(.note, cell, span: 2)
                        card(.water, cell)
                        card(.health, cell)
                    }
                }.padding(56)
            }
        }
        .environment(\.colorScheme, store.mode.theme == .dark ? .dark : .light)
    }

    private func card(_ kind: WidgetKind, _ cell: CGSize, span: CGFloat = 1) -> some View {
        var widget = WidgetInstance(kind: kind, text: kind == .note ? "Bugün\n- [x] Tasarımı gözden geçir\n- [ ] Kısa bir yürüyüş\n- Su iç" : "")
        if kind == .clock { widget.presentation = .card }
        return WidgetCard(widget: widget, store: store, displayID: "gallery")
            .frame(width: cell.width * span + gap * (span - 1), height: cell.height)
    }
}
#endif

#if DEBUG
/// One AI notice in the notch peek row, on the same wallpaper strip as the other notch shots.
/// The live surface hides notices in preview mode, so the row is drawn directly.
private struct NotchNoticeGalleryBoard: View {
    let store: AppStore
    let band: CGSize
    let session: AgentSnapshot
    let isPrivate: Bool
    @Namespace private var namespace

    var body: some View {
        let width = NotchPeekRow.width
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.36, green: 0.5, blue: 0.66), Color(red: 0.79, green: 0.72, blue: 0.65)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                Color.clear.frame(height: band.height)
                NotchPeekRow(store: store, activity: NotchCompactActivity(enabled: [], routineRunning: false, musicPlaying: false, healthDown: false, agentAwaiting: false),
                             isPrivate: isPrivate,
                             notice: ("sparkles", AgentStyle.headline(session), AgentStyle.noticeDetail(session, locale: store.locale)),
                             namespace: namespace)
            }
            .frame(width: width)
            .foregroundStyle(.white)
            .background(NotchAmbientBackground(shape: UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .continuous),
                                                ambient: NotchAmbient(NotchAmbientSource.provider(session.provider), strength: 0.3),
                                                blackTop: band.height, ramp: 24, drift: false))
            .environment(\.colorScheme, .dark)
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .foregroundStyle(Color.red.opacity(0.7))
                .frame(width: band.width, height: band.height)
        }
        .frame(width: 900, height: 120)
    }
}
#endif

#if DEBUG
/// Debug-only motion check: `Nova --render-motion <folder> [--only name,name]` hosts the real notch surface
/// in an off-screen window, drives one state change per scenario and captures the view every ~33 ms
/// with `cacheDisplay`. Each scenario becomes one contact sheet (frames in a grid, time stamped).
/// Fixture data lives only in a disposable store; nothing is shown on screen.
@MainActor enum NotchMotionGallery {
    struct Scenario {
        let name: String
        var duration: Double = 0.8
        var tab: NotchTab?
        var prepare: @MainActor (AppStore, NotchInteraction) -> Void = { @MainActor _, _ in }
        let change: @MainActor (AppStore, NotchInteraction) -> Void
    }

    static let size = CGSize(width: 760, height: 360)
    /// The modules every scenario starts from; a scenario that changes them gets them back.
    static let baselineContents: [NotchContent] = [.music, .routines, .audio, .calendar, .system, .shelf]

    static func run(into folder: URL) {
        Task { @MainActor in
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaMotion-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
            var appearance = store.sceneAppearance
            appearance.accent = .orange
            store.updateSceneAppearance(appearance)
            store.setLanguage(.tr)
            store.setTheme(.dark)
            store.document.preferences.pomodoroEnabled = true
            // Moments go through `showMoment`, which needs the notch on; the hub and panels stay off here.
            store.document.preferences.notchEnabled = true
            var notch = store.document.notch
            notch.enabledContents = baselineContents
            store.setNotchPreferences(notch)
            ShelfStore.shared = ShelfStore(url: scratch.appendingPathComponent("shelf.json"))
            let only = CommandLine.arguments.firstIndex(of: "--only").flatMap { index in
                index + 1 < CommandLine.arguments.count ? CommandLine.arguments[index + 1].split(separator: ",").map(String.init) : nil
            }
            if FilmStage.requested { await FilmStage.play(allScenarios, store: store); return }
            for scenario in allScenarios
            where only.map({ names in names.contains { scenario.name.contains($0) } }) ?? true {
                store.moments.clear()
                store.keepAwake.galleryFixture(nil)
                store.music.galleryFixture(track(0), artwork: DevelopmentGallery.galleryArtwork())
                await render(scenario, store: store, into: folder)
            }
            store.stopProviders()
            try? FileManager.default.removeItem(at: scratch)
            exit(0)
        }
    }

    static var allScenarios: [Scenario] {
        [scenarios, tabBarScenarios, musicScenarios, keepAwakeScenarios, agentScenarios, focusScenarios].flatMap { $0 }
    }

    /// One scenario's board, ready to record: prepared, laid out, the change not applied yet.
    static func stage(_ scenario: Scenario, store: AppStore, clear: Bool = false) -> (NotchInteraction, NSHostingView<NotchMotionBoard>) {
        var notch = store.document.notch
        notch.hideSensitiveData = false; notch.hoverAction = .peek; notch.tabBarPlacement = .floatingDock; notch.enabledContents = baselineContents
        store.setNotchPreferences(notch)
        store.moments.clear()
        store.keepAwake.galleryFixture(nil)
        store.music.galleryFixture(track(0), artwork: DevelopmentGallery.galleryArtwork())
        let interaction = NotchInteraction()
        scenario.prepare(store, interaction)
        let hosting = NSHostingView(rootView: NotchMotionBoard(store: store, interaction: interaction, tab: scenario.tab, clear: clear))
        hosting.frame = CGRect(origin: .zero, size: size)
        return (interaction, hosting)
    }

    static func track(_ index: Int, playing: Bool = true) -> MusicSnapshot {
        let titles = [(GalleryTrack.title, GalleryTrack.artist), ("Sabah Ezgisi", "Başka Bir Sanatçı")]
        let value = titles[index % titles.count]
        return MusicSnapshot(title: value.0, artist: value.1, album: "", isPlaying: playing,
                             artworkData: nil, artworkURL: nil, position: 98, duration: 232)
    }

    private static func calendarSoon() -> NotchMoment {
        NotchMoment(kind: .general, key: "calendar:motion", symbol: "calendar",
                    title: L("notch.content.calendar"), text: L("calendar.soon") + " · Tasarım incelemesi")
    }

    private static func hud(_ level: Double, muted: Bool = false) -> NotchMoment {
        NotchMoment(kind: .hud, symbol: OutputDeviceController.levelSymbol(volume: level, muted: muted), title: "MacBook Pro",
                    text: NotchLive.percent(level * 100, locale: Localization.shared.locale), level: level,
                    tone: muted ? .caution : .neutral)
    }

    private static func showNotices(_ store: AppStore, _ interaction: NotchInteraction) { interaction.showsNoticeInPreview = true }
    private static func pin(_ store: AppStore, _ interaction: NotchInteraction) { interaction.pinned = true }

    private static func placed(_ placement: NotchTabBarPlacement) -> @MainActor (AppStore, NotchInteraction) -> Void {
        { @MainActor store, _ in
            var notch = store.document.notch
            notch.tabBarPlacement = placement
            store.setNotchPreferences(notch)
            store.music.galleryFixture(track(0), artwork: DevelopmentGallery.galleryArtwork())
        }
    }

    /// Each tab bar placement: opening (the dock follows the shell), a tab step (the pill slides), closing.
    private static var tabBarScenarios: [Scenario] {
        var list: [Scenario] = []
        for placement in NotchTabBarPlacement.allCases {
            let prepare = placed(placement)
            let pinned: @MainActor (AppStore, NotchInteraction) -> Void = { @MainActor store, interaction in
                prepare(store, interaction)
                interaction.pinned = true
            }
            list.append(Scenario(name: "tabbar-\(placement.rawValue)-open", duration: 0.9, prepare: prepare) { _, interaction in
                withAnimation(NovaMotion.island) { interaction.pinned = true }
            })
            list.append(Scenario(name: "tabbar-\(placement.rawValue)-switch", prepare: pinned) { _, interaction in
                interaction.swipeDirection = 1; interaction.swipeRequest &+= 1
            })
            list.append(Scenario(name: "tabbar-\(placement.rawValue)-close", duration: 0.7, prepare: pinned) { _, interaction in
                withAnimation(NovaMotion.island) { interaction.pinned = false; interaction.suppressHoverUntilExit = true }
            })
        }
        // A crowded floating dock: "more" reveals the second row, then a tab there is picked.
        let crowded: @MainActor (AppStore, NotchInteraction) -> Void = { @MainActor store, interaction in
            placed(.floatingDock)(store, interaction)
            var notch = store.document.notch
            notch.enabledContents = NotchContent.allCases.filter { $0 != .automatic }
            store.setNotchPreferences(notch)
            store.music.galleryFixture(track(0), artwork: DevelopmentGallery.galleryArtwork())
            interaction.pinned = true
        }
        list.append(Scenario(name: "tabbar-floatingDock-more", tab: .module(.music), prepare: crowded) { _, interaction in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { interaction.dockOverflowOpen = true }
        })
        list.append(Scenario(name: "tabbar-floatingDock-more-close", tab: .module(.music), prepare: { store, interaction in
            crowded(store, interaction)
            interaction.dockOverflowOpen = true
        }) { _, interaction in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { interaction.dockOverflowOpen = false }
        })
        return list
    }

    private static let scenarios: [Scenario] = [
        Scenario(name: "01-compact-to-open") { _, interaction in
            withAnimation(NovaMotion.island) { interaction.pinned = true }
        },
        Scenario(name: "02-open-to-compact", prepare: pin) { _, interaction in
            withAnimation(NovaMotion.island) { interaction.pinned = false; interaction.suppressHoverUntilExit = true }
        },
        // The panel sets hover without an animation; the surface's own springs carry it. The default hover
        // action stays on the peek row (no maturing into the panel).
        Scenario(name: "03-hover-peek-stays", duration: 1.5) { _, interaction in hover(interaction) },
        // The "full panel" hover action: the peek matures into the panel.
        Scenario(name: "03b-hover-open-mode", duration: 1.5, prepare: { store, _ in
            var notch = store.document.notch
            notch.hoverAction = .open
            store.setNotchPreferences(notch)
            store.music.galleryFixture(track(0), artwork: DevelopmentGallery.galleryArtwork())
        }) { _, interaction in hover(interaction) },
        Scenario(name: "04-tab-swipe-overview-to-music", prepare: pin) { _, interaction in
            interaction.swipeDirection = 1; interaction.swipeRequest &+= 1
        },
        // From the music tab a swipe pages to the next tab; it never skips the track.
        Scenario(name: "05-tab-swipe-music-to-next", tab: .module(.music), prepare: pin) { _, interaction in
            interaction.swipeDirection = 1; interaction.swipeRequest &+= 1
        },
        Scenario(name: "06-music-track-change", tab: .module(.music), prepare: pin) { store, _ in
            store.music.galleryFixture(track(1), artwork: DevelopmentGallery.galleryArtwork(
                (CGColor(red: 0.2, green: 0.75, blue: 0.7, alpha: 1), CGColor(red: 0.1, green: 0.25, blue: 0.6, alpha: 1))))
        },
        Scenario(name: "07-peek-moment-in", prepare: showNotices) { store, _ in store.moments.enqueue(calendarSoon()) },
        Scenario(name: "08-peek-moment-out", prepare: { store, interaction in
            interaction.showsNoticeInPreview = true
            store.moments.enqueue(calendarSoon())
        }) { store, _ in store.moments.clear() },
        Scenario(name: "09-device-connected", duration: 1.0, prepare: showNotices) { store, _ in
            store.moments.enqueue(NotchMoment(kind: .device, key: "device:motion", symbol: "airpodspro", title: "AirPods Pro",
                                              text: L("bluetooth.connected"), privateText: "AirPods Pro", level: 0.82,
                                              tone: .positive, event: .connected))
        },
        // Most headsets publish no battery: connection waves instead of the ring.
        Scenario(name: "09b-device-connected-no-battery", duration: 1.8, prepare: showNotices) { store, _ in
            store.moments.enqueue(NotchMoment(kind: .device, key: "device:motion", symbol: "headphones", title: "soundcore Liberty 4",
                                              text: L("bluetooth.connected"), privateText: "soundcore", tone: .positive,
                                              event: .connected, duration: .seconds(5)))
        },
        // A Magic device whose level arrives after the link: the same row swaps its waves for the ring.
        Scenario(name: "09c-device-battery-late", duration: 1.8, prepare: showNotices) { store, _ in
            store.moments.enqueue(NotchMoment(kind: .device, key: "device:motion", symbol: "magicmouse", title: "Magic Mouse",
                                              text: L("bluetooth.connected"), privateText: "Magic Mouse", tone: .positive,
                                              event: .connected, duration: .seconds(5)))
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                store.moments.update(key: "device:motion") { $0.level = 0.76 }
            }
        },
        Scenario(name: "10-device-disconnected", duration: 1.0, prepare: showNotices) { store, _ in
            store.moments.enqueue(NotchMoment(kind: .device, key: "device:motion", symbol: "magicmouse", title: "Magic Mouse",
                                              text: L("bluetooth.disconnected"), privateText: "Magic Mouse", event: .disconnected))
        },
        Scenario(name: "11-charging", duration: 1.2, prepare: showNotices) { store, _ in
            store.moments.enqueue(NotchMoment(kind: .device, key: NotchDeviceHub.batteryKey, symbol: "battery.100percent.bolt",
                                              title: L("system.battery"), text: L("battery.charging"), level: 0.64,
                                              tone: .positive, event: .charging(from: 0.42)))
        },
        Scenario(name: "12-charging-low", duration: 1.2, prepare: showNotices) { store, _ in
            store.moments.enqueue(NotchMoment(kind: .device, key: NotchDeviceHub.batteryKey, symbol: "battery.100percent.bolt",
                                              title: L("system.battery"), text: L("battery.charging"), level: 0.14,
                                              tone: .caution, event: .charging(from: nil)))
        },
        Scenario(name: "13-charging-full", duration: 1.8, prepare: showNotices) { store, _ in
            store.moments.enqueue(NotchMoment(kind: .device, key: NotchDeviceHub.batteryKey, symbol: "battery.100percent",
                                              title: L("system.battery"), text: L("battery.full"), level: 1, tone: .positive, event: .full))
        },
        Scenario(name: "14-hud-volume-step", prepare: { store, interaction in
            interaction.showsNoticeInPreview = true
            store.moments.enqueue(hud(0.5))
        }) { store, _ in store.moments.enqueue(hud(0.75)) },
        Scenario(name: "15-hud-mute", prepare: { store, interaction in
            interaction.showsNoticeInPreview = true
            store.moments.enqueue(hud(0.5))
        }) { store, _ in store.moments.enqueue(hud(0, muted: true)) },
        Scenario(name: "17-shelf-drop-zone", duration: 1.2) { _, interaction in
            withAnimation(NovaMotion.island) { interaction.fileDragActive = true }
        },
        Scenario(name: "18-private-toggle", prepare: { store, interaction in
            var notch = store.document.notch
            notch.hideSensitiveData = true
            store.setNotchPreferences(notch)
            // A preference edit reconfigures the music provider; the fixture goes back in.
            store.music.galleryFixture(track(0), artwork: DevelopmentGallery.galleryArtwork())
            interaction.pinned = true
        }) { store, _ in
            // What the header's eye button does.
            var notch = store.document.notch
            notch.hideSensitiveData = false
            withAnimation(NovaMotion.content) {
                store.setNotchPreferences(notch)
                store.music.galleryFixture(track(0), artwork: DevelopmentGallery.galleryArtwork())
            }
        },
    ]

    /// A new track: the moment peeks with the title first, the cover fades in once it has loaded.
    private static let musicScenarios: [Scenario] = [
        Scenario(name: "19-music-moment", duration: 1.4, prepare: { store, interaction in
            interaction.showsNoticeInPreview = true
            store.music.galleryFixture(track(1), artwork: nil)
        }) { store, _ in
            store.showMusicMoment(track(1))
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                store.music.galleryFixture(track(1), artwork: DevelopmentGallery.galleryArtwork(
                    (CGColor(red: 0.2, green: 0.75, blue: 0.7, alpha: 1), CGColor(red: 0.1, green: 0.25, blue: 0.6, alpha: 1))))
            }
        },
        Scenario(name: "20-music-moment-private", duration: 1.0, prepare: { store, interaction in
            var notch = store.document.notch
            notch.hideSensitiveData = true
            store.setNotchPreferences(notch)
            store.music.galleryFixture(track(1), artwork: DevelopmentGallery.galleryArtwork())
            interaction.showsNoticeInPreview = true
        }) { store, _ in store.showMusicMoment(track(1)) },
        // Pausing from the hover peek: the row keeps the paused track; the shell neither opens nor resizes.
        Scenario(name: "21-hover-peek-pause", duration: 1.0, prepare: { _, interaction in interaction.hovered = true }) { store, _ in
            store.music.galleryFixture(track(0, playing: false), artwork: DevelopmentGallery.galleryArtwork())
        },
        // A two-finger stroke: the content leans with the fingers, the first step fires early, a longer
        // stroke keeps stepping (the panel's monitor feeds `swipePreview` and steps the same way).
        Scenario(name: "22-tab-swipe-lean", duration: 1.6, prepare: pin) { _, interaction in
            Task { @MainActor in
                for value in stride(from: 0.15, through: 0.9, by: 0.15) {
                    interaction.swipePreview = value
                    try? await Task.sleep(for: .milliseconds(30))
                }
                interaction.swipePreview = 0
                interaction.swipeStrokeStep = 1; interaction.swipeFromWheel = false
                interaction.swipeDirection = 1; interaction.swipeRequest &+= 1
                try? await Task.sleep(for: .milliseconds(500))
                interaction.swipeStrokeStep = 2
                interaction.swipeRequest &+= 1
            }
        },
        // At the last tab the lean meets resistance and springs back; nothing changes.
        Scenario(name: "23-tab-swipe-end", duration: 1.0, tab: .module(.calendar), prepare: pin) { _, interaction in
            Task { @MainActor in
                for value in stride(from: 0.2, through: 1, by: 0.2) {
                    interaction.swipePreview = value
                    try? await Task.sleep(for: .milliseconds(30))
                }
                interaction.swipeDirection = 1; interaction.swipeRequest &+= 1
                try? await Task.sleep(for: .milliseconds(120))
                interaction.swipePreview = 0
            }
        },
        // A click on any icon in the row (here the 5th) jumps straight there; the title follows.
        Scenario(name: "23b-tab-click-jump", duration: 1.0, prepare: pin) { _, interaction in
            interaction.tabNumber = 5; interaction.tabNumberRequest &+= 1
        },
        // A moment while the panel is open: the panel stays, the moment takes a strip under its header.
        Scenario(name: "24-open-panel-moment", duration: 1.4, tab: .module(.music), prepare: { store, interaction in
            interaction.showsNoticeInPreview = true
            interaction.pinned = true
        }) { store, _ in store.moments.enqueue(calendarSoon()) },
        // Hovering the playing track while a moment shows: the track row stays, the moment is a second row.
        Scenario(name: "25-hover-peek-music-moment", duration: 1.2, prepare: { store, interaction in
            interaction.showsNoticeInPreview = true
            interaction.hovered = true
        }) { store, _ in store.moments.enqueue(calendarSoon()) },
        // A browser track without page JavaScript: the card offers the permission steps instead of controls.
        Scenario(name: "26-music-javascript-off", duration: 0.4, tab: .module(.music), prepare: { store, interaction in
            store.music.galleryFixture(MusicSnapshot(title: "Gece Yarısı Treni", artist: "YouTube Music", album: "", isPlaying: false,
                                                     artworkData: nil, artworkURL: nil, canControl: false, sourceName: "Chrome"),
                                       artwork: DevelopmentGallery.galleryArtwork(), javaScriptOff: .chrome)
            interaction.pinned = true
        }) { _, _ in },
    ]

    /// "Uyanık tut": with music paused, the coffee and countdown grow out beside the camera, then leave on stop.
    private static let keepAwakeScenarios: [Scenario] = [
        Scenario(name: "27-uyanik-tut", duration: 1.0, prepare: { store, _ in
            store.music.galleryFixture(track(0, playing: false), artwork: DevelopmentGallery.galleryArtwork())
        }) { store, _ in
            withAnimation(NovaMotion.content) { store.keepAwake.galleryFixture(KeepAwakeSession(.minutes(30), now: Date())) }
        },
        Scenario(name: "27b-uyanik-tut-kapat", duration: 1.0, prepare: { store, _ in
            store.music.galleryFixture(track(0, playing: false), artwork: DevelopmentGallery.galleryArtwork())
            store.keepAwake.galleryFixture(KeepAwakeSession(.minutes(30), now: Date()))
        }) { store, _ in
            withAnimation(NovaMotion.content) { store.keepAwake.galleryFixture(nil) }
        },
        // The Convert grid sliding in over the tiles, the picked file flying into its stack.
        Scenario(name: "27c-raf-donustur-ac", duration: 0.9, tab: .module(.shelf), prepare: { _, interaction in
            interaction.pinned = true
            let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            ShelfStore.shared.add([repo.appendingPathComponent("README.md"), repo.appendingPathComponent("docs/media/en/notch-ai.jpg")])
            ShelfStore.shared.actionsOpen = false
        }) { _, _ in
            let picked = ShelfStore.shared.items.first { $0.url.pathExtension == "png" }.map { Set([$0.id]) }
            withAnimation(NovaMotion.content) { ShelfStore.shared.openActions(selecting: picked) }
        },
    ]

    /// "AI ilerleme": a command finishes, the next one starts, then the turn waits for approval.
    private static let agentScenarios: [Scenario] = [
        Scenario(name: "28-ai-progress", duration: 1.8, tab: .module(.ai), prepare: { store, interaction in
            // The fixture goes in first: an enabled provider never starts watching the real event folder.
            store.agents.galleryFixture([progressSession(Date(), phase: 0)])
            store.agents.panelView = .progress
            var notch = store.document.notch
            if !notch.enabledContents.contains(.ai) { notch.enabledContents.append(.ai) }
            store.setNotchPreferences(notch)
            var integrations = store.document.integrations
            integrations.aiEnabled = true
            store.updateIntegrations(integrations)
            interaction.pinned = true
        }) { store, _ in
            Task { @MainActor in
                store.agents.galleryFixture([progressSession(Date(), phase: 1)])
                try? await Task.sleep(for: .milliseconds(700))
                store.agents.galleryFixture([progressSession(Date(), phase: 2)])
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(NovaMotion.island) { store.agents.galleryFixture([progressSession(Date(), phase: 3)]) }
            }
        },
    ]

    /// Phase 0: `swift` builds; 1: it finished; 2: `pnpm` runs; 3: `pnpm` waits for approval.
    private static func progressSession(_ now: Date, phase: Int) -> AgentSnapshot {
        var steps = [AgentStep(kind: .read, name: "Package.swift", startedAt: now.addingTimeInterval(-50), duration: 0.3),
                     AgentStep(kind: .edit, name: "Hero.swift", startedAt: now.addingTimeInterval(-40), duration: 2.1),
                     AgentStep(kind: .run, name: "swift", startedAt: now.addingTimeInterval(-26), duration: phase >= 1 ? 25 : nil)]
        if phase >= 2 { steps.append(AgentStep(kind: .run, name: "pnpm", startedAt: now.addingTimeInterval(-0.4))) }
        return AgentSnapshot(provider: .claude, sessionID: "motion-ai", label: "nova-mac",
                             state: phase == 3 ? .awaitingApproval : .working, event: phase == 3 ? "PermissionRequest" : "PreToolUse",
                             tool: "shell", updatedAt: now, title: "Notch tasarımını düzelt",
                             turnStartedAt: now.addingTimeInterval(-62), steps: steps)
    }

    private static func hover(_ interaction: NotchInteraction) {
        interaction.hoverIntent = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            interaction.hoverIntent = false
            interaction.hovered = true
        }
    }

    private static func render(_ scenario: Scenario, store: AppStore, into folder: URL) async {
        let interaction = NotchInteraction()
        scenario.prepare(store, interaction)
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if let film = FilmFrames.requested { window.isOpaque = false; window.backgroundColor = .clear; _ = film }
        let hosting = NSHostingView(rootView: NotchMotionBoard(store: store, interaction: interaction, tab: scenario.tab,
                                                               clear: FilmFrames.requested != nil))
        hosting.frame = CGRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(1200))
        if let film = FilmFrames.requested {
            await film.record(scenario, hosting: hosting, store: store, interaction: interaction, into: folder)
            window.orderOut(nil); window.close()
            return
        }
        var frames: [(time: Double, image: CGImage, shell: String)] = []
        if let frame = capture(hosting) { frames.append((-1, frame.image, frame.shell)) }
        scenario.change(store, interaction)
        let begin = Date()
        while true {
            try? await Task.sleep(for: .milliseconds(33))
            let time = Date().timeIntervalSince(begin)
            if let frame = capture(hosting) { frames.append((time, frame.image, frame.shell)) }
            if time >= scenario.duration { break }
        }
        window.orderOut(nil)
        window.close()
        // Restore preferences a scenario changed.
        var notch = store.document.notch
        if notch.hideSensitiveData || notch.hoverAction != .peek || notch.tabBarPlacement != .floatingDock
            || notch.enabledContents != baselineContents {
            notch.hideSensitiveData = false
            notch.hoverAction = .peek
            notch.tabBarPlacement = .floatingDock
            notch.enabledContents = baselineContents
            store.setNotchPreferences(notch)
        }
        writeSheet(frames, title: scenario.name, to: folder.appendingPathComponent("motion-\(scenario.name).png"))
    }

    /// The frame and the shell's drawn extent: its width and its center's offset from the board's center,
    /// measured on the non-wallpaper pixels of one row inside the camera band. A centered shell reads `±0`.
    private static func capture(_ view: NSView) -> (image: CGImage, shell: String)? {
        // 1x keeps each capture short, so frames land close to every 33 ms.
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width), pixelsHigh: Int(view.bounds.height),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { return nil }
        // Every pixel that is not the wallpaper strip belongs to the shell. Black alone missed the shell's
        // edge whenever content (a morphing artwork tile) sat on this row, and read as a sideways offset.
        guard let wallpaper = bitmap.colorAt(x: 0, y: 20)?.usingColorSpace(.deviceRGB) else { return (image, "") }
        func isShell(_ color: NSColor) -> Bool {
            guard let color = color.usingColorSpace(.deviceRGB) else { return false }
            return abs(color.redComponent - wallpaper.redComponent) + abs(color.greenComponent - wallpaper.greenComponent)
                + abs(color.blueComponent - wallpaper.blueComponent) > 0.06
        }
        var left: Int?, right = 0
        for x in 0..<bitmap.pixelsWide {
            guard let color = bitmap.colorAt(x: x, y: 20), isShell(color) else { continue }
            left = left ?? x
            right = x
        }
        guard let left else { return (image, "") }
        let offset = Double(left + right + 1) / 2 - Double(bitmap.pixelsWide) / 2
        return (image, String(format: "w%d %+.1f", right - left + 1, offset))
    }

    /// Frames left to right, top to bottom, each stamped with its time after the change.
    private static func writeSheet(_ frames: [(time: Double, image: CGImage, shell: String)], title: String, to url: URL) {
        guard let first = frames.first?.image else { return }
        // Plain-text timeline beside the sheet, for comparing builds.
        let lines = frames.map { (frame: (time: Double, image: CGImage, shell: String)) in
            (frame.time < 0 ? "before" : String(format: "%.0f", frame.time * 1000)) + " " + frame.shell
        }
        try? (lines.joined(separator: "\n") + "\n").write(to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        let columns = 4
        let cell = CGSize(width: CGFloat(first.width), height: CGFloat(first.height))
        let scale = cell.width / size.width
        let gap = 6 * scale, header = 34 * scale
        let rows = (frames.count + columns - 1) / columns
        let width = Int(CGFloat(columns) * (cell.width + gap) + gap)
        let height = Int(header + CGFloat(rows) * (cell.height + gap) + gap)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(CGColor(gray: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        func label(_ text: String, at point: CGPoint, size fontSize: CGFloat) {
            (text as NSString).draw(at: point, withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold),
                                                                .foregroundColor: NSColor.white])
        }
        label(title, at: CGPoint(x: gap, y: CGFloat(height) - header + 8 * scale), size: 16 * scale)
        for (index, frame) in frames.enumerated() {
            let column = index % columns, row = index / columns
            let origin = CGPoint(x: gap + CGFloat(column) * (cell.width + gap),
                                 y: CGFloat(height) - header - CGFloat(row + 1) * (cell.height + gap))
            context.draw(frame.image, in: CGRect(origin: origin, size: cell))
            let stamp = (frame.time < 0 ? "before" : String(format: "%3.0f ms", frame.time * 1000)) + "  " + frame.shell
            context.setFillColor(CGColor(gray: 0, alpha: 0.6))
            context.fill(CGRect(x: origin.x, y: origin.y, width: 210 * scale, height: 22 * scale))
            label(stamp, at: CGPoint(x: origin.x + 6 * scale, y: origin.y + 4 * scale), size: 12 * scale)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// The notch on a wallpaper strip at a fixed size, so every frame of a sheet lines up.
/// `--render-motion <folder> --film-stage --only a,b,c [--film-zoom 1.9]`: plays the scenarios on screen, one after
/// another, in a borderless window at the top left of the main display, for `promo/series/record.sh` to record with
/// macOS's own screen recording (real animations at the display's refresh rate and Retina resolution). Prints
/// `READY x y w h seconds` (points, top-left origin) when the window is up, then `SCENE name t` as each change fires.
@MainActor enum FilmStage {
    static var requested: Bool { CommandLine.arguments.contains("--film-stage") }
    static let lead = 1.0, tail = 1.2, settle = 2.0

    static func play(_ all: [NotchMotionGallery.Scenario], store: AppStore) async {
        let args = CommandLine.arguments
        let names = args.firstIndex(of: "--only").flatMap { $0 + 1 < args.count ? args[$0 + 1].split(separator: ",").map(String.init) : nil } ?? []
        // Order follows --only, so the film's script decides the sequence.
        let chosen = names.compactMap { name in all.first { $0.name.contains(name) } }
        guard let screen = NSScreen.main, !chosen.isEmpty else { print("NO SCENES"); exit(1) }
        let size = NotchMotionGallery.size
        let given: Double? = args.firstIndex(of: "--film-zoom").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil }
        let zoom: CGFloat = CGFloat(given ?? Double(min(1.9, (screen.visibleFrame.width - 40) / size.width)))
        let frame = CGRect(x: screen.frame.minX + 20, y: screen.frame.maxY - 40 - size.height * zoom, width: size.width * zoom, height: size.height * zoom)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.backgroundColor = .black
        let container = NSView(frame: CGRect(origin: .zero, size: frame.size))
        window.contentView = container
        window.orderFrontRegardless()
        let total = settle + chosen.reduce(0) { $0 + lead + max(1.2, $1.duration) + tail + 0.3 }
        print(String(format: "READY %.0f %.0f %.0f %.0f %.1f", frame.minX, screen.frame.maxY - frame.maxY, frame.width, frame.height, total + 1))
        fflush(stdout)
        let start = Date()
        try? await Task.sleep(for: .seconds(settle))
        for scenario in chosen {
            let (interaction, hosting) = NotchMotionGallery.stage(scenario, store: store)
            // The board is laid out at its own size and scaled up, so the recording has more pixels per point.
            hosting.frame = CGRect(origin: .zero, size: size)
            hosting.wantsLayer = true
            let holder = NSView(frame: CGRect(origin: .zero, size: frame.size))
            holder.wantsLayer = true
            holder.addSubview(hosting)
            hosting.layer?.anchorPoint = .zero
            hosting.layer?.position = .zero
            hosting.layer?.contentsScale = (window.backingScaleFactor) * zoom
            hosting.setFrameOrigin(.zero)
            hosting.scaleUnitSquare(to: NSSize(width: 1, height: 1))
            holder.scaleUnitSquare(to: NSSize(width: zoom, height: zoom))
            container.subviews.forEach { $0.removeFromSuperview() }
            container.addSubview(holder)
            try? await Task.sleep(for: .seconds(lead))
            print(String(format: "SCENE %@ %.3f", scenario.name, Date().timeIntervalSince(start)))
            fflush(stdout)
            scenario.change(store, interaction)
            try? await Task.sleep(for: .seconds(max(1.2, scenario.duration) + tail))
        }
        try? await Task.sleep(for: .seconds(0.3))
        print("DONE"); fflush(stdout)
        window.orderOut(nil)
        store.stopProviders()
        exit(0)
    }
}

/// `--render-motion <folder> --film-frames [--film-scale 3] [--film-seconds 2]`: each scenario as numbered PNG frames
/// (transparent, at `scale`× its points) captured as fast as the view renders, with the time after the change in each
/// file name, for the promo films to retime to 60 fps. The real animations run; nothing is re-timed in the app.
@MainActor struct FilmFrames {
    let scale: CGFloat
    let seconds: Double
    static let requested: FilmFrames? = {
        let args = CommandLine.arguments
        guard args.contains("--film-frames") else { return nil }
        func value(_ flag: String) -> Double? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } }
        return FilmFrames(scale: CGFloat(value("--film-scale") ?? 3), seconds: value("--film-seconds") ?? 2)
    }()

    func record(_ scenario: NotchMotionGallery.Scenario, hosting: NSView, store: AppStore, interaction: NotchInteraction, into folder: URL) async {
        let dir = folder.appendingPathComponent("film-\(scenario.name)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let writer = DispatchQueue(label: "film-frames", qos: .userInitiated, attributes: .concurrent)
        let group = DispatchGroup()
        var index = 0
        func shoot(_ time: Double) {
            guard let image = Self.capture(hosting, scale: scale) else { return }
            let url = dir.appendingPathComponent(String(format: "%05d_%+07.0f.png", index, time * 1000))
            index += 1
            group.enter()
            writer.async {
                if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, image, nil); CGImageDestinationFinalize(dest)
                }
                group.leave()
            }
        }
        shoot(-0.001)
        scenario.change(store, interaction)
        let begin = Date()
        while true {
            try? await Task.sleep(for: .milliseconds(4))
            let time = Date().timeIntervalSince(begin)
            shoot(time)
            if time >= max(seconds, scenario.duration) { break }
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in group.notify(queue: .main) { done.resume() } }
    }

    static func capture(_ view: NSView, scale: CGFloat) -> CGImage? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.cgImage
    }
}

struct NotchMotionBoard: View {
    let store: AppStore
    let interaction: NotchInteraction
    let tab: NotchTab?
    /// Film frames: no wallpaper, so the notch can be composited onto any desktop.
    var clear = false
    private let band = CGSize(width: 190, height: 32)

    var body: some View {
        ZStack(alignment: .top) {
            if !clear {
                LinearGradient(colors: [Color(red: 0.36, green: 0.5, blue: 0.66), Color(red: 0.79, green: 0.72, blue: 0.65)],
                               startPoint: .top, endPoint: .bottom)
                Color.black.opacity(0.18).frame(height: band.height)
            }
            NotchSurface(store: store, cameraBand: band, displayID: "gallery",
                         expandedWidth: NotchMetrics.expandedWidth(cutoutWidth: band.width, screenWidth: 1512, size: .standard),
                         onExpansion: { _ in }, interaction: interaction, previewOnly: true, initialTab: tab)
        }
        .frame(width: NotchMotionGallery.size.width, height: NotchMotionGallery.size.height)
    }
}
#endif
