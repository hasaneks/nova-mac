import Foundation

public enum Theme: String, Codable, CaseIterable, Sendable { case system, light, dark, matte }
public enum AppLanguage: String, Codable, CaseIterable, Sendable { case system, tr, en }
public enum WidgetPresentation: String, Codable, CaseIterable, Sendable { case card, floating }
public enum WidgetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case clock, note, system, health, prayer, weather, music, ai, pomodoro, eye, breathing, water
    /// Home Assistant favorites; added after the first release. Builds from before `DisplayLayout` skipped unknown
    /// kinds cannot read a layout holding one; later builds drop just the kinds they do not know.
    case home
    public var id: String { rawValue }
    public var symbol: String {
        switch self {
        case .clock: "clock"
        case .note: "note.text"
        case .system: "cpu"
        case .health: "waveform.path.ecg"
        case .prayer: "moon.stars"
        case .weather: "cloud.sun"
        case .music: "music.note"
        case .ai: "sparkles"
        case .pomodoro: "timer"
        case .eye: "eye"
        case .breathing: "wind"
        case .water: "drop"
        case .home: "house.fill"
        }
    }
}

public struct WidgetInstance: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: WidgetKind
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var text: String
    public var opacity: Double
    public var theme: Theme?
    public var presentation: WidgetPresentation
    public var noteSource: NoteSource
    public var appleNoteID: String?
    public var clock: ClockPreferences
    /// Visual style id from `WidgetStyleCatalog`; nil means the family default.
    public var style: String?
    public init(id: UUID = UUID(), kind: WidgetKind, x: Double = 0.08, y: Double = 0.1,
                width: Double = 0.28, height: Double = 0.25, text: String = "", opacity: Double = 1, theme: Theme? = nil, presentation: WidgetPresentation? = nil, noteSource: NoteSource = .nova, appleNoteID: String? = nil, clock: ClockPreferences = .init(), style: String? = nil) {
        self.id = id; self.kind = kind; self.x = x; self.y = y
        self.width = width; self.height = height; self.text = text; self.opacity = opacity; self.theme = theme
        self.presentation = presentation ?? (kind == .clock ? .floating : .card)
        self.noteSource = noteSource; self.appleNoteID = appleNoteID
        self.clock = clock
        self.style = style
        constrain()
    }
    private enum CodingKeys: String, CodingKey { case id, kind, x, y, width, height, text, opacity, theme, presentation, noteSource, appleNoteID, clock, style }
    public init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        id = try v.decode(UUID.self, forKey: .id); kind = try v.decode(WidgetKind.self, forKey: .kind)
        x = try v.decode(Double.self, forKey: .x); y = try v.decode(Double.self, forKey: .y)
        width = try v.decode(Double.self, forKey: .width); height = try v.decode(Double.self, forKey: .height)
        text = try v.decode(String.self, forKey: .text); opacity = try v.decode(Double.self, forKey: .opacity)
        // Values from a newer version fall back to their defaults instead of dropping the widget.
        theme = try? v.decodeIfPresent(Theme.self, forKey: .theme)
        presentation = (try? v.decodeIfPresent(WidgetPresentation.self, forKey: .presentation)) ?? .card
        noteSource = (try? v.decodeIfPresent(NoteSource.self, forKey: .noteSource)) ?? .nova
        appleNoteID = try v.decodeIfPresent(String.self, forKey: .appleNoteID)
        clock = v.contains(.clock) ? try v.decode(ClockPreferences.self, forKey: .clock) : .init()
        // Unknown styles from a newer version fall back to the family default instead of failing.
        style = (try? v.decodeIfPresent(String.self, forKey: .style)).flatMap { WidgetStyleCatalog.isValid($0, for: kind) ? $0 : nil }
        if let appleNoteID, appleNoteID.count > 512 || appleNoteID.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) { throw DocumentError.invalid }
        constrain()
    }
    public mutating func constrain() {
        width = min(1, max(0.12, width.isFinite ? width : 0.28))
        height = min(1, max(0.12, height.isFinite ? height : 0.25))
        x = min(1 - width, max(0, x.isFinite ? x : 0))
        y = min(1 - height, max(0, y.isFinite ? y : 0))
        opacity = min(1, max(0.2, opacity.isFinite ? opacity : 1))
    }
}

