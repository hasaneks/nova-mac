import Foundation
import Testing
@testable import NovaCore

private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func candidate(_ path: String, size: Int64 = 1, directory: Bool = false, symlink: Bool = false,
                       accessed: Date? = nil, modified: Date? = nil) -> CleanupCandidate {
    CleanupCandidate(url: URL(fileURLWithPath: path), size: size, isDirectory: directory, isSymbolicLink: symlink,
                     contentAccessDate: accessed, contentModificationDate: modified)
}

@Test func storageInsideRequiresStrictDescendant() {
    let root = home.appendingPathComponent("Library/Caches", isDirectory: true)
    #expect(CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/com.example.app"), root: root))
    #expect(CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/a/b"), root: root))
    // The root itself, its parent and look-alike siblings are outside.
    #expect(!CleanupRule.isInside(root, root: root))
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/"), root: root))
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library"), root: root))
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/CachesOld/x"), root: root))
    #expect(CleanupRule.isInside(root, root: root, allowRoot: true))
}

@Test func storageInsideRejectsDotDotEscapes() {
    let root = home.appendingPathComponent("Library/Caches", isDirectory: true)
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/../Preferences"), root: root))
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/x/../../../../System"), root: root))
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/.."), root: root))
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/x/.."), root: root))
    // "/.." is "/" on disk, so this is the same folder and stays inside.
    #expect(CleanupRule.isInside(URL(fileURLWithPath: "/../../Users/tester/Library/Caches/x"), root: root))
    // A ".." that stays inside is fine once standardized.
    #expect(CleanupRule.isInside(URL(fileURLWithPath: "/Users/tester/Library/Caches/a/../b"), root: root))
    // "/" is never a root, and non-file URLs never qualify.
    #expect(!CleanupRule.isInside(URL(fileURLWithPath: "/etc"), root: URL(fileURLWithPath: "/")))
    #expect(!CleanupRule.isInside(URL(string: "https://example.com/Users/tester/Library/Caches/x")!, root: root))
}

@Test func storageRootsStayUnderHome() {
    for category in CleanupCategory.allCases {
        let rule = CleanupRule.rule(for: category)
        let roots = rule.rootURLs(home: home)
        #expect(!roots.isEmpty)
        for root in roots {
            #expect(CleanupRule.isInside(root, root: home, allowRoot: true))
            // Only reveal-only scans may start at home itself.
            if root.standardizedFileURL.path == home.path { #expect(!rule.isCleanable) }
        }
    }
    let unsafe = CleanupRule(category: .userCaches, roots: [["..", "Shared"], ["Library", "."], [], ["a/b"]], action: .moveToTrash)
    #expect(unsafe.rootURLs(home: home).isEmpty)
}

@Test func storageSymlinksAreNeverListedOrTrashed() {
    let rule = CleanupRule.rule(for: .userCaches)
    let link = candidate("/Users/tester/Library/Caches/com.example.link", directory: true, symlink: true)
    #expect(!rule.accepts(link, home: home, now: now))
    let url = URL(fileURLWithPath: "/Users/tester/Library/Caches/com.example.app")
    #expect(rule.mayMoveToTrash(url, resolved: url, isSymbolicLink: false, home: home))
    #expect(!rule.mayMoveToTrash(url, resolved: url, isSymbolicLink: true, home: home))
    // A link somewhere on the way that resolves outside the root is refused.
    #expect(!rule.mayMoveToTrash(url, resolved: URL(fileURLWithPath: "/System/Library/Caches/x"), isSymbolicLink: false, home: home))
    // The resolved path is checked against the resolved roots when they differ.
    let resolvedRoot = URL(fileURLWithPath: "/Volumes/Data/Users/tester/Library/Caches")
    #expect(rule.mayMoveToTrash(url, resolved: resolvedRoot.appendingPathComponent("com.example.app"),
                                roots: [resolvedRoot], isSymbolicLink: false, home: home))
    #expect(!rule.mayMoveToTrash(url, resolved: resolvedRoot, roots: [resolvedRoot], isSymbolicLink: false, home: home))
}

