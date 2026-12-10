import AppKit
import Observation

/// Storage cleanup: a read-only scan of allowlisted folders under the home folder, and a confirmed
/// move to the Trash (never a delete). Paths and file names are never logged.
@MainActor @Observable final class StorageScanner {
    static let shared = StorageScanner()

    private(set) var results: [CleanupCategory: CleanupCategoryResult] = [:]
    private(set) var isScanning = false
    /// Categories the running scan is reading right now (not those waiting on a privacy prompt).
    private(set) var activeCategories: Set<CleanupCategory> = []
    /// Files and folders the running scan has looked at, for a progress line that keeps moving.
    private(set) var scannedFiles = 0
    /// Capacity and free space of the startup volume; nil when the system did not report them.
    private(set) var disk: StorageSummary?
    /// The startup volume's name as Finder shows it ("Macintosh HD").
    private(set) var diskName: String?
    /// The category being moved to the Trash; one at a time.
    private(set) var trashingCategory: CleanupCategory?
    /// Outcome of the last move to the Trash, for a short status line.
    private(set) var lastOutcome: TrashOutcome?
    /// Reclaimable bytes from the last finished scan, kept across launches for the chip.
    private(set) var lastReclaimable: Int64?

    struct TrashOutcome: Equatable, Sendable {
        var category: CleanupCategory
        var moved: Int
        var failed: Int
        /// Listed size of the items that moved.
        var bytes: Int64 = 0
    }

    /// Disk work per category; a read blocked by a privacy prompt cannot be interrupted, so a stopped
    /// or replaced scan only drops its results.
    @ObservationIgnored private var workTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var queue: [CleanupCategory] = []
    @ObservationIgnored private var lastProgress: [CleanupCategory: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var scanRunning: Set<String> = []
    /// Gallery fixtures keep their disk figures instead of the real volume's.
    @ObservationIgnored private var diskPinned = false
    /// Results from a scan that was stopped or replaced are dropped.
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let home: URL
    private static let reclaimableKey = "NovaStorageReclaimable"
    /// Categories read at the same time; one waiting on a prompt frees its slot.
    private static let parallelScans = 3
    /// A privacy-protected read that reports nothing for this long is shown as waiting for access.
    private static let accessWait: Duration = .seconds(3)

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, defaults: UserDefaults = .standard) {
        self.home = home.standardizedFileURL
        self.defaults = defaults
        if let value = defaults.object(forKey: Self.reclaimableKey) as? NSNumber { lastReclaimable = value.int64Value }
    }

    func result(for category: CleanupCategory) -> CleanupCategoryResult {
        results[category] ?? CleanupCategoryResult(category: category, status: .notScanned)
    }

    var reclaimable: Int64 { results.values.reduce(0) { $0 + $1.reclaimableSize } }
    var hasScanned: Bool { results.values.contains { $0.status != .notScanned && $0.status != .scanning } }
    /// Categories the running scan has finished (or left waiting for access), for its progress bar.
    var scannedCount: Int { results.values.filter { $0.status != .notScanned && $0.status != .scanning }.count }

    /// The disk split by the listed categories; nil until the volume reports its size.
    var breakdown: StorageBreakdown? {
        disk.map { StorageBreakdown(summary: $0, sizes: StorageBreakdown.sizes(of: Array(results.values))) }
    }

