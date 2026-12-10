import AppIntents
import Foundation
import WidgetKit

// Home widget intents. Taps queue a command for Nova (like the to-do and routine taps); the pickers read the
// device catalog Nova wrote into the snapshot, since the extension has no network and no access to the devices.

// MARK: - Taps

/// Toggles one home tile (a cover that is moving stops). Nova checks the device's capabilities before sending.
struct ToggleHomeDeviceIntent: AppIntent {
    static let title: LocalizedStringResource = "widgetkit.intent.toggleHome"
    static let isDiscoverable = false

    /// The tile's opaque ID.
    @Parameter(title: "widgetkit.home.device")
    var tileID: String

    init() {}
    init(tileID: String) { self.tileID = tileID }

    func perform() async throws -> some IntentResult {
        guard HomeIntentID.isValid(tileID) else { return .result() }
        try SharedStore.enqueue(.toggleHome(tileID))
        return .result()
    }
}

/// Runs a scene or script.
struct ActivateHomeSceneIntent: AppIntent {
    static let title: LocalizedStringResource = "widgetkit.intent.activateScene"
    static let isDiscoverable = false

    @Parameter(title: "widgetkit.home.scenes")
    var tileID: String

    init() {}
    init(tileID: String) { self.tileID = tileID }

    func perform() async throws -> some IntentResult {
        guard HomeIntentID.isValid(tileID) else { return .result() }
        try SharedStore.enqueue(.activateHomeScene(tileID))
        return .result()
    }
}

enum HomeIntentID {
    /// Tile IDs are 32 hex characters.
    static func isValid(_ id: String) -> Bool { id.count == 32 && id.allSatisfy(\.isHexDigit) }
}

// MARK: - Device picker

/// A favorite as the widget's device picker lists it: name, room and symbol only (kind and symbol in private mode).
struct HomeDeviceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "widgetkit.home.device"
    static let defaultQuery = HomeDeviceQuery()

    var id: String
    var title: String
    var subtitle: String?
    var symbol: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: subtitle.map { "\($0)" }, image: .init(systemName: symbol))
    }
}

struct HomeDeviceQuery: EntityQuery {
    init() {}

    /// A saved choice Nova no longer lists stays selected, so the widget can say the device is gone.
    func entities(for identifiers: [String]) async throws -> [HomeDeviceEntity] {
        let known = Self.all()
        return identifiers.map { id in
            known.first { $0.id == id } ?? HomeDeviceEntity(id: id, title: Self.text("widgetkit.home.noDevice"), symbol: "questionmark.square.dashed")
        }
    }

    func suggestedEntities() async throws -> [HomeDeviceEntity] { Self.all() }

    static func text(_ key: String) -> String {
        if case .ready(let snapshot) = SharedStore.load() { return WidgetText(language: snapshot.language)(key) }
        return WidgetText(language: nil)(key)
    }

    static func all() -> [HomeDeviceEntity] {
        guard case .ready(let snapshot) = SharedStore.load(), let home = snapshot.home else { return [] }
        return entities(home, text: WidgetText(language: snapshot.language))
    }

    /// In private mode names are not in the snapshot: "Light", "Light 2" by kind.
    static func entities(_ home: WidgetSnapshot.HomeSection, text: WidgetText) -> [HomeDeviceEntity] {
        var counts: [String: Int] = [:]
        return home.catalog.map { item in
            counts[item.kind, default: 0] += 1
            let kindName = text(HomeKindText.key(item.kind))
            let n = counts[item.kind] ?? 1
            let title = item.name.isEmpty ? (n > 1 ? "\(kindName) \(n)" : kindName) : item.name
            return HomeDeviceEntity(id: item.id, title: title, subtitle: item.room, symbol: item.symbol)
        }
    }
}

/// Picks the device of a single-device widget.
struct SelectHomeDeviceIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "widgetkit.home.chooseDevice"

    @Parameter(title: "widgetkit.home.device")
    var device: HomeDeviceEntity?

    init() {}
}

// MARK: - Room picker

