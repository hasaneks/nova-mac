import AppKit
import Observation
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// One file kept on the notch shelf. Stored as plain bookmark data (Nova is not sandboxed),
/// so a moved or renamed file is still found.
struct ShelfItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let bookmark: Data
    let addedAt: Date
    var name: String { FileManager.default.displayName(atPath: url.path) }
}

/// The notch file shelf: newest first, at most `ShelfList.maximum`, persisted in
/// Application Support/NovaMac/shelf.json. Thumbnails come from QuickLook on demand and live in memory.
@MainActor @Observable final class ShelfStore {
    static var shared = ShelfStore(url: ShelfStore.defaultURL)

    private(set) var items: [ShelfItem] = []
    private(set) var thumbnails: [UUID: NSImage] = [:]
    /// Tiles picked for the Convert menu; empty means the menu acts on every item.
    var selection: Set<UUID> = []
    /// A tile is being dragged out; the notch stays open until the button is released.
    @ObservationIgnored var draggingOut = false

    @ObservationIgnored private let url: URL
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var pendingThumbnails: Set<UUID> = []

    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("NovaMac/shelf.json")
    }

    static let maximumFileBytes = 256 * 1024

    init(url: URL) { self.url = url }

    private struct Stored: Codable {
        var id: UUID
        var bookmark: Data
        var addedAt: Date
    }

    /// Reads the file once; files that no longer resolve are dropped.
    func load() {
        guard !loaded else { return }
        loaded = true
        // 30 bookmarks fit in a few dozen KB; a larger file is not Nova's and is never parsed.
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= Self.maximumFileBytes,
              let data = try? Data(contentsOf: url), data.count <= Self.maximumFileBytes,
              let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return }
        items = stored.prefix(ShelfList.maximum).compactMap { entry in
            var stale = false
            guard let resolved = try? URL(resolvingBookmarkData: entry.bookmark, options: [.withoutUI, .withoutMounting],
                                          relativeTo: nil, bookmarkDataIsStale: &stale),
                  FileManager.default.fileExists(atPath: resolved.path) else { return nil }
            let bookmark = stale ? (try? resolved.bookmarkData()) ?? entry.bookmark : entry.bookmark
            return ShelfItem(id: entry.id, url: resolved, bookmark: bookmark, addedAt: entry.addedAt)
        }
    }

    /// Returns the items that were added (or moved to the front), newest first. A file already on the shelf
    /// keeps its id, so a transform running on it stays attached and cannot be started twice.
    @discardableResult func add(_ urls: [URL]) -> [ShelfItem] {
        load()
        let now = Date()
        let existing = Dictionary(items.map { ($0.url.path, $0.id) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let new = urls.filter(\.isFileURL).compactMap { url -> ShelfItem? in
            let standardized = url.standardizedFileURL
            guard seen.insert(standardized.path).inserted, let bookmark = try? standardized.bookmarkData() else { return nil }
            return ShelfItem(id: existing[standardized.path] ?? UUID(), url: standardized, bookmark: bookmark, addedAt: now)
        }
        guard !new.isEmpty else { return [] }
        // A re-dropped file may have changed; its thumbnail is drawn again.
        for item in new where existing[item.url.path] != nil { thumbnails[item.id] = nil }
        let kept = ShelfList.adding(new, to: items, key: { $0.url.path })
        let keptIDs = Set(kept.map(\.id))
        thumbnails = thumbnails.filter { keptIDs.contains($0.key) }
        selection = selection.filter { keptIDs.contains($0) }
        items = kept
        save()
        return new.filter { keptIDs.contains($0.id) }
    }

    /// The Convert menu's targets: the selection, or every item when nothing is selected.
    var transformTargets: [ShelfItem] {
        let picked = items.filter { selection.contains($0.id) }
        return picked.isEmpty ? items : picked
    }

    func toggleSelection(_ item: ShelfItem) {
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func remove(_ item: ShelfItem) {
        ShelfTransformer.shared.cancel(item)
        items.removeAll { $0.id == item.id }
        thumbnails[item.id] = nil
        selection.remove(item.id)
        if items.isEmpty { actionsOpen = false }
        save()
    }

    func clear() {
        for item in items { ShelfTransformer.shared.cancel(item) }
        items.removeAll()
        thumbnails.removeAll()
        selection.removeAll()
        actionsOpen = false
        save()
    }

    private func save() {
        let stored = items.map { Stored(id: $0.id, bookmark: $0.bookmark, addedAt: $0.addedAt) }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Bookmarks name the user's files: the replacement is created owner-only, then renamed over atomically.
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".shelf-\(UUID().uuidString).json")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if rename(temporary.path, url.path) != 0 { try? manager.removeItem(at: temporary) }
    }

    // MARK: Thumbnails

    /// Generates missing thumbnails for visible items only; the file icon stands in meanwhile.
    func requestThumbnails(side: CGFloat, scale: CGFloat) {
        for item in items where thumbnails[item.id] == nil && !pendingThumbnails.contains(item.id) {
            pendingThumbnails.insert(item.id)
            let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: side, height: side),
                                                       scale: scale, representationTypes: .thumbnail)
            let id = item.id
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                let image = representation?.cgImage
                Task { @MainActor in
                    let store = ShelfStore.shared
                    store.pendingThumbnails.remove(id)
                    guard let image, store.items.contains(where: { $0.id == id }) else { return }
                    store.thumbnails[id] = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale,
                                                                              height: CGFloat(image.height) / scale))
                }
            }
        }
    }

    /// Synchronous variant for gallery renders.
    func generateThumbnailsNow(side: CGFloat, scale: CGFloat) async {
        for item in items where thumbnails[item.id] == nil {
            let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: side, height: side),
                                                       scale: scale, representationTypes: .thumbnail)
            if let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                thumbnails[item.id] = representation.nsImage
            }
        }
    }

    static func icon(for item: ShelfItem) -> NSImage { NSWorkspace.shared.icon(forFile: item.url.path) }

    // MARK: Actions

    func open(_ item: ShelfItem) { NSWorkspace.shared.open(item.url) }
    func reveal(_ item: ShelfItem) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    /// Sends files straight to AirDrop. `from` is the tapped notch control on screen; the system's AirDrop
    /// window grows out of it. Nil starts it from the notch on the screen under the pointer.
    static func airDrop(_ urls: [URL], from frame: NSRect? = nil) {
        ShelfAirDrop.shared.send(urls, from: frame, image: urls.count == 1 ? shared.items.first { $0.url == urls[0] }
            .flatMap { shared.thumbnails[$0.id] } : nil)
    }

    // MARK: Convert surface

    /// The in-panel Convert grid is showing in place of the tiles.
    var actionsOpen = false
    /// Where the Convert surface is: tiles, a tile's choices, quality, or a run.
    var convertStep: ShelfConvertStep = .pick

    /// Opens the Convert surface on its tiles; `ids` replaces the selection when given.
    func openActions(selecting ids: Set<UUID>? = nil) {
        if let ids { selection = ids.filter { id in items.contains { $0.id == id } } }
        convertStep = .pick
        actionsOpen = !items.isEmpty
    }
}

