import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// What a shelf file is, for choosing the transforms it offers.
public enum TransformFileKind: String, Sendable, Equatable {
    case image, video, pdf, archive, folder, other

    /// `fileName` names archives: Office documents and app bundles are zips too, so the type alone cannot.
    public static func of(type: UTType?, isDirectory: Bool, fileName: String = "") -> TransformFileKind {
        if !isDirectory, TransformArchivePlan.isArchive(fileName) { return .archive }
        guard let type else { return isDirectory ? .folder : .other }
        // Packages (apps, bundles) are directories too, but zip as a whole like any other file.
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if isDirectory && !type.conforms(to: .package) { return .folder }
        return .other
    }
}

/// Still-image formats Nova writes. WebP is offered only where ImageIO can encode it.
public enum TransformImageFormat: String, Sendable, CaseIterable, Equatable {
    case jpeg, heic, png, webp

    public var type: UTType {
        switch self {
        case .jpeg: .jpeg
        case .heic: .heic
        case .png: .png
        case .webp: .webP
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .heic: "heic"
        case .png: "png"
        case .webp: "webp"
        }
    }

    public var isLossy: Bool { self != .png }

    /// Formats whose UTI the running system's ImageIO lists as writable (`CGImageDestinationCopyTypeIdentifiers`).
    public static func writable(identifiers: [String]) -> [TransformImageFormat] {
        let set = Set(identifiers)
        return allCases.filter { set.contains($0.type.identifier) }
    }

    /// Resizing keeps the source format when Nova can write it; otherwise PNG keeps transparency, JPEG the rest.
    public static func resizeOutput(sourceIdentifier: String?, hasAlpha: Bool, writable: [TransformImageFormat]) -> TransformImageFormat {
        if let sourceIdentifier, let same = writable.first(where: { $0.type.identifier == sourceIdentifier }) { return same }
        return hasAlpha ? .png : .jpeg
    }
}

/// Size presets: never upscale.
public enum TransformResize: String, Sendable, CaseIterable, Equatable {
    case half, max1920, max1280

    /// The longest side to ask ImageIO for, or nil when the image is already small enough.
    public func maxPixel(width: Int, height: Int) -> Int? {
        let longest = max(width, height)
        guard longest > 0 else { return nil }
        let target: Int
        switch self {
        case .half: target = max(1, longest / 2)
        case .max1920: target = 1920
        case .max1280: target = 1280
        }
        return target < longest ? target : nil
    }

    public func size(width: Int, height: Int) -> (width: Int, height: Int) {
        guard let target = maxPixel(width: width, height: height) else { return (width, height) }
        let scale = Double(target) / Double(max(width, height))
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }
}

/// Lossy encoder quality chosen in the shelf menu.
public enum TransformQuality: String, Sendable, CaseIterable, Equatable {
    case high, medium, low
    public var value: Double {
        switch self {
        case .high: 0.9
        case .medium: 0.75
        case .low: 0.5
        }
    }
}

public enum TransformVideoPreset: String, Sendable, CaseIterable, Equatable {
    case p1080, p720
}

/// Video containers Nova rewraps into without re-encoding.
public enum TransformVideoContainer: String, Sendable, CaseIterable, Equatable {
    case mp4, mov

    public var type: UTType {
        switch self {
        case .mp4: .mpeg4Movie
        case .mov: .quickTimeMovie
        }
    }

    public var fileExtension: String { rawValue }

    /// Whether a file of this type already is this container (M4V counts as MP4).
    public func matches(_ identifier: String) -> Bool {
        switch self {
        case .mp4: identifier == UTType.mpeg4Movie.identifier || identifier == UTType.appleProtectedMPEG4Video.identifier
            || identifier == "com.apple.m4v-video"
        case .mov: identifier == UTType.quickTimeMovie.identifier
        }
    }
}

/// One selected file as the action list sees it: its kind and, when known, its exact type.
public struct TransformSource: Sendable, Equatable {
    public var kind: TransformFileKind
    public var typeIdentifier: String?

    public init(kind: TransformFileKind, typeIdentifier: String? = nil) {
        self.kind = kind
        self.typeIdentifier = typeIdentifier
    }
}