@Test func storageTrashGateRejectsEscapesAndRoots() {
    let rule = CleanupRule.rule(for: .xcodeDerivedData)
    let root = URL(fileURLWithPath: "/Users/tester/Library/Developer/Xcode/DerivedData")
    #expect(!rule.mayMoveToTrash(root, resolved: nil, isSymbolicLink: false, home: home))
    #expect(!rule.mayMoveToTrash(root.appendingPathComponent("../Archives"), resolved: nil, isSymbolicLink: false, home: home))
    #expect(!rule.mayMoveToTrash(URL(fileURLWithPath: "/Users/tester/Documents/x"), resolved: nil, isSymbolicLink: false, home: home))
    #expect(rule.mayMoveToTrash(root.appendingPathComponent("Nova-abc"), resolved: nil, isSymbolicLink: false, home: home))
}

@Test func storageDisplayOnlyCategoriesCannotBeCleaned() {
    let cleanable: Set<CleanupCategory> = [.oldDownloads, .userCaches, .xcodeDerivedData, .xcodeArchives, .developerCaches]
    for category in CleanupCategory.allCases {
        let rule = CleanupRule.rule(for: category)
        #expect(rule.isCleanable == cleanable.contains(category))
        if !rule.isCleanable {
            let inside = rule.rootURLs(home: home)[0].appendingPathComponent("item")
            #expect(!rule.mayMoveToTrash(inside, resolved: inside, isSymbolicLink: false, home: home))
        }
    }
    #expect(CleanupRule.rule(for: .trash).action == .displayOnly)
    #expect(CleanupRule.rule(for: .iosBackups).action == .displayOnly)
    #expect(CleanupRule.rule(for: .largeFiles).action == .revealOnly)
    let result = CleanupCategoryResult(category: .trash, status: .scanned,
                                       items: [CleanupItem(url: home.appendingPathComponent(".Trash/a"), size: 500, date: nil)])
    #expect(result.totalSize == 500)
    #expect(result.reclaimableSize == 0)
}

@Test func storageDownloadsNeedAgeAndSize() {
    let rule = CleanupRule.rule(for: .oldDownloads)
    let old = now.addingTimeInterval(-31 * CleanupRule.day)
    let recent = now.addingTimeInterval(-29 * CleanupRule.day)
    let big: Int64 = 60 * CleanupRule.megabyte
    #expect(rule.accepts(candidate("/Users/tester/Downloads/a.dmg", size: big, accessed: old, modified: old), home: home, now: now))
    // Exactly at the thresholds qualifies.
    let edge = now.addingTimeInterval(-30 * CleanupRule.day)
    #expect(rule.accepts(candidate("/Users/tester/Downloads/a.dmg", size: 50 * CleanupRule.megabyte, modified: edge), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/Downloads/a.dmg", size: big - 20 * CleanupRule.megabyte, accessed: old), home: home, now: now))
    // A recent open (or edit) keeps the file.
    #expect(!rule.accepts(candidate("/Users/tester/Downloads/a.dmg", size: big, accessed: recent, modified: old), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/Downloads/a.dmg", size: big, accessed: old, modified: recent), home: home, now: now))
    // Unknown dates never count as old; folders are skipped.
    #expect(!rule.accepts(candidate("/Users/tester/Downloads/a.dmg", size: big), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/Downloads/folder", size: big, directory: true, accessed: old), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/Documents/a.dmg", size: big, accessed: old), home: home, now: now))
}

@Test func storageCachesSkipRunningAppsAndSystemCaches() {
    let rule = CleanupRule.rule(for: .userCaches)
    let running: Set<String> = ["com.example.Running", "com.limoncreatif.nova"]
    func accepts(_ name: String) -> Bool {
        rule.accepts(candidate("/Users/tester/Library/Caches/" + name, size: 10, directory: true),
                     home: home, now: now, runningBundleIDs: running)
    }
    #expect(accepts("com.example.Idle"))
    #expect(!accepts("com.example.running"))
    #expect(!accepts("com.example.Running"))
    #expect(!accepts("com.limoncreatif.nova"))
    #expect(!accepts("com.apple.Safari"))
    // Owned by developer caches, never counted twice.
    #expect(!accepts("Homebrew"))
    #expect(!accepts("pip"))
    #expect(!accepts("org.swift.swiftpm"))
    #expect(!accepts(".DS_Store"))
    #expect(CleanupRule.rule(for: .developerCaches).accepts(
        candidate("/Users/tester/Library/Caches/Homebrew/downloads", directory: true), home: home, now: now))
}