/// AirDrop through the system's sharing service. There is no public API for listing nearby AirDrop devices,
/// so the system's own AirDrop window does the browsing; Nova only anchors its entrance to the notch.
@MainActor final class ShelfAirDrop: NSObject, NSSharingServiceDelegate {
    static let shared = ShelfAirDrop()
    private var sourceFrame: NSRect = .zero
    private var image: NSImage?

    func send(_ urls: [URL], from frame: NSRect?, image: NSImage?) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return }
        sourceFrame = frame ?? Self.notchFrame()
        self.image = image
        service.delegate = self
        NSApp.activate()
        service.perform(withItems: urls)
    }

    /// Just under the camera housing of the screen the pointer is on.
    private static func notchFrame() -> NSRect {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return .zero }
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        return NSRect(x: screen.frame.midX - 40, y: top - 80, width: 80, height: 80)
    }

    func sharingService(_ sharingService: NSSharingService, sourceFrameOnScreenForShareItem item: Any) -> NSRect {
        sourceFrame
    }

    func sharingService(_ sharingService: NSSharingService, transitionImageForShareItem item: Any,
                        contentRect: UnsafeMutablePointer<NSRect>) -> NSImage? {
        image
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { image = nil }
    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) { image = nil }
}

/// Remembers a SwiftUI control's backing view so an AppKit service can start its animation from that control.
@MainActor final class ScreenAnchor {
    weak var view: NSView?
    var screenFrame: NSRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

struct ScreenAnchorView: NSViewRepresentable {
    let anchor: ScreenAnchor
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}
