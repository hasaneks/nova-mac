import Foundation

/// Storage cleanup: pure rules for what Nova may list and what it may move to the Trash.
/// Nothing here touches the disk; the Mac scanner feeds it attributes it read itself.

public enum CleanupCategory: String, CaseIterable, Identifiable, Sendable {
    case trash, oldDownloads, userCaches, xcodeDerivedData, xcodeArchives, developerCaches, largeFiles, iosBackups
    public var id: String { rawValue }
}

/// What the user may do with a category's items.
public enum CleanupAction: Equatable, Sendable {
    /// Listed and moved to the Trash after confirmation.
    case moveToTrash
    /// Listed with "Show in Finder" only.
    case revealOnly
    /// Shown as a size; the user handles it outside Nova (emptying the Trash, Finder's device backups).
    case displayOnly
}

/// One entry the scanner found directly below (or, for large files, anywhere inside) a root.
public struct CleanupCandidate: Equatable, Sendable {
    public var url: URL
    public var size: Int64
    public var isDirectory: Bool
    public var isSymbolicLink: Bool
    public var contentAccessDate: Date?
    public var contentModificationDate: Date?

    public init(url: URL, size: Int64, isDirectory: Bool, isSymbolicLink: Bool,
                contentAccessDate: Date? = nil, contentModificationDate: Date? = nil) {
        self.url = url
        self.size = size
        self.isDirectory = isDirectory
        self.isSymbolicLink = isSymbolicLink
        self.contentAccessDate = contentAccessDate
        self.contentModificationDate = contentModificationDate
    }

    /// The latest of access and modification; nil when neither is known.
    public var lastUsed: Date? {
        switch (contentAccessDate, contentModificationDate) {
        case let (access?, modified?): max(access, modified)
        case let (access?, nil): access
        case let (nil, modified?): modified
        case (nil, nil): nil
        }
    }
}

public struct CleanupRule: Equatable, Sendable {
    public enum Scope: Equatable, Sendable {
        /// Each direct child of a root is one item.
        case children
        /// Every regular file anywhere below the roots (packages not entered) is a candidate.
        case recursiveFiles
    }

    public let category: CleanupCategory
    /// Roots as path components relative to the home folder; never empty, never "." or "..".
    public let roots: [[String]]
    /// Paths relative to home that a recursive scan skips (and never lists).
    public let excludedSubpaths: [[String]]
    public let scope: Scope
    public let action: CleanupAction
    public let minimumAge: TimeInterval?
    public let minimumSize: Int64?
    /// Only regular files qualify (Downloads, large files); folders are skipped.
    public let filesOnly: Bool

    public var isCleanable: Bool { action == .moveToTrash }

    public static let day: TimeInterval = 86_400
    public static let megabyte: Int64 = 1_000_000
    public static let gigabyte: Int64 = 1_000_000_000

    /// Cache folders that `developerCaches` owns; `userCaches` skips them so nothing is counted twice.
    public static let developerCacheNames: Set<String> = ["homebrew", "pip", "org.swift.swiftpm"]
    /// Finder bookkeeping files that are never listed.
    public static let ignoredNames: Set<String> = [".ds_store", ".localized"]
    /// Folders of many small files a recursive scan never enters; nothing in them is a large file
    /// the user would clean by hand.
    public static let skippedDirectoryNames: Set<String> = ["node_modules", ".git"]
    /// Home folders macOS guards with a privacy prompt; reading them can wait on the user.
    public static let privacyProtectedNames: Set<String> = ["Desktop", "Documents", "Downloads"]

    /// The scan reads a privacy-protected folder (directly, or by walking the whole home folder).
    public var readsPrivacyProtectedFolder: Bool {
        roots.contains { $0.isEmpty ? scope == .recursiveFiles : CleanupRule.privacyProtectedNames.contains($0[0]) }
    }

    /// A recursive scan skips this folder and everything below it.
    public func skipsDirectory(named name: String) -> Bool {
        scope == .recursiveFiles && CleanupRule.skippedDirectoryNames.contains(name.lowercased())
    }

    public static func rule(for category: CleanupCategory) -> CleanupRule {
        switch category {
        case .trash:
            CleanupRule(category: category, roots: [[".Trash"]], action: .displayOnly)
        case .oldDownloads:
            CleanupRule(category: category, roots: [["Downloads"]], action: .moveToTrash,
                        minimumAge: 30 * day, minimumSize: 50 * megabyte, filesOnly: true)
        case .userCaches:
            CleanupRule(category: category, roots: [["Library", "Caches"]], action: .moveToTrash)
        case .xcodeDerivedData:
            CleanupRule(category: category, roots: [["Library", "Developer", "Xcode", "DerivedData"]], action: .moveToTrash)
        case .xcodeArchives:
            CleanupRule(category: category, roots: [["Library", "Developer", "Xcode", "Archives"]], action: .moveToTrash)
        case .developerCaches:
            CleanupRule(category: category, roots: [
                ["Library", "Caches", "Homebrew"], [".npm", "_cacache"],
                ["Library", "Caches", "pip"], ["Library", "Caches", "org.swift.swiftpm"]
            ], action: .moveToTrash)
        case .largeFiles:
            CleanupRule(category: category, roots: [[]], excludedSubpaths: [["Library"], [".Trash"]],
                        scope: .recursiveFiles, action: .revealOnly, minimumSize: gigabyte, filesOnly: true)
        case .iosBackups:
            CleanupRule(category: category, roots: [["Library", "Application Support", "MobileSync", "Backup"]],
                        action: .displayOnly)
        }
    }

