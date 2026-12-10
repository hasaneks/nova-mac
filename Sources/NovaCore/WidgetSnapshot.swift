import Foundation

// Shared by the app and the NovaWidgets WidgetKit extension (the extension compiles this file, WidgetSnapshotHome.swift,
// WidgetCommand.swift and PlaceName.swift only, so they stay Foundation-only).

/// The native macOS widgets Nova offers next to its own desktop panels.
public enum NativeWidgetKind: String, Codable, CaseIterable, Sendable {
    case clock, prayer, weather, system, todo, routines
    /// Home: favorites, one chosen device, one chosen room, scenes.
    case home, homeDevice, homeRoom, homeScenes

    /// The WidgetKit `kind` string.
    public var kind: String { "com.limoncreatif.nova.widget." + rawValue }

    public init?(kind: String) {
        let prefix = "com.limoncreatif.nova.widget."
        guard kind.hasPrefix(prefix) else { return nil }
        self.init(rawValue: String(kind.dropFirst(prefix.count)))
    }
}

/// Where the app and the extension meet: the App Group container (team-prefixed, macOS style).
public enum WidgetSharedContainer {
    /// Set per build from `NOVA_APP_GROUP` (see `scripts/generate_project.py`); the default is the upstream team's group.
    public static let groupIdentifier: String = {
        let value = Bundle.main.object(forInfoDictionaryKey: "NovaAppGroup") as? String ?? ""
        return value.isEmpty || value.contains("$(") ? "VZ4UFMNM67.com.limoncreatif.nova" : value
    }()
    public static let snapshotFileName = "widget-snapshot.json"
    public static let commandsDirectoryName = "WidgetCommands"
    /// Posted by the extension (no object, no user info: sandboxed senders may not attach any) after it queues a command.
    public static let commandNotificationName = "com.limoncreatif.nova.widgetCommand"
    /// A snapshot larger than this is not read.
    public static let maxSnapshotBytes = 512 * 1024
    /// Posted by the extension (no object, no user info) when a home widget finds no home section: Nova then
    /// checks which widgets are placed instead of waiting for its next look.
    public static let placementNotificationName = "com.limoncreatif.nova.widgetPlacement"
}

