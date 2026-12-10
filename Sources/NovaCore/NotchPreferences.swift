import Foundation

public enum NotchContent: String, Codable, CaseIterable, Sendable {
    case automatic, music, system, health, ai, routines, prayer, clock, audio, shelf, calendar
    /// Clipboard history; opt-in, never in `defaultContents`.
    case clipboard
    /// Metrics (revenue, GA4 live users, Railway deploys); opt-in, never in `defaultContents`. The raw value stays `revenue`.
    case revenue
    /// Home Assistant favorites; opt-in, never in `defaultContents`.
    case home
    /// To-do list with quick entry; opt-in, never in `defaultContents`.
    case todo
}

/// What a click on the closed notch does.
public enum NotchClickAction: String, Codable, CaseIterable, Sendable {
    /// Opens; closes again after `pinTimeoutSeconds` away from the panel.
    case open
    /// Opens and stays until closed.
    case pin
    /// Toggles playback; opens when nothing is playing.
    case playPause
}

/// How long-running routines (eye rest, water) use the compact wings.
public enum NotchRoutineWings: String, Codable, CaseIterable, Sendable {
    /// Only near the end and briefly once a minute.
    case pulse
    case always
}

/// What resting the pointer on the closed notch does.
public enum NotchHoverAction: String, Codable, CaseIterable, Sendable {
    /// One-row peek with the live activity's controls; the full panel opens on click.
    case peek
    /// Peek first, then the full panel after a moment.
    case open
}

public enum AgentNoticeLevel: String, Codable, CaseIterable, Sendable {
    case all, approvals, off
}