    init(category: CleanupCategory, roots: [[String]], excludedSubpaths: [[String]] = [], scope: Scope = .children,
         action: CleanupAction, minimumAge: TimeInterval? = nil, minimumSize: Int64? = nil, filesOnly: Bool = false) {
        self.category = category
        self.roots = roots
        self.excludedSubpaths = excludedSubpaths
        self.scope = scope
        self.action = action
        self.minimumAge = minimumAge
        self.minimumSize = minimumSize
        self.filesOnly = filesOnly
    }

    /// Root URLs under `home`. A root with an unsafe component is dropped; the home folder itself is
    /// a root only for the reveal-only large-file scan.
    public func rootURLs(home: URL) -> [URL] {
        roots.compactMap { components in
            guard components.allSatisfy(CleanupRule.isSafeComponent) else { return nil }
            if components.isEmpty { return action == .moveToTrash ? nil : home.standardizedFileURL }
            return components.reduce(home.standardizedFileURL) { $0.appendingPathComponent($1, isDirectory: true) }
        }
    }

    public func excludedURLs(home: URL) -> [URL] {
        excludedSubpaths.filter { !$0.isEmpty && $0.allSatisfy(CleanupRule.isSafeComponent) }.map { components in
            components.reduce(home.standardizedFileURL) { $0.appendingPathComponent($1, isDirectory: true) }
        }
    }

    static func isSafeComponent(_ component: String) -> Bool {
        !component.isEmpty && component != "." && component != ".." && !component.contains("/") && !component.contains("\0")
    }

    /// Whether a scanned entry belongs in this category's list.
    /// `runningBundleIDs` are compared case-insensitively against cache folder names.
    public func accepts(_ candidate: CleanupCandidate, home: URL, now: Date,
                        runningBundleIDs: Set<String> = []) -> Bool {
        guard candidate.size >= 0, acceptsBeforeSizing(candidate, home: home, now: now, runningBundleIDs: runningBundleIDs)
        else { return false }
        if let minimumSize, candidate.size < minimumSize { return false }
        return true
    }

    /// Every check of `accepts` except size, so the scanner never measures a folder the rule rejects
    /// anyway (a folder in Downloads, a running app's cache). `candidate.size` is ignored.
    public func acceptsBeforeSizing(_ candidate: CleanupCandidate, home: URL, now: Date,
                                    runningBundleIDs: Set<String> = []) -> Bool {
        guard !candidate.isSymbolicLink,
              !CleanupRule.ignoredNames.contains(candidate.url.lastPathComponent.lowercased()) else { return false }
        if filesOnly && candidate.isDirectory { return false }
        guard CleanupRule.isInside(candidate.url, anyOf: rootURLs(home: home)) else { return false }
        if excludedURLs(home: home).contains(where: { CleanupRule.isInside(candidate.url, root: $0, allowRoot: true) }) {
            return false
        }
        if let minimumAge {
            // Unknown dates never count as old.
            guard let lastUsed = candidate.lastUsed, now.timeIntervalSince(lastUsed) >= minimumAge else { return false }
        }
        if category == .userCaches {
            let name = candidate.url.lastPathComponent.lowercased()
            if name.hasPrefix("com.apple.") || CleanupRule.developerCacheNames.contains(name) { return false }
            if runningBundleIDs.contains(where: { $0.lowercased() == name }) { return false }
        }
        return true
    }

    /// Final gate before an item goes to the Trash: cleanable category, not a symbolic link,
    /// strictly inside one of the roots (lexically and, when given, after resolving links).
    public func mayMoveToTrash(_ url: URL, resolved: URL?, roots resolvedRoots: [URL]? = nil,
                               isSymbolicLink: Bool, home: URL) -> Bool {
        guard isCleanable, !isSymbolicLink else { return false }
        let lexicalRoots = rootURLs(home: home)
        guard CleanupRule.isInside(url, anyOf: lexicalRoots) else { return false }
        if let resolved {
            guard CleanupRule.isInside(resolved, anyOf: resolvedRoots ?? lexicalRoots) else { return false }
        }
        return true
    }

    public static func isInside(_ candidate: URL, anyOf roots: [URL]) -> Bool {
        roots.contains { isInside(candidate, root: $0) }
    }