    /// Reads the startup volume's capacity and the space available for important use.
    /// The important-usage figure can take a while (the system may first purge caches), so it is read off the main thread.
    func refreshDisk() {
        guard !diskPinned, diskTask == nil else { return }
        diskTask = Task { @MainActor [weak self] in
            let read = await Task.detached(priority: .userInitiated) { () -> (String?, Int64?, Int64?) in
                let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeLocalizedNameKey,
                                                                                     .volumeAvailableCapacityForImportantUsageKey])
                return (values?.volumeLocalizedName, values?.volumeTotalCapacity.map(Int64.init), values?.volumeAvailableCapacityForImportantUsage)
            }.value
            guard let self else { return }
            diskTask = nil
            guard !diskPinned else { return }
            diskName = read.0
            disk = StorageSummary(totalBytes: read.1, freeBytes: read.2)
        }
    }
    @ObservationIgnored private var diskTask: Task<Void, Never>?

    func dismissOutcome() { lastOutcome = nil }

    // MARK: Scanning

    func scan() {
        guard trashingCategory == nil else { return }
        stopWork()
        scanGeneration += 1
        lastOutcome = nil
        refreshDisk()
        for category in CleanupCategory.allCases {
            results[category] = CleanupCategoryResult(category: category, status: .scanning)
        }
        run(CleanupCategory.allCases)
    }

    /// Reads one category again, e.g. after access to a protected folder was granted.
    func retry(_ category: CleanupCategory) {
        guard !isScanning, trashingCategory == nil else { return }
        lastOutcome = nil
        results[category] = CleanupCategoryResult(category: category, status: .scanning)
        run([category])
    }

    func cancelScan() {
        guard isScanning else { return }
        stopWork()
        scanGeneration += 1
        isScanning = false
        // A stopped scan leaves unfinished categories unscanned rather than showing a guess.
        for (category, result) in results where result.status == .scanning || result.status == .waitingForAccess {
            results[category] = CleanupCategoryResult(category: category, status: .notScanned)
        }
    }

    private func stopWork() {
        workTasks.forEach { $0.cancel() }
        workTasks = []
        watchdog?.cancel()
        watchdog = nil
        queue = []
        activeCategories = []
        lastProgress = [:]
    }

    private func run(_ categories: [CleanupCategory]) {
        isScanning = true
        scannedFiles = 0
        scanRunning = Self.runningBundleIDs()
        queue = categories
        let generation = scanGeneration
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isScanning else { return }
                self.checkWaiting(generation: generation)
            }
        }
        startNext(generation: generation)
    }

    private func startNext(generation: Int) {
        while activeCategories.count < Self.parallelScans, !queue.isEmpty {
            start(queue.removeFirst(), generation: generation)
        }
        guard queue.isEmpty, activeCategories.isEmpty, isScanning else { return }
        finishScan()
    }

    private func start(_ category: CleanupCategory, generation: Int) {
        activeCategories.insert(category)
        lastProgress[category] = .now
        let rule = CleanupRule.rule(for: category)
        let home = self.home
        let running = scanRunning
        let progress: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor in self?.progress(category, count: count, generation: generation) }
        }
        workTasks.append(Task.detached(priority: .utility) { [weak self] in
            let result = StorageScanWorker.scan(rule, home: home, now: Date(), running: running, progress: progress)
            guard !Task.isCancelled else { return }
            await self?.complete(result, generation: generation)
        })
    }

    private func progress(_ category: CleanupCategory, count: Int, generation: Int) {
        guard generation == scanGeneration, isScanning else { return }
        scannedFiles += count
        lastProgress[category] = .now
        // A protected read that moves again was only slow, or the user just allowed it.
        if results[category]?.status == .waitingForAccess {
            results[category] = CleanupCategoryResult(category: category, status: .scanning)
            activeCategories.insert(category)
        }
    }

    /// A privacy-protected category that reports nothing is shown as waiting and stops holding up
    /// the rest of the scan; its result is still applied whenever the read returns.
    private func checkWaiting(generation: Int) {
        guard generation == scanGeneration else { return }
        for category in activeCategories where CleanupRule.rule(for: category).readsPrivacyProtectedFolder {
            guard let last = lastProgress[category], last.duration(to: .now) >= Self.accessWait else { continue }
            activeCategories.remove(category)
            results[category] = CleanupCategoryResult(category: category, status: .waitingForAccess)
        }
        startNext(generation: generation)
    }

    private func complete(_ result: CleanupCategoryResult, generation: Int) {
        guard generation == scanGeneration else { return }
        let category = result.category
        let status = results[category]?.status
        guard status == .scanning || status == .waitingForAccess else { return }
        results[category] = result
        lastProgress[category] = nil
        if activeCategories.remove(category) != nil || isScanning {
            startNext(generation: generation)
        } else {
            // A read that waited on a prompt returned after the scan finished.
            rememberReclaimable()
        }
    }

    private func finishScan() {
        isScanning = false
        watchdog?.cancel()
        watchdog = nil
        workTasks = []
        refreshDisk()
        rememberReclaimable()
    }

    private func rememberReclaimable() {
        lastReclaimable = reclaimable
        defaults.set(NSNumber(value: reclaimable), forKey: Self.reclaimableKey)
    }

    private func rescan(_ category: CleanupCategory) async {
        results[category] = CleanupCategoryResult(category: category, status: .scanning)
        let home = self.home
        let running = Self.runningBundleIDs()
        let result = await Task.detached(priority: .utility) {
            StorageScanWorker.scan(CleanupRule.rule(for: category), home: home, now: Date(), running: running)
        }.value
        // A full scan started meanwhile owns the results.
        guard !isScanning else { return }
        results[category] = result
        rememberReclaimable()
    }

    static func runningBundleIDs() -> Set<String> {
        var ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if let own = Bundle.main.bundleIdentifier { ids.insert(own) }
        return ids
    }

    // MARK: Cleanup

    func canMoveToTrash(_ category: CleanupCategory) -> Bool {
        let result = result(for: category)
        return CleanupRule.rule(for: category).isCleanable && result.status == .scanned && !result.items.isEmpty
            && trashingCategory == nil && !isScanning
    }

    /// Moves the selected listed items of a cleanable category to the Trash. Ids that are not in the
    /// category's list are ignored; each item is checked again (still inside its root, not a link,
    /// still matching the rule) right before it moves.
    func moveToTrash(_ category: CleanupCategory, items selection: Set<CleanupItem.ID>) {
        guard canMoveToTrash(category) else { return }
        let rule = CleanupRule.rule(for: category)
        let items = result(for: category).items(in: selection)
        guard !items.isEmpty else { return }
        let home = self.home
        let running = Self.runningBundleIDs()
        trashingCategory = category
        lastOutcome = nil
        Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                StorageScanWorker.moveToTrash(items, rule: rule, home: home, running: running)
            }.value
            guard let self else { return }
            self.lastOutcome = TrashOutcome(category: category, moved: outcome.moved, failed: outcome.failed, bytes: outcome.bytes)
            self.trashingCategory = nil
            self.refreshDisk()
            await self.rescan(category)
            self.refreshDisk()
        }
    }