/// One shelf action. Multi-file actions (merge, zip) take every selected file at once.
public enum TransformAction: Sendable, Equatable, Hashable {
    case convert(TransformImageFormat)
    case convertVideo(TransformVideoContainer)
    case resize(TransformResize)
    case removeBackground
    case compressVideo(TransformVideoPreset)
    case trimVideo(seconds: Int)
    case gif
    case mergePDF
    case compressPDF
    case extract
    case zip

    public var isCombining: Bool { self == .mergePDF || self == .zip }

    /// Actions that make sense for the given files, in menu order.
    public static func available(for kinds: [TransformFileKind], writableImages: [TransformImageFormat]) -> [TransformAction] {
        available(for: kinds.map { TransformSource(kind: $0) }, writableImages: writableImages)
    }

    /// Actions for the given files, in menu order. A format every matching file already has is left out,
    /// so a conversion that would change nothing is never offered.
    public static func available(for sources: [TransformSource], writableImages: [TransformImageFormat]) -> [TransformAction] {
        guard !sources.isEmpty else { return [] }
        let kinds = sources.map(\.kind)
        func useful(_ action: TransformAction) -> Bool { sources.contains { action.accepts($0) } }
        var actions: [TransformAction] = []
        if kinds.contains(.image) {
            actions += writableImages.map { TransformAction.convert($0) }.filter(useful)
            actions += TransformResize.allCases.map { .resize($0) }
            actions.append(.removeBackground)
        }
        if kinds.contains(.video) {
            actions += TransformVideoContainer.allCases.map { TransformAction.convertVideo($0) }.filter(useful)
            actions += TransformVideoPreset.allCases.map { .compressVideo($0) }
            actions += TransformVideoPlan.trimChoices.map { .trimVideo(seconds: $0) }
            actions.append(.gif)
        }
        if kinds.filter({ $0 == .pdf }).count >= 2 { actions.append(.mergePDF) }
        if kinds.contains(.pdf) { actions.append(.compressPDF) }
        if kinds.contains(.archive) { actions.append(.extract) }
        actions.append(.zip)
        return actions
    }

    /// Whether this action applies to one file of this kind (single-file actions run per file).
    public func accepts(_ kind: TransformFileKind) -> Bool {
        switch self {
        case .convert, .resize, .removeBackground: kind == .image
        case .convertVideo, .compressVideo, .trimVideo, .gif: kind == .video
        case .mergePDF, .compressPDF: kind == .pdf
        case .extract: kind == .archive
        case .zip: true
        }
    }

    /// Whether this action applies to this file and would change it: converting to the file's own format does not.
    public func accepts(_ source: TransformSource) -> Bool {
        guard accepts(source.kind) else { return false }
        guard let identifier = source.typeIdentifier else { return true }
        switch self {
        case .convert(let format):
            if identifier == format.type.identifier { return false }
            return UTType(identifier).map { !$0.conforms(to: format.type) } ?? true
        case .convertVideo(let container): return !container.matches(identifier)
        default: return true
        }
    }

    /// Lossy encodes ask for a quality before they start.
    public var asksQuality: Bool {
        if case .convert(let format) = self { return format.isLossy }
        return false
    }
}

/// What the person wants to do, one tile each in the Convert surface; the tile's actions are its choices.
public enum TransformIntent: String, Sendable, CaseIterable, Equatable {
    case format, shrink, background, compress, trim, gif, merge, extract, zip

    public static func of(_ action: TransformAction) -> TransformIntent {
        switch action {
        case .convert, .convertVideo: .format
        case .resize: .shrink
        case .removeBackground: .background
        case .compressVideo, .compressPDF: .compress
        case .trimVideo: .trim
        case .gif: .gif
        case .mergePDF: .merge
        case .extract: .extract
        case .zip: .zip
        }
    }

    /// Tiles in display order with their actions; intents without an action are left out.
    public static func groups(for actions: [TransformAction]) -> [(intent: TransformIntent, actions: [TransformAction])] {
        allCases.compactMap { intent in
            let picked = actions.filter { of($0) == intent }
            return picked.isEmpty ? nil : (intent, picked)
        }
    }
}