struct HomeRoomEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "widgetkit.home.room"
    static let defaultQuery = HomeRoomQuery()

    /// The room's name, as Nova reads it from the provider.
    var id: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)", image: .init(systemName: "sofa.fill")) }
}

struct HomeRoomQuery: EntityQuery {
    init() {}

    /// A room no longer listed stays selected; the widget then shows it has no devices.
    func entities(for identifiers: [String]) async throws -> [HomeRoomEntity] { identifiers.map(HomeRoomEntity.init(id:)) }

    func suggestedEntities() async throws -> [HomeRoomEntity] {
        guard case .ready(let snapshot) = SharedStore.load(), let home = snapshot.home else { return [] }
        return home.rooms.map(HomeRoomEntity.init(id:))
    }
}

struct SelectHomeRoomIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "widgetkit.home.chooseRoom"

    @Parameter(title: "widgetkit.home.room")
    var room: HomeRoomEntity?

    init() {}
}

// MARK: - Timelines

/// A home widget's entry: the snapshot as of its date (queued taps applied) and the configured device or room.
struct HomeEntry: TimelineEntry, Sendable {
    let base: NovaEntry
    var selection: String?
    var date: Date { base.date }
}

enum HomeTimeline {
    /// Redraws when a queued tap expires (its pending mark goes) and when the tiles turn "not current"; Nova
    /// reloads on every change in between.
    static func entries(now: Date = Date()) -> (entries: [NovaEntry], refresh: Date) {
        let state = SharedStore.load(now: now)
        var dates = [now]
        if case .ready(let snapshot) = state {
            if let home = snapshot.home {
                if [.ok, .stale].contains(home.status), home.staleDate > now { dates.append(home.staleDate) }
                let expiries = SharedStore.pendingCommands(now: now).compactMap { command -> Date? in
                    switch command.action {
                    case .toggleHome, .activateHomeScene: command.issuedAt.addingTimeInterval(command.maxAge + 1)
                    default: nil
                    }
                }
                if let first = expiries.min(), first > now { dates.append(first) }
            } else {
                // Nova writes the home section only for placed home widgets: tell it one is here.
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name(WidgetSharedContainer.placementNotificationName), object: nil, userInfo: nil,
                    deliverImmediately: true)
            }
        }
        let entries = dates.sorted().map { NovaEntry(date: $0, state: $0 == now ? state : SharedStore.load(now: $0)) }
        return (entries, now.addingTimeInterval(1800))
    }
}

struct HomeDeviceProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> HomeEntry { HomeEntry(base: NovaEntry(date: Date(), state: .missing)) }

    func snapshot(for configuration: SelectHomeDeviceIntent, in context: Context) async -> HomeEntry {
        HomeEntry(base: NovaEntry(date: Date(), state: SharedStore.load()), selection: configuration.device?.id)
    }

    func timeline(for configuration: SelectHomeDeviceIntent, in context: Context) async -> Timeline<HomeEntry> {
        let plan = HomeTimeline.entries()
        return Timeline(entries: plan.entries.map { HomeEntry(base: $0, selection: configuration.device?.id) }, policy: .after(plan.refresh))
    }
}

struct HomeRoomProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> HomeEntry { HomeEntry(base: NovaEntry(date: Date(), state: .missing)) }

    func snapshot(for configuration: SelectHomeRoomIntent, in context: Context) async -> HomeEntry {
        HomeEntry(base: NovaEntry(date: Date(), state: SharedStore.load()), selection: configuration.room?.id)
    }

    func timeline(for configuration: SelectHomeRoomIntent, in context: Context) async -> Timeline<HomeEntry> {
        let plan = HomeTimeline.entries()
        return Timeline(entries: plan.entries.map { HomeEntry(base: $0, selection: configuration.room?.id) }, policy: .after(plan.refresh))
    }
}

/// Singular kind names, for private mode and VoiceOver.
enum HomeKindText {
    static let kinds: Set<String> = ["light", "switch", "plug", "fan", "cover", "climate", "sensor", "binarySensor", "scene",
                                     "script", "media", "lock"]
    static func key(_ kind: String) -> String { kinds.contains(kind) ? "widgetkit.home.kind." + kind : "widgetkit.home.device" }
}