#if DEBUG
    /// Development gallery only: fixed results, disk and outcome; nothing is read or persisted.
    func galleryFixture(results: [CleanupCategoryResult], disk: StorageSummary?, scanning: CleanupCategory? = nil,
                        outcome: TrashOutcome? = nil, lastReclaimable: Int64? = nil) {
        cancelScan()
        stopWork()
        self.results = Dictionary(uniqueKeysWithValues: results.map { ($0.category, $0) })
        self.lastReclaimable = lastReclaimable
        self.disk = disk
        diskName = disk == nil ? nil : "Macintosh HD"
        diskPinned = disk != nil
        isScanning = scanning != nil
        activeCategories = scanning.map { [$0] } ?? []
        scannedFiles = scanning == nil ? 0 : 18_432
        lastOutcome = outcome
    }
#endif
}

/// Disk work, off the main actor. Reads attributes without following symbolic links.
enum StorageScanWorker {
    private static let itemKeys: [URLResourceKey] = [
        .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .contentAccessDateKey, .contentModificationDateKey
    ]
    private static let sizeKeys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
    private static let largeFileLimit = 200

    /// Counts visited entries and hands them on in batches, a few times a second at most.
    struct Meter {
        let report: (@Sendable (Int) -> Void)?
        private var pending = 0
        private var lastReport = ContinuousClock.now

        init(_ report: (@Sendable (Int) -> Void)?) { self.report = report }

        mutating func tick() {
            guard let report else { return }
            pending += 1
            guard pending % 64 == 0, lastReport.duration(to: .now) >= .milliseconds(250) else { return }
            report(pending)
            pending = 0
            lastReport = .now
        }

        mutating func flush() {
            guard let report, pending > 0 else { return }
            report(pending)
            pending = 0
        }
    }

    static func scan(_ rule: CleanupRule, home: URL, now: Date, running: Set<String>,
                     progress: (@Sendable (Int) -> Void)? = nil) -> CleanupCategoryResult {
        var meter = Meter(progress)
        defer { meter.flush() }
        switch rule.scope {
        case .children: return scanChildren(rule, home: home, now: now, running: running, meter: &meter)
        case .recursiveFiles: return scanRecursive(rule, home: home, now: now, meter: &meter)
        }
    }