/// One file's place in a running Convert job.
public enum TransformItemState: Sendable, Equatable {
    case running(Double?), done, failed, cancelled
}

/// The Convert surface's progress line over every file of one run.
public struct TransformRunSummary: Sendable, Equatable {
    public let total: Int
    public let done: Int
    public let failed: Int
    public let cancelled: Int
    /// Overall progress, or nil while nothing reports a measurable value.
    public let fraction: Double?

    public init(_ states: [TransformItemState]) {
        total = states.count
        done = states.filter { $0 == .done }.count
        failed = states.filter { $0 == .failed }.count
        cancelled = states.filter { $0 == .cancelled }.count
        var measured = false
        var sum = 0.0
        for state in states {
            switch state {
            case .running(let value?): sum += min(max(value, 0), 1); measured = true
            case .running(nil): break
            default: sum += 1; measured = true
            }
        }
        fraction = measured && total > 0 ? sum / Double(total) : nil
    }

    public var finished: Int { done + failed + cancelled }
    public var isFinished: Bool { finished == total }
}

/// "−62 %" under a finished result: how much smaller the output is; nil when it is not smaller or sizes are unknown.
public enum TransformSizeChange {
    public static func savedPercent(from source: Int64, to output: Int64) -> Int? {
        guard source > 0, output > 0, output < source else { return nil }
        let percent = Int((Double(source - output) / Double(source) * 100).rounded())
        return percent >= 1 ? percent : nil
    }
}

/// Output files sit next to the source with a "-nova" suffix: "Photo-nova.jpg", then "Photo-nova 2.jpg".
public enum TransformOutputName {
    public static let suffix = "-nova"

    public static func candidate(base: String, fileExtension: String, index: Int) -> String {
        let name = index <= 1 ? base + suffix : base + suffix + " \(index)"
        return fileExtension.isEmpty ? name : name + "." + fileExtension
    }

    /// The first free name in `folder`; `exists` is asked for each candidate in order.
    public static func url(in folder: URL, base: String, fileExtension: String, exists: (URL) -> Bool) -> URL {
        var index = 1
        while true {
            let url = folder.appendingPathComponent(candidate(base: base, fileExtension: fileExtension, index: index))
            if !exists(url) || index >= 9_999 { return url }
            index += 1
        }
    }

    /// Base name without extension; a folder keeps its whole name ("Photos.v2" stays "Photos.v2").
    public static func base(of source: URL, isDirectory: Bool) -> String {
        isDirectory ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
    }
}

/// PDF compression redraws each page as an image at a lower resolution.
public enum TransformPDFPlan {
    public static let dpi: Double = 110
    public static let jpegQuality: Double = 0.6
    /// A poster-sized page is capped so a single page cannot allocate hundreds of megabytes.
    public static let maxPixels = 4096

    public static func pixelSize(points width: Double, _ height: Double, dpi: Double = dpi) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (1, 1) }
        var scale = dpi / 72
        let longest = max(width, height) * scale
        if longest > Double(maxPixels) { scale *= Double(maxPixels) / longest }
        return (max(1, Int((width * scale).rounded())), max(1, Int((height * scale).rounded())))
    }
}

public enum TransformVideoPlan {
    public static let trimChoices = [10, 30]

    /// The trim range; nil when the video is no longer than the cut (nothing would change).
    public static func trimDuration(seconds: Int, videoDuration: Double) -> Double? {
        let cut = Double(seconds)
        return videoDuration > cut + 0.05 ? cut : nil
    }
}

/// GIF frames: a short, small loop from the start of the video.
public enum TransformGIFPlan {
    public static let fps: Double = 10
    public static let maxDuration: Double = 15
    public static let maxPixel = 480

    public static func frameTimes(duration: Double, fps: Double = fps, maxDuration: Double = maxDuration) -> [Double] {
        guard duration > 0, fps > 0 else { return [] }
        let length = min(duration, maxDuration)
        let count = max(1, Int((length * fps).rounded(.down)))
        return (0..<count).map { Double($0) / fps }
    }
}

