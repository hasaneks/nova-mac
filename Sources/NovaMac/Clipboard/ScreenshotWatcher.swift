import AppKit

/// Finds new screenshot files with a Spotlight query (`kMDItemIsScreenCapture == 1`) scoped to the
/// system's save folder, read from the `com.apple.screencapture` defaults (never written) with
/// ~/Desktop as the fallback. Only files created after `start()` are reported, each path once.
@MainActor final class ScreenshotWatcher: NSObject {
    static let shared = ScreenshotWatcher()
    /// Called on the main thread for each new screenshot file.
    var onScreenshot: ((URL) -> Void)?
    private var query: NSMetadataQuery?
    private var startedAt = Date()
    private var seen: Set<String> = []
    var isRunning: Bool { query != nil }

    /// The folder screenshots are saved to: the user's choice in the Screenshot app, else the Desktop.
    static var saveFolder: URL {
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        guard let location = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
              !location.trimmingCharacters(in: .whitespaces).isEmpty else { return desktop }
        let url = URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return desktop }
        return url
    }

    func start() {
        guard query == nil else { return }
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1")
        query.searchScopes = [Self.saveFolder]
        query.notificationBatchingInterval = 0.5
        // A small margin: a screenshot taken as capture turns on still counts.
        startedAt = Date().addingTimeInterval(-2)
        seen = []
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(queryChanged(_:)), name: .NSMetadataQueryDidFinishGathering, object: query)
        center.addObserver(self, selector: #selector(queryChanged(_:)), name: .NSMetadataQueryDidUpdate, object: query)
        self.query = query
        if !query.start() { stop() }
    }

    func stop() {
        guard let query else { return }
        query.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: query)
        self.query = nil
        seen = []
    }

    /// Restarts the query when the save folder changed in the Screenshot app.
    func refreshScope() {
        guard let query, query.searchScopes.first as? URL != Self.saveFolder else { return }
        stop()
        start()
    }

    @objc private func queryChanged(_ notification: Notification) {
        guard let query, notification.object as? NSMetadataQuery === query else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }
        // Spotlight may report a file again as its metadata changes; `seen` keeps one report per path.
        for index in 0..<query.resultCount {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  !seen.contains(path) else { continue }
            // Without a creation date yet, the next update decides.
            guard let created = item.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date else { continue }
            seen.insert(path)
            guard created >= startedAt else { continue }
            onScreenshot?(URL(fileURLWithPath: path))
        }
    }
}
