import AppKit
import ImageIO
import UniformTypeIdentifiers
import Observation
import Darwin

enum WallpaperStoreError: Error, Equatable { case invalidImage, unavailable }

/// The document stores only UUIDs. All source access is initiated by the user's file picker.
@MainActor @Observable final class WallpaperStore {
    private(set) var image: NSImage?
    private(set) var loadedID: UUID?
    private(set) var statusKey: String?
    var loading: Bool { choosing || reading }
    private var choosing = false
    private var reading = false
    @ObservationIgnored private let files: WallpaperFileWorker
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var requestedID: UUID?
    @ObservationIgnored private var completedAttempt = false
    @ObservationIgnored private var activePanel: NSOpenPanel?
    @ObservationIgnored private var activePanelID: UUID?
    @ObservationIgnored private var stopped = false

    init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        files = WallpaperFileWorker(directory: directory ?? base.appendingPathComponent("NovaMac/Wallpapers", isDirectory: true))
    }

    func chooseWallpaper() async throws -> UUID? {
        guard !stopped, !choosing else { return nil }
        try Task.checkCancellation()
        choosing = true; statusKey = nil
        defer { choosing = false }
        let panel = NSOpenPanel()
        panel.title = L("wallpaper.choose")
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false; panel.resolvesAliases = false
        let pickerID = UUID(); activePanel = panel; activePanelID = pickerID
        defer { if activePanelID == pickerID { activePanel = nil; activePanelID = nil } }
        let response = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let present: (NSApplication.ModalResponse) -> Void = { continuation.resume(returning: $0) }
                NSApp.activate(ignoringOtherApps: true)
                if let window = NSApp.keyWindow {
                    panel.beginSheetModal(for: window, completionHandler: present)
                } else {
                    panel.begin(completionHandler: present)
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, activePanelID == pickerID else { return }
                activePanel?.cancel(nil)
            }
        }
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        guard response == .OK, let url = panel.url else { return nil }
        do {
            let id = try await files.importFile(url)
            try Task.checkCancellation()
            guard !stopped else { throw CancellationError() }
            return id
        } catch {
            if !(error is CancellationError), !stopped {
                statusKey = error as? WallpaperStoreError == .invalidImage ? "wallpaper.invalid" : "wallpaper.failed"
            }
            throw error
        }
    }

    func configure(id: UUID?, enabled: Bool) {
        guard !stopped else { return }
        let nextID = enabled ? id : nil
        if nextID == requestedID, image != nil || reading || completedAttempt { return }
        revision = UUID(); task?.cancel(); task = nil
        requestedID = nextID; image = nil; loadedID = nil; reading = false; completedAttempt = false; statusKey = nil
        guard let nextID else { return }
        reading = true
        let token = revision, files = self.files
        task = Task { [weak self] in
            do {
                let decoded = try await files.load(nextID)
                guard !Task.isCancelled, let self, !stopped, revision == token else { return }
                image = NSImage(cgImage: decoded.image, size: .zero); loadedID = nextID
                reading = false; task = nil; completedAttempt = true
            } catch {
                guard !Task.isCancelled, let self, !stopped, revision == token else { return }
                reading = false; task = nil; completedAttempt = true; statusKey = "wallpaper.failed"
            }
        }
    }

    /// Explicit retry; ordinary document edits never restart a failed asset read.
    func refresh() {
        guard !stopped, !reading, let requestedID else { return }
        completedAttempt = false
        image = nil
        configure(id: requestedID, enabled: true)
    }

    func stop() {
        stopped = true; revision = UUID(); task?.cancel(); task = nil
        activePanel?.cancel(nil)
        image = nil; loadedID = nil; requestedID = nil; reading = false
    }
}

/// CGImage is immutable. Only its decoded pixels cross executors; NSImage stays on MainActor.
private struct DecodedWallpaper: @unchecked Sendable { var image: CGImage }

