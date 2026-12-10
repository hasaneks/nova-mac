#if DEBUG
import AppKit
import SwiftUI

/// Debug gallery only: Settings › Storage with fixture results injected into the scanner (nothing is read
/// from or moved on disk), written as `settings-storagepage-*.png` (before scan, scanning, a category waiting
/// for access, results with a no-access category, free tier, after a move to the Trash) and
/// `settings-v2-storage-*.png` (whole window).
@MainActor enum StorageGallery {
    typealias Page = @MainActor (_ name: String, _ view: AnyView, _ height: CGFloat) async -> Void

    static func render(store: AppStore, page: Page, window: @MainActor (_ name: String) async -> Void) async {
        let scanner = StorageScanner.shared
        let now = Date()
        let results = fixture(now: now)
        let disk = StorageSummary(totalBytes: 994_662_584_320, freeBytes: 612_301_000_000)
        let downloads = results.first { $0.category == .oldDownloads }?.items ?? []
        let unticked: Set<CleanupItem.ID> = Set(downloads.suffix(2).map(\.id))

        func view(expanded: Set<CleanupCategory> = [], excluded: [CleanupCategory: Set<CleanupItem.ID>] = [:]) -> AnyView {
            AnyView(StorageSettingsView(scanner: scanner, appStore: store,
                                        initiallyExpanded: expanded, initiallyExcluded: excluded)
                .labelStyle(NovaSettingsLabelStyle(color: .gray))
                .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false)))
        }

        scanner.galleryFixture(results: [], disk: disk, lastReclaimable: 18_400_000_000)
        await page("empty", view(), 760)
        scanner.galleryFixture(results: results.filter { [.trash, .oldDownloads].contains($0.category) }
                                + [CleanupCategoryResult(category: .userCaches, status: .scanning)]
                                + CleanupCategory.allCases.filter { ![.trash, .oldDownloads, .userCaches].contains($0) }
                                    .map { CleanupCategoryResult(category: $0, status: .scanning) },
                               disk: disk, scanning: .userCaches)
        await page("scanning", view(), 760)
        scanner.galleryFixture(results: results.map { $0.category == .oldDownloads
                                   ? CleanupCategoryResult(category: .oldDownloads, status: .waitingForAccess) : $0 },
                               disk: disk)
        await page("waiting", view(), 1100)
        scanner.galleryFixture(results: results, disk: disk)
        await page("results", view(expanded: [.oldDownloads, .largeFiles], excluded: [.oldDownloads: unticked]), 1500)
        await page("free", view(expanded: [.oldDownloads]), 1100)
        scanner.galleryFixture(results: results, disk: disk,
                               outcome: .init(category: .userCaches, moved: 12, failed: 2, bytes: 3_400_000_000))
        await page("trashed", view(), 900)
        await window("storage")
        scanner.galleryFixture(results: [], disk: nil)
    }

    private static func item(_ path: String, _ gigabytes: Double, daysAgo: Double?, now: Date, partial: Bool = false) -> CleanupItem {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return CleanupItem(url: home.appendingPathComponent(path), size: Int64(gigabytes * 1_000_000_000),
                           date: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) }, isPartial: partial)
    }

    static func fixture(now: Date) -> [CleanupCategoryResult] {
        let downloads = [
            item("Downloads/Xcode_26.1.xip", 3.1, daysAgo: 64, now: now),
            item("Downloads/Final Cut Pro Trial.dmg", 2.4, daysAgo: 120, now: now),
            item("Downloads/Wedding photos – full resolution archive 2025.zip", 1.6, daysAgo: 210, now: now),
            item("Downloads/ubuntu-24.04-desktop-arm64.iso", 1.2, daysAgo: 95, now: now),
            item("Downloads/Screen Recording 2026-06-02.mov", 0.42, daysAgo: 140, now: now),
            item("Downloads/Figma-125.4.dmg", 0.19, daysAgo: 48, now: now)
        ]
        let caches = [
            item("Library/Caches/com.spotify.client", 1.9, daysAgo: 2, now: now),
            item("Library/Caches/Google", 0.84, daysAgo: 1, now: now),
            item("Library/Caches/com.tinyspeck.slackmacgap", 0.51, daysAgo: 3, now: now),
            item("Library/Caches/com.microsoft.VSCode.ShipIt", 0.33, daysAgo: 20, now: now),
            item("Library/Caches/org.videolan.vlc", 0.12, daysAgo: 40, now: now)
        ]
        let derived = [
            item("Library/Developer/Xcode/DerivedData/Nova-bqzkxgdvdtyvmucwhqpsfdz", 9.8, daysAgo: 0.2, now: now, partial: true),
            item("Library/Developer/Xcode/DerivedData/Weather-fhkqjzuwpwbcmfdtzrkx", 4.6, daysAgo: 12, now: now),
            item("Library/Developer/Xcode/DerivedData/ModuleCache.noindex", 2.1, daysAgo: 1, now: now)
        ]
        let largeNames = ["Documents/VMs/Windows 11.utm", "Movies/Drone 4K – Kapadokya.mov", "Desktop/Sunum kaydı.mp4",
                          "Movies/Final Cut Library.fcpbundle.zip", "Documents/Backups/Photos 2024.sparsebundle.zip",
                          "Movies/Konser 2026.mov", "Music/Logic Projects.zip", "Documents/VMs/Ubuntu.utm",
                          "Desktop/Raw footage A.braw", "Desktop/Raw footage B.braw", "Pictures/Panorama export.tiff",
                          "Movies/Screen Recording 2026-09-14.mov", "Documents/dataset-2026.parquet", "Downloads/Xcode_26.1.xip"]
        let large = largeNames.enumerated().map { index, name in
            item(name, Double(largeNames.count - index) * 0.9 + 1.1, daysAgo: Double(index * 9 + 3), now: now)
        }
        return [
            CleanupCategoryResult(category: .trash, status: .scanned, items: [
                item(".Trash/Old project.zip", 2.2, daysAgo: 6, now: now), item(".Trash/IMG_2041.HEIC", 0.9, daysAgo: 3, now: now)]),
            CleanupCategoryResult(category: .oldDownloads, status: .scanned, items: downloads),
            CleanupCategoryResult(category: .userCaches, status: .scanned, items: caches),
            CleanupCategoryResult(category: .xcodeDerivedData, status: .scanned, items: derived),
            CleanupCategoryResult(category: .xcodeArchives, status: .missing),
            CleanupCategoryResult(category: .developerCaches, status: .scanned, items: [
                item("Library/Caches/Homebrew/downloads", 1.4, daysAgo: 5, now: now),
                item(".npm/_cacache/content-v2", 0.86, daysAgo: 2, now: now)], skippedUnreadable: true),
            CleanupCategoryResult(category: .largeFiles, status: .scanned, items: large),
            CleanupCategoryResult(category: .iosBackups, status: .noAccess)
        ]
    }
}
#endif
