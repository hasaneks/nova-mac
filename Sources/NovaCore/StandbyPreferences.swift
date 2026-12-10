import Foundation

/// When Nova's standby surface opens by itself. It is a Nova window, never a secure lock screen.
public enum StandbyTrigger: String, Codable, CaseIterable, Sendable {
    /// Only from the menu, shortcut or Shortcuts.
    case manual
    /// After the user has been idle for `idleMinutes`.
    case idle
    /// After `idleMinutes` idle, and only while on external power.
    case idleOnPower
}

public enum StandbyLayout: String, Codable, CaseIterable, Sendable {
    case clock, clockPrayer, prayerScene, weather, calendar, stack, photo, scene
}

/// Face drawn by the big clock page.
public enum StandbyClockFace: String, Codable, CaseIterable, Sendable {
    case digital, swiss, flip, words
}

/// One page of the standby slideshow.
public struct StandbyPage: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var layout: StandbyLayout
    /// Overrides the rotation interval for this page.
    public var durationSeconds: Int?
    public init(id: UUID = UUID(), layout: StandbyLayout, durationSeconds: Int? = nil) {
        self.id = id; self.layout = layout; self.durationSeconds = durationSeconds
    }
    /// Default pages get fixed IDs so equal preferences compare equal.
    public static func stableID(for layout: StandbyLayout) -> UUID {
        let index = StandbyLayout.allCases.firstIndex(of: layout) ?? 0
        return UUID(uuidString: String(format: "5E0B0000-0000-4000-8000-%012d", index + 1))!
    }
    private enum CodingKeys: String, CodingKey { case id, layout, durationSeconds }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        layout = try values.decode(StandbyLayout.self, forKey: .layout)
        durationSeconds = try values.decodeIfPresent(Int.self, forKey: .durationSeconds)
    }
}

public enum StandbyDisplays: String, Codable, CaseIterable, Sendable {
    case all, main
}

public struct StandbyPreferences: Codable, Equatable, Sendable {
    /// Master switch: off, neither the shortcut nor an idle trigger opens standby. Off for new users.
    public var enabled: Bool
    public var trigger: StandbyTrigger
    public var idleMinutes: Int
    public var layout: StandbyLayout
    public var displays: StandbyDisplays
    public var nightEnabled: Bool
    /// Minutes after local midnight; the night window may cross midnight.
    public var nightStartMinute: Int
    public var nightEndMinute: Int
    /// Opt-in display-sleep prevention while standby is visible on external power.
    public var keepDisplayAwakeOnPower: Bool
    /// Pages shown in order; with rotation off only the first page shows.
    public var playlist: [StandbyPage]
    public var rotationEnabled: Bool
    public var rotationSeconds: Int
    public var clockFace: StandbyClockFace

    public static let defaultPlaylist: [StandbyLayout] = [.clock, .clockPrayer, .prayerScene, .weather]
    public static let rotationRange = 10...600
    public static let maxPages = 8

    public init(enabled: Bool = false, trigger: StandbyTrigger = .manual, idleMinutes: Int = 5, layout: StandbyLayout = .clockPrayer,
                displays: StandbyDisplays = .all, nightEnabled: Bool = true, nightStartMinute: Int = 22 * 60,
                nightEndMinute: Int = 7 * 60, keepDisplayAwakeOnPower: Bool = false,
                playlist: [StandbyPage]? = nil, rotationEnabled: Bool = true, rotationSeconds: Int = 30,
                clockFace: StandbyClockFace = .digital) {
        self.enabled = enabled; self.trigger = trigger; self.idleMinutes = idleMinutes; self.layout = layout; self.displays = displays
        self.nightEnabled = nightEnabled; self.nightStartMinute = nightStartMinute; self.nightEndMinute = nightEndMinute
        self.keepDisplayAwakeOnPower = keepDisplayAwakeOnPower
        self.playlist = playlist ?? Self.playlist(leading: layout)
        self.rotationEnabled = rotationEnabled; self.rotationSeconds = rotationSeconds; self.clockFace = clockFace
    }

    /// The default slideshow with `layout` moved to the front.
    public static func playlist(leading layout: StandbyLayout) -> [StandbyPage] {
        ([layout] + defaultPlaylist.filter { $0 != layout }).map { StandbyPage(id: StandbyPage.stableID(for: $0), layout: $0) }
    }

