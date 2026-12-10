import AppKit
import Observation
import Security

/// App uninstaller: lists third-party apps, finds the files they left under the Library folders and
/// moves the app with the chosen files to the Trash (never a delete). Paths are never logged.
@MainActor @Observable final class AppUninstallScanner {
    static let shared = AppUninstallScanner()

    enum ListStatus: Equatable { case idle, loading, loaded }
    enum LeftoverStatus: Equatable { case idle, scanning, scanned }

    private(set) var apps: [UninstallApp] = []
    private(set) var listStatus: ListStatus = .idle
    /// Allocated bytes per app bundle, filled in the background after listing.
    private(set) var appSizes: [URL: Int64] = [:]
    private(set) var selectedApp: UninstallApp?
    private(set) var leftovers: [Leftover] = []
    private(set) var leftoverStatus: LeftoverStatus = .idle
    /// Folders that exist but could not be listed; shown as "no access", never as empty.
    private(set) var unreadableRoots: [LeftoverRoot] = []
    private(set) var fullDiskAccess: FullDiskAccess.Status = .unknown
    private(set) var isUninstalling = false
    private(set) var lastReport: UninstallReport?
    /// The app bundle and the leftovers the user ticked.
    var selection: Set<URL> = []

    @ObservationIgnored private let home: URL
    @ObservationIgnored private let ownBundleID: String?
    /// Every bundle identifier found while listing, Apple's included, so a more specific app keeps its files.
    @ObservationIgnored private var installedBundleIDs: Set<String> = []
    @ObservationIgnored private var leftoverRootByURL: [URL: LeftoverRoot] = [:]
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var sizeTask: Task<Void, Never>?
    @ObservationIgnored private var leftoverTask: Task<Void, Never>?
    @ObservationIgnored private var listGeneration = 0
    @ObservationIgnored private var leftoverGeneration = 0
    /// How long a quit app gets before the uninstall gives up.
    private static let quitWait: Duration = .seconds(6)

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, ownBundleID: String? = Bundle.main.bundleIdentifier) {
        self.home = home.standardizedFileURL
        self.ownBundleID = ownBundleID
    }

    // MARK: Listing

    func loadIfNeeded() {
        if listStatus == .idle { reload() }
        refreshAccess()
    }

    func reload() {
        guard !isUninstalling else { return }
        listTask?.cancel()
        sizeTask?.cancel()
        listGeneration += 1
        let generation = listGeneration
        listStatus = .loading
        let home = self.home, own = ownBundleID
        listTask = Task { [weak self] in
            let listing = await Task.detached(priority: .userInitiated) { AppUninstallWorker.listApps(home: home, own: own) }.value
            guard let self, generation == self.listGeneration, !Task.isCancelled else { return }
            self.apps = listing.apps
            self.installedBundleIDs = listing.bundleIDs
            self.appSizes = self.appSizes.filter { url, _ in listing.apps.contains { $0.url == url } }
            self.listStatus = .loaded
            self.sizeApps(generation: generation)
        }
    }

    /// Sizes bundles one by one at low priority and publishes them in small batches.
    private func sizeApps(generation: Int) {
        let pending = apps.map(\.url).filter { appSizes[$0] == nil }
        guard !pending.isEmpty else { return }
        sizeTask = Task { [weak self] in
            for chunk in stride(from: 0, to: pending.count, by: 8).map({ Array(pending[$0..<min($0 + 8, pending.count)]) }) {
                let sizes = await Task.detached(priority: .background) {
                    chunk.map { ($0, AppUninstallWorker.directorySize($0).size) }
                }.value
                guard let self, generation == self.listGeneration, !Task.isCancelled else { return }
                for (url, size) in sizes { self.appSizes[url] = size }
            }
        }
    }

    func refreshAccess() {
        let home = self.home
        Task { [weak self] in
            let status = await Task.detached(priority: .utility) { FullDiskAccess.probe(home: home) }.value
            self?.fullDiskAccess = status
        }
    }

    // MARK: Selection

    func select(_ app: UninstallApp?) {
        guard !isUninstalling else { return }
        leftoverTask?.cancel()
        leftoverGeneration += 1
        selectedApp = app
        leftovers = []
        unreadableRoots = []
        leftoverRootByURL = [:]
        selection = []
        guard let app else { leftoverStatus = .idle; return }
        lastReport = nil
        scanLeftovers(for: app)
    }

    /// A dropped `.app`: the listed entry when there is one, otherwise read from the bundle.
    func select(droppedURL url: URL) {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        if let listed = apps.first(where: { $0.url.standardizedFileURL.resolvingSymlinksInPath().path == path }) {
            select(listed)
            return
        }
        let own = ownBundleID
        Task { [weak self] in
            let app = await Task.detached(priority: .userInitiated) { AppUninstallWorker.app(at: url, own: own) }.value
            guard let self, let app else { return }
            self.select(app)
        }
    }

    private func scanLeftovers(for app: UninstallApp) {
        leftoverStatus = .scanning
        let generation = leftoverGeneration
        let home = self.home, own = ownBundleID, installed = installedBundleIDs
        leftoverTask = Task { [weak self] in
            let access = await Task.detached(priority: .utility) { FullDiskAccess.probe(home: home) }.value
            let found = await Task.detached(priority: .userInitiated) {
                var signed = app
                signed.teamID = AppUninstallWorker.teamID(for: app.url)
                let size = AppUninstallWorker.directorySize(app.url).size
                let scan = AppUninstallWorker.findLeftovers(for: signed, home: home, own: own, installed: installed,
                                                            sizesProtected: access == .granted)
                return (signed, size, scan)
            }.value
            guard let self, generation == self.leftoverGeneration, !Task.isCancelled else { return }
            let (signed, size, scan) = found
            self.fullDiskAccess = access
            self.selectedApp = signed
            self.appSizes[app.url] = size
            self.leftovers = scan.items.map(\.leftover)
            self.leftoverRootByURL = Dictionary(scan.items.map { ($0.leftover.url, $0.root) }, uniquingKeysWith: { first, _ in first })
            self.unreadableRoots = scan.unreadable
            self.selection = Set([app.url] + self.leftovers.filter(\.isSelectedByDefault).map(\.url))
            self.leftoverStatus = .scanned
        }
    }

    /// Leftovers grouped by category, in category order, each group largest first.
    var groups: [(category: LeftoverCategory, items: [Leftover])] {
        LeftoverCategory.allCases.compactMap { category in
            let items = leftovers.filter { $0.category == category }.sorted { ($0.size ?? -1) > ($1.size ?? -1) }
            return items.isEmpty ? nil : (category, items)
        }
    }

    var selectedSize: Int64 {
        var total: Int64 = 0
        if let app = selectedApp, selection.contains(app.url) { total += appSizes[app.url] ?? 0 }
        for item in leftovers where selection.contains(item.url) { total += max(0, item.size ?? 0) }
        return total
    }

    var selectedCount: Int {
        (selectedApp.map { selection.contains($0.url) ? 1 : 0 } ?? 0) + leftovers.filter { selection.contains($0.url) }.count
    }

    var isSelectedAppRunning: Bool {
        guard let app = selectedApp else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
    }

    func dismissReport() { lastReport = nil }

    // MARK: Uninstall

    /// Quits the app when it runs, then moves the selected items to the Trash: the bundle and
    /// administrator items through the Finder (which asks for a password), the rest directly.
    /// Each item is checked again right before it moves.
    func uninstall() {
        guard let app = selectedApp, !isUninstalling, leftoverStatus == .scanned else { return }
        let chosenLeftovers = leftovers.filter { selection.contains($0.url) }
        let includesApp = selection.contains(app.url)
        guard includesApp || !chosenLeftovers.isEmpty else { return }
        isUninstalling = true
        lastReport = nil
        let home = self.home, own = ownBundleID, installed = installedBundleIDs
        let roots = leftoverRootByURL
        let appSize = appSizes[app.url]
        Task { [weak self] in
            var items: [UninstallReport.Item] = []
            func skipAll() {
                if includesApp { items.append(.init(url: app.url, outcome: .skipped, size: appSize)) }
                items += chosenLeftovers.map { .init(url: $0.url, outcome: .skipped, size: $0.size) }
            }
            if await !Self.quit(app) {
                skipAll()
            } else {
                // Administrator items and the bundle go through the Finder together: one password prompt.
                let admin = chosenLeftovers.filter(\.requiresAdmin)
                let user = chosenLeftovers.filter { !$0.requiresAdmin }
                let checked = await Task.detached(priority: .userInitiated) {
                    let appOK = includesApp && AppUninstallWorker.recheckApp(app, home: home, own: own)
                    let adminOK = admin.filter { item in
                        roots[item.url].map { AppUninstallWorker.recheck(item, app: app, root: $0, home: home, own: own,
                                                                          installed: installed) } ?? false
                    }
                    return (appOK, adminOK)
                }.value
                let (appOK, adminOK) = checked
                let recycleURLs = (appOK ? [app.url] : []) + adminOK.map(\.url)
                let recycled = recycleURLs.isEmpty ? [:] : await Self.recycle(recycleURLs)
                let appTrashed = appOK && recycled[app.url] != nil
                if includesApp { items.append(.init(url: app.url, outcome: appTrashed ? .trashed : .failed, size: appSize)) }
                items += admin.map { .init(url: $0.url, outcome: recycled[$0.url] != nil ? .trashed : .failed, size: $0.size) }
                if includesApp && !appTrashed {
                    // The app stays, so its settings and data stay with it.
                    items += user.map { .init(url: $0.url, outcome: .skipped, size: $0.size) }
                } else {
                    items += await Task.detached(priority: .userInitiated) {
                        AppUninstallWorker.trash(user, app: app, roots: roots, home: home, own: own, installed: installed)
                    }.value
                }
            }
            guard let self else { return }
            self.finish(UninstallReport(appName: app.name, items: items), app: app)
        }
    }

    private func finish(_ report: UninstallReport, app: UninstallApp) {
        isUninstalling = false
        lastReport = report
        let appGone = report.items.contains { $0.url == app.url && $0.outcome == .trashed }
        if appGone {
            apps.removeAll { $0.url == app.url }
            appSizes[app.url] = nil
            leftoverTask?.cancel()
            leftoverGeneration += 1
            selectedApp = nil
            leftovers = []
            unreadableRoots = []
            selection = []
            leftoverStatus = .idle
        } else if selectedApp?.url == app.url {
            leftoverGeneration += 1
            leftovers = []
            scanLeftovers(for: app)
        }
    }

    /// Asks a running app to quit and waits briefly; false when it is still running.
    private static func quit(_ app: UninstallApp) async -> Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        guard !running.isEmpty else { return true }
        running.forEach { $0.terminate() }
        let deadline = ContinuousClock.now.advanced(by: quitWait)
        while ContinuousClock.now < deadline {
            if running.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return running.allSatisfy(\.isTerminated)
    }

    /// The Finder's move to the Trash; returns the items that moved.
    private static func recycle(_ urls: [URL]) async -> [URL: URL] {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.recycle(urls) { moved, _ in continuation.resume(returning: moved) }
        }
    }

