import AppKit
import ImageIO
import Observation
import UniformTypeIdentifiers
import Vision

/// What the monitor read from the pasteboard, before it becomes an entry.
enum ClipboardCapture: Sendable {
    case text(String)
    case files([String])
    /// Raw PNG or TIFF data; downscaled off the main thread.
    case image(Data)
}

/// Clipboard history: newest first, persisted under Application Support/Nova/Clipboard (directory 0700,
/// files 0600). Images are downscaled PNGs in `Images/`; with "only pinned persist" unpinned entries and
/// their images stay in memory. Disk work runs on one serial utility queue; contents are never logged.
@MainActor @Observable final class ClipboardStore {
    static var shared = ClipboardStore(directory: ClipboardStore.defaultDirectory)

    private(set) var entries: [ClipboardEntry] = []
    private(set) var settings = ClipboardSettings()
    private(set) var thumbnails: [UUID: NSImage] = [:]
    /// The hot key could not be registered (another app owns it).
    var hotKeyUnavailable = false
    /// The screenshot folder could not be read (Files & Folders access denied).
    var screenshotsUnavailable = false
    /// Gallery stores keep fixtures in memory and never touch the disk or the pasteboard.
    @ObservationIgnored let persistent: Bool
    @ObservationIgnored let limits = ClipboardLimits.standard

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var loading = false
    /// PNG data for images that are not on disk (not persisted, or not written yet).
    @ObservationIgnored private var memoryImages: [UUID: Data] = [:]
    @ObservationIgnored private var pendingThumbnails: Set<UUID> = []
    @ObservationIgnored private var pendingOCR: Set<UUID> = []
    /// Images waiting for OCR; one runs at a time.
    @ObservationIgnored private var ocrQueue: [UUID] = []
    /// Removals and clears made while the history file is read; the merge keeps them.
    @ObservationIgnored private var removedWhileLoading: Set<UUID> = []
    @ObservationIgnored private var clearedWhileLoading = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let disk = DispatchQueue(label: "nova.clipboard.disk", qos: .utility)

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Nova/Clipboard", isDirectory: true)
    }

    init(directory: URL, persistent: Bool = true) {
        self.directory = directory
        self.persistent = persistent
        if persistent { settings = Self.readSettings(at: directory.appendingPathComponent("settings.json")) }
    }

    private var historyURL: URL { directory.appendingPathComponent("history.json") }
    private var settingsURL: URL { directory.appendingPathComponent("settings.json") }
    private var imagesDirectory: URL { directory.appendingPathComponent("Images", isDirectory: true) }

    // MARK: Loading

    /// A history file larger than this is not read.
    static let maxHistoryFileBytes = 32 * 1024 * 1024

    /// Reads the history once, off the main thread; entries whose image file is gone are dropped and every
    /// byte count is recomputed from the contents.
    func load() {
        guard persistent, !loaded, !loading else { return }
        loading = true
        removedWhileLoading = []
        clearedWhileLoading = false
        let url = historyURL, images = imagesDirectory, maxBytes = Self.maxHistoryFileBytes
        disk.async { [weak self] in
            var archive: ClipboardArchive?
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxBytes,
               let data = try? Data(contentsOf: url) {
                archive = try? JSONDecoder().decode(ClipboardArchive.self, from: data)
            }
            let kept: [ClipboardEntry] = (archive?.entries ?? []).compactMap { entry in
                var entry = entry
                var fileSize: Int?
                if entry.kind == .image {
                    guard let name = entry.safeImageName,
                          let values = try? images.appendingPathComponent(name)
                            .resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                          values.isRegularFile == true else { return nil }
                    fileSize = values.fileSize
                }
                entry.byteCount = entry.recomputedByteCount(imageFileSize: fileSize)
                return entry
            }
            Task { @MainActor [weak self] in self?.finishLoading(kept, store: url) }
        }
    }

    private func finishLoading(_ stored: [ClipboardEntry], store url: URL) {
        guard url == historyURL else { return }
        loading = false
        loaded = true
        // Copies captured while the file was read stay in front; removals and clears made meanwhile hold.
        let merged = ClipboardPolicy.mergingLoaded(current: entries, stored: stored, removedIDs: removedWhileLoading,
                                                   clearedUnpinned: clearedWhileLoading)
        removedWhileLoading = []
        clearedWhileLoading = false
        let known = entries + stored
        replaceEntries(merged, known: known)
        sweepOrphanImages()
        for entry in entries where entry.kind == .image && entry.ocrText == nil { enqueueOCR(entry.id) }
    }

    /// Deletes `<uuid>.png` files in Images/ that no entry refers to (left by earlier versions or crashes).
    /// Queued after the load and before any save, so files a later save writes are never swept.
    private func sweepOrphanImages() {
        let referenced = Set(entries.compactMap(\.safeImageName))
        let images = imagesDirectory
        disk.async {
            let manager = FileManager.default
            // A replaced (symlinked) folder is left alone.
            guard let folder = try? images.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  folder.isDirectory == true, folder.isSymbolicLink != true,
                  let names = try? manager.contentsOfDirectory(atPath: images.path) else { return }
            for name in ClipboardPolicy.orphanImageNames(names, referenced: referenced) {
                let file = images.appendingPathComponent(name)
                guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                try? manager.removeItem(at: file)
            }
        }
    }

    private static func readSettings(at url: URL) -> ClipboardSettings {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 256 * 1024,
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(ClipboardSettings.self, from: data) else { return ClipboardSettings() }
        return value
    }

    // MARK: Settings

    func updateSettings(_ change: (inout ClipboardSettings) -> Void) {
        var copy = settings
        change(&copy)
        copy.excludedBundleIDs = ClipboardSettings.normalized(copy.excludedBundleIDs)
        guard copy != settings else { return }
        let retentionChanged = copy.retention != settings.retention
        settings = copy
        if retentionChanged { pruneNow() }
        guard persistent, let data = try? JSONEncoder().encode(copy) else { return }
        let url = settingsURL, folder = directory
        disk.async { Self.write(data, to: url, in: folder) }
        scheduleSave()
    }

    // MARK: Capture

    /// Text and files are added at once; images are downscaled (and fingerprinted) off the main thread.
    func add(_ capture: ClipboardCapture, sourceBundleID: String?, sourceName: String?) {
        load()
        let now = Date()
        switch capture {
        case .text(let text):
            let kind = ClipboardPolicy.kind(forText: text)
            let value = kind == .link ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
            insert(ClipboardEntry(kind: kind, createdAt: now, text: value, sourceBundleID: sourceBundleID, sourceName: sourceName,
                                  byteCount: value.utf8.count, fingerprint: ClipboardPolicy.fingerprint(text: value)))
        case .files(let paths):
            insert(ClipboardEntry(kind: .files, createdAt: now, filePaths: paths, sourceBundleID: sourceBundleID, sourceName: sourceName,
                                  byteCount: paths.reduce(0) { $0 + $1.utf8.count },
                                  fingerprint: ClipboardPolicy.fingerprint(filePaths: paths)))
        case .image(let raw):
            let side = limits.maxImageSide
            // An image the screenshot UI copied straight to the pasteboard is a screenshot.
            let origin = ClipboardPolicy.origin(kind: .image, sourceBundleID: sourceBundleID)
            Task.detached(priority: .utility) { [weak self] in
                guard let processed = ClipboardImageProcessing.downscaledPNG(raw, maxSide: side) else { return }
                let fingerprint = ClipboardPolicy.fingerprint(kind: .image, payload: processed.png)
                await self?.insertImage(processed, fingerprint: fingerprint, at: now, sourceBundleID: sourceBundleID,
                                        sourceName: sourceName, origin: origin)
            }
        }
    }

    enum FileImageResult: Equatable {
        case added(ClipboardEntry)
        /// Already in the history (the existing entry moved to the front), or not a readable image.
        case skipped
        /// Files & Folders access to the file's folder is denied.
        case denied
    }

    /// Reads an image file (a new screenshot) off the main thread and adds it like a copied image,
    /// remembering its path. The same file is never added twice.
    func addImage(fileURL: URL, origin: ClipboardOrigin?, sourceBundleID: String?, sourceName: String?) async -> FileImageResult {
        load()
        let url = fileURL.standardizedFileURL
        guard !ClipboardPolicy.containsFile(url.path, in: entries) else { return .skipped }
        let now = Date(), side = limits.maxImageSide, maxBytes = limits.maxImageInputBytes
        let read = await Task.detached(priority: .utility) { Self.readImageFile(url, maxBytes: maxBytes, maxSide: side) }.value
        switch read {
        case .denied: return .denied
        case .failed: return .skipped
        case .image(let processed):
            let fingerprint = ClipboardPolicy.fingerprint(kind: .image, payload: processed.png)
            guard let entry = insertImage(processed, fingerprint: fingerprint, at: now, sourceBundleID: sourceBundleID,
                                          sourceName: sourceName, origin: origin, sourcePath: url.path) else { return .skipped }
            return .added(entry)
        }
    }

    private enum FileRead: Sendable {
        case image(ClipboardImageProcessing.Result), denied, failed
    }

    /// A regular file within the input limit, decoded and downscaled; a permission error is told apart.
    nonisolated private static func readImageFile(_ url: URL, maxBytes: Int, maxSide: Int) -> FileRead {
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= maxBytes else { return .failed }
            let data = try Data(contentsOf: url)
            guard let processed = ClipboardImageProcessing.downscaledPNG(data, maxSide: maxSide) else { return .failed }
            return .image(processed)
        } catch {
            return isPermissionError(error) ? .denied : .failed
        }
    }

    nonisolated private static func isPermissionError(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError { return true }
        let posix = (error.userInfo[NSUnderlyingErrorKey] as? NSError) ?? error
        return posix.domain == NSPOSIXErrorDomain && (posix.code == Int(EPERM) || posix.code == Int(EACCES))
    }

    /// The new entry, or nil when the image joined an existing entry (or was pruned at once).
    @discardableResult
    private func insertImage(_ image: ClipboardImageProcessing.Result, fingerprint: String, at date: Date,
                             sourceBundleID: String?, sourceName: String?, origin: ClipboardOrigin? = nil,
                             sourcePath: String? = nil) -> ClipboardEntry? {
        let entry = ClipboardEntry(kind: .image, createdAt: date, imageWidth: image.width, imageHeight: image.height,
                                   sourceBundleID: sourceBundleID, sourceName: sourceName, origin: origin,
                                   sourcePath: sourcePath, byteCount: image.png.count, fingerprint: fingerprint)
        insert(entry)
        // Only an entry that survived pruning keeps its data (a repeat copy reuses the existing entry's).
        guard entries.contains(where: { $0.id == entry.id }) else { return nil }
        memoryImages[entry.id] = image.png
        enqueueOCR(entry.id, first: true)
        return entry
    }

    private func insert(_ entry: ClipboardEntry) {
        replaceEntries(ClipboardPolicy.inserting(entry, into: entries, now: Date(), retention: settings.retention, limits: limits))
    }

    // MARK: Editing

    func togglePin(_ entry: ClipboardEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].pinned.toggle()
        // Unpinning may make the history exceed its caps.
        replaceEntries(entries)
    }

    func remove(_ entry: ClipboardEntry) {
        if loading { removedWhileLoading.insert(entry.id) }
        replaceEntries(entries.filter { $0.id != entry.id })
    }

    /// Clear all keeps pinned items.
    func clearUnpinned() {
        if loading { clearedWhileLoading = true }
        replaceEntries(ClipboardPolicy.clearingUnpinned(entries))
    }

    /// Applies the retention now (the panel calls this when it shows the history).
    func pruneNow() {
        replaceEntries(entries)
    }

    /// Prunes, forgets removed entries' images and thumbnails, then saves. `known` is every entry whose
    /// image may exist (the current list, plus the stored history while it is merged in).
    private func replaceEntries(_ new: [ClipboardEntry], known: [ClipboardEntry]? = nil) {
        let result = ClipboardPolicy.pruning(new, now: Date(), retention: settings.retention, limits: limits)
        let keptIDs = Set(result.kept.map(\.id))
        let removed = (known ?? entries).filter { !keptIDs.contains($0.id) }
        entries = result.kept
        for entry in removed {
            memoryImages[entry.id] = nil
            thumbnails[entry.id] = nil
            fileInfos[entry.id] = nil
        }
        let files = removed.compactMap(\.safeImageName).map { imagesDirectory.appendingPathComponent($0) }
        if persistent, !files.isEmpty {
            disk.async { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        }
        scheduleSave()
    }

    // MARK: Saving

    private func scheduleSave() {
        guard persistent, loaded else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Writes what may persist: image files for persisted entries first, then the history file.
    /// Entries that must stay in memory lose their image file (its data moves to memory).
    func save() {
        guard persistent, loaded else { return }
        saveTask?.cancel(); saveTask = nil
        let persisted = Set(ClipboardPolicy.persistable(entries, pinnedOnly: settings.pinnedOnlyPersistent).map(\.id))
        var writes: [(URL, Data)] = []
        var deletions: [URL] = []
        for index in entries.indices where entries[index].kind == .image {
            let id = entries[index].id
            if persisted.contains(id), entries[index].safeImageName == nil, let data = memoryImages[id] {
                let name = id.uuidString + ".png"
                writes.append((imagesDirectory.appendingPathComponent(name), data))
                entries[index].imageName = name
                memoryImages[id] = nil
            } else if !persisted.contains(id), let name = entries[index].safeImageName {
                let url = imagesDirectory.appendingPathComponent(name)
                if memoryImages[id] == nil { memoryImages[id] = try? Data(contentsOf: url) }
                entries[index].imageName = nil
                deletions.append(url)
            }
        }
        let archive = ClipboardArchive(entries: entries.filter { persisted.contains($0.id) })
        guard let data = try? JSONEncoder().encode(archive) else { return }
        let folder = directory, images = imagesDirectory, history = historyURL
        let imageWrites = writes, imageDeletions = deletions
        disk.async {
            for (url, data) in imageWrites { Self.write(data, to: url, in: images, parent: folder) }
            imageDeletions.forEach { try? FileManager.default.removeItem(at: $0) }
            Self.write(data, to: history, in: folder)
        }
    }

    /// Owner-only directory and file; the replacement is written beside the target and renamed over it.
    nonisolated private static func write(_ data: Data, to url: URL, in folder: URL, parent: URL? = nil) {
        let manager = FileManager.default
        for directory in [parent, folder].compactMap({ $0 }) {
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if rename(temporary.path, url.path) != 0 { try? manager.removeItem(at: temporary) }
    }

    // MARK: Images

    func imageData(for entry: ClipboardEntry) -> Data? {
        if let data = memoryImages[entry.id] { return data }
        guard let name = entry.safeImageName else { return nil }
        return try? Data(contentsOf: imagesDirectory.appendingPathComponent(name))
    }

    /// Small row thumbnails, decoded off the main thread for visible image entries only.
    func requestThumbnail(for entry: ClipboardEntry, side: CGFloat, scale: CGFloat) {
        guard entry.kind == .image, thumbnails[entry.id] == nil, !pendingThumbnails.contains(entry.id),
              let data = imageData(for: entry) else { return }
        pendingThumbnails.insert(entry.id)
        let id = entry.id
        let pixels = Int(side * scale)
        Task.detached(priority: .utility) { [weak self] in
            let image = ClipboardImageProcessing.thumbnail(data, maxPixels: pixels)
            await self?.finishThumbnail(id, image: image, scale: scale)
        }
    }

    private func finishThumbnail(_ id: UUID, image: CGImage?, scale: CGFloat) {
        pendingThumbnails.remove(id)
        guard let image, entries.contains(where: { $0.id == id }) else { return }
        thumbnails[id] = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale,
                                                             height: CGFloat(image.height) / scale))
    }

    /// Vision OCR for images without OCR text, one at a time in the background; new copies go first,
    /// and images loaded without text (an earlier run quit first) are retried. The text only feeds search.
    private func enqueueOCR(_ id: UUID, first: Bool = false) {
        guard !pendingOCR.contains(id), !ocrQueue.contains(id) else { return }
        if first { ocrQueue.insert(id, at: 0) } else { ocrQueue.append(id) }
        runNextOCR()
    }

    private func runNextOCR() {
        guard pendingOCR.isEmpty else { return }
        while !ocrQueue.isEmpty {
            let id = ocrQueue.removeFirst()
            guard let entry = entries.first(where: { $0.id == id }), entry.kind == .image, entry.ocrText == nil else { continue }
            let memory = memoryImages[id]
            let file = entry.safeImageName.map { imagesDirectory.appendingPathComponent($0) }
            guard memory != nil || file != nil else { continue }
            pendingOCR.insert(id)
            Task.detached(priority: .background) { [weak self] in
                let png = memory ?? file.flatMap { try? Data(contentsOf: $0) }
                let text = png.flatMap(ClipboardImageProcessing.recognizedText)
                await self?.finishRecognition(id, text: text)
            }
            return
        }
    }

    private func finishRecognition(_ id: UUID, text: String?) {
        pendingOCR.remove(id)
        if let text, let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].ocrText = text
            scheduleSave()
        }
        runNextOCR()
    }

    // MARK: Copying back

    /// Puts the entry on the general pasteboard (no paste is synthesized) and moves it to the front.
    /// The monitor skips this change, so it is not captured again.
    @discardableResult func copy(_ entry: ClipboardEntry) -> Bool {
        guard persistent else { return false }
        let board = NSPasteboard.general
        switch entry.kind {
        case .text:
            guard let text = entry.text else { return false }
            board.clearContents()
            board.setString(text, forType: .string)
        case .link:
            guard let text = entry.text else { return false }
            board.clearContents()
            board.setString(text, forType: .string)
            board.setString(text, forType: .URL)
        case .image:
            guard let data = imageData(for: entry), let image = NSImage(data: data) else { return false }
            board.clearContents()
            board.writeObjects([image])
            board.setData(data, forType: .png)
            // A screenshot whose file still exists also carries it, so Finder and mail paste the original.
            if let url = sourceFileURL(for: entry) { board.setString(url.absoluteString, forType: .fileURL) }
        case .files:
            let urls = entry.filePaths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !urls.isEmpty else { return false }
            board.clearContents()
            board.writeObjects(urls as [NSURL])
        }
        ClipboardMonitor.shared.markOwnChange(board.changeCount)
        entries = ClipboardPolicy.promoting(entry.id, in: entries, now: Date())
        scheduleSave()
        return true
    }

    /// The screenshot file an entry was read from, while it is still a regular file at that path.
    func sourceFileURL(for entry: ClipboardEntry) -> URL? {
        guard let path = entry.sourcePath else { return nil }
        let url = URL(fileURLWithPath: path)
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return url
    }

    // MARK: Source apps

    @ObservationIgnored private var appIcons: [String: NSImage] = [:]

    func appIcon(bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let icon = appIcons[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        appIcons[bundleID] = icon
        return icon
    }

    // MARK: File rows

    struct FileInfo {
        let icon: NSImage?
        let label: String
    }

    @ObservationIgnored private var fileInfos: [UUID: FileInfo] = [:]

    /// The first file's icon and the joined display names of a files entry, computed once per entry
    /// (Launch Services lookups stay out of repeated row renders).
    func fileInfo(for entry: ClipboardEntry, fallback: String) -> FileInfo {
        if let info = fileInfos[entry.id] { return info }
        let names = entry.filePaths.prefix(4).map { FileManager.default.displayName(atPath: $0) }
        let label: String
        if entry.filePaths.count > 1 {
            label = names.prefix(3).joined(separator: ", ") + (entry.filePaths.count > 3 ? " +\(entry.filePaths.count - 3)" : "")
        } else {
            label = names.first ?? fallback
        }
        let info = FileInfo(icon: entry.filePaths.first.map { NSWorkspace.shared.icon(forFile: $0) }, label: label)
        // A small cache: rows of forgotten entries do not accumulate.
        if fileInfos.count >= 200 { fileInfos = fileInfos.filter { id, _ in entries.contains { $0.id == id } } }
        fileInfos[entry.id] = info
        return info
    }

    // MARK: Gallery

    /// Development gallery only: fixture entries and thumbnails in a store that never persists.
    func galleryFixture(_ entries: [ClipboardEntry], thumbnails: [UUID: NSImage]) {
        guard !persistent else { return }
        self.entries = entries
        self.thumbnails = thumbnails
    }
}

/// Image work that runs off the main thread.
enum ClipboardImageProcessing {
    struct Result: Sendable {
        let png: Data
        let width: Int
        let height: Int
    }

    /// Decodes PNG or TIFF data and re-encodes it as PNG with its long side at most `maxSide`.
    static func downscaledPNG(_ data: Data, maxSide: Int) -> Result? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Result(png: output as Data, width: image.width, height: image.height)
    }

    static func thumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, maxPixels)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Turkish and English, accurate; at most 10 000 characters are kept. An image without text gives an
    /// empty string (so it is not scanned again); nil means recognition failed.
    static func recognizedText(_ png: Data) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["tr-TR", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(data: png, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let text = lines.joined(separator: "\n")
        return String(text.prefix(10_000))
    }
}
