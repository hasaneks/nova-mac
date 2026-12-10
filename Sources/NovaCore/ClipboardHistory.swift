import CryptoKit
import Foundation

public enum ClipboardKind: String, Codable, CaseIterable, Sendable {
    case text, link, image, files
}

/// Where an entry came from when that is more than the pasteboard's frontmost app.
public enum ClipboardOrigin: String, Codable, CaseIterable, Sendable {
    /// A screenshot file in the system's save folder, or a screenshot copied straight to the pasteboard.
    case screenshot
}

/// How long unpinned history is kept. Pinned items never expire.
public enum ClipboardRetention: String, Codable, CaseIterable, Sendable {
    case day, week, month, unlimited

    public var interval: TimeInterval? {
        switch self {
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        case .unlimited: nil
        }
    }
}

/// Clipboard history options, stored next to the history (not in the layout document).
public struct ClipboardSettings: Codable, Equatable, Sendable {
    public var retention: ClipboardRetention
    /// Unpinned items live in memory only; just pinned ones reach the disk.
    public var pinnedOnlyPersistent: Bool
    /// Copies made while one of these apps is frontmost are never stored.
    public var excludedBundleIDs: [String]
    public var hotKeyEnabled: Bool
    /// New screenshot files in the system's save folder join the history.
    public var captureScreenshots: Bool

    /// 1Password (8 and 7), Bitwarden, Keychain Access and Passwords.
    public static let defaultExcludedBundleIDs = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords"
    ]
    public static let maximumExcluded = 200

    public init(retention: ClipboardRetention = .week, pinnedOnlyPersistent: Bool = false,
                excludedBundleIDs: [String] = ClipboardSettings.defaultExcludedBundleIDs, hotKeyEnabled: Bool = true,
                captureScreenshots: Bool = true) {
        self.retention = retention
        self.pinnedOnlyPersistent = pinnedOnlyPersistent
        self.excludedBundleIDs = Self.normalized(excludedBundleIDs)
        self.hotKeyEnabled = hotKeyEnabled
        self.captureScreenshots = captureScreenshots
    }

    private enum CodingKeys: String, CodingKey {
        case retention, pinnedOnlyPersistent, excludedBundleIDs, hotKeyEnabled, captureScreenshots
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ClipboardSettings()
        retention = (try? values.decodeIfPresent(ClipboardRetention.self, forKey: .retention)) ?? defaults.retention
        pinnedOnlyPersistent = (try? values.decodeIfPresent(Bool.self, forKey: .pinnedOnlyPersistent)) ?? defaults.pinnedOnlyPersistent
        excludedBundleIDs = Self.normalized((try? values.decodeIfPresent([String].self, forKey: .excludedBundleIDs)) ?? defaults.excludedBundleIDs)
        hotKeyEnabled = (try? values.decodeIfPresent(Bool.self, forKey: .hotKeyEnabled)) ?? defaults.hotKeyEnabled
        captureScreenshots = (try? values.decodeIfPresent(Bool.self, forKey: .captureScreenshots)) ?? defaults.captureScreenshots
    }

    public static func normalized(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return Array(ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 255 && seen.insert($0.lowercased()).inserted }
            .prefix(maximumExcluded))
    }
}