public struct DisplayLayout: Codable, Equatable, Sendable {
    public var widgets: [WidgetInstance]
    public var privacyEnabled: Bool
    /// Widget entries this build cannot read (a kind from a newer version, a malformed entry), kept as raw JSON
    /// and written back unchanged so a save here does not erase them. They are never shown or validated.
    var unreadableWidgets: [JSONValue] = []
    /// At most this many unreadable entries are kept.
    static let unreadableLimit = 100
    public init(widgets: [WidgetInstance] = [], privacyEnabled: Bool = false) {
        self.widgets = widgets; self.privacyEnabled = privacyEnabled
    }
    private enum CodingKeys: String, CodingKey { case widgets, privacyEnabled }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // A widget this build cannot read drops from view alone instead of making the whole document unreadable,
        // and is kept for writing back. Values that decode but break a rule still fail.
        let entries = try values.decode([LenientWidget].self, forKey: .widgets)
        widgets = entries.compactMap(\.widget)
        unreadableWidgets = Array(entries.compactMap(\.raw).prefix(Self.unreadableLimit))
        privacyEnabled = try values.decodeIfPresent(Bool.self, forKey: .privacyEnabled) ?? false
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        var list = values.nestedUnkeyedContainer(forKey: .widgets)
        for widget in widgets { try list.encode(widget) }
        for entry in unreadableWidgets { try list.encode(entry) }
        try values.encode(privacyEnabled, forKey: .privacyEnabled)
    }
    private struct LenientWidget: Decodable {
        var widget: WidgetInstance?
        var raw: JSONValue?
        init(from decoder: Decoder) throws {
            do { widget = try WidgetInstance(from: decoder) } catch is DecodingError {
                widget = nil
                raw = try? JSONValue(from: decoder)
            }
        }
    }
    public static let initial: DisplayLayout =
        .init(widgets: [
            .init(kind: .clock, x: 0.06, y: 0.08, width: 0.4, height: 0.27),
            .init(kind: .note, x: 0.62, y: 0.58, width: 0.3, height: 0.3)
        ])
}

public struct Mode: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var nameKey: String?
    public var theme: Theme
    public var scenes: [Scene]
    public var selectedSceneID: UUID
    public var accent: String
    public var sceneCycle: SceneCyclePreferences
    public init(id: UUID = UUID(), name: String = "", nameKey: String? = nil,
                theme: Theme = .system, layouts: [String: DisplayLayout] = [:], accent: String = "blue",
                scenes: [Scene]? = nil, selectedSceneID: UUID? = nil, sceneCycle: SceneCyclePreferences = .init()) {
        self.sceneCycle = sceneCycle
        self.id = id; self.name = name; self.nameKey = nameKey; self.theme = theme; self.accent = accent
        self.scenes = scenes ?? [.init(id: id, layouts: layouts,
                                      appearance: .init(accent: SceneAccent(rawValue: accent) ?? .blue))]
        self.selectedSceneID = selectedSceneID ?? self.scenes.first?.id ?? id
    }
    private var selectedSceneIndex: Int {
        guard let index = scenes.firstIndex(where: { $0.id == selectedSceneID }) else {
            preconditionFailure("Mode must contain its selected scene; validate before use")
        }
        return index
    }
    public var currentScene: Scene {
        get { scenes[selectedSceneIndex] }
        set {
            scenes[selectedSceneIndex] = newValue
            selectedSceneID = newValue.id
        }
    }
    public var layouts: [String: DisplayLayout] {
        get { currentScene.layouts }
        set { scenes[selectedSceneIndex].layouts = newValue }
    }
    private enum CodingKeys: String, CodingKey {
        case id, name, nameKey, theme, layouts, accent, scenes, selectedSceneID, sceneCycle
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        nameKey = try values.decodeIfPresent(String.self, forKey: .nameKey)
        theme = try values.decode(Theme.self, forKey: .theme)
        accent = try values.decode(String.self, forKey: .accent)
        sceneCycle = try values.decodeIfPresent(SceneCyclePreferences.self, forKey: .sceneCycle) ?? .init()
        if values.contains(.scenes) {
            scenes = try values.decode([Scene].self, forKey: .scenes)
            guard let selection = try values.decodeIfPresent(UUID.self, forKey: .selectedSceneID) else {
                throw DocumentError.invalid
            }
            selectedSceneID = selection
        } else {
            let legacyLayouts = try values.decode([String: DisplayLayout].self, forKey: .layouts)
            scenes = [.init(id: id, layouts: legacyLayouts,
                            appearance: .init(accent: SceneAccent(rawValue: accent) ?? .blue))]
            selectedSceneID = id
        }
        try validate()
    }
    public func encode(to encoder: Encoder) throws {
        var checked = self
        try checked.validate()
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(checked.id, forKey: .id)
        try values.encode(checked.name, forKey: .name)
        try values.encodeIfPresent(checked.nameKey, forKey: .nameKey)
        try values.encode(checked.theme, forKey: .theme)
        try values.encode(checked.accent, forKey: .accent)
        try values.encode(checked.sceneCycle, forKey: .sceneCycle)
        try values.encode(checked.scenes, forKey: .scenes)
        try values.encode(checked.selectedSceneID, forKey: .selectedSceneID)
        try values.encode(checked.layouts, forKey: .layouts)
    }
    public mutating func validate() throws {
        try sceneCycle.validate()
        guard name.count <= 100, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (nameKey?.count ?? 0) <= 256, !scenes.isEmpty, scenes.count <= 100,
              Set(scenes.map(\.id)).count == scenes.count,
              scenes.contains(where: { $0.id == selectedSceneID }) else { throw DocumentError.invalid }
        for index in scenes.indices { try scenes[index].validate() }
    }
}