public struct NotchPreferences: Codable, Equatable, Sendable {
    public var content: NotchContent
    public var hideSensitiveData: Bool
    public var enabledContents: [NotchContent]
    public var additionalDisplayIDs: [String]
    public var clickAction: NotchClickAction
    /// Seconds an opened (not pinned) panel waits after the pointer leaves; 0 closes at once.
    public var pinTimeoutSeconds: Int
    public var hoverDelayMilliseconds: Int
    public var gesturesEnabled: Bool
    public var reverseSwipe: Bool
    public var hapticsEnabled: Bool
    public var hideInFullScreen: Bool
    public var routineWings: NotchRoutineWings
    public var agentNotices: AgentNoticeLevel
    /// Replaces the system volume HUD (needs Accessibility).
    public var volumeHUDEnabled: Bool
    public var hoverAction: NotchHoverAction
    /// The shortcut that opens the launcher from the notch.
    public var launcherHotKey: LauncherHotKey
    /// Minutes a tab the user picked comes back when the panel reopens; 0 never (see `NotchTabMemory`).
    public var tabMemoryMinutes: Int {
        didSet { tabMemoryMinutes = Self.validTabMemory(tabMemoryMinutes) }
    }
    /// Where the open panel draws its tab icons.
    public var tabBarPlacement: NotchTabBarPlacement
    /// The user picked `tabBarPlacement` in settings. Without it a stored bottom dock (briefly the default)
    /// moves to the floating dock once on read.
    public var tabBarPlacementChosen: Bool
    /// Browser downloads in the Downloads folder show in the wings. Off until the user turns it on:
    /// watching the folder asks for macOS's Downloads permission.
    public var downloadActivity: Bool
    /// The top panel default for a built-in display without a camera housing was applied once; the user's
    /// later choice for that display is kept.
    public var builtInTopPanelDecided: Bool
    /// Panel size on every display without its own entry in `displaySizes`.
    public var size: NotchSize
    /// Sizes the user set for one display, keyed by display ID.
    public var displaySizes: [String: NotchSize]
    public static let defaultContents: [NotchContent] = [.music, .ai, .health, .prayer, .routines, .audio, .shelf, .system]
    public static let pinTimeoutRange = 0...120
    public static let hoverDelayRange = 0...600
    public init(content: NotchContent = .automatic, hideSensitiveData: Bool = false,
                enabledContents: [NotchContent]? = nil, additionalDisplayIDs: [String] = [],
                clickAction: NotchClickAction = .open, pinTimeoutSeconds: Int = 8, hoverDelayMilliseconds: Int = 80,
                gesturesEnabled: Bool = true, reverseSwipe: Bool = false, hapticsEnabled: Bool = true,
                hideInFullScreen: Bool = true, routineWings: NotchRoutineWings = .pulse,
                agentNotices: AgentNoticeLevel = .all, volumeHUDEnabled: Bool = true,
                hoverAction: NotchHoverAction = .peek, launcherHotKey: LauncherHotKey = .optionSpace,
                tabMemoryMinutes: Int = 5, tabBarPlacement: NotchTabBarPlacement = .floatingDock,
                tabBarPlacementChosen: Bool = false, downloadActivity: Bool = false, builtInTopPanelDecided: Bool = false,
                size: NotchSize = .standard, displaySizes: [String: NotchSize] = [:]) {
        self.content = content; self.hideSensitiveData = hideSensitiveData
        self.enabledContents = Self.normalized(enabledContents ?? (content == .automatic ? Self.defaultContents : [content]))
        self.additionalDisplayIDs = Array(Set(additionalDisplayIDs.filter { !$0.isEmpty && $0.count <= 200 })).sorted()
        self.clickAction = clickAction
        self.pinTimeoutSeconds = min(max(pinTimeoutSeconds, Self.pinTimeoutRange.lowerBound), Self.pinTimeoutRange.upperBound)
        self.hoverDelayMilliseconds = min(max(hoverDelayMilliseconds, Self.hoverDelayRange.lowerBound), Self.hoverDelayRange.upperBound)
        self.gesturesEnabled = gesturesEnabled; self.reverseSwipe = reverseSwipe; self.hapticsEnabled = hapticsEnabled
        self.hideInFullScreen = hideInFullScreen; self.routineWings = routineWings; self.agentNotices = agentNotices
        self.volumeHUDEnabled = volumeHUDEnabled
        self.hoverAction = hoverAction
        self.launcherHotKey = launcherHotKey
        self.tabMemoryMinutes = Self.validTabMemory(tabMemoryMinutes)
        self.tabBarPlacement = tabBarPlacement
        self.tabBarPlacementChosen = tabBarPlacementChosen
        self.downloadActivity = downloadActivity
        self.builtInTopPanelDecided = builtInTopPanelDecided
        self.size = size
        self.displaySizes = displaySizes.filter { Self.validDisplayID($0.key) }
    }
    /// The size used on a display: its own entry, else the shared one.
    public func size(for displayID: String?) -> NotchSize {
        displayID.flatMap { displaySizes[$0] } ?? size
    }
    public func hasOwnSize(_ displayID: String?) -> Bool { displayID.map { displaySizes[$0] != nil } ?? false }
    /// nil display sets the shared size.
    public mutating func setSize(_ value: NotchSize, for displayID: String?) {
        guard let displayID else { size = value; return }
        guard Self.validDisplayID(displayID) else { return }
        displaySizes[displayID] = value
    }
    /// The display goes back to the shared size.
    public mutating func resetSize(for displayID: String) { displaySizes[displayID] = nil }
    private static func validDisplayID(_ id: String) -> Bool { !id.isEmpty && id.count <= 200 }
    /// A MacBook without a notch gets the top panel on its built-in display, once. Waits until the built-in
    /// display is connected (a closed lid hides it); returns whether anything changed.
    public mutating func adoptBuiltInTopPanel(for displays: [DisplayInfo]) -> Bool {
        guard !builtInTopPanelDecided, let builtIn = displays.first(where: \.isBuiltIn) else { return false }
        builtInTopPanelDecided = true
        if builtIn.notchHeight == 0, !builtIn.id.isEmpty, builtIn.id.count <= 200, !additionalDisplayIDs.contains(builtIn.id) {
            additionalDisplayIDs = (additionalDisplayIDs + [builtIn.id]).sorted()
        }
        return true
    }
    /// A placement the user picked; it is kept as is from then on.
    public mutating func chooseTabBarPlacement(_ placement: NotchTabBarPlacement) {
        tabBarPlacement = placement
        tabBarPlacementChosen = true
    }
    private enum CodingKeys: String, CodingKey {
        case content, hideSensitiveData, enabledContents, additionalDisplayIDs
        case clickAction, pinTimeoutSeconds, hoverDelayMilliseconds, gesturesEnabled, reverseSwipe, hapticsEnabled
        // `volumeHUD` replaces the earlier `volumeHUDEnabled`, whose stored false was only the old default.
        case hideInFullScreen, routineWings, agentNotices, volumeHUDEnabled = "volumeHUD", hoverAction
        case launcherHotKey, tabMemoryMinutes, tabBarPlacement, tabBarPlacementChosen, downloadActivity
        case builtInTopPanelDecided, size, displaySizes
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Values from a newer build are dropped rather than failing the whole value, so a downgrade keeps the rest.
        content = (try values.decodeIfPresent(String.self, forKey: .content)).flatMap(NotchContent.init(rawValue:)) ?? .automatic
        hideSensitiveData = try values.decodeIfPresent(Bool.self, forKey: .hideSensitiveData) ?? false
        let storedContents = try values.decodeIfPresent([String].self, forKey: .enabledContents)?.compactMap(NotchContent.init(rawValue:))
        enabledContents = Self.normalized(storedContents ?? (content == .automatic ? Self.defaultContents : [content]))
        additionalDisplayIDs = Array(Set(try values.decodeIfPresent([String].self, forKey: .additionalDisplayIDs) ?? [])).filter { !$0.isEmpty && $0.count <= 200 }.sorted()
        let defaults = NotchPreferences()
        clickAction = (try? values.decodeIfPresent(NotchClickAction.self, forKey: .clickAction)) ?? defaults.clickAction
        pinTimeoutSeconds = min(max(try values.decodeIfPresent(Int.self, forKey: .pinTimeoutSeconds) ?? defaults.pinTimeoutSeconds,
                                    Self.pinTimeoutRange.lowerBound), Self.pinTimeoutRange.upperBound)
        hoverDelayMilliseconds = min(max(try values.decodeIfPresent(Int.self, forKey: .hoverDelayMilliseconds) ?? defaults.hoverDelayMilliseconds,
                                         Self.hoverDelayRange.lowerBound), Self.hoverDelayRange.upperBound)
        gesturesEnabled = try values.decodeIfPresent(Bool.self, forKey: .gesturesEnabled) ?? defaults.gesturesEnabled
        reverseSwipe = try values.decodeIfPresent(Bool.self, forKey: .reverseSwipe) ?? defaults.reverseSwipe
        hapticsEnabled = try values.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? defaults.hapticsEnabled
        hideInFullScreen = try values.decodeIfPresent(Bool.self, forKey: .hideInFullScreen) ?? defaults.hideInFullScreen
        routineWings = (try? values.decodeIfPresent(NotchRoutineWings.self, forKey: .routineWings)) ?? defaults.routineWings
        agentNotices = (try? values.decodeIfPresent(AgentNoticeLevel.self, forKey: .agentNotices)) ?? defaults.agentNotices
        volumeHUDEnabled = try values.decodeIfPresent(Bool.self, forKey: .volumeHUDEnabled) ?? defaults.volumeHUDEnabled
        hoverAction = (try? values.decodeIfPresent(NotchHoverAction.self, forKey: .hoverAction)) ?? defaults.hoverAction
        launcherHotKey = (try? values.decodeIfPresent(LauncherHotKey.self, forKey: .launcherHotKey)) ?? defaults.launcherHotKey
        tabMemoryMinutes = Self.validTabMemory((try? values.decodeIfPresent(Int.self, forKey: .tabMemoryMinutes)) ?? defaults.tabMemoryMinutes)
        let storedPlacement = (try? values.decodeIfPresent(String.self, forKey: .tabBarPlacement))
            .flatMap { $0.flatMap(NotchTabBarPlacement.init(rawValue:)) } ?? defaults.tabBarPlacement
        tabBarPlacementChosen = (try? values.decodeIfPresent(Bool.self, forKey: .tabBarPlacementChosen)) ?? false
        downloadActivity = (try? values.decodeIfPresent(Bool.self, forKey: .downloadActivity)) ?? false
        builtInTopPanelDecided = (try? values.decodeIfPresent(Bool.self, forKey: .builtInTopPanelDecided)) ?? false
        size = (try? values.decodeIfPresent(NotchSize.self, forKey: .size)) ?? .standard
        displaySizes = ((try? values.decodeIfPresent([String: NotchSize].self, forKey: .displaySizes)) ?? [:])
            .filter { Self.validDisplayID($0.key) }
        // The bottom dock was the default for a day; unless the user picked it, it becomes the floating dock.
        tabBarPlacement = storedPlacement == .bottomDock && !tabBarPlacementChosen ? .floatingDock : storedPlacement
    }
    private static func validTabMemory(_ minutes: Int) -> Int {
        NotchTabMemory<String>.windowChoices.contains(minutes) ? minutes : 5
    }
    private static func normalized(_ contents: [NotchContent]) -> [NotchContent] {
        var seen = Set<NotchContent>()
        return contents.filter { $0 != .automatic && seen.insert($0).inserted }
    }
    public func hidesSensitiveData(displayPrivacyEnabled: Bool) -> Bool {
        hideSensitiveData || displayPrivacyEnabled
    }
}