/// One stored copy. Text and links keep their string; images a downscaled PNG file named by
/// `imageName` (nil while the image lives in memory only); files their paths.
public struct ClipboardEntry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: ClipboardKind
    public var createdAt: Date
    public var pinned: Bool
    public var text: String?
    public var filePaths: [String]
    public var imageName: String?
    public var imageWidth: Int?
    public var imageHeight: Int?
    /// Text Vision found in an image; only used for search.
    public var ocrText: String?
    public var sourceBundleID: String?
    public var sourceName: String?
    /// nil for an ordinary copy.
    public var origin: ClipboardOrigin?
    /// The file a screenshot entry was read from; it may since have moved or been deleted.
    public var sourcePath: String?
    /// Bytes this entry costs on disk or in memory, for the total cap.
    public var byteCount: Int
    /// Content identity; equal fingerprints are the same copy.
    public var fingerprint: String

    public init(id: UUID = UUID(), kind: ClipboardKind, createdAt: Date, pinned: Bool = false, text: String? = nil,
                filePaths: [String] = [], imageName: String? = nil, imageWidth: Int? = nil, imageHeight: Int? = nil,
                ocrText: String? = nil, sourceBundleID: String? = nil, sourceName: String? = nil,
                origin: ClipboardOrigin? = nil, sourcePath: String? = nil, byteCount: Int, fingerprint: String) {
        self.id = id; self.kind = kind; self.createdAt = createdAt; self.pinned = pinned; self.text = text
        self.filePaths = filePaths; self.imageName = imageName; self.imageWidth = imageWidth; self.imageHeight = imageHeight
        self.ocrText = ocrText; self.sourceBundleID = sourceBundleID; self.sourceName = sourceName
        self.origin = origin; self.sourcePath = sourcePath
        self.byteCount = max(0, byteCount); self.fingerprint = fingerprint
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, createdAt, pinned, text, filePaths, imageName, imageWidth, imageHeight, ocrText
        case sourceBundleID, sourceName, origin, sourcePath, byteCount, fingerprint
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(ClipboardKind.self, forKey: .kind)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        pinned = try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        text = try values.decodeIfPresent(String.self, forKey: .text)
        filePaths = try values.decodeIfPresent([String].self, forKey: .filePaths) ?? []
        imageName = try values.decodeIfPresent(String.self, forKey: .imageName)
        imageWidth = try values.decodeIfPresent(Int.self, forKey: .imageWidth)
        imageHeight = try values.decodeIfPresent(Int.self, forKey: .imageHeight)
        ocrText = try values.decodeIfPresent(String.self, forKey: .ocrText)
        sourceBundleID = try values.decodeIfPresent(String.self, forKey: .sourceBundleID)
        sourceName = try values.decodeIfPresent(String.self, forKey: .sourceName)
        // Older archives have neither key; an origin a later version adds reads as an ordinary copy.
        origin = try? values.decodeIfPresent(ClipboardOrigin.self, forKey: .origin)
        sourcePath = try values.decodeIfPresent(String.self, forKey: .sourcePath)
        byteCount = max(0, try values.decodeIfPresent(Int.self, forKey: .byteCount) ?? 0)
        fingerprint = try values.decodeIfPresent(String.self, forKey: .fingerprint) ?? id.uuidString
    }

    public var isScreenshot: Bool { origin == .screenshot }

    /// Image files are only ever named `<uuid>.png`; anything else in the file is ignored.
    public var safeImageName: String? {
        guard let imageName, Self.isImageFileName(imageName) else { return nil }
        return imageName
    }

    /// The size the byte cap counts, recomputed instead of trusting the stored value: text and path
    /// lengths, or the image file's size (nil when the file is missing).
    public func recomputedByteCount(imageFileSize: Int?) -> Int {
        switch kind {
        case .text, .link: (text ?? "").utf8.count
        case .files: filePaths.reduce(0) { $0 + $1.utf8.count }
        case .image: max(0, imageFileSize ?? 0)
        }
    }

    /// `<uuid>.png`, the only names image files ever get.
    public static func isImageFileName(_ name: String) -> Bool {
        name.hasSuffix(".png") && UUID(uuidString: String(name.dropLast(4))) != nil
    }
}

