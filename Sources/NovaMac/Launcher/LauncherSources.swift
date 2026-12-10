import AppKit

struct LauncherApp: Hashable, Sendable {
    /// Finder's localized name ("Hesap Makinesi").
    let name: String
    /// The bundle's file name ("Calculator"), so English names match in Turkish too.
    let fileName: String
    let path: String
}

/// Installed applications, gathered lazily on the first launcher open and refreshed on later opens once
/// the list is a few minutes old. No background watching.
@MainActor final class LauncherAppIndex {
    private(set) var apps: [LauncherApp] = []
    private var builtAt: Date?
    private var building = false
    static let maxAge: TimeInterval = 5 * 60

    func refreshIfNeeded(onChange: @escaping @MainActor () -> Void) {
        guard !building else { return }
        if let builtAt, Date().timeIntervalSince(builtAt) < Self.maxAge { return }
        building = true
        Task.detached(priority: .userInitiated) {
            let found = Self.scan()
            await MainActor.run {
                self.apps = found
                self.builtAt = Date()
                self.building = false
                onChange()
            }
        }
    }

    #if DEBUG
    func galleryFixture(_ apps: [LauncherApp]) { self.apps = apps; builtAt = Date() }
    #endif

    nonisolated static func scan() -> [LauncherApp] {
        let fileManager = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                     fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var seen = Set<String>()
        var result: [LauncherApp] = []
        func add(_ url: URL) {
            let path = url.resolvingSymlinksInPath().path
            guard seen.insert(path).inserted else { return }
            result.append(app(at: url))
        }
        for root in roots {
            guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                if url.pathExtension == "app" { add(url) }
                // Utilities and vendor folders sit one level down; deeper trees are not app folders.
                else if enumerator.level >= 2 { enumerator.skipDescendants() }
            }
        }
        add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    nonisolated static func app(at url: URL) -> LauncherApp {
        let fileName = url.deletingPathExtension().lastPathComponent
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        return LauncherApp(name: name, fileName: fileName, path: url.path)
    }
}

/// Spotlight file search by display name in the home folder. Runs only for queries of two or more
/// characters, after a short pause in typing, and stops as soon as the first results are gathered.
@MainActor final class LauncherFileSearch {
    static let limit = 20
    private var query: NSMetadataQuery?
    private var debounce: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var currentText = ""
    var onResults: ((_ text: String, _ urls: [URL]) -> Void)?

    func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        stop()
        currentText = trimmed
        guard trimmed.count >= 2 else { onResults?(trimmed, []); return }
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.start(trimmed)
        }
    }

    func stop() {
        debounce?.cancel(); debounce = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        query?.stop(); query = nil
        currentText = ""
    }

    private func start(_ text: String) {
        debounce = nil
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        // Apps come from the app index; Spotlight adds documents and folders.
        query.predicate = NSPredicate(format: "%K CONTAINS[cd] %@ AND %K != %@", NSMetadataItemDisplayNameKey, text,
                                      NSMetadataItemContentTypeKey, "com.apple.application-bundle")
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(text) }
        }
        self.query = query
        if !query.start() { stop() }
    }

    private func finish(_ text: String) {
        guard let query, text == currentText else { return }
        query.disableUpdates()
        // Rank a bounded slice of the newest matches; a broad query can gather thousands.
        let count = min(query.resultCount, 120)
        var urls: [URL] = []
        for index in 0..<count {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            urls.append(URL(fileURLWithPath: path))
        }
        var scored: [(score: Int, index: Int, url: URL)] = []
        for (index, url) in urls.enumerated() {
            if let score = LauncherRanking.score(query: text, candidate: url.lastPathComponent) {
                scored.append((score: score, index: index, url: url))
            }
        }
        scored.sort { lhs, rhs in lhs.score != rhs.score ? lhs.score > rhs.score : lhs.index < rhs.index }
        let ranked: [URL] = scored.prefix(Self.limit).map { $0.url }
        query.stop()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        self.query = nil
        onResults?(text, Array(ranked))
    }
}