/// Full screen hides the notch only for focus work: notes and writing, presentations and video. Other
/// full-screen apps keep it, and a hidden notch still opens when the pointer reaches the camera housing.
public enum NotchFullScreenFocus {
    public static let bundleIDs: Set<String> = [
        // Notes and writing
        "com.apple.Notes", "com.apple.TextEdit", "com.apple.iWork.Pages", "com.apple.freeform",
        "com.microsoft.Word", "md.obsidian", "net.shinyfrog.bear", "notion.id", "com.lukilabs.lukiapp",
        "com.ulyssesapp.mac", "pro.writer.mac", "com.literatureandlatte.scrivener3", "abnerworks.Typora",
        "com.agiletortoise.Drafts-OSX",
        // Presentations
        "com.apple.iWork.Keynote", "com.microsoft.Powerpoint",
        // Video
        "com.apple.QuickTimePlayerX", "com.apple.TV", "com.colliderli.iina", "org.videolan.vlc", "com.firecore.infuse",
    ]

    public static func hides(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleIDs.contains(bundleID)
    }
}

/// What a two-finger horizontal swipe on the notch changes. The open panel always pages its tabs,
/// on every tab; only the closed wings or the peek row showing music skip tracks.
public enum NotchSwipeTarget: Equatable, Sendable {
    case tab, track

