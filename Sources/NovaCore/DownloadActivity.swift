import Foundation

/// One file a browser is writing into the watched folder, as its published `Progress` reports it.
public struct DownloadItem: Equatable, Sendable, Identifiable {
    public let id: String
    /// The file's name once finished ("Report.pdf", not "Report.pdf.download").
    public var name: String
    /// 0…1, or nil while the total size is unknown.
    public var fraction: Double?
    public var started: Date

    public init(id: String, name: String, fraction: Double?, started: Date) {
        self.id = id
        self.name = name
        self.fraction = fraction
        self.started = started
    }
}

/// Every running download in the watched folder. Nova only observes: it never starts, pauses or cancels one.
public struct DownloadActivityState: Equatable, Sendable {
    public private(set) var items: [DownloadItem] = []

    public init() {}

    public var isActive: Bool { !items.isEmpty }

    /// Overall progress for the wings ring; nil while any download has no known size.
    public var fraction: Double? {
        guard !items.isEmpty else { return nil }
        var sum = 0.0
        for item in items {
            guard let fraction = item.fraction else { return nil }
            sum += fraction
        }
        return sum / Double(items.count)
    }

    /// The newest download, shown by name in the peek row.
    public var latest: DownloadItem? { items.max { $0.started < $1.started } }

    public mutating func begin(id: String, fileName: String, now: Date) {
        guard !items.contains(where: { $0.id == id }) else { return }
        items.append(DownloadItem(id: id, name: Self.finalName(fileName), fraction: nil, started: now))
    }

    /// Ignores a value that is not a finite number; clamps the rest to 0…1.
    public mutating func update(id: String, fraction: Double) {
        guard fraction.isFinite, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].fraction = min(max(fraction, 0), 1)
    }

    /// The download stopped publishing; returns it so the caller can tell a finished file from a cancelled one.
    @discardableResult public mutating func end(id: String) -> DownloadItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    /// In-progress suffixes browsers add while writing ("Safari: .download", Chrome: ".crdownload", Firefox: ".part").
    static let partialSuffixes = [".download", ".crdownload", ".part"]

    /// The name the file has once finished.
    public static func finalName(_ fileName: String) -> String {
        let lower = fileName.lowercased()
        for suffix in partialSuffixes where lower.hasSuffix(suffix) && fileName.count > suffix.count {
            return String(fileName.dropLast(suffix.count))
        }
        return fileName
    }

    /// Whole percent for the wings, rounded down so 100 shows only when done; nil when unknown.
    public static func percent(_ fraction: Double?) -> Int? {
        guard let fraction, fraction.isFinite else { return nil }
        return Int((min(max(fraction, 0), 1) * 100).rounded(.down))
    }
}

/// When an unpublished download counts as finished: the file exists under its final name and the browser reported
/// it complete (or never knew the size). A cancelled download fails one of these, and Nova says nothing about it.
public enum DownloadCompletion {
    public static func isFinished(lastFraction: Double?, completedFlag: Bool, finalFileExists: Bool) -> Bool {
        guard finalFileExists else { return false }
        return completedFlag || (lastFraction ?? 0) >= 0.999 || lastFraction == nil
    }
}
