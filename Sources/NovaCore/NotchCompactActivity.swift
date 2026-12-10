import Foundation

/// The running routine that may claim the compact wings.
public struct NotchRoutineSalience: Equatable, Sendable {
    public var kind: RoutineKind
    public var remainingSeconds: TimeInterval
    /// Eye rest in progress or the routine's reminder is on screen.
    public var alerting: Bool
    public var now: Date
    public init(kind: RoutineKind, remainingSeconds: TimeInterval, alerting: Bool = false, now: Date) {
        self.kind = kind; self.remainingSeconds = remainingSeconds; self.alerting = alerting; self.now = now
    }

    /// Seconds before the end that a long-running routine stays in the wings.
    public static let finalStretch: TimeInterval = 60
    /// Seconds between pulse starts, aligned to the wall clock.
    public static let pulseInterval: TimeInterval = 300
    /// Pulse length at the start of every interval.
    public static let pulseSeconds = 4

    /// User-started, short routines (pomodoro, breathing) are always salient. Long-running ones
    /// (eye rest, water) only near their end, while resting or alerting, or in a brief pulse every five minutes.
    public func showsWings(_ mode: NotchRoutineWings) -> Bool {
        guard mode == .pulse else { return true }
        switch kind {
        case .pomodoro, .breathing, .focus: return true
        case .eye, .water:
            if alerting { return true }
            if remainingSeconds.isFinite, remainingSeconds <= Self.finalStretch { return true }
            guard let phase else { return false }
            return phase < Double(Self.pulseSeconds)
        }
    }

    /// When `showsWings` may next change on its own: the pulse starts or ends, or the final stretch begins.
    /// Nil when nothing time-based changes (always mode, short routines, malformed clock).
    public func nextWingsChange(_ mode: NotchRoutineWings) -> Date? {
        guard mode == .pulse, kind == .eye || kind == .water, let phase else { return nil }
        let pulse = Double(Self.pulseSeconds)
        var wait = phase < pulse ? pulse - phase : Self.pulseInterval - phase
        if remainingSeconds.isFinite, remainingSeconds > Self.finalStretch {
            wait = min(wait, remainingSeconds - Self.finalStretch)
        }
        return now.addingTimeInterval(wait)
    }

    /// Seconds into the current pulse interval.
    private var phase: TimeInterval? {
        let seconds = now.timeIntervalSince1970
        guard seconds.isFinite else { return nil }
        let phase = seconds.truncatingRemainder(dividingBy: Self.pulseInterval)
        return phase < 0 ? phase + Self.pulseInterval : phase
    }
}

/// What the collapsed notch shows beside the camera. Ongoing activity (a salient routine,
/// playing music, a running download) owns the wings; alerts become the primary only when nothing is ongoing.
/// Keep awake is the quietest: it shows only when nothing else claims the wings.
public struct NotchCompactActivity: Equatable, Sendable {
    public enum Primary: Equatable, Sendable { case routine, music, download, health, agent, keepAwake }
    public enum Alert: Equatable, Sendable { case health, agent }

    public let primary: Primary?
    /// Alerts other than the primary, most urgent first.
    public let alerts: [Alert]
    public var isEmpty: Bool { primary == nil }

    /// The hover peek keeps a loaded, paused track under the cursor. Only keep awake is quieter than it,
    /// so a stop control never replaces the play control between two taps.
    public func peeksPausedTrack(musicEnabled: Bool, trackLoaded: Bool) -> Bool {
        musicEnabled && trackLoaded && (primary == nil || primary == .keepAwake)
    }

    public init(enabled: [NotchContent], routineRunning: Bool, musicPlaying: Bool,
                healthDown: Bool, agentAwaiting: Bool, keepAwake: Bool = false, downloading: Bool = false) {
        self.init(enabled: enabled, routineSalient: routineRunning, musicPlaying: musicPlaying,
                  healthDown: healthDown, agentAwaiting: agentAwaiting, keepAwake: keepAwake, downloading: downloading)
    }

    public init(enabled: [NotchContent], routine: NotchRoutineSalience?, wings: NotchRoutineWings,
                musicPlaying: Bool, healthDown: Bool, agentAwaiting: Bool, keepAwake: Bool = false, downloading: Bool = false) {
        self.init(enabled: enabled, routineSalient: routine?.showsWings(wings) ?? false, musicPlaying: musicPlaying,
                  healthDown: healthDown, agentAwaiting: agentAwaiting, keepAwake: keepAwake, downloading: downloading)
    }

    /// Keep awake ignores `enabled`: a user-started hold stays visible even with its module hidden.
    /// `downloading` is already gated by its own preference (`NotchPreferences.downloadActivity`).
    private init(enabled: [NotchContent], routineSalient: Bool, musicPlaying: Bool,
                 healthDown: Bool, agentAwaiting: Bool, keepAwake: Bool, downloading: Bool) {
        let routine = enabled.contains(.routines) && routineSalient
        let music = enabled.contains(.music) && musicPlaying
        var alerts: [Alert] = []
        if enabled.contains(.health) && healthDown { alerts.append(.health) }
        if enabled.contains(.ai) && agentAwaiting { alerts.append(.agent) }
        if routine { primary = .routine }
        else if music { primary = .music }
        else if downloading { primary = .download }
        else if let first = alerts.first {
            primary = first == .health ? .health : .agent
            alerts.removeFirst()
        } else if keepAwake { primary = .keepAwake }
        else { primary = nil }
        self.alerts = alerts
    }
}

/// Software dimming through the display's gamma transfer table. It darkens the picture;
/// it is not the panel's backlight or DDC brightness.
public enum DisplayDimming {
    public static let maximumLevel = 0.8
    public static let menuSteps: [Double] = [0, 0.2, 0.4, 0.6, 0.8]

    public static func clamped(_ level: Double) -> Double {
        guard level.isFinite else { return 0 }
        return min(maximumLevel, max(0, level))
    }

    /// Scales an original transfer table toward black; level 0 returns it unchanged.
    public static func scaled(_ table: [Float], level: Double) -> [Float] {
        let factor = Float(1 - clamped(level))
        return table.map { min(1, max(0, $0 * factor)) }
    }

    public enum Side: Equatable, Sendable { case left, right }

    /// Display labels for the brightness list. macOS numbers same-model screens ("SAMSUNG (1)", "SAMSUNG (2)");
    /// exactly two side by side become the model name with a left / right side. Anything else keeps its name.
    public static func labels(names: [String], minX: [Double]) -> [(name: String, side: Side?)] {
        let bases = names.map(baseName)
        return names.indices.map { index in
            let peers = bases.indices.filter { bases[$0] == bases[index] }
            guard peers.count == 2, minX.count == names.count else { return (names[index], nil) }
            let other = peers.first { $0 != index }!
            guard minX[index] != minX[other] else { return (names[index], nil) }
            return (bases[index], minX[index] < minX[other] ? .left : .right)
        }
    }

    /// "SAMSUNG (2)" -> "SAMSUNG".
    static func baseName(_ name: String) -> String {
        guard name.hasSuffix(")"), let open = name.lastIndex(of: "(") else { return name }
        let digits = name[name.index(after: open)..<name.index(before: name.endIndex)]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return name }
        return String(name[..<open]).trimmingCharacters(in: .whitespaces)
    }
}