    public static func resolve(open: Bool, peekShowsNotice: Bool, musicActivity: Bool) -> NotchSwipeTarget? {
        if open { return .tab }
        return musicActivity && !peekShowsNotice ? .track : nil
    }
}

/// Automatic content only claims activity confirmed by its provider. Missing data falls back to the clock.
public struct NotchContextAvailability: Equatable, Sendable {
    public var musicPlaying: Bool
    public var routineRunning: Bool
    public var healthDown: Bool
    public var agentAvailable: Bool
    public var systemAvailable: Bool
    public init(musicPlaying: Bool = false, routineRunning: Bool = false, healthDown: Bool = false,
                agentAvailable: Bool = false, systemAvailable: Bool = false) {
        self.musicPlaying = musicPlaying; self.routineRunning = routineRunning; self.healthDown = healthDown
        self.agentAvailable = agentAvailable; self.systemAvailable = systemAvailable
    }
    public func selection(for preference: NotchContent) -> NotchContent? {
        guard preference == .automatic else { return preference }
        if healthDown { return .health }
        if musicPlaying { return .music }
        if routineRunning { return .routines }
        if agentAvailable { return .ai }
        if systemAvailable { return .system }
        return nil
    }
    /// Avoid integer conversion traps even when a provider supplies a malformed duration.
    public static func durationText(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0, seconds <= 8 * 86400 else { return "—" }
        let value = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}