private actor WallpaperFileWorker {
    private let directory: URL
    private static let byteLimit = 20 * 1024 * 1024
    private static let sourcePixelLimit = 40_000_000.0
    private static let decodedPixelLimit = 8_294_400
    init(directory: URL) { self.directory = directory.standardizedFileURL }

    func importFile(_ url: URL) throws -> UUID {
        try Task.checkCancellation()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL else { throw WallpaperStoreError.invalidImage }
        let input = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard input >= 0 else { throw WallpaperStoreError.unavailable }
        defer { close(input) }
        let data = try readBounded(input, owned: false)
        let decoded = try decode(data)
        try Task.checkCancellation()
        let normalized = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(normalized, UTType.png.identifier as CFString, 1, nil) else { throw WallpaperStoreError.invalidImage }
        // No source EXIF, GPS, filename or auxiliary metadata is copied.
        CGImageDestinationAddImage(destination, decoded.image, nil)
        guard CGImageDestinationFinalize(destination), normalized.length > 0, normalized.length <= Self.byteLimit else { throw WallpaperStoreError.invalidImage }
        try Task.checkCancellation()
        let id = UUID()
        let folder = try openDirectory(create: true)
        defer { close(folder) }
        try writeAtomic(normalized as Data, id: id, directoryFD: folder)
        return id
    }

    func load(_ id: UUID) throws -> DecodedWallpaper {
        try Task.checkCancellation()
        let folder = try openDirectory(create: false)
        defer { close(folder) }
        let input = openat(folder, filename(id), O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard input >= 0 else { throw WallpaperStoreError.unavailable }
        defer { close(input) }
        let result = try decode(readBounded(input, owned: true))
        try Task.checkCancellation()
        return result
    }

    private func decode(_ data: Data) throws -> DecodedWallpaper {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1, let rawType = CGImageSourceGetType(source),
              let type = UTType(rawType as String), [UTType.png, .jpeg, .heic].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { throw WallpaperStoreError.invalidImage }
        let w = width.doubleValue, h = height.doubleValue
        guard w.isFinite, h.isFinite, w >= 1, h >= 1, w * h <= Self.sourcePixelLimit else { throw WallpaperStoreError.invalidImage }
        let scale = min(1, min(3840 / max(w, h), sqrt(Double(Self.decodedPixelLimit) / (w * h))))
        // ImageIO rounds the shorter edge up; leave one pixel of headroom below the area cap.
        let maxDimension = max(1, Int(floor(max(w, h) * scale)) - (scale < 1 ? 1 : 0))
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary), image.width <= 3840, image.height <= 3840,
              image.width * image.height <= Self.decodedPixelLimit else { throw WallpaperStoreError.invalidImage }
        // Explicit 8-bit sRGB bounds decoded storage to four bytes per pixel and removes source profiles.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                  bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw WallpaperStoreError.invalidImage }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let normalized = context.makeImage(), normalized.bytesPerRow * normalized.height <= Self.decodedPixelLimit * 4 else { throw WallpaperStoreError.invalidImage }
        return DecodedWallpaper(image: normalized)
    }

    private func readBounded(_ fd: Int32, owned: Bool) throws -> Data {
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= Self.byteLimit,
              !owned || (info.st_uid == getuid() && info.st_nlink == 1 && (info.st_mode & 0o077) == 0) else { throw WallpaperStoreError.invalidImage }
        var result = Data(count: Int(info.st_size))
        let count = try result.withUnsafeMutableBytes { buffer -> Int in
            var position = 0
            while position < buffer.count {
                let amount = read(fd, buffer.baseAddress!.advanced(by: position), buffer.count - position)
                if amount < 0, errno == EINTR { continue }
                guard amount > 0 else { throw WallpaperStoreError.unavailable }
                position += amount
            }
            return position
        }
        guard count == info.st_size else { throw WallpaperStoreError.invalidImage }
        var extra: UInt8 = 0
        guard read(fd, &extra, 1) == 0 else { throw WallpaperStoreError.invalidImage }
        return result
    }

    private func openDirectory(create: Bool) throws -> Int32 {
        guard directory.isFileURL, directory.path.hasPrefix("/") else { throw WallpaperStoreError.unavailable }
        var components = directory.path.split(separator: "/").map(String.init)
        guard !components.isEmpty, !components.contains(".."), !components.contains(".") else { throw WallpaperStoreError.unavailable }
        // macOS root-owned filesystem aliases are names for the same physical directory.
        // Do not resolve arbitrary caller-controlled symlinks or the owned final component.
        if let first = components.first, ["tmp", "var"].contains(first) {
            var alias = stat()
            let path = "/" + first
            guard lstat(path, &alias) == 0 else { throw WallpaperStoreError.unavailable }
            if (alias.st_mode & S_IFMT) == S_IFLNK {
                guard alias.st_uid == 0, let canonical = realpath(path, nil) else { throw WallpaperStoreError.unavailable }
                let physical = String(cString: canonical); free(canonical)
                guard physical == "/private/" + first else { throw WallpaperStoreError.unavailable }
                components.insert("private", at: 0)
            }
        }
        let expectedPath = "/" + components.joined(separator: "/")
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw WallpaperStoreError.unavailable }
        do {
            for component in components {
                var entry = stat()
                if fstatat(fd, component, &entry, AT_SYMLINK_NOFOLLOW) != 0 {
                    guard create, errno == ENOENT else { throw WallpaperStoreError.unavailable }
                    guard mkdirat(fd, component, 0o700) == 0 || errno == EEXIST,
                          fstatat(fd, component, &entry, AT_SYMLINK_NOFOLLOW) == 0 else { throw WallpaperStoreError.unavailable }
                }
                guard (entry.st_mode & S_IFMT) == S_IFDIR else { throw WallpaperStoreError.unavailable }
                let child = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { throw WallpaperStoreError.unavailable }
                var opened = stat()
                guard fstat(child, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFDIR,
                      opened.st_dev == entry.st_dev, opened.st_ino == entry.st_ino else {
                    close(child); throw WallpaperStoreError.unavailable
                }
                close(fd); fd = child
            }
            var info = stat(), named = stat()
            var actualPath = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let resolved = actualPath.withUnsafeMutableBufferPointer { fcntl(fd, F_GETPATH, $0.baseAddress!) }
            guard let canonical = realpath(directory.path, nil) else { throw WallpaperStoreError.unavailable }
            let canonicalPath = String(cString: canonical); free(canonical)
            guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid(),
                  lstat(directory.path, &named) == 0, (named.st_mode & S_IFMT) == S_IFDIR,
                  named.st_dev == info.st_dev, named.st_ino == info.st_ino,
                  resolved == 0, canonicalPath == expectedPath,
                  String(decoding: actualPath.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) == canonicalPath,
                  fchmod(fd, 0o700) == 0 else { throw WallpaperStoreError.unavailable }
            return fd
        } catch {
            close(fd); throw error
        }
    }

    private func writeAtomic(_ data: Data, id: UUID, directoryFD: Int32) throws {
        let temporary = UUID().uuidString.lowercased() + ".tmp"
        let fd = openat(directoryFD, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw WallpaperStoreError.unavailable }
        defer { close(fd); unlinkat(directoryFD, temporary, 0) }
        try data.withUnsafeBytes { bytes in
            var position = 0
            while position < bytes.count {
                let amount = write(fd, bytes.baseAddress!.advanced(by: position), bytes.count - position)
                if amount < 0, errno == EINTR { continue }
                guard amount > 0 else { throw WallpaperStoreError.unavailable }
                position += amount
            }
        }
        try Task.checkCancellation()
        guard fchmod(fd, 0o600) == 0, fsync(fd) == 0,
              renameatx_np(directoryFD, temporary, directoryFD, filename(id), UInt32(RENAME_EXCL)) == 0 else { throw WallpaperStoreError.unavailable }
        _ = fsync(directoryFD)
    }
    private func filename(_ id: UUID) -> String { id.uuidString.lowercased() + ".png" }
}
