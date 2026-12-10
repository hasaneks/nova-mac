import Foundation

/// Why an automatic standby check does not open standby right now. Shown as a short status in settings.
public enum StandbyBlocker: String, Equatable, Sendable {
    /// The trigger is manual.
    case manual
    /// The display, the system or the session is asleep or inactive.
    case suspended
    /// The screen is locked or the macOS screen saver is running.
    case locked
    /// `.idleOnPower` while on battery.
    case onBattery
    /// The app in front holds the display awake (video, presentation, call).
    case frontAppHoldsDisplay
}

/// Everything an idle check reads from the system, gathered by the Mac layer.
public struct StandbyConditions: Equatable, Sendable {
    public var idleSeconds: TimeInterval
    public var onExternalPower: Bool
    /// A display-sleep assertion held by the app in front (see `StandbyAssertionOwner.blocksStandby`).
    public var frontAppHoldsDisplay: Bool
    /// macOS "turn display off" minutes for the current power source; nil or 0 means never or unknown.
    public var systemDisplaySleepMinutes: Int?
    public var suspended: Bool
    public var locked: Bool

    public init(idleSeconds: TimeInterval, onExternalPower: Bool, frontAppHoldsDisplay: Bool = false,
                systemDisplaySleepMinutes: Int? = nil, suspended: Bool = false, locked: Bool = false) {
        self.idleSeconds = idleSeconds; self.onExternalPower = onExternalPower
        self.frontAppHoldsDisplay = frontAppHoldsDisplay; self.systemDisplaySleepMinutes = systemDisplaySleepMinutes
        self.suspended = suspended; self.locked = locked
    }
}

extension StandbyPreferences {
    /// The idle check runs this often; the effective threshold leaves room for one check before display sleep.
    public static let idleCheckSeconds: TimeInterval = 15
    public static let minimumIdleSeconds: TimeInterval = 30

    /// Idle seconds after which standby opens. When macOS turns the display off at or before the chosen
    /// time, standby opens shortly before that instead, so it is ever seen.
    public func effectiveIdleSeconds(systemDisplaySleepMinutes: Int?) -> TimeInterval {
        let chosen = TimeInterval(idleMinutes * 60)
        guard let minutes = systemDisplaySleepMinutes, minutes > 0 else { return chosen }
        let beforeSleep = TimeInterval(minutes * 60) - 2 * Self.idleCheckSeconds
        return max(Self.minimumIdleSeconds, min(chosen, beforeSleep))
    }

    /// True when the chosen idle time would otherwise lose the race with macOS display sleep.
    public func displaySleepsFirst(systemDisplaySleepMinutes: Int?) -> Bool {
        guard trigger != .manual, let minutes = systemDisplaySleepMinutes, minutes > 0 else { return false }
        return effectiveIdleSeconds(systemDisplaySleepMinutes: minutes) < TimeInterval(idleMinutes * 60)
    }

    /// The first reason standby cannot open by itself, ignoring how long the user has been idle.
    public func blocker(_ conditions: StandbyConditions) -> StandbyBlocker? {
        if trigger == .manual { return .manual }
        if conditions.suspended { return .suspended }
        if conditions.locked { return .locked }
        if trigger == .idleOnPower && !conditions.onExternalPower { return .onBattery }
        if conditions.frontAppHoldsDisplay { return .frontAppHoldsDisplay }
        return nil
    }

    public func shouldOpen(_ conditions: StandbyConditions) -> Bool {
        blocker(conditions) == nil
            && conditions.idleSeconds >= effectiveIdleSeconds(systemDisplaySleepMinutes: conditions.systemDisplaySleepMinutes)
    }
}

/// One process holding a display-sleep assertion, as reported by `IOPMCopyAssertionsByProcess`.
public struct StandbyAssertionOwner: Equatable, Sendable {
    public var pid: Int32
    public var processName: String
    public init(pid: Int32, processName: String) { self.pid = pid; self.processName = processName }

    /// Standby steps aside only for the app the user was looking at (and its helpers or the WebKit
    /// processes that play its video). Background keep-awake tools such as `caffeinate`, build tools or
    /// Nova's own Keep Awake must not stop standby: it is display content, not sleep.
    public func blocksStandby(ownPID: Int32, frontmostPID: Int32?, frontmostName: String?) -> Bool {
        guard pid != ownPID, let frontmostPID else { return false }
        if pid == frontmostPID { return true }
        if let frontmostName, !frontmostName.isEmpty, processName.hasPrefix(frontmostName) { return true }
        return processName.contains("WebKit") && Self.webKitBrowsers.contains(frontmostName ?? "")
    }

    static let webKitBrowsers: Set<String> = ["Safari", "Safari Technology Preview", "Mail", "Orion"]
}

/// Reads the active "displaysleep" minutes from `pmset -g` output (the documented power settings tool).
public enum PMSetOutput {
    public static func displaySleepMinutes(_ output: String) -> Int? {
        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2, fields[0] == "displaysleep" else { continue }
            return Int(fields[1])
        }
        return nil
    }
}
