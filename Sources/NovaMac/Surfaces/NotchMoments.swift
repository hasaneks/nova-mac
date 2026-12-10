import Foundation
import Observation

/// One short notch appearance: a HUD change, a device event, an AI or routine notice.
struct NotchMoment: Identifiable, Equatable, MomentQueueItem {
    enum Kind: String, Equatable {
        case hud, device, music, ai, routine, health, general

        /// How long the moment stays in the notch.
        var duration: Duration {
            switch self {
            case .hud: .milliseconds(1500)
            case .device, .music: .seconds(3)
            case .ai: .seconds(4)
            case .routine, .health, .general: .seconds(6)
            }
        }
        /// Higher shows first. Direct feedback (HUD) wins; outages beat routine reminders.
        var priority: Int {
            switch self {
            case .hud: 4
            case .health: 3
            case .ai, .routine: 2
            case .device, .music, .general: 1
            }
        }
        /// Best guess for callers that only pass a symbol.
        static func inferred(symbol: String) -> Kind {
            switch symbol {
            case "timer", "eye", "wind", "drop": .routine
            case "sparkles": .ai
            case "waveform.path.ecg": .health
            case "headphones", "airpods", "airpodspro", "airpodsmax", "beats.headphones", "speaker.wave.2", "hifispeaker":
                .device
            default: .general
            }
        }
    }

    let id = UUID()
    var kind: Kind
    /// What the moment is about; a newer moment replaces only the one with the same key.
    var key: String?
    var symbol: String
    /// Optional artwork or app image; the row falls back to the symbol.
    var imageData: Data?
    /// Asset-catalog mark (an AI tool's logo) drawn instead of the symbol.
    var assetName: String?
    var title: String
    var text: String
    /// Non-sensitive line shown instead of `text` while the notch hides sensitive data.
    var privateText: String?
    /// 0…1 level for HUD and device moments (volume, brightness, battery).
    var level: Double?
    var tone: Tone
    /// Device and power events draw their own animated rows.
    var event: Event?
    var duration: Duration
    var priority: Int
    /// What a click on the peeking moment does instead of opening the panel.
    var action: Action?

    enum Action: Equatable {
        /// Asks for the Accessibility grant the volume HUD needs.
        case allowAccessibility
    }

    /// Keyless moments share one slot per kind.
    var slot: String { key ?? "kind:" + kind.rawValue }

    /// Accent for HUD and device moments.
    enum Tone: Equatable { case neutral, positive, caution, warning }

    /// A Bluetooth link or the charger; `from` is the battery level the fill starts at.
    enum Event: Equatable {
        case connected, disconnected
        case charging(from: Double?)
        case full
    }

    init(kind: Kind, key: String? = nil, symbol: String, imageData: Data? = nil, assetName: String? = nil, title: String,
         text: String, privateText: String? = nil, level: Double? = nil, tone: Tone = .neutral,
         event: Event? = nil, duration: Duration? = nil, priority: Int? = nil, action: Action? = nil) {
        self.kind = kind; self.symbol = symbol; self.imageData = imageData; self.assetName = assetName
        self.title = title; self.text = text; self.privateText = privateText; self.level = level; self.tone = tone
        self.event = event; self.action = action
        self.duration = duration ?? kind.duration
        self.priority = priority ?? kind.priority
        self.key = key ?? {
            switch kind {
            case .hud: Key.hud
            case .device: Key.device(title)
            case .music: Key.music
            default: nil
            }
        }()
    }

    /// Stable keys for what a moment is about.
    enum Key {
        static let hud = "hud"
        static let prayer = "prayer"
        static let music = "music"
        static let aiPrefix = "ai:"
        static let healthPrefix = "health:"
        static func ai(_ sessionID: String) -> String { aiPrefix + sessionID }
        static func routine(_ kind: RoutineKind) -> String { "routine:" + kind.rawValue }
        static func health(_ endpointID: UUID) -> String { healthPrefix + endpointID.uuidString }
        static func device(_ name: String) -> String { "device:" + name }
    }
}

/// Shows notch moments one at a time by priority (`MomentQueueState`) and times each one.
@MainActor @Observable
final class NotchMomentQueue {
    private(set) var state = MomentQueueState<NotchMoment>()
    var current: NotchMoment? { state.current }
    var pending: [NotchMoment] { state.pending }
    /// Mirrors the visible moment into the store's legacy notice properties.
    @ObservationIgnored var onPresent: ((NotchMoment?) -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var countdown: MomentCountdown?
    /// An open notch panel holds the visible moment (it shows as a header strip there).
    @ObservationIgnored private(set) var held = false

    func enqueue(_ moment: NotchMoment) { mutate { $0.enqueue(moment) } }

    /// Ends the visible moment early and shows the next one.
    func dismissCurrent() { mutate { $0.advance() } }

    /// Changes the queued moment of `key` in place; the visible one keeps its row and its timer.
    @discardableResult func update(key: String, _ change: (inout NotchMoment) -> Void) -> Bool {
        let updated = state.update(slot: key, change)
        if updated, state.current?.key == key { onPresent?(state.current) }
        return updated
    }

    /// Withdraws a stale moment (snoozed routine, resolved approval, recovered endpoint).
    func remove(key: String) { mutate { $0.removeAll { $0.key == key } } }

    func removeAll(where predicate: (NotchMoment) -> Bool) { mutate { $0.removeAll(where: predicate) } }

    func clear() { mutate { $0.removeAll() } }

    /// Stops the visible moment's time while held and continues it with what was left on release.
    func setHeld(_ value: Bool) {
        guard held != value else { return }
        held = value
        let now = Self.clock()
        // A volume or brightness step is direct feedback; it never waits for the panel.
        if value, state.current?.kind != .hud { countdown?.hold(at: now) } else { countdown?.release(at: now) }
        schedule()
    }

    private func mutate(_ change: (inout MomentQueueState<NotchMoment>) -> Void) {
        let before = state.current?.id
        change(&state)
        guard state.current?.id != before else { return }
        onPresent?(state.current)
        countdown = state.current.map { moment in
            let parts = moment.duration.components
            let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            return MomentCountdown(duration: seconds, now: Self.clock(), held: held && moment.kind != .hud)
        }
        schedule()
    }

    private func schedule() {
        timer?.cancel(); timer = nil
        guard let id = state.current?.id, let countdown, !countdown.isHeld else { return }
        let left = countdown.remaining(at: Self.clock())
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled, let self, self.state.current?.id == id else { return }
            self.mutate { $0.advance() }
        }
    }

    private static func clock() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
}