public struct AppearancePreferences: Codable, Equatable, Sendable {
    public var language: AppLanguage = .system
    public var notchEnabled: Bool = false
    public var desktopEnabled: Bool = false
    public var showSeconds: Bool = false
    public var pomodoroEnabled: Bool = false
    public var eyeEnabled: Bool = false
    public var breathingEnabled: Bool = false
    public var waterEnabled: Bool = false
    /// Nova's desktop widgets step aside when a macOS widget covers them.
    public var avoidNativeWidgets: Bool = true
    public init() {}
    private enum CodingKeys: String, CodingKey { case language, notchEnabled, desktopEnabled, showSeconds, pomodoroEnabled, eyeEnabled, breathingEnabled, waterEnabled, avoidNativeWidgets }
    public init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        language = try v.decode(AppLanguage.self, forKey: .language)
        notchEnabled = try v.decode(Bool.self, forKey: .notchEnabled)
        desktopEnabled = try v.decode(Bool.self, forKey: .desktopEnabled)
        showSeconds = try v.decode(Bool.self, forKey: .showSeconds)
        pomodoroEnabled = try v.decode(Bool.self, forKey: .pomodoroEnabled)
        eyeEnabled = try v.decode(Bool.self, forKey: .eyeEnabled)
        breathingEnabled = try v.decode(Bool.self, forKey: .breathingEnabled)
        waterEnabled = v.contains(.waterEnabled) ? try v.decode(Bool.self, forKey: .waterEnabled) : false
        avoidNativeWidgets = (try? v.decodeIfPresent(Bool.self, forKey: .avoidNativeWidgets)) ?? true
    }
}