#if DEBUG
    /// Development gallery only: fixed list and detail; nothing is read.
    func galleryFixture(apps: [UninstallApp], sizes: [URL: Int64], selected: UninstallApp? = nil, leftovers: [Leftover] = [],
                        unreadable: [LeftoverRoot] = [], access: FullDiskAccess.Status = .denied, report: UninstallReport? = nil) {
        listTask?.cancel(); sizeTask?.cancel(); leftoverTask?.cancel()
        listGeneration += 1; leftoverGeneration += 1
        self.apps = apps
        appSizes = sizes
        listStatus = .loaded
        selectedApp = selected
        self.leftovers = leftovers
        unreadableRoots = unreadable
        leftoverStatus = selected == nil ? .idle : .scanned
        selection = Set((selected.map { [$0.url] } ?? []) + leftovers.filter(\.isSelectedByDefault).map(\.url))
        fullDiskAccess = access
        lastReport = report
    }
#endif
}

/// Full Disk Access, read by listing a folder macOS keeps behind it. Listing never prompts.
enum FullDiskAccess {
    enum Status: Equatable, Sendable { case unknown, granted, denied }

    static func probe(home: URL) -> Status {
        let probes = [home.appendingPathComponent("Library/Safari", isDirectory: true),
                      home.appendingPathComponent("Library/Application Support/com.apple.TCC", isDirectory: true)]
        var sawDenied = false
        for url in probes where FileManager.default.fileExists(atPath: url.path) {
            if (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil { return .granted }
            sawDenied = true
        }
        return sawDenied ? .denied : .unknown
    }

    @MainActor static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Disk work, off the main actor. Never follows symbolic links and never removes anything.
enum AppUninstallWorker {
    struct Found: Sendable {
        var leftover: Leftover
        var root: LeftoverRoot
    }

    struct Scan: Sendable {
        var items: [Found]
        var unreadable: [LeftoverRoot]
    }

    private static let sizeKeys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]

    // MARK: Apps

    /// Apps in /Applications and ~/Applications, two levels deep, package contents skipped.
    static func listApps(home: URL, own: String?) -> (apps: [UninstallApp], bundleIDs: Set<String>) {
        let roots = [URL(fileURLWithPath: "/Applications", isDirectory: true), home.appendingPathComponent("Applications", isDirectory: true)]
        var seen = Set<String>()
        var apps: [UninstallApp] = []
        var ids = Set<String>()
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                if Task.isCancelled { break }
                guard url.pathExtension.lowercased() == "app" else {
                    if enumerator.level >= 2 { enumerator.skipDescendants() }
                    continue
                }
                guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
                      seen.insert(url.standardizedFileURL.path).inserted,
                      let id = bundleID(at: url) else { continue }
                ids.insert(id)
                let app = UninstallApp(name: displayName(url), bundleID: id, url: url)
                if AppUninstallRules.isListable(app, own: own) { apps.append(app) }
            }
        }
        apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (apps, ids)
    }

    static func app(at url: URL, own: String?) -> UninstallApp? {
        guard url.pathExtension.lowercased() == "app",
              (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
              let id = bundleID(at: url) else { return nil }
        let app = UninstallApp(name: displayName(url), bundleID: id, url: url)
        return AppUninstallRules.isListable(app, own: own) ? app : nil
    }

    /// Reads Info.plist directly; `Bundle(url:)` would keep every bundle cached for the app's lifetime.
    static func bundleID(at url: URL) -> String? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist, options: .mappedIfSafe),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return info["CFBundleIdentifier"] as? String
    }

    static func displayName(_ url: URL) -> String {
        var name = FileManager.default.displayName(atPath: url.path)
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        return name
    }

    /// The signing team from the bundle's code signature; nil when unsigned or ad-hoc.
    static func teamID(for url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: Leftovers

    /// Lists each root's children and keeps the app's own. Folders inside other apps' containers are
    /// only measured with Full Disk Access, so reading them never raises a privacy prompt.
    static func findLeftovers(for app: UninstallApp, home: URL, own: String?, installed: Set<String>,
                              sizesProtected: Bool) -> Scan {
        var items: [Found] = []
        var unreadable: [LeftoverRoot] = []
        var seen = Set<String>()
        for root in AppUninstallRules.roots {
            if Task.isCancelled { break }
            guard let rootURL = root.url(home: home), isRealDirectory(rootURL) else { continue }
            guard let children = try? FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                                              options: []) else {
                unreadable.append(root)
                continue
            }
            let entries = children.map { child in
                LeftoverEntry(url: child, isSymbolicLink: (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? true)
            }
            for var leftover in AppUninstallRules.leftovers(for: app, root: root, entries: entries, home: home, own: own,
                                                             installedBundleIDs: installed) {
                guard seen.insert(leftover.url.standardizedFileURL.path).inserted else { continue }
                let protected = root.category == .containers || root.category == .groupContainers
                if !protected || sizesProtected {
                    let measured = directorySize(leftover.url)
                    leftover.size = measured.size
                    leftover.isPartial = measured.partial
                }
                items.append(Found(leftover: leftover, root: root))
            }
        }
        return Scan(items: items, unreadable: unreadable)
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]) else { return false }
        return values.isSymbolicLink != true && values.isDirectory == true
    }

    /// Allocated bytes of a file, or of every file below a folder; links count as themselves.
    static func directorySize(_ url: URL) -> (size: Int64, partial: Bool) {
        guard let values = try? url.resourceValues(forKeys: sizeKeys.union([.isDirectoryKey, .isSymbolicLinkKey])) else { return (0, true) }
        if values.isDirectory != true || values.isSymbolicLink == true { return (allocated(values), false) }
        var total: Int64 = 0
        var partial = false
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(sizeKeys), options: []) { _, _ in
            partial = true
            return true
        }
        var count = 0
        while let file = enumerator?.nextObject() as? URL {
            count += 1
            if count % 512 == 0, Task.isCancelled { return (total, true) }
            guard let values = try? file.resourceValues(forKeys: sizeKeys), values.isRegularFile == true else { continue }
            total += allocated(values)
        }
        return (total, partial)
    }

    private static func allocated(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    // MARK: Trash

    static func recheckApp(_ app: UninstallApp, home: URL, own: String?) -> Bool {
        guard let values = try? app.url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
              values.isDirectory == true, bundleID(at: app.url) == app.bundleID else { return false }
        return AppUninstallRules.mayMoveAppToTrash(app, resolved: app.url.resolvingSymlinksInPath(),
                                                   isSymbolicLink: values.isSymbolicLink == true, home: home, own: own)
    }

    static func recheck(_ leftover: Leftover, app: UninstallApp, root: LeftoverRoot, home: URL, own: String?,
                        installed: Set<String>) -> Bool {
        guard let values = try? leftover.url.resourceValues(forKeys: [.isSymbolicLinkKey]) else { return false }
        return AppUninstallRules.mayMoveToTrash(leftover, app: app, root: root, resolved: leftover.url.resolvingSymlinksInPath(),
                                                resolvedRoot: root.url(home: home)?.resolvingSymlinksInPath(),
                                                isSymbolicLink: values.isSymbolicLink == true, home: home, own: own,
                                                installedBundleIDs: installed)
    }

    /// User-domain leftovers with `trashItem`, recoverable from the Trash.
    static func trash(_ items: [Leftover], app: UninstallApp, roots: [URL: LeftoverRoot], home: URL, own: String?,
                      installed: Set<String>) -> [UninstallReport.Item] {
        items.map { item in
            guard let root = roots[item.url], !root.requiresAdmin,
                  recheck(item, app: app, root: root, home: home, own: own, installed: installed) else {
                return .init(url: item.url, outcome: .failed, size: item.size)
            }
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                return .init(url: item.url, outcome: .trashed, size: item.size)
            } catch {
                return .init(url: item.url, outcome: .failed, size: item.size)
            }
        }
    }
}