@Test func storageLargeFilesSkipLibraryAndSmallFiles() {
    let rule = CleanupRule.rule(for: .largeFiles)
    let gb = CleanupRule.gigabyte
    #expect(rule.accepts(candidate("/Users/tester/Movies/a.mov", size: gb), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/Movies/a.mov", size: gb - 1), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/Library/Containers/x.img", size: 5 * gb), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/.Trash/x.img", size: 5 * gb), home: home, now: now))
    #expect(rule.accepts(candidate("/Users/tester/Library2/x.img", size: 5 * gb), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/tester/Movies/link.mov", size: 5 * gb, symlink: true), home: home, now: now))
    #expect(!rule.accepts(candidate("/Users/other/a.mov", size: 5 * gb), home: home, now: now))
}

@Test func storageReclaimableCountsOnlyCompleteCleanableScans() {
    let items = [CleanupItem(url: home.appendingPathComponent("Library/Caches/a"), size: 100, date: nil),
                 CleanupItem(url: home.appendingPathComponent("Library/Caches/b"), size: 300, date: nil, isPartial: true)]
    let result = CleanupCategoryResult(category: .userCaches, status: .scanned, items: items)
    #expect(result.items.first?.size == 300)
    #expect(result.totalSize == 400)
    #expect(result.isPartial)
    #expect(result.reclaimableSize == 400)
    #expect(CleanupCategoryResult(category: .userCaches, status: .noAccess, items: items).reclaimableSize == 0)
    #expect(CleanupCategoryResult(category: .xcodeDerivedData, status: .scanned, skippedUnreadable: true).isPartial)
    #expect(CleanupCategoryResult(category: .largeFiles, status: .scanned, items: items).reclaimableSize == 0)
}

@Test func storageSelectionNeverEscapesTheCategory() {
    let a = CleanupItem(url: home.appendingPathComponent("Library/Caches/a"), size: 100, date: nil)
    let b = CleanupItem(url: home.appendingPathComponent("Library/Caches/b"), size: 300, date: nil)
    let result = CleanupCategoryResult(category: .userCaches, status: .scanned, items: [a, b])
    let foreign = [URL(fileURLWithPath: "/Users/tester/Documents/thesis.pages"), URL(fileURLWithPath: "/System"),
                   home.appendingPathComponent("Library/Caches/c")]
    #expect(result.items(in: Set(foreign + [a.id])).map(\.id) == [a.id])
    #expect(result.size(of: Set(foreign + [a.id])) == 100)
    #expect(result.items(in: Set(foreign)).isEmpty)
    #expect(result.items(in: []).isEmpty)
    #expect(result.items(in: [a.id, b.id]).map(\.id) == [b.id, a.id])
}