public struct NovaDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var modes: [Mode]
    public var preferences: AppearancePreferences
    public var prayer: PrayerPreferences
    public var routines: RoutinePreferences
    public var healthEndpoints: [HealthEndpoint]
    public var healthAlerts: HealthAlertPreferences
    public var integrations: IntegrationPreferences
    public var weather: WeatherPreferences
    public var notch: NotchPreferences
    public var automation: ModeAutomationPreferences
    public var standby: StandbyPreferences = .init()
    public var keySound: KeySoundPreferences = .init()
    public var security: SecurityPreferences = .init()
    public var todo: TodoPreferences = .init()
    public var onboarding: OnboardingState = .init()
    public var lastSelectedModeID: UUID?
    public var lastSelectedDisplayID: String?
    /// Display UUIDs known to describe more than one device must never regain automatic layout binding.
    public var ambiguousDisplayIDs: Set<String> = []
    public init(modes: [Mode] = [.init(nameKey: "mode.daily")], preferences: AppearancePreferences = .init(), prayer: PrayerPreferences = .init(), routines: RoutinePreferences = .init(), healthEndpoints: [HealthEndpoint] = [], integrations: IntegrationPreferences = .init(), weather: WeatherPreferences = .init(), notch: NotchPreferences = .init(), lastSelectedModeID: UUID? = nil, lastSelectedDisplayID: String? = nil, automation: ModeAutomationPreferences = .init(), healthAlerts: HealthAlertPreferences = .init()) {
        self.modes = modes; self.preferences = preferences; self.prayer = prayer
        self.routines = routines; self.healthEndpoints = healthEndpoints
        self.healthAlerts = healthAlerts
        self.integrations = integrations; self.weather = weather; self.notch = notch; self.automation = automation
        self.lastSelectedModeID = lastSelectedModeID; self.lastSelectedDisplayID = lastSelectedDisplayID
    }
    private enum CodingKeys: String, CodingKey { case schemaVersion, modes, preferences, prayer, routines, healthEndpoints, healthAlerts, integrations, weather, notch, automation, standby, keySound, security, todo, onboarding, lastSelectedModeID, lastSelectedDisplayID, ambiguousDisplayIDs }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        modes = try values.decode([Mode].self, forKey: .modes)
        preferences = try values.decode(AppearancePreferences.self, forKey: .preferences)
        prayer = try values.decodeIfPresent(PrayerPreferences.self, forKey: .prayer) ?? .init()
        routines = try values.decodeIfPresent(RoutinePreferences.self, forKey: .routines) ?? .init()
        healthEndpoints = try values.decodeIfPresent([HealthEndpoint].self, forKey: .healthEndpoints) ?? []
        healthAlerts = values.contains(.healthAlerts) ? try values.decode(HealthAlertPreferences.self, forKey: .healthAlerts) : .init()
        integrations = try values.decodeIfPresent(IntegrationPreferences.self, forKey: .integrations) ?? .init()
        weather = try values.decodeIfPresent(WeatherPreferences.self, forKey: .weather) ?? .init()
        notch = try values.decodeIfPresent(NotchPreferences.self, forKey: .notch) ?? .init()
        automation = try values.decodeIfPresent(ModeAutomationPreferences.self, forKey: .automation) ?? .init()
        standby = try values.decodeIfPresent(StandbyPreferences.self, forKey: .standby) ?? .init()
        keySound = (try? values.decodeIfPresent(KeySoundPreferences.self, forKey: .keySound)) ?? .init()
        security = (try? values.decodeIfPresent(SecurityPreferences.self, forKey: .security)) ?? .init()
        todo = (try? values.decodeIfPresent(TodoPreferences.self, forKey: .todo)) ?? .init()
        onboarding = (try? values.decodeIfPresent(OnboardingState.self, forKey: .onboarding)) ?? .init()
        lastSelectedModeID = try values.decodeIfPresent(UUID.self, forKey: .lastSelectedModeID)
        lastSelectedDisplayID = try values.decodeIfPresent(String.self, forKey: .lastSelectedDisplayID)
        ambiguousDisplayIDs = try values.decodeIfPresent(Set<String>.self, forKey: .ambiguousDisplayIDs) ?? []
    }
    public mutating func validate() throws {
        guard ambiguousDisplayIDs.count <= 1024, ambiguousDisplayIDs.allSatisfy({
            !$0.isEmpty && $0.count <= 128 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }) else { throw DocumentError.invalid }
        try automation.validate()
        try standby.validate()
        try keySound.validate()
        todo.normalize()
        try prayer.validate()
        try routines.validate()
        try weather.validate()
        guard healthEndpoints.count <= 20, Set(healthEndpoints.map(\.id)).count == healthEndpoints.count else { throw DocumentError.invalid }
        for endpoint in healthEndpoints { try endpoint.validate() }
        guard schemaVersion == 1, !modes.isEmpty, modes.count <= 100,
              Set(modes.map(\.id)).count == modes.count else { throw DocumentError.invalid }
        if let lastSelectedModeID, !modes.contains(where: { $0.id == lastSelectedModeID }) {
            self.lastSelectedModeID = nil
        }
        if let displayID = lastSelectedDisplayID {
            guard !displayID.isEmpty, displayID.count <= 256,
                  !displayID.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw DocumentError.invalid }
        }
        for modeIndex in modes.indices { try modes[modeIndex].validate() }
    }
}