/// The history file. Entries that fail to decode are skipped, so one bad record never drops the rest.
public struct ClipboardArchive: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var entries: [ClipboardEntry]

    public init(entries: [ClipboardEntry]) { version = Self.currentVersion; self.entries = entries }

    private enum CodingKeys: String, CodingKey { case version, entries }
    private struct Lossy: Decodable {
        let entry: ClipboardEntry?
        init(from decoder: Decoder) throws { entry = try? ClipboardEntry(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        entries = (try values.decodeIfPresent([Lossy].self, forKey: .entries) ?? []).compactMap(\.entry)
    }
}

public struct ClipboardLimits: Equatable, Sendable {
    public var maxItems: Int
    public var maxTotalBytes: Int
    /// Longer text is not stored at all (a truncated copy would paste wrong).
    public var maxTextBytes: Int
    /// Images are downscaled so their long side fits this.
    public var maxImageSide: Int
    /// Raw image data larger than this is not read.
    public var maxImageInputBytes: Int
    public var maxFiles: Int

    public init(maxItems: Int = 500, maxTotalBytes: Int = 200 * 1024 * 1024, maxTextBytes: Int = 1024 * 1024,
                maxImageSide: Int = 2048, maxImageInputBytes: Int = 64 * 1024 * 1024, maxFiles: Int = 100) {
        self.maxItems = maxItems; self.maxTotalBytes = maxTotalBytes; self.maxTextBytes = maxTextBytes
        self.maxImageSide = maxImageSide; self.maxImageInputBytes = maxImageInputBytes; self.maxFiles = maxFiles
    }

    public static let standard = ClipboardLimits()
}

public enum ClipboardPolicy {
    /// nspasteboard.org markers: passwords, one-off and generated content are never stored.
    public static let concealedType = "org.nspasteboard.ConcealedType"
    public static let transientType = "org.nspasteboard.TransientType"
    public static let autoGeneratedType = "org.nspasteboard.AutoGeneratedType"
    public static let markerTypes: Set<String> = [concealedType, transientType, autoGeneratedType]

    /// The system screenshot UI (Control with ⇧⌘3/4/5, and the Screenshot app) when it copies to the pasteboard.
    public static let screenshotBundleIDs: Set<String> = ["com.apple.screencaptureui", "com.apple.screenshot.launcher"]

    /// Images copied by the screenshot UI are screenshots; everything else has no special origin.
    public static func origin(kind: ClipboardKind, sourceBundleID: String?) -> ClipboardOrigin? {
        guard kind == .image, let source = sourceBundleID?.lowercased(),
              screenshotBundleIDs.contains(where: { $0.lowercased() == source }) else { return nil }
        return .screenshot
    }

    /// A screenshot file already in the history (a repeated Spotlight report must not add it twice).
    public static func containsFile(_ path: String, in entries: [ClipboardEntry]) -> Bool {
        entries.contains { $0.sourcePath == path }
    }

    public enum Decision: Equatable, Sendable {
        case capture, empty, marked, excludedApp, ownCopy
    }

    /// Decided from the pasteboard's type list and the frontmost app, before any content is read.
    public static func decision(types: [String], sourceBundleID: String?, excludedBundleIDs: [String],
                                isOwnCopy: Bool = false) -> Decision {
        if isOwnCopy { return .ownCopy }
        if types.isEmpty { return .empty }
        if types.contains(where: markerTypes.contains) { return .marked }
        if let source = sourceBundleID?.lowercased(), excludedBundleIDs.contains(where: { $0.lowercased() == source }) {
            return .excludedApp
        }
        return .capture
    }

    /// Secret key prefixes Nova's own settings ask to paste: RevenueCat `sk_`, Adapty `secret_`.
    static let secretPrefixes = ["sk_", "secret_"]

    /// Text that carries a secret the metrics settings invite pasting: a PEM private key, a Google service-account
    /// key file, or a RevenueCat/Adapty secret key. Checked after the read and before anything is stored; the text
    /// is never logged or kept.
    public static func containsSecret(_ text: String) -> Bool {
        if let begin = text.range(of: "-----BEGIN"),
           text.range(of: "PRIVATE KEY-----", range: begin.upperBound..<text.endIndex) != nil { return true }
        if text.range(of: #""type"\s*:\s*"service_account""#, options: .regularExpression) != nil { return true }
        // A key-shaped token: a known prefix, then 16+ key characters with a digit (so `sk_learn_model` is not one),
        // standing alone or after `=`, `:` or quotes.
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "=:\"'`,;()[]{}<>&?#/"))
        for token in text.components(separatedBy: separators) {
            // A signed JWT such as a Home Assistant long-lived access token, also at the end of a sentence.
            var jwt = Substring(token)
            while let last = jwt.last, ".,;)".contains(last) { jwt.removeLast() }
            if jwt.utf8.count >= JWTShape.minimumLength, JWTShape.matches(String(jwt)) { return true }
            for prefix in secretPrefixes where token.hasPrefix(prefix) && isKeyShaped(token.dropFirst(prefix.count)) {
                return true
            }
        }
        return false
    }

    private static func isKeyShaped(_ rest: Substring) -> Bool {
        guard rest.unicodeScalars.count >= 16 else { return false }
        var digit = false
        for scalar in rest.unicodeScalars {
            guard scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) || "_-.".unicodeScalars.contains(scalar) else { return false }
            if scalar.value >= 0x30 && scalar.value <= 0x39 { digit = true }
        }
        return digit
    }

    /// A single http(s) or mailto URL with no surrounding text is a link; anything else is text.
    public static func kind(forText text: String) -> ClipboardKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4096, !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return .text }
        switch scheme {
        case "http", "https": return url.host?.isEmpty == false ? .link : .text
        case "mailto": return trimmed.count > 7 ? .link : .text
        default: return .text
        }
    }

    public static func fingerprint(kind: ClipboardKind, payload: Data) -> String {
        let digest = SHA256.hash(data: payload)
        return kind.rawValue + ":" + digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func fingerprint(text: String) -> String {
        fingerprint(kind: .text, payload: Data(text.utf8))
    }

    public static func fingerprint(filePaths: [String]) -> String {
        fingerprint(kind: .files, payload: Data(filePaths.joined(separator: "\n").utf8))
    }

    /// Adds a new copy at the front. The same content (or the same screenshot file) copied again moves the
    /// existing entry to the front (keeping its pin and OCR text) instead of adding a duplicate. Then prunes.
    public static func inserting(_ entry: ClipboardEntry, into entries: [ClipboardEntry], now: Date,
                                 retention: ClipboardRetention, limits: ClipboardLimits = .standard) -> [ClipboardEntry] {
        var result = entries
        var new = entry
        if let index = result.firstIndex(where: {
            $0.fingerprint == entry.fingerprint || (entry.sourcePath != nil && $0.sourcePath == entry.sourcePath)
        }) {
            var existing = result.remove(at: index)
            existing.createdAt = entry.createdAt
            existing.sourceBundleID = entry.sourceBundleID ?? existing.sourceBundleID
            existing.sourceName = entry.sourceName ?? existing.sourceName
            existing.origin = entry.origin ?? existing.origin
            existing.sourcePath = entry.sourcePath ?? existing.sourcePath
            new = existing
        }
        result.insert(new, at: 0)
        return pruned(result, now: now, retention: retention, limits: limits)
    }

    /// Moves an entry to the front with a fresh time (it was copied back from the history).
    public static func promoting(_ id: UUID, in entries: [ClipboardEntry], now: Date) -> [ClipboardEntry] {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return entries }
        var result = entries
        var entry = result.remove(at: index)
        entry.createdAt = now
        result.insert(entry, at: 0)
        return result
    }

    /// Expects newest first (see `newestFirst`). Unpinned entries past the retention go first; then the oldest
    /// unpinned ones until the count and byte caps hold. Pinned entries are never pruned.
    public static func pruned(_ entries: [ClipboardEntry], now: Date, retention: ClipboardRetention,
                              limits: ClipboardLimits = .standard) -> [ClipboardEntry] {
        var result = entries
        if let interval = retention.interval {
            let cutoff = now.addingTimeInterval(-interval)
            result.removeAll { !$0.pinned && $0.createdAt < cutoff }
        }
        var total = result.reduce(0) { $0 + $1.byteCount }
        while result.count > limits.maxItems || total > limits.maxTotalBytes,
              let index = result.lastIndex(where: { !$0.pinned }) {
            total -= result[index].byteCount
            result.remove(at: index)
        }
        return result
    }

    /// `pruned`, also naming the entries it dropped (their images must be deleted).
    public static func pruning(_ entries: [ClipboardEntry], now: Date, retention: ClipboardRetention,
                               limits: ClipboardLimits = .standard) -> (kept: [ClipboardEntry], removedIDs: Set<UUID>) {
        let kept = pruned(entries, now: now, retention: retention, limits: limits)
        return (kept, Set(entries.map(\.id)).subtracting(kept.map(\.id)))
    }

    /// Joins the history read from disk with what happened while it was read: copies captured meanwhile stay
    /// in front (a stored copy of the same content is dropped, its pin carried over), entries removed meanwhile
    /// stay gone, and a clear made meanwhile also clears the stored unpinned entries. Newest first, not pruned.
    public static func mergingLoaded(current: [ClipboardEntry], stored: [ClipboardEntry], removedIDs: Set<UUID>,
                                     clearedUnpinned: Bool) -> [ClipboardEntry] {
        var result = current
        let currentIDs = Set(current.map(\.id))
        for entry in stored where !currentIDs.contains(entry.id) && !removedIDs.contains(entry.id) {
            if clearedUnpinned && !entry.pinned { continue }
            if let index = result.firstIndex(where: { $0.fingerprint == entry.fingerprint }) {
                if entry.pinned { result[index].pinned = true }
                continue
            }
            result.append(entry)
        }
        return newestFirst(result)
    }

    /// Image file names in the images folder that no kept entry refers to; other names are never touched.
    public static func orphanImageNames(_ names: [String], referenced: Set<String>) -> [String] {
        names.filter { ClipboardEntry.isImageFileName($0) && !referenced.contains($0) }
    }

    /// Stable newest-first order for entries read from disk.
    public static func newestFirst(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        entries.enumerated().sorted { lhs, rhs in
            lhs.element.createdAt != rhs.element.createdAt ? lhs.element.createdAt > rhs.element.createdAt : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// What reaches the disk: everything, or only pinned entries.
    public static func persistable(_ entries: [ClipboardEntry], pinnedOnly: Bool) -> [ClipboardEntry] {
        pinnedOnly ? entries.filter(\.pinned) : entries
    }

    /// Clear all keeps pinned entries.
    public static func clearingUnpinned(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        entries.filter(\.pinned)
    }

    /// Pinned first, then newest first.
    public static func displayOrder(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        let ordered = newestFirst(entries)
        return ordered.filter(\.pinned) + ordered.filter { !$0.pinned }
    }
}

/// Case- and diacritic-insensitive search that treats Turkish dotted and dotless I alike
/// ("istanbul" finds "İSTANBUL" and "ISTANBUL"; "sise" finds "şişe").
public enum ClipboardSearch {
    public static func fold(_ text: String) -> String {
        var mapped = ""
        mapped.reserveCapacity(text.utf8.count)
        for character in text {
            switch character {
            case "İ", "I", "ı": mapped.append("i")
            default: mapped.append(character)
            }
        }
        return mapped.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Every word of the query must appear in the text, OCR text, file names or source app name.
    /// In privacy mode only the kind name and the source app name are searched, so hidden contents
    /// never show through which rows match.
    public static func matches(_ entry: ClipboardEntry, query: String, isPrivate: Bool = false,
                               kindName: (ClipboardKind) -> String = \.rawValue) -> Bool {
        let terms = fold(query).split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }
        let haystack = fold(searchableText(entry, isPrivate: isPrivate, kindName: kindName))
        return terms.allSatisfy { haystack.contains($0) }
    }

    public static func filter(_ entries: [ClipboardEntry], query: String, isPrivate: Bool = false,
                              kindName: (ClipboardKind) -> String = \.rawValue) -> [ClipboardEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { matches($0, query: trimmed, isPrivate: isPrivate, kindName: kindName) }
    }

    static func searchableText(_ entry: ClipboardEntry, isPrivate: Bool = false,
                               kindName: (ClipboardKind) -> String = \.rawValue) -> String {
        if isPrivate { return [kindName(entry.kind), entry.sourceName].compactMap { $0 }.joined(separator: "\n") }
        var parts: [String] = []
        if let text = entry.text { parts.append(text) }
        if let ocr = entry.ocrText { parts.append(ocr) }
        parts += entry.filePaths.map { ($0 as NSString).lastPathComponent }
        if let name = entry.sourceName { parts.append(name) }
        return parts.joined(separator: "\n")
    }
}