@Test func storageBreakdownClampsToUsedSpace() throws {
    let summary = try #require(StorageSummary(totalBytes: 1_000, freeBytes: 600))
    let normal = StorageBreakdown(summary: summary, sizes: [.userCaches: 100, .trash: 50, .largeFiles: 0])
    #expect(normal.shares.map(\.category) == [.trash, .userCaches])
    #expect(normal.shares.map(\.bytes) == [50, 100])
    #expect(normal.other == 250)
    #expect(normal.free == 600)
    #expect(normal.used == 400)
    // Sizes larger than what is in use are cut to fit; negatives never count.
    let over = StorageBreakdown(summary: summary, sizes: [.trash: 300, .userCaches: 500, .iosBackups: -40])
    #expect(over.shares.map(\.bytes) == [300, 100])
    #expect(over.other == 0)
    #expect(over.shares.reduce(0) { $0 + $1.bytes } + over.other + over.free == over.capacity)
    #expect(over.fraction(2_000) == 1)
    #expect(over.fraction(-5) == 0)
    // Free space reported above capacity leaves nothing in use.
    let empty = StorageBreakdown(summary: try #require(StorageSummary(totalBytes: 1_000, freeBytes: 5_000)), sizes: [.trash: 10])
    #expect(empty.free == 1_000 && empty.other == 0 && empty.shares.isEmpty)
}

@Test func storageBreakdownCountsEachFileOnce() {
    let download = CleanupItem(url: home.appendingPathComponent("Downloads/big.dmg"), size: 2_000, date: nil)
    let cacheFolder = CleanupItem(url: home.appendingPathComponent("Library/Caches/com.example"), size: 500, date: nil)
    let inside = CleanupItem(url: home.appendingPathComponent("Library/Caches/com.example/blob"), size: 400, date: nil)
    let movie = CleanupItem(url: home.appendingPathComponent("Movies/film.mov"), size: 3_000, date: nil)
    let results = [
        CleanupCategoryResult(category: .largeFiles, status: .scanned, items: [download, movie, inside]),
        CleanupCategoryResult(category: .oldDownloads, status: .scanned, items: [download]),
        CleanupCategoryResult(category: .userCaches, status: .scanned, items: [cacheFolder]),
        CleanupCategoryResult(category: .trash, status: .noAccess),
        CleanupCategoryResult(category: .xcodeArchives, status: .missing)
    ]
    let sizes = StorageBreakdown.sizes(of: results)
    #expect(sizes[.oldDownloads] == 2_000)
    #expect(sizes[.largeFiles] == 3_000)
    #expect(sizes[.userCaches] == 500)
    // No guessed size for categories that were not read.
    #expect(sizes[.trash] == nil && sizes[.xcodeArchives] == nil)
}

@Test func storageRuleAgeDays() {
    #expect(CleanupRule.rule(for: .oldDownloads).minimumAgeDays == 30)
    #expect(CleanupRule.rule(for: .userCaches).minimumAgeDays == nil)
}

@Test func storageDownloadsRejectsFoldersBeforeTheyAreSized() {
    let rule = CleanupRule.rule(for: .oldDownloads)
    let old = now.addingTimeInterval(-40 * CleanupRule.day)
    // A folder in Downloads is never walked: the rule lists files only, whatever its size.
    #expect(!rule.acceptsBeforeSizing(candidate("/Users/tester/Downloads/Xcode.app", directory: true, modified: old),
                                      home: home, now: now))
    // An old file passes before sizing and is then held to the size floor.
    let file = candidate("/Users/tester/Downloads/movie.mov", size: 0, modified: old)
    #expect(rule.acceptsBeforeSizing(file, home: home, now: now))
    #expect(!rule.accepts(file, home: home, now: now))
    var big = file
    big.size = 60 * CleanupRule.megabyte
    #expect(rule.accepts(big, home: home, now: now))
    // A recent file is rejected without sizing.
    #expect(!rule.acceptsBeforeSizing(candidate("/Users/tester/Downloads/new.zip", modified: now), home: home, now: now))
}

@Test func storageCachesSkipRunningAppsBeforeSizing() {
    let rule = CleanupRule.rule(for: .userCaches)
    let cache = candidate("/Users/tester/Library/Caches/com.example.App", directory: true)
    #expect(rule.acceptsBeforeSizing(cache, home: home, now: now))
    #expect(!rule.acceptsBeforeSizing(cache, home: home, now: now, runningBundleIDs: ["com.example.app"]))
    #expect(!rule.acceptsBeforeSizing(candidate("/Users/tester/Library/Caches/com.apple.Safari", directory: true),
                                      home: home, now: now))
}

@Test func storagePrivacyProtectedCategories() {
    let protected = CleanupCategory.allCases.filter { CleanupRule.rule(for: $0).readsPrivacyProtectedFolder }
    #expect(Set(protected) == [.oldDownloads, .largeFiles])
}

@Test func storageLargeFilesSkipsHeavyFolders() {
    let large = CleanupRule.rule(for: .largeFiles)
    #expect(large.skipsDirectory(named: "node_modules"))
    #expect(large.skipsDirectory(named: ".git"))
    #expect(!large.skipsDirectory(named: "Movies"))
    // Only the recursive scan skips folders by name.
    #expect(!CleanupRule.rule(for: .userCaches).skipsDirectory(named: "node_modules"))
}

@Test func storageWaitingForAccessIsNeverCounted() {
    let waiting = CleanupCategoryResult(category: .oldDownloads, status: .waitingForAccess)
    #expect(waiting.reclaimableSize == 0)
    #expect(StorageBreakdown.sizes(of: [waiting])[.oldDownloads] == nil)
}
