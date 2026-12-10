import Foundation

/// What the internal battery is doing, from the public power source keys only. macOS does not say why
/// a plugged-in battery is holding (optimized charging, a limit, heat), so that case stays "plugged in".
public enum BatteryPhase: Equatable, Sendable {
    case onBattery, charging, charged, pluggedIn

    public init(onExternalPower: Bool, charging: Bool?, charged: Bool?, percent: Double?) {
        if !onExternalPower { self = .onBattery }
        else if charging == true { self = .charging }
        else if charged == true || (percent ?? 0) >= 99.5 { self = .charged }
        else { self = .pluggedIn }
    }

    public var localizationKey: String? {
        switch self {
        case .onBattery: nil
        case .charging: "system.phase.charging"
        case .charged: "system.phase.charged"
        case .pluggedIn: "system.phase.pluggedIn"
        }
    }

    /// The notes the battery pill takes turns showing beside its percentage. On battery only the time
    /// left matters; plugged in, the state comes first and the time to full (when known) follows.
    public func notes(minutes: Int?) -> [BatteryNote] {
        switch self {
        case .onBattery: minutes.map { [.minutes($0)] } ?? []
        case .charging: [.phase] + (minutes.map { [.minutes($0)] } ?? [])
        case .charged, .pluggedIn: [.phase]
        }
    }

    /// The note to show at `date`, changing every `period` seconds.
    public func note(minutes: Int?, at date: Date, period: TimeInterval = 4) -> BatteryNote? {
        let notes = notes(minutes: minutes)
        guard !notes.isEmpty, period > 0 else { return nil }
        let step = Int((date.timeIntervalSinceReferenceDate / period).rounded(.down))
        return notes[((step % notes.count) + notes.count) % notes.count]
    }
}

public enum BatteryNote: Equatable, Sendable {
    case phase
    case minutes(Int)
}

/// The startup volume's capacity as Finder counts it: "free" is the space available for important
/// usage, which includes purgeable space macOS will reclaim on demand.
public struct StorageSummary: Equatable, Sendable {
    public let totalBytes: Int64
    public let freeBytes: Int64

    public init?(totalBytes: Int64?, freeBytes: Int64?) {
        guard let totalBytes, let freeBytes, totalBytes > 0, freeBytes >= 0 else { return nil }
        self.totalBytes = totalBytes
        self.freeBytes = min(freeBytes, totalBytes)
    }

    public var usedBytes: Int64 { totalBytes - freeBytes }
    public var usedFraction: Double { Double(usedBytes) / Double(totalBytes) }

    /// Under 20 GB or a twentieth of the disk free: updates, swap and caches start to fail around here.
    public var isLow: Bool { freeBytes < 20_000_000_000 || Double(freeBytes) / Double(totalBytes) < 0.05 }
}