/// Everything the native widgets show, written by the app as one JSON file.
/// A section is nil when Nova has nothing honest to show (no place chosen, provider off, routine disabled).
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var generatedAt: Date
    /// "tr" or "en": the language Nova itself uses.
    public var language: String
    /// A `SceneAccent` raw value (blue, purple, mint, orange).
    public var accent: String
    public var clock: ClockSection
    public var prayer: PrayerSection?
    public var weather: WeatherSection?
    public var system: SystemSection?
    public var todos: TodoSection?
    public var routines: RoutineSection?
    /// Nil while no home widget is placed.
    public var home: HomeSection?

    public init(generatedAt: Date, language: String, accent: String, clock: ClockSection = .init(),
                prayer: PrayerSection? = nil, weather: WeatherSection? = nil, system: SystemSection? = nil,
                todos: TodoSection? = nil, routines: RoutineSection? = nil, home: HomeSection? = nil) {
        version = Self.currentVersion
        self.generatedAt = generatedAt; self.language = language; self.accent = accent; self.clock = clock
        self.prayer = prayer; self.weather = weather; self.system = system; self.todos = todos; self.routines = routines
        self.home = home
    }

    // MARK: Sections

    public struct ClockSection: Codable, Equatable, Sendable {
        public var showSeconds: Bool
        /// Nil follows the language's convention.
        public var use24Hour: Bool?
        /// Time zone identifiers for the world clocks (at most four).
        public var worldZones: [String]
        public init(showSeconds: Bool = false, use24Hour: Bool? = nil, worldZones: [String] = []) {
            self.showSeconds = showSeconds; self.use24Hour = use24Hour; self.worldZones = Array(worldZones.prefix(4))
        }
    }

    public struct PrayerMoment: Codable, Equatable, Sendable {
        /// A `Prayer` raw value (Fajr…Isha) or "sunrise".
        public var name: String
        public var date: Date
        public var isPrayer: Bool { name != Self.sunrise }
        public static let sunrise = "sunrise"
        public init(name: String, date: Date) { self.name = name; self.date = date }
    }

    public struct PrayerSection: Codable, Equatable, Sendable {
        public var placeName: String
        /// The prayer location's zone; times are always shown in it, never in the device or language zone.
        public var timeZoneIdentifier: String
        /// Today's and the following days' times (sunrise included), sorted.
        public var moments: [PrayerMoment]
        public init(placeName: String, timeZoneIdentifier: String, moments: [PrayerMoment]) {
            self.placeName = PlaceName.cleaned(placeName); self.timeZoneIdentifier = timeZoneIdentifier
            self.moments = moments.sorted { $0.date < $1.date }
        }

        public var timeZone: TimeZone? { TimeZone(identifier: timeZoneIdentifier) }

        /// The next prayer (sunrise skipped) within a day.
        public func next(after now: Date) -> PrayerMoment? {
            moments.first { $0.isPrayer && $0.date > now && $0.date.timeIntervalSince(now) < 86_400 }
        }
        public func previous(before now: Date) -> PrayerMoment? { moments.last { $0.isPrayer && $0.date <= now } }

        /// The rows of the day being lived at the location: from the last fajr that has begun (isha after
        /// midnight stays on its day) until the following fajr; the first day before any fajr has begun.
        public func day(at now: Date) -> [PrayerMoment] {
            let fajrs = moments.filter { $0.name == "Fajr" }
            guard let start = fajrs.last(where: { $0.date <= now }) ?? fajrs.first else { return [] }
            let end = fajrs.first { $0.date > start.date }?.date ?? .distantFuture
            return moments.filter { $0.date >= start.date && $0.date < end }
        }

        /// Dates at which the widget must redraw: now and each upcoming time.
        public func timelineDates(from now: Date, limit: Int = 12) -> [Date] {
            [now] + moments.map(\.date).filter { $0 > now }.prefix(max(0, limit - 1))
        }
    }

    public struct WeatherHour: Codable, Equatable, Sendable {
        public var date: Date
        public var temperatureCelsius: Double
        public var symbolName: String
        public init(date: Date, temperatureCelsius: Double, symbolName: String) {
            self.date = date; self.temperatureCelsius = temperatureCelsius; self.symbolName = symbolName
        }
    }

    public struct WeatherSection: Codable, Equatable, Sendable {
        public var city: String
        public var temperatureCelsius: Double
        public var highCelsius: Double?
        public var lowCelsius: Double?
        /// Provider condition id, localized with "weather.condition.<id>".
        public var condition: String
        public var symbolName: String
        public var isDay: Bool
        public var fahrenheit: Bool
        public var updatedAt: Date
        public var expiresAt: Date
        public var hours: [WeatherHour]
        /// The weather location's zone, for the hour labels.
        public var timeZoneIdentifier: String?
        public init(city: String, temperatureCelsius: Double, highCelsius: Double?, lowCelsius: Double?, condition: String,
                    symbolName: String, isDay: Bool, fahrenheit: Bool, updatedAt: Date, expiresAt: Date, hours: [WeatherHour],
                    timeZoneIdentifier: String? = nil) {
            self.timeZoneIdentifier = timeZoneIdentifier
            self.city = city; self.temperatureCelsius = temperatureCelsius; self.highCelsius = highCelsius; self.lowCelsius = lowCelsius
            self.condition = condition; self.symbolName = symbolName; self.isDay = isDay; self.fahrenheit = fahrenheit
            self.updatedAt = updatedAt; self.expiresAt = expiresAt; self.hours = Array(hours.prefix(6))
        }
        /// The reading in the chosen unit, rounded.
        public func display(_ celsius: Double) -> Int { Int((fahrenheit ? celsius * 1.8 + 32 : celsius).rounded()) }
        /// Older than its expiry by more than an hour: the widget marks the update time.
        public func isStale(at now: Date) -> Bool { now.timeIntervalSince(expiresAt) > 3600 }
    }

    public struct SystemSection: Codable, Equatable, Sendable {
        public var cpuPercent: Double?
        public var memoryPercent: Double
        public var batteryPercent: Double?
        public var charging: Bool?
        public var sampledAt: Date
        public init(cpuPercent: Double?, memoryPercent: Double, batteryPercent: Double?, charging: Bool?, sampledAt: Date) {
            func clamp(_ value: Double) -> Double { value.isFinite ? min(100, max(0, value)) : 0 }
            self.cpuPercent = cpuPercent.map(clamp); self.memoryPercent = clamp(memoryPercent)
            self.batteryPercent = batteryPercent.map(clamp); self.charging = charging; self.sampledAt = sampledAt
        }
        /// Readings older than this are shown with their age.
        public static let staleAfter: TimeInterval = 120
        public func isStale(at now: Date) -> Bool { now.timeIntervalSince(sampledAt) > Self.staleAfter }
    }

    public struct TodoEntry: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var title: String
        public var done: Bool
        public var remindAt: Date?
        public init(id: UUID, title: String, done: Bool = false, remindAt: Date? = nil) {
            self.id = id; self.title = title; self.done = done; self.remindAt = remindAt
        }
    }

    public struct TodoSection: Codable, Equatable, Sendable {
        public static let maxItems = 9
        public var openCount: Int
        /// The top open items in list order.
        public var items: [TodoEntry]
        public init(openCount: Int, items: [TodoEntry]) {
            self.openCount = max(0, openCount); self.items = Array(items.prefix(Self.maxItems))
        }
    }

    public enum TimerState: String, Codable, Sendable { case idle, running, paused, finished }

    public struct RoutineTimer: Codable, Equatable, Sendable {
        public var state: TimerState
        /// Set while running.
        public var endDate: Date?
        /// Time left while paused or idle (the full duration when idle).
        public var remaining: TimeInterval
        /// The length of the current period, for progress.
        public var duration: TimeInterval
        public init(state: TimerState, endDate: Date?, remaining: TimeInterval, duration: TimeInterval) {
            self.state = state; self.endDate = state == .running ? endDate : nil
            self.remaining = max(0, remaining); self.duration = max(1, duration)
        }
        public func remaining(at now: Date) -> TimeInterval {
            switch state {
            case .running: max(0, (endDate ?? now).timeIntervalSince(now))
            case .paused, .idle: remaining
            case .finished: 0
            }
        }
        /// Start (or resume) and pause as the app would, for showing a queued tap before Nova applies it.
        public func toggled(at date: Date) -> RoutineTimer {
            switch state {
            case .running: RoutineTimer(state: .paused, endDate: nil, remaining: remaining(at: date), duration: duration)
            case .paused, .idle, .finished:
                RoutineTimer(state: .running, endDate: date.addingTimeInterval(remaining > 0 ? remaining : duration),
                             remaining: remaining > 0 ? remaining : duration, duration: duration)
            }
        }
    }

    public struct PomodoroStatus: Codable, Equatable, Sendable {
        /// A `PomodoroPhase` raw value.
        public var phase: String
        public var completedSessions: Int
        public var timer: RoutineTimer
        public init(phase: String, completedSessions: Int, timer: RoutineTimer) {
            self.phase = phase; self.completedSessions = max(0, completedSessions); self.timer = timer
        }
    }

    public struct RoutineSection: Codable, Equatable, Sendable {
        /// Nil while the routine is off in Nova.
        public var pomodoro: PomodoroStatus?
        public var water: RoutineTimer?
        public init(pomodoro: PomodoroStatus?, water: RoutineTimer?) { self.pomodoro = pomodoro; self.water = water }
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey { case version, generatedAt, language, accent, clock, prayer, weather, system, todos, routines, home }

    /// One unreadable section drops only that section.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        language = (try? c.decode(String.self, forKey: .language)) ?? "en"
        accent = (try? c.decode(String.self, forKey: .accent)) ?? "blue"
        clock = (try? c.decode(ClockSection.self, forKey: .clock)) ?? .init()
        prayer = try? c.decodeIfPresent(PrayerSection.self, forKey: .prayer)
        weather = try? c.decodeIfPresent(WeatherSection.self, forKey: .weather)
        system = try? c.decodeIfPresent(SystemSection.self, forKey: .system)
        todos = try? c.decodeIfPresent(TodoSection.self, forKey: .todos)
        routines = try? c.decodeIfPresent(RoutineSection.self, forKey: .routines)
        home = try? c.decodeIfPresent(HomeSection.self, forKey: .home)
    }

    public enum Decoded: Equatable, Sendable {
        case snapshot(WidgetSnapshot)
        /// Written by a newer Nova; the widget asks for an update instead of guessing.
        case newerVersion(Int)
        case unreadable
    }

    private struct Header: Decodable { var version: Int }

    public static func decode(_ data: Data) -> Decoded {
        guard data.count <= WidgetSharedContainer.maxSnapshotBytes else { return .unreadable }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        guard let header = try? decoder.decode(Header.self, from: data), header.version >= 1 else { return .unreadable }
        guard header.version <= currentVersion else { return .newerVersion(header.version) }
        guard let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) else { return .unreadable }
        return .snapshot(snapshot)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970; encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    // MARK: Changes

    /// The widget kinds whose content differs from `old` (all of them when there is no old snapshot or the
    /// language or accent changed). `generatedAt` alone never counts.
    public func changedKinds(from old: WidgetSnapshot?) -> Set<NativeWidgetKind> {
        guard let old, old.language == language, old.accent == accent, old.version == version else { return Set(NativeWidgetKind.allCases) }
        var kinds = Set<NativeWidgetKind>()
        if old.clock != clock { kinds.insert(.clock) }
        if old.prayer != prayer { kinds.insert(.prayer) }
        if old.weather != weather { kinds.insert(.weather) }
        if old.system != system { kinds.insert(.system) }
        if old.todos != todos { kinds.insert(.todo) }
        if old.routines != routines { kinds.insert(.routines) }
        switch (old.home, home) {
        case (nil, nil): break
        case (let before?, let now?):
            // A heartbeat alone counts only every `heartbeat`, so a healthy widget never reads "not current".
            if !now.hasSameContent(as: before) || now.updatedAt.timeIntervalSince(before.updatedAt) >= HomeSection.heartbeat
                || now.updatedAt < before.updatedAt {
                kinds.formUnion(NativeWidgetKind.homeKinds)
            }
        default: kinds.formUnion(NativeWidgetKind.homeKinds)
        }
        return kinds
    }

    // MARK: Queued taps

    /// Shows taps the app has not applied yet (commands issued after this snapshot was written), so a check
    /// or start reads at once even when Nova picks the command up a moment later.
    public func applying(_ commands: [WidgetCommand]) -> WidgetSnapshot {
        var copy = self
        for command in commands.sorted(by: { $0.issuedAt < $1.issuedAt }) where command.issuedAt > generatedAt {
            switch command.action {
            case .toggleTodo(let id):
                guard var todos = copy.todos, let index = todos.items.firstIndex(where: { $0.id == id }) else { continue }
                todos.items[index].done.toggle()
                todos.openCount = max(0, todos.openCount + (todos.items[index].done ? -1 : 1))
                copy.todos = todos
            case .toggleRoutine(.pomodoro):
                if let timer = copy.routines?.pomodoro?.timer { copy.routines?.pomodoro?.timer = timer.toggled(at: command.issuedAt) }
            case .toggleRoutine(.water):
                if let water = copy.routines?.water { copy.routines?.water = water.toggled(at: command.issuedAt) }
            case .toggleHome(let id), .activateHomeScene(let id):
                // Only marked: the device's state is shown once Nova has read it back, never guessed.
                copy.home?.markPending(id)
            }
        }
        return copy
    }
}
