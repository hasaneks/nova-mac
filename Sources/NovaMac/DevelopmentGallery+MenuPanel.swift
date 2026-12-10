#if DEBUG
import SwiftUI
import AppKit

/// Debug gallery only: the menu bar panel over a wallpaper in light, dark and matte, with the audio
/// permission denied and allowed, two same-model external displays and widget editing on. Fixtures stay
/// in memory and are restored; no display is dimmed and no tap is created. Written as `menu-panel-*.png`.
@MainActor enum MenuPanelGallery {
    static func render(store: AppStore, into folder: URL) async {
        func icon(_ path: String) -> NSImage? {
            FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
        }
        let apps = [
            AppAudioEntry(bundleID: "com.apple.Music", name: "Müzik", icon: icon("/System/Applications/Music.app"), pids: [1], isPlaying: true),
            AppAudioEntry(bundleID: "com.apple.Safari", name: "Safari", icon: icon("/Applications/Safari.app"), pids: [2], isPlaying: true),
            AppAudioEntry(bundleID: "com.apple.podcasts", name: "Podcast'ler", icon: icon("/System/Applications/Podcasts.app"),
                          pids: [3], isPlaying: false),
        ]
        var settings = AppVolumeSettings()
        settings.setVolume(0.8, for: "com.apple.Music")
        settings.setVolume(1.4, for: "com.apple.Safari")
        settings.setMuted(true, for: "com.apple.podcasts")
        let levels = ["com.apple.Music": 0.7, "com.apple.Safari": 0.5]
        let devices = [
            OutputDevice(id: 9001, uid: "gallery.builtin", name: "MacBook Pro Hoparlörleri", transport: .builtIn),
            OutputDevice(id: 9002, uid: "gallery.airpods", name: "AirPods Pro", transport: .bluetooth),
        ]
        OutputDeviceController.shared.galleryReadOnce()
        let realOutput = OutputDeviceController.shared.galleryFixture(devices: devices, current: 9001)
        let realDisplays = DisplayDimmer.shared.galleryFixture(
            targets: [.init(id: 8001, name: "SAMSUNG (1)", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440)),
                      .init(id: 8002, name: "SAMSUNG (2)", frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440))],
            levels: [8001: 0.2])
        let preferences = store.document.preferences
        store.document.preferences.eyeEnabled = true
        store.document.preferences.breathingEnabled = true
        let originalTheme = store.mode.theme

        func shot(_ name: String, theme: Theme, denied: Bool, editing: Bool = false) async {
            store.setTheme(theme)
            store.desktopEditing = editing
            AppAudioController.shared.galleryFixture((apps, levels, settings))
            AppAudioController.shared.galleryPermissionDenied(denied)
            await renderPanel(store: store, theme: theme, to: folder.appendingPathComponent("menu-panel-\(name).png"))
        }
        await shot("light", theme: .light, denied: false)
        await shot("dark", theme: .dark, denied: false)
        await shot("matte", theme: .matte, denied: false)
        await shot("permission-light", theme: .light, denied: true)
        await shot("permission-dark", theme: .dark, denied: true)
        await shot("editing-dark", theme: .dark, denied: false, editing: true)

        store.desktopEditing = false
        store.setTheme(originalTheme)
        store.document.preferences = preferences
        AppAudioController.shared.galleryPermissionDenied(false)
        AppAudioController.shared.galleryFixture(nil)
        OutputDeviceController.shared.galleryFixture(devices: realOutput.0, current: realOutput.1)
        DisplayDimmer.shared.galleryFixture(targets: realDisplays.0, levels: realDisplays.1)
    }

    /// The panel in an off-screen window (materials need one) on the bundled wallpaper, with the menu bar
    /// window's material behind it; the window is sized to the panel.
    private static func renderPanel(store: AppStore, theme: Theme, to url: URL) async {
        let board = MenuPanelBoard(store: store, theme: theme)
        let hosting = NSHostingView(rootView: board)
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
        hosting.frame = CGRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1.2))
        hosting.layoutSubtreeIfNeeded()
        if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.orderOut(nil)
        window.close()
    }
}

private struct MenuPanelBoard: View {
    let store: AppStore
    let theme: Theme
    var body: some View {
        NovaMenuPanel(store: store)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(28)
            .background { NovaBackdrop(theme: theme, appearance: store.sceneAppearance) }
            .environment(\.colorScheme, theme == .dark ? .dark : .light)
    }
}
#endif
