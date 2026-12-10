import Foundation

/// The kernel's memory pressure, as `kern.memorystatus_vm_pressure_level` reports it
/// (1 normal, 2 warning, 4 critical). Activity Monitor's green, yellow and red graph follows the same signal.
public enum MemoryPressureLevel: Int, Equatable, Sendable, CaseIterable {
    case normal, warning, critical

    /// Nil for any value the kernel does not document, so an unknown reading is hidden rather than guessed.
    public init?(sysctlValue: Int32) {
        switch sysctlValue {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: return nil
        }
    }

    public var localizationKey: String {
        switch self {
        case .normal: "memory.pressure.normal"
        case .warning: "memory.pressure.warning"
        case .critical: "memory.pressure.critical"
        }
    }
}

/// One running app and its physical footprint (`ri_phys_footprint`, Activity Monitor's "Memory" column).
public struct MemoryHog: Equatable, Sendable, Identifiable {
    public let pid: Int32
    public let name: String
    public let bundleIdentifier: String?
    public let footprintBytes: UInt64
    /// Only regular (Dock) apps are offered for quitting; agents, daemons and helpers are not.
    public let isRegularApp: Bool

    public var id: Int32 { pid }

    public init(pid: Int32, name: String, bundleIdentifier: String?, footprintBytes: UInt64, isRegularApp: Bool) {
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.footprintBytes = footprintBytes
        self.isRegularApp = isRegularApp
    }

    /// The heaviest regular apps first, never Nova itself and never an empty reading; ties keep name order.
    public static func ranked(_ candidates: [MemoryHog], excludingPID ownPID: Int32, limit: Int = 5) -> [MemoryHog] {
        guard limit > 0 else { return [] }
        let eligible = candidates.filter { $0.isRegularApp && $0.pid != ownPID && $0.pid > 0 && $0.footprintBytes > 0 }
        let sorted = eligible.sorted {
            $0.footprintBytes != $1.footprintBytes
                ? $0.footprintBytes > $1.footprintBytes
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return Array(sorted.prefix(limit))
    }
}