/// Background removal renders RGBA8: the source color space is kept only when it is RGB
/// (Core Image cannot render RGBA into a gray or CMYK space), otherwise sRGB.
public enum TransformColorSpacePlan {
    public static func output(for source: CGColorSpace?) -> CGColorSpace {
        if let source, source.model == .rgb { return source }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }
}

/// Which write failures mean "could not save here" (disk full, no permission, read-only volume)
/// rather than an unsupported file. The chain is the error followed by its underlying errors.
public enum TransformSaveFailure {
    /// NSFileWriteNoPermissionError, NSFileWriteOutOfSpaceError, NSFileWriteVolumeReadOnlyError.
    static let cocoa: Set<Int> = [513, 640, 642]
    /// EPERM, EACCES, ENOSPC, EROFS, EDQUOT.
    static let posix: Set<Int> = [1, 13, 28, 30, 69]
    /// AVError.diskFull.
    static let avFoundation: Set<Int> = [-11807]

    public static func isCannotSave(_ chain: [(domain: String, code: Int)]) -> Bool {
        chain.contains { entry in
            switch entry.domain {
            case NSCocoaErrorDomain: cocoa.contains(entry.code)
            case NSPOSIXErrorDomain: posix.contains(entry.code)
            case "AVFoundationErrorDomain": avFoundation.contains(entry.code)
            default: false
            }
        }
    }

    /// The error and its `NSUnderlyingErrorKey` chain, at most a few levels deep.
    public static func chain(of error: Error) -> [(domain: String, code: Int)] {
        var result: [(domain: String, code: Int)] = []
        var current: NSError? = error as NSError
        while let next = current, result.count < 8 {
            result.append((next.domain, next.code))
            current = next.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return result
    }
}

/// Entry names inside a multi-file zip: each file's own name, "Name 2.ext" when two share one (case-insensitive).
public enum TransformZipPlan {
    public static func entryNames(_ urls: [URL]) -> [String] {
        var used = Set<String>()
        return urls.map { url in
            var name = url.lastPathComponent
            var counter = 2
            while !used.insert(name.lowercased()).inserted {
                let base = url.deletingPathExtension().lastPathComponent
                name = url.pathExtension.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(url.pathExtension)"
                counter += 1
            }
            return name
        }
    }
}

/// First in, first out, with at most `limit` jobs running at once.
public struct TransformJobQueue<Job: Sendable>: Sendable {
    public let limit: Int
    public private(set) var pending: [Job] = []
    public private(set) var running = 0

    public init(limit: Int) { self.limit = max(1, limit) }

    public mutating func enqueue(_ job: Job) { pending.append(job) }

    /// Jobs that may start now; each counts as running until `finished()`.
    public mutating func startable() -> [Job] {
        var started: [Job] = []
        while running < limit, !pending.isEmpty {
            started.append(pending.removeFirst())
            running += 1
        }
        return started
    }

    public mutating func finished() { running = max(0, running - 1) }

    /// Drops waiting jobs that match and returns them.
    @discardableResult public mutating func removePending(where match: (Job) -> Bool) -> [Job] {
        let removed = pending.filter(match)
        pending.removeAll(where: match)
        return removed
    }
}

extension TransformSaveFailure {
    /// NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError.
    static let cocoaPermission: Set<Int> = [513, 642]
    /// EPERM, EACCES, EROFS.
    static let posixPermission: Set<Int> = [1, 13, 30]