    /// `candidate` lies strictly below `root` after standardizing both (`..` and `.` removed).
    /// Both must be absolute file URLs; the root itself never qualifies unless `allowRoot`.
    public static func isInside(_ candidate: URL, root: URL, allowRoot: Bool = false) -> Bool {
        guard candidate.isFileURL, root.isFileURL else { return false }
        let path = candidate.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        guard path.hasPrefix("/"), rootPath.hasPrefix("/") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        let rootParts = rootPath.split(separator: "/", omittingEmptySubsequences: true)
        // Never treat "/" as a root; standardizing can leave ".." at the top of an absolute path.
        guard !rootParts.isEmpty, !parts.contains(".."), !rootParts.contains("..") else { return false }
        guard parts.count >= rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return false }
        return allowRoot || parts.count > rootParts.count
    }
}

/// A category's scan outcome, kept as data so the UI never shows a guessed size.
public enum CleanupScanStatus: Equatable, Sendable {
    case notScanned
    case scanning
    case scanned
    /// None of the roots exist (no Xcode, no backups).
    case missing
    /// A root exists but could not be listed (privacy protection or permissions).
    case noAccess
    /// Reading a privacy-protected folder has not returned yet, usually because macOS is asking.
    case waitingForAccess
}

public struct CleanupItem: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public var url: URL
    public var size: Int64
    public var date: Date?
    /// Some files inside could not be read, so `size` is a lower bound.
    public var isPartial: Bool

    public init(url: URL, size: Int64, date: Date?, isPartial: Bool = false) {
        self.url = url
        self.size = size
        self.date = date
        self.isPartial = isPartial
    }
    public var name: String { url.lastPathComponent }
}

public struct CleanupCategoryResult: Equatable, Sendable {
    public var category: CleanupCategory
    public var status: CleanupScanStatus
    public var items: [CleanupItem]
    /// Some folders below the roots could not be read, so the list and total are lower bounds.
    public var skippedUnreadable: Bool

    public init(category: CleanupCategory, status: CleanupScanStatus, items: [CleanupItem] = [], skippedUnreadable: Bool = false) {
        self.category = category
        self.status = status
        self.items = items.sorted { $0.size > $1.size }
        self.skippedUnreadable = skippedUnreadable
    }
    public var totalSize: Int64 { items.reduce(0) { $0 + max(0, $1.size) } }
    public var isPartial: Bool { skippedUnreadable || items.contains(where: \.isPartial) }

    /// Bytes counted toward "reclaimable": only cleanable categories that scanned fully.
    public var reclaimableSize: Int64 {
        CleanupRule.rule(for: category).isCleanable && status == .scanned ? totalSize : 0
    }

    /// The listed items whose ids are in `selection`, in list order. Ids outside this category's
    /// list are ignored, so a selection can never reach a file the scan did not list here.
    public func items(in selection: Set<CleanupItem.ID>) -> [CleanupItem] {
        items.filter { selection.contains($0.id) }
    }

    public func size(of selection: Set<CleanupItem.ID>) -> Int64 {
        items(in: selection).reduce(0) { $0 + max(0, $1.size) }
    }
}

extension CleanupRule {
    /// Whole days of the age threshold ("30+ days"); nil when the rule has none.
    public var minimumAgeDays: Int? { minimumAge.map { Int(($0 / CleanupRule.day).rounded()) } }
}

/// The disk split into scanned categories, everything else in use ("other") and free space.
/// Shares are clamped so together they never exceed what is in use and never go negative.
public struct StorageBreakdown: Equatable, Sendable {
    public struct Share: Equatable, Sendable {
        public var category: CleanupCategory
        public var bytes: Int64
    }

    public let capacity: Int64
    /// Non-empty categories in `CleanupCategory.allCases` order.
    public let shares: [Share]
    public let other: Int64
    public let free: Int64

    public init(summary: StorageSummary, sizes: [CleanupCategory: Int64]) {
        capacity = summary.totalBytes
        free = summary.freeBytes
        var remaining = summary.usedBytes
        var shares: [Share] = []
        for category in CleanupCategory.allCases {
            let bytes = min(max(0, sizes[category] ?? 0), remaining)
            guard bytes > 0 else { continue }
            shares.append(Share(category: category, bytes: bytes))
            remaining -= bytes
        }
        self.shares = shares
        other = remaining
    }

    public var used: Int64 { capacity - free }

    public func fraction(_ bytes: Int64) -> Double {
        capacity > 0 ? min(1, max(0, Double(bytes) / Double(capacity))) : 0
    }

    /// Bytes per fully listed category with each file counted once: a large file inside Downloads
    /// already counts as an old download, so the bar never shows it twice.
    public static func sizes(of results: [CleanupCategoryResult]) -> [CleanupCategory: Int64] {
        var seen: Set<String> = []
        var sizes: [CleanupCategory: Int64] = [:]
        // Large files last: the only category that overlaps the others.
        let scanned = results.filter { $0.status == .scanned }
        let ordered = scanned.filter { $0.category != .largeFiles } + scanned.filter { $0.category == .largeFiles }
        for result in ordered {
            var total: Int64 = 0
            for item in result.items {
                let path = item.url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                // A listed folder already covers the files inside it.
                if result.category == .largeFiles, seen.contains(where: { $0 != path && path.hasPrefix($0 + "/") }) { continue }
                total += max(0, item.size)
            }
            sizes[result.category] = total
        }
        return sizes
    }
}
