import AppKit
import Carbon.HIToolbox

/// Watches the general pasteboard while clipboard history is on: a `changeCount` compare every 0.5 s
/// (with tolerance), and only a changed count leads to reading the type list, then the contents.
/// Marked (concealed, transient, auto-generated) copies and copies from excluded apps are never read;
/// text holding a secret key is read off the main thread and dropped before it is stored.
@MainActor final class ClipboardMonitor {
    static let shared = ClipboardMonitor()
    private var timer: Timer?
    private var lastChangeCount = 0
    /// Change count of Nova's own write (copy from history); never captured.
    private var ownChangeCount: Int?
    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        // What is already on the pasteboard when history turns on is not captured.
        lastChangeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        ownChangeCount = nil
    }

    func markOwnChange(_ changeCount: Int) {
        ownChangeCount = changeCount
        lastChangeCount = changeCount
    }

    /// The system's pasteboard access setting for Nova (`NSPasteboard.accessBehavior`, macOS 15.4+).
    static var access: ClipboardAccess {
        guard #available(macOS 15.4, *) else { return .notApplicable }
        switch NSPasteboard.general.accessBehavior {
        case .ask: return .ask
        case .alwaysAllow: return .allowed
        case .alwaysDeny: return .denied
        default: return .systemDefault
        }
    }

    private func poll() {
        let board = NSPasteboard.general
        let count = board.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        // The frontmost app at change time is the copy's source.
        let source = NSWorkspace.shared.frontmostApplication
        // Denied in System Settings: nothing is read (a read would return nothing anyway).
        if Self.access == .denied { return }
        let store = ClipboardStore.shared
        let types = board.types?.map(\.rawValue) ?? []
        let decision = ClipboardPolicy.decision(types: types, sourceBundleID: source?.bundleIdentifier,
                                                excludedBundleIDs: store.settings.excludedBundleIDs,
                                                isOwnCopy: count == ownChangeCount)
        guard decision == .capture else { return }
        let typeSet = Set(types), limits = store.limits
        let bundleID = source?.bundleIdentifier, name = source?.localizedName
        // Contents can be large: they are read off the main thread, and a read the pasteboard changed
        // under is discarded (the newer change is polled on its own).
        reader.async {
            let board = NSPasteboard.general
            guard let capture = Self.read(board, types: typeSet, limits: limits), board.changeCount == count else { return }
            Task { @MainActor in
                guard ClipboardMonitor.shared.isRunning, ClipboardMonitor.shared.lastChangeCount == count else { return }
                ClipboardStore.shared.add(capture, sourceBundleID: bundleID, sourceName: name)
            }
        }
    }

    private let reader = DispatchQueue(label: "nova.clipboard.read", qos: .userInitiated)

    /// Files, then text, then an image: the first the pasteboard offers within the size limits.
    /// Runs on the read queue; NSPasteboard reads are safe off the main thread.
    nonisolated private static func read(_ board: NSPasteboard, types: Set<String>, limits: ClipboardLimits) -> ClipboardCapture? {
        if types.contains(NSPasteboard.PasteboardType.fileURL.rawValue) {
            let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            let paths = urls.prefix(limits.maxFiles).map(\.standardizedFileURL.path)
            if !paths.isEmpty { return .files(Array(paths)) }
        }
        if types.contains(NSPasteboard.PasteboardType.string.rawValue), let data = board.data(forType: .string) {
            guard data.count <= limits.maxTextBytes, let text = String(data: data, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            // Private keys, service-account files and provider secret keys never reach history (or a log).
            guard !ClipboardPolicy.containsSecret(text) else { return nil }
            return .text(text)
        }
        if let type = board.availableType(from: [.png, .tiff]), let data = board.data(forType: type),
           data.count <= limits.maxImageInputBytes {
            return .image(data)
        }
        return nil
    }
}

/// Pasteboard access as System Settings › Privacy & Security › Paste from Other Apps reports it.
enum ClipboardAccess: Equatable {
    /// Before macOS 15.4: no per-app setting exists.
    case notApplicable
    /// Nova has not triggered an access alert yet; reads may show one.
    case systemDefault
    /// The system asks on programmatic reads.
    case ask
    case allowed
    case denied
}