    /// The root exists as a real folder (not a link); nil when it is missing.
    private static func isRealDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]) else { return false }
        return values.isSymbolicLink != true && values.isDirectory == true
    }

    private static func scanChildren(_ rule: CleanupRule, home: URL, now: Date, running: Set<String>,
                                     meter: inout Meter) -> CleanupCategoryResult {
        var items: [CleanupItem] = []
        var found = false
        var denied = false
        let manager = FileManager.default
        for root in rule.rootURLs(home: home) {
            guard !Task.isCancelled else { break }
            guard isRealDirectory(root) else { continue }
            found = true
            guard let children = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: itemKeys, options: []) else {
                denied = true
                continue
            }
            for child in children {
                guard !Task.isCancelled else { break }
                meter.tick()
                guard let values = try? child.resourceValues(forKeys: Set(itemKeys)) else { continue }
                let isLink = values.isSymbolicLink == true
                let isDirectory = !isLink && values.isDirectory == true
                var candidate = CleanupCandidate(url: child, size: 0, isDirectory: isDirectory, isSymbolicLink: isLink,
                                                 contentAccessDate: values.contentAccessDate,
                                                 contentModificationDate: values.contentModificationDate)
                // A folder the rule rejects anyway (Downloads lists files only) is never walked.
                guard rule.acceptsBeforeSizing(candidate, home: home, now: now, runningBundleIDs: running) else { continue }
                var partial = false
                let size: Int64
                if isDirectory {
                    (size, partial) = directorySize(child, meter: &meter)
                } else {
                    size = allocatedSize(values)
                }
                candidate.size = size
                guard rule.accepts(candidate, home: home, now: now, runningBundleIDs: running) else { continue }
                items.append(CleanupItem(url: child, size: size, date: candidate.lastUsed, isPartial: partial))
            }
        }
        if !found { return CleanupCategoryResult(category: rule.category, status: .missing) }
        // Every root that exists was unreadable: no size at all rather than a guess.
        if denied && items.isEmpty { return CleanupCategoryResult(category: rule.category, status: .noAccess) }
        return CleanupCategoryResult(category: rule.category, status: .scanned, items: items, skippedUnreadable: denied)
    }

    private static func scanRecursive(_ rule: CleanupRule, home: URL, now: Date, meter: inout Meter) -> CleanupCategoryResult {
        var items: [CleanupItem] = []
        var unreadable = false
        let excluded = rule.excludedURLs(home: home).map(\.path)
        for root in rule.rootURLs(home: home) {
            guard isRealDirectory(root) else { continue }
            let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: itemKeys,
                                                            options: [.skipsPackageDescendants]) { _, _ in
                unreadable = true
                return true
            }
            while let url = enumerator?.nextObject() as? URL {
                if Task.isCancelled { break }
                meter.tick()
                if excluded.contains(url.standardizedFileURL.path) {
                    enumerator?.skipDescendants()
                    continue
                }
                guard let values = try? url.resourceValues(forKeys: Set(itemKeys)) else { continue }
                if values.isDirectory == true, rule.skipsDirectory(named: url.lastPathComponent) {
                    enumerator?.skipDescendants()
                    continue
                }
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let candidate = CleanupCandidate(url: url, size: allocatedSize(values), isDirectory: false, isSymbolicLink: false,
                                                 contentAccessDate: values.contentAccessDate,
                                                 contentModificationDate: values.contentModificationDate)
                guard rule.accepts(candidate, home: home, now: now) else { continue }
                items.append(CleanupItem(url: url, size: candidate.size, date: candidate.contentModificationDate))
            }
        }
        let largest = Array(items.sorted { $0.size > $1.size }.prefix(largeFileLimit))
        return CleanupCategoryResult(category: rule.category, status: .scanned, items: largest, skippedUnreadable: unreadable)
    }

    private static func allocatedSize(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    /// Allocated bytes of every file below `url`; links are counted as themselves, never followed.
    private static func directorySize(_ url: URL, meter: inout Meter) -> (Int64, partial: Bool) {
        var total: Int64 = 0
        var partial = false
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(sizeKeys), options: []) { _, _ in
            partial = true
            return true
        }
        var count = 0
        while let file = enumerator?.nextObject() as? URL {
            count += 1
            meter.tick()
            if count % 512 == 0, Task.isCancelled { return (total, true) }
            guard let values = try? file.resourceValues(forKeys: sizeKeys), values.isRegularFile == true else { continue }
            total += allocatedSize(values)
        }
        return (total, partial)
    }

    /// Moves items to the Trash with `trashItem`, recoverable from Finder. Nothing is ever removed.
    static func moveToTrash(_ items: [CleanupItem], rule: CleanupRule, home: URL,
                            running: Set<String>) -> (moved: Int, failed: Int, bytes: Int64) {
        guard rule.isCleanable else { return (0, items.count, 0) }
        let resolvedRoots = rule.rootURLs(home: home).map { $0.resolvingSymlinksInPath() }
        var moved = 0
        var failed = 0
        var bytes: Int64 = 0
        let now = Date()
        for item in items {
            let url = item.url
            guard let values = try? url.resourceValues(forKeys: Set(itemKeys)) else { failed += 1; continue }
            let isLink = values.isSymbolicLink == true
            let candidate = CleanupCandidate(url: url, size: values.isDirectory == true ? item.size : allocatedSize(values),
                                             isDirectory: !isLink && values.isDirectory == true, isSymbolicLink: isLink,
                                             contentAccessDate: values.contentAccessDate,
                                             contentModificationDate: values.contentModificationDate)
            guard rule.accepts(candidate, home: home, now: now, runningBundleIDs: running),
                  rule.mayMoveToTrash(url, resolved: url.resolvingSymlinksInPath(), roots: resolvedRoots,
                                      isSymbolicLink: isLink, home: home) else { failed += 1; continue }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                moved += 1
                bytes += max(0, item.size)
            } catch {
                failed += 1
            }
        }
        return (moved, failed, bytes)
    }
}

/// Opens Settings › Storage from any surface (menu bar panel, notch).
@MainActor enum StorageWindow {
    static func show() { SettingsRouter.shared.open(SettingsRouter.storage) }
}