    /// The folder refused the write (privacy-protected, no permission, read-only); another folder may accept it.
    /// A full disk is not a permission failure.
    public static func isPermission(_ chain: [(domain: String, code: Int)]) -> Bool {
        chain.contains { entry in
            switch entry.domain {
            case NSCocoaErrorDomain: cocoaPermission.contains(entry.code)
            case NSPOSIXErrorDomain: posixPermission.contains(entry.code)
            default: false
            }
        }
    }
}

/// Where a transform's result is saved: next to the source, then each fallback folder in order.
/// A folder known to be unwritable is skipped; duplicates are dropped.
public enum TransformOutputFolder {
    public static func candidates(source: URL, fallbacks: [URL], isWritable: (URL) -> Bool) -> [URL] {
        var seen = Set<String>()
        let all = ([source] + fallbacks).filter { seen.insert($0.standardizedFileURL.path).inserted }
        let writable = all.filter(isWritable)
        // When every folder looks unwritable, still try them all: privacy checks only show at write time.
        return writable.isEmpty ? all : writable
    }
}

/// Archives the shelf opens with the system's `bsdtar` (libarchive): zip, tar and its compressed forms, 7z, RAR.
public enum TransformArchivePlan {
    /// Multi-part endings first, so "Data.tar.gz" loses both parts.
    static let compoundExtensions = ["tar.gz", "tar.bz2", "tar.xz"]
    static let extensions: Set<String> = ["zip", "tar", "tgz", "tbz", "tbz2", "txz", "7z", "rar"]

    public static func isArchive(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        if compoundExtensions.contains(where: { lower.hasSuffix("." + $0) }) { return true }
        let ext = (lower as NSString).pathExtension
        // Later RAR volumes ("part2.rar") open from the first one, which reads the rest.
        if ext == "rar", let part = partNumber(lower), part > 1 { return false }
        return extensions.contains(ext)
    }

    /// Output base name: "Data.tar.gz" → "Data", "Photos.part1.rar" → "Photos".
    public static func base(of fileName: String) -> String {
        let lower = fileName.lowercased()
        var name = fileName
        if let compound = compoundExtensions.first(where: { lower.hasSuffix("." + $0) }) {
            name = String(fileName.dropLast(compound.count + 1))
        } else {
            name = (fileName as NSString).deletingPathExtension
        }
        if partNumber(lower) != nil, let dot = name.range(of: ".part", options: [.backwards, .caseInsensitive]) {
            name = String(name[..<dot.lowerBound])
        }
        return name.isEmpty ? fileName : name
    }

    /// 2 for "x.part2.rar", 1 for "x.part01.rar"; nil without a part number.
    static func partNumber(_ lowerName: String) -> Int? {
        guard lowerName.hasSuffix(".rar") else { return nil }
        let stem = (lowerName as NSString).deletingPathExtension
        guard let range = stem.range(of: ".part", options: .backwards) else { return nil }
        let digits = stem[range.upperBound...]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
        return Int(digits)
    }

    /// Finder's own litter in zips: resource-fork copies and folder view settings.
    public static let ignoredNames: Set<String> = ["__MACOSX", ".DS_Store"]

    /// Whether the result is the archive's one top-level folder rather than the folder Nova made around it.
    public static func unwrapsSingleFolder(topLevel: [(name: String, isFolder: Bool)]) -> Bool {
        let kept = topLevel.filter { !ignoredNames.contains($0.name) }
        return kept.count == 1 && kept[0].isFolder
    }

    /// bsdtar names a password problem on stderr; Nova never asks for one.
    public static func isPasswordFailure(_ errorText: String) -> Bool {
        let lower = errorText.lowercased()
        return lower.contains("passphrase") || lower.contains("encrypt")
    }
}

/// Stops an extraction that is filling the disk: a zip bomb, or simply more than the volume can hold.
public struct TransformExtractBudget: Sendable, Equatable {
    /// Free space that always stays free.
    public static let reserve: Int64 = 2 << 30
    /// Output may grow to this many times the archive, and always to at least `floor`.
    public static let maxRatio: Int64 = 200
    public static let floor: Int64 = 1 << 30
    public static let ceiling: Int64 = 64 << 30

    public let startFree: Int64
    public let limit: Int64

    public init(archiveBytes: Int64, startFree: Int64) {
        self.startFree = startFree
        let ratioLimit = archiveBytes > Self.ceiling / Self.maxRatio ? Self.ceiling : archiveBytes * Self.maxRatio
        limit = min(Self.ceiling, max(Self.floor, ratioLimit))
    }

    /// Whether to stop, given the volume's free space now. Other apps' writes count too, which only stops sooner.
    public func exceeded(currentFree: Int64) -> Bool {
        currentFree < Self.reserve || startFree - currentFree > limit
    }
}