    /// Pages that actually show: the whole list while rotating, otherwise the first.
    public var activePages: [StandbyPage] {
        guard let first = playlist.first else { return [StandbyPage(layout: layout)] }
        return rotationEnabled ? playlist : [first]
    }

    public func duration(of page: StandbyPage) -> Int { page.durationSeconds ?? rotationSeconds }

    private enum CodingKeys: String, CodingKey {
        case enabled, trigger, idleMinutes, layout, displays, nightEnabled, nightStartMinute, nightEndMinute, keepDisplayAwakeOnPower
        case playlist, rotationEnabled, rotationSeconds, clockFace
    }

    public init(from decoder: Decoder) throws {
        let defaults = StandbyPreferences()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown enum values from newer versions fall back one field at a time.
        trigger = (try? values.decodeIfPresent(StandbyTrigger.self, forKey: .trigger)) ?? defaults.trigger
        // Documents saved before the master switch had standby always available; they keep it.
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        idleMinutes = try values.decodeIfPresent(Int.self, forKey: .idleMinutes) ?? defaults.idleMinutes
        layout = (try? values.decodeIfPresent(StandbyLayout.self, forKey: .layout)) ?? defaults.layout
        displays = (try? values.decodeIfPresent(StandbyDisplays.self, forKey: .displays)) ?? defaults.displays
        nightEnabled = try values.decodeIfPresent(Bool.self, forKey: .nightEnabled) ?? defaults.nightEnabled
        nightStartMinute = try values.decodeIfPresent(Int.self, forKey: .nightStartMinute) ?? defaults.nightStartMinute
        nightEndMinute = try values.decodeIfPresent(Int.self, forKey: .nightEndMinute) ?? defaults.nightEndMinute
        keepDisplayAwakeOnPower = try values.decodeIfPresent(Bool.self, forKey: .keepDisplayAwakeOnPower) ?? defaults.keepDisplayAwakeOnPower
        // Unknown layouts from newer versions are skipped page by page.
        let stored = try values.decodeIfPresent([FailableDecodable<StandbyPage>].self, forKey: .playlist)?.compactMap(\.value)
        playlist = stored.flatMap { $0.isEmpty ? nil : Array($0.prefix(Self.maxPages)) } ?? Self.playlist(leading: layout)
        rotationEnabled = try values.decodeIfPresent(Bool.self, forKey: .rotationEnabled) ?? defaults.rotationEnabled
        rotationSeconds = try values.decodeIfPresent(Int.self, forKey: .rotationSeconds) ?? defaults.rotationSeconds
        clockFace = (try? values.decodeIfPresent(StandbyClockFace.self, forKey: .clockFace)) ?? defaults.clockFace
    }

    public static let idleMinuteRange = 1...120

    public func validate() throws {
        guard Self.idleMinuteRange.contains(idleMinutes),
              (0..<1440).contains(nightStartMinute), (0..<1440).contains(nightEndMinute),
              (1...Self.maxPages).contains(playlist.count), Self.rotationRange.contains(rotationSeconds),
              playlist.allSatisfy({ $0.durationSeconds.map(Self.rotationRange.contains) ?? true }) else { throw DocumentError.invalid }
    }

    /// Whether an idle check should open standby. Media or presentations that hold a
    /// display-sleep assertion keep the user's screen as it is.
    public func shouldOpen(idleSeconds: TimeInterval, onExternalPower: Bool, displaySleepBlocked: Bool) -> Bool {
        guard enabled else { return false }
        switch trigger {
        case .manual: return false
        case .idle: break
        case .idleOnPower: guard onExternalPower else { return false }
        }
        return !displaySleepBlocked && idleSeconds >= Double(idleMinutes * 60)
    }

    /// Night tint applies between start and end, wrapping past midnight when start > end.
    public func isNight(minuteOfDay: Int) -> Bool {
        guard nightEnabled, nightStartMinute != nightEndMinute else { return false }
        if nightStartMinute < nightEndMinute { return (nightStartMinute..<nightEndMinute).contains(minuteOfDay) }
        return minuteOfDay >= nightStartMinute || minuteOfDay < nightEndMinute
    }
}

/// Decodes an element or nil, so one unknown entry does not discard a whole list.
struct FailableDecodable<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