/// Turns clipboard history on and off with the notch's Clipboard tab, and owns its hot key (⌃⌥V).
@MainActor final class ClipboardCoordinator {
    static let shared = ClipboardCoordinator()
    static let hotKeyCode = UInt32(kVK_ANSI_V)
    static let hotKeyModifiers = UInt32(controlKey | optionKey)
    private weak var store: AppStore?
    private var running = false

    func start(store: AppStore) {
        self.store = store
        running = true
        observe()
        apply()
    }

    func stop() {
        running = false
        ClipboardMonitor.shared.stop()
        ScreenshotWatcher.shared.stop()
        GlobalHotKeys.shared.unregister(id: NovaHotKeyID.clipboard)
        ClipboardStore.shared.save()
    }

    /// The notch panel remembers the app in front and hands focus back to it after a copy or Escape.
    private func openFromHotKey() {
        AppRuntime.shared.focusNotch(module: .clipboard)
    }

    /// History is captured only while the notch is on and its Clipboard tab is enabled.
    static func isActive(_ store: AppStore) -> Bool {
        store.document.preferences.notchEnabled && store.document.notch.enabledContents.contains(.clipboard)
    }

    private func observe() {
        guard running, let store else { return }
        withObservationTracking {
            _ = store.document.preferences.notchEnabled
            _ = store.document.notch.enabledContents
            _ = ClipboardStore.shared.settings.hotKeyEnabled
            _ = ClipboardStore.shared.settings.captureScreenshots
        } onChange: {
            Task { @MainActor in
                ClipboardCoordinator.shared.apply()
                ClipboardCoordinator.shared.observe()
            }
        }
    }

    private func apply() {
        guard running, let store else { return }
        let clipboard = ClipboardStore.shared
        if Self.isActive(store) {
            clipboard.load()
            ClipboardMonitor.shared.start()
            applyScreenshots(clipboard.settings.captureScreenshots)
            if clipboard.settings.hotKeyEnabled {
                let registered = GlobalHotKeys.shared.register(id: NovaHotKeyID.clipboard, keyCode: Self.hotKeyCode,
                                                               modifiers: Self.hotKeyModifiers) {
                    ClipboardCoordinator.shared.openFromHotKey()
                }
                clipboard.hotKeyUnavailable = !registered
            } else {
                GlobalHotKeys.shared.unregister(id: NovaHotKeyID.clipboard)
                clipboard.hotKeyUnavailable = false
            }
        } else {
            ClipboardMonitor.shared.stop()
            applyScreenshots(false)
            GlobalHotKeys.shared.unregister(id: NovaHotKeyID.clipboard)
            clipboard.hotKeyUnavailable = false
        }
    }

    // MARK: Screenshots

    static let screenshotAppPath = "/System/Applications/Utilities/Screenshot.app"
    static let screenshotAppBundleID = "com.apple.screenshot.launcher"
    private static let screenshotMomentKey = "clipboard:screenshot"

    private func applyScreenshots(_ enabled: Bool) {
        let watcher = ScreenshotWatcher.shared
        if enabled {
            watcher.onScreenshot = { url in ClipboardCoordinator.shared.addScreenshot(url) }
            watcher.start()
        } else {
            watcher.stop()
            ClipboardStore.shared.screenshotsUnavailable = false
        }
    }

    /// Adds a new screenshot file; a denied read shows as unavailable in settings instead of a silent gap.
    private func addScreenshot(_ url: URL) {
        let name = FileManager.default.displayName(atPath: Self.screenshotAppPath)
        Task { @MainActor in
            let clipboard = ClipboardStore.shared
            let result = await clipboard.addImage(fileURL: url, origin: .screenshot, sourceBundleID: Self.screenshotAppBundleID,
                                                  sourceName: (name as NSString).deletingPathExtension)
            switch result {
            case .denied:
                clipboard.screenshotsUnavailable = true
            case .added(let entry):
                clipboard.screenshotsUnavailable = false
                announce(entry)
            case .skipped:
                break
            }
        }
    }

    private func announce(_ entry: ClipboardEntry) {
        guard let store, Self.isActive(store), ScreenshotWatcher.shared.isRunning else { return }
        let size = entry.imageWidth.flatMap { width in entry.imageHeight.map { "\(width) × \($0)" } } ?? ""
        store.showMoment(NotchMoment(kind: .general, key: Self.screenshotMomentKey, symbol: "camera.viewfinder",
                                     title: L("clipboard.screenshot.moment"), text: size, duration: .seconds(3)))
    }
}
