import Foundation

/// One system reading as the charts use it. Rates are bytes per second; percentages are 0…100.
/// A nil field is a metric this Mac does not expose or that has no baseline yet.
public struct SystemSample: Equatable, Sendable {
    public var date: Date
    public var cpu: Double?
    public var memory: Double?
    public var gpu: Double?
    public var diskRead: Double?
    public var diskWrite: Double?
    public var networkDown: Double?
    public var networkUp: Double?
    /// Unbroken run of readings this sample belongs to; set by `SystemHistory`. Charts never join two runs.
    public internal(set) var segment = 0
    public init(date: Date, cpu: Double? = nil, memory: Double? = nil, gpu: Double? = nil,
                diskRead: Double? = nil, diskWrite: Double? = nil, networkDown: Double? = nil, networkUp: Double? = nil) {
        self.date = date; self.cpu = cpu; self.memory = memory; self.gpu = gpu
        self.diskRead = diskRead; self.diskWrite = diskWrite; self.networkDown = networkDown; self.networkUp = networkUp
    }
}

/// The last minute of samples, in memory only. Small and bounded: at most `capacity` entries.
public struct SystemHistory: Equatable, Sendable {
    public static let window: TimeInterval = 60
    public static let capacity = 72
    /// Neighbours further apart than this many sampling intervals belong to separate runs (a pause or sleep).
    public static let gapFactor = 2.5
    public private(set) var samples: [SystemSample] = []
    private var lastInterval: TimeInterval?
    private var segment = 0
    public init() {}

    /// Appends a newer reading taken on an `interval`-second cadence and drops what fell out of the window.
    /// A reading after a pause starts a new run. A reading older than the last one means the wall clock
    /// moved back: the history restarts from it instead of freezing until the clock catches up.
    public mutating func record(_ sample: SystemSample, interval: TimeInterval) {
        guard sample.date.timeIntervalSince1970.isFinite else { return }
        let cadence = interval.isFinite && interval > 0 ? interval : 3
        var sample = sample
        if let last = samples.last {
            if sample.date == last.date { return }
            if sample.date < last.date {
                samples.removeAll()
                segment += 1
            } else if sample.date.timeIntervalSince(last.date) > Self.gapFactor * max(cadence, lastInterval ?? cadence) {
                segment += 1
            }
        }
        sample.segment = segment
        lastInterval = cadence
        samples.append(sample)
        let cutoff = sample.date.addingTimeInterval(-Self.window)
        if let first = samples.firstIndex(where: { $0.date >= cutoff }), first > 0 { samples.removeFirst(first) }
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
    }

    /// Points for one metric inside the window ending at `now`: x in 0…1 (oldest → now), raw value.
    public func points(_ metric: KeyPath<SystemSample, Double?>, now: Date) -> [(x: Double, value: Double)] {
        segments(metric, now: now).flatMap { $0 }
    }

    /// The same points split into unbroken runs; a chart draws each run as its own line.
    public func segments(_ metric: KeyPath<SystemSample, Double?>, now: Date) -> [[(x: Double, value: Double)]] {
        let start = now.addingTimeInterval(-Self.window)
        var runs: [[(x: Double, value: Double)]] = []
        var current: Int?
        for sample in samples {
            guard let value = sample[keyPath: metric], value.isFinite, sample.date >= start, sample.date <= now else { continue }
            let point = (x: sample.date.timeIntervalSince(start) / Self.window, value: value)
            if current == sample.segment, !runs.isEmpty { runs[runs.count - 1].append(point) }
            else { runs.append([point]); current = sample.segment }
        }
        return runs
    }

    /// The largest value of the metrics in the window, never below `floor` (keeps idle rate charts flat).
    public func peak(_ metrics: [KeyPath<SystemSample, Double?>], now: Date, floor: Double) -> Double {
        metrics.flatMap { points($0, now: now).map(\.value) }.reduce(floor, max)
    }
}

/// Byte counters turned into rates.
public enum SystemRates {
    /// Monotonic 64-bit counter (disk statistics). A smaller value is a reset, not traffic.
    public static func rate(previous: UInt64?, current: UInt64, elapsed: TimeInterval) -> Double? {
        guard let previous, elapsed.isFinite, elapsed > 0, current >= previous else { return nil }
        return Double(current - previous) / elapsed
    }

    /// Per-device 64-bit counters keyed by registry entry ID. A device present on only one side
    /// (attached or ejected between samples) or whose counter went back (reset) contributes nothing.
    public static func delta(previous: [UInt64: UInt64], current: [UInt64: UInt64]) -> UInt64 {
        current.reduce(into: UInt64(0)) { total, entry in
            guard let old = previous[entry.key], entry.value >= old else { return }
            total &+= entry.value - old
        }
    }

    /// 32-bit interface counters (`if_data`) wrap at 4 GiB: each interface's delta wraps on its own,
    /// then the deltas are summed. Interfaces present on only one side are skipped.
    public static func delta(previous: [String: UInt32], current: [String: UInt32]) -> UInt64 {
        current.reduce(into: UInt64(0)) { total, entry in
            guard let old = previous[entry.key] else { return }
            total += UInt64(entry.value &- old)
        }
    }
}

/// Activity Monitor's "Memory Used": app memory (anonymous pages minus purgeable), wired, and
/// the physical pages the compressor occupies. File cache is excluded, so the value moves with load.
public enum SystemMemory {
    public static func usedBytes(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64,
                                 compressorPages: UInt64, pageSize: UInt64, totalBytes: UInt64) -> UInt64? {
        guard pageSize > 0, totalBytes > 0 else { return nil }
        let app = internalPages >= purgeablePages ? internalPages - purgeablePages : 0
        let (pages, overflow) = app.addingReportingOverflow(wiredPages)
        let (all, overflow2) = pages.addingReportingOverflow(compressorPages)
        guard !overflow, !overflow2 else { return nil }
        let (bytes, overflow3) = all.multipliedReportingOverflow(by: pageSize)
        guard !overflow3 else { return nil }
        return min(bytes, totalBytes)
    }
}

/// `ProcessInfo.thermalState` as a short badge. macOS publishes no official temperature in degrees.
public enum ThermalLevel: Int, Equatable, Sendable, CaseIterable {
    case normal, warm, hot, critical
    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .normal
        case .fair: self = .warm
        case .serious: self = .hot
        case .critical: self = .critical
        @unknown default: self = .critical
        }
    }
    public var localizationKey: String {
        switch self {
        case .normal: "system.thermal.normal"
        case .warm: "system.thermal.warm"
        case .hot: "system.thermal.hot"
        case .critical: "system.thermal.critical"
        }
    }
}