public enum DocumentError: Error { case invalid, tooLarge }

public struct DocumentRepository: Sendable {
    private static let maximumBytes = 5_000_000
    public var url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> NovaDocument {
        let resources = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = resources.fileSize, size > Self.maximumBytes { throw DocumentError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        // Keep the read bounded even if the file grows or is replaced after the size preflight.
        while let chunk = try handle.read(upToCount: min(65_536, Self.maximumBytes - data.count + 1)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= Self.maximumBytes else { throw DocumentError.tooLarge }
        }
        var document = try JSONDecoder().decode(NovaDocument.self, from: data)
        try document.validate()
        return document
    }
    /// Mutation preflights must use the exact persisted representation and byte limit.
    public static func encodedDocument(_ document: NovaDocument) throws -> Data {
        var checked = document
        try checked.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(checked)
        guard data.count <= Self.maximumBytes else { throw DocumentError.tooLarge }
        return data
    }
    public func save(_ document: NovaDocument) throws {
        let data = try Self.encodedDocument(document)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public struct DisplayInfo: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var width: Double
    public var height: Double
    public var notchWidth: Double
    public var notchHeight: Double
    /// The Mac's own panel (`CGDisplayIsBuiltin`), with or without a camera housing.
    public var isBuiltIn: Bool
    /// The area desktop widgets are laid out in (the screen without menu bar and Dock), in points.
    public var widgetAreaWidth: Double
    public var widgetAreaHeight: Double
    public init(id: String, name: String, width: Double, height: Double, notchWidth: Double = 0, notchHeight: Double = 0,
                isBuiltIn: Bool = false, widgetAreaWidth: Double? = nil, widgetAreaHeight: Double? = nil) {
        self.id = id; self.name = name; self.width = width; self.height = height
        self.notchWidth = notchWidth; self.notchHeight = notchHeight; self.isBuiltIn = isBuiltIn
        self.widgetAreaWidth = widgetAreaWidth ?? width; self.widgetAreaHeight = widgetAreaHeight ?? height
    }
}

/// Any JSON value, kept as read so it can be written back unchanged.
enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        if var list = try? decoder.unkeyedContainer() {
            var items: [JSONValue] = []
            while !list.isAtEnd { items.append(try list.decode(JSONValue.self)) }
            self = .array(items); return
        }
        if let keyed = try? decoder.container(keyedBy: AnyKey.self) {
            var object: [String: JSONValue] = [:]
            for key in keyed.allKeys { object[key.stringValue] = try keyed.decode(JSONValue.self, forKey: key) }
            self = .object(object); return
        }
        let single = try decoder.singleValueContainer()
        if single.decodeNil() { self = .null }
        else if let value = try? single.decode(Bool.self) { self = .bool(value) }
        else if let value = try? single.decode(Int64.self) { self = .integer(value) }
        else if let value = try? single.decode(Double.self) { self = .number(value) }
        else { self = .string(try single.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .array(let items):
            var list = encoder.unkeyedContainer()
            for item in items { try list.encode(item) }
        case .object(let object):
            var keyed = encoder.container(keyedBy: AnyKey.self)
            for (key, value) in object { try keyed.encode(value, forKey: AnyKey(stringValue: key)) }
        case .null:
            var single = encoder.singleValueContainer(); try single.encodeNil()
        case .bool(let value):
            var single = encoder.singleValueContainer(); try single.encode(value)
        case .integer(let value):
            var single = encoder.singleValueContainer(); try single.encode(value)
        case .number(let value):
            var single = encoder.singleValueContainer(); try single.encode(value)
        case .string(let value):
            var single = encoder.singleValueContainer(); try single.encode(value)
        }
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
