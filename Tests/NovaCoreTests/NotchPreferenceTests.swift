import Foundation
import Testing
import NovaCore

@Test func notchConfirmedIncidentWinsAndInactiveMusicDoesNotClaimActivity() {
    var values = NotchContextAvailability(musicPlaying: true, routineRunning: true, healthDown: true,
        agentAvailable: true, systemAvailable: true)
    #expect(values.selection(for: .automatic) == .health)
    values.healthDown = false
    #expect(values.selection(for: .automatic) == .music)
    values.musicPlaying = false
    #expect(values.selection(for: .automatic) == .routines)
    values.routineRunning = false
    #expect(values.selection(for: .automatic) == .ai)
    values.agentAvailable = false
    #expect(values.selection(for: .automatic) == .system)
    values.systemAvailable = false
    #expect(values.selection(for: .automatic) == nil)
}

@Test func notchExplicitSelectionRetainsFamilyWhenItsDataIsUnavailable() {
    let empty = NotchContextAvailability()
    for selection in NotchContent.allCases where selection != .automatic {
        #expect(empty.selection(for: selection) == selection)
    }
}

@Test func notchPrivacyCombinesGlobalAndDisplaySettings() {
    for global in [false, true] {
        for display in [false, true] {
            #expect(NotchPreferences(hideSensitiveData: global).hidesSensitiveData(displayPrivacyEnabled: display) == (global || display))
        }
    }
}

@Test func notchPreferenceDecodingPreservesCompatibilityAndDropsUnknownContent() throws {
    #expect(try JSONDecoder().decode(NotchPreferences.self, from: Data("{}".utf8)) == NotchPreferences())
    let value = NotchPreferences(content: .routines, hideSensitiveData: true)
    #expect(try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(value)) == value)
    // A value written by a newer build is dropped; known values and the other settings are kept.
    let invented = try JSONDecoder().decode(NotchPreferences.self, from: Data("{\"content\":\"invented\"}".utf8))
    #expect(invented == NotchPreferences())
    let newer = try JSONDecoder().decode(NotchPreferences.self, from: Data(
        "{\"enabledContents\":[\"music\",\"invented\",\"clipboard\"],\"hideSensitiveData\":true}".utf8))
    #expect(newer.enabledContents == [.music, .clipboard])
    #expect(newer.hideSensitiveData)
}

@Test func notchDurationDoesNotTrapOnNonfiniteHugeOrNegativeValues() {
    #expect(NotchContextAvailability.durationText(.nan) == "—")
    #expect(NotchContextAvailability.durationText(.infinity) == "—")
    #expect(NotchContextAvailability.durationText(1e300) == "—")
    #expect(NotchContextAvailability.durationText(-1) == "—")
    #expect(NotchContextAvailability.durationText(0) == "00:00")
    #expect(NotchContextAvailability.durationText(60.1) == "01:01")
}

@Test func notchStartsWithOptionalClockAndAdditionalDisplaysOff() {
    let preferences = NotchPreferences()
    #expect(!preferences.enabledContents.contains(.clock))
    #expect(!preferences.enabledContents.contains(.automatic))
    #expect(preferences.additionalDisplayIDs.isEmpty)
    #expect(preferences.enabledContents.contains(.prayer))
}

@Test func notchLegacyFixedContentMigratesToThatModuleAndExternalOptInStaysOff() throws {
    let fixed = try JSONDecoder().decode(NotchPreferences.self, from: Data("{\"content\":\"routines\",\"hideSensitiveData\":true}".utf8))
    #expect(fixed.enabledContents == [.routines])
    #expect(fixed.additionalDisplayIDs.isEmpty)
    #expect(fixed.hideSensitiveData)
    let automatic = try JSONDecoder().decode(NotchPreferences.self, from: Data("{\"content\":\"automatic\"}".utf8))
    #expect(automatic.enabledContents == NotchPreferences.defaultContents)
    #expect(!automatic.enabledContents.contains(.clock))
}

@Test func notchModuleOrderAndExplicitEmptyConfigurationSurvivePersistence() throws {
    let ordered = NotchPreferences(enabledContents: [.prayer, .music, .clock], additionalDisplayIDs: ["external-b", "external-a"])
    let restored = try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(ordered))
    #expect(restored.enabledContents == [.prayer, .music, .clock])
    #expect(restored.additionalDisplayIDs == ["external-a", "external-b"])
    let empty = NotchPreferences(enabledContents: [])
    #expect(try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(empty)).enabledContents.isEmpty)
}

@Test func notchConfigurationRemovesAutomaticAndDuplicateModulesWithoutReordering() throws {
    let value = try JSONDecoder().decode(NotchPreferences.self, from: Data("{\"enabledContents\":[\"prayer\",\"automatic\",\"prayer\",\"music\",\"clock\",\"music\"],\"additionalDisplayIDs\":[\"\",\"external\",\"external\"]}".utf8))
    #expect(value.enabledContents == [.prayer, .music, .clock])
    #expect(value.additionalDisplayIDs == ["external"])
}

@Test func notchSwipeAlwaysPagesTabsWhileOpenAndSkipsTracksOnlyWhenClosed() {
    // Open: tabs on every tab, music playing or not.
    #expect(NotchSwipeTarget.resolve(open: true, peekShowsNotice: false, musicActivity: true) == .tab)
    #expect(NotchSwipeTarget.resolve(open: true, peekShowsNotice: true, musicActivity: false) == .tab)
    // Compact wings or the music peek row: tracks.
    #expect(NotchSwipeTarget.resolve(open: false, peekShowsNotice: false, musicActivity: true) == .track)
    // A notice peek or a non-music activity: nothing.
    #expect(NotchSwipeTarget.resolve(open: false, peekShowsNotice: true, musicActivity: true) == nil)
    #expect(NotchSwipeTarget.resolve(open: false, peekShowsNotice: false, musicActivity: false) == nil)
}

@Test func notchTabBarPlacementDefaultsToFloatingDockAndDecodesLeniently() throws {
    #expect(NotchPreferences().tabBarPlacement == .floatingDock)
    #expect(!NotchPreferences().tabBarPlacementChosen)
    let decoder = JSONDecoder()
    // Older documents have no placement; a newer build's unknown value or a wrong type falls back too.
    for json in [#"{}"#, #"{"tabBarPlacement":"sidebar"}"#, #"{"tabBarPlacement":3}"#] {
        let value = try decoder.decode(NotchPreferences.self, from: Data(json.utf8))
        #expect(value.tabBarPlacement == .floatingDock)
    }
    let header = try decoder.decode(NotchPreferences.self, from: Data(#"{"tabBarPlacement":"header","pinTimeoutSeconds":12}"#.utf8))
    #expect(header.tabBarPlacement == .header && header.pinTimeoutSeconds == 12)
    for placement in NotchTabBarPlacement.allCases {
        var preferences = NotchPreferences()
        preferences.chooseTabBarPlacement(placement)
        #expect(preferences.tabBarPlacementChosen)
        let round = try decoder.decode(NotchPreferences.self, from: JSONEncoder().encode(preferences))
        #expect(round == preferences)
    }
}

@Test func storedBottomDockMovesToFloatingDockOnceUnlessPicked() throws {
    let decoder = JSONDecoder()
    // The one-day bottom dock default, never picked: migrates (a missing or false flag).
    for json in [#"{"tabBarPlacement":"bottomDock"}"#, #"{"tabBarPlacement":"bottomDock","tabBarPlacementChosen":false}"#] {
        let value = try decoder.decode(NotchPreferences.self, from: Data(json.utf8))
        #expect(value.tabBarPlacement == .floatingDock && !value.tabBarPlacementChosen)
    }
    // Picked in settings: kept.
    let picked = try decoder.decode(NotchPreferences.self,
                                    from: Data(#"{"tabBarPlacement":"bottomDock","tabBarPlacementChosen":true}"#.utf8))
    #expect(picked.tabBarPlacement == .bottomDock && picked.tabBarPlacementChosen)
    // The header was never a default, so it stays without the flag.
    let header = try decoder.decode(NotchPreferences.self, from: Data(#"{"tabBarPlacement":"header"}"#.utf8))
    #expect(header.tabBarPlacement == .header)
    // A bottom dock picked now survives the next read.
    var chosen = NotchPreferences()
    chosen.chooseTabBarPlacement(.bottomDock)
    let reread = try decoder.decode(NotchPreferences.self, from: JSONEncoder().encode(chosen))
    #expect(reread.tabBarPlacement == .bottomDock)
}

@Test func notchFullScreenHidesOnlyForFocusApps() {
    #expect(NotchFullScreenFocus.hides(bundleID: "com.apple.Notes"))
    #expect(NotchFullScreenFocus.hides(bundleID: "com.apple.iWork.Keynote"))
    #expect(NotchFullScreenFocus.hides(bundleID: "com.apple.QuickTimePlayerX"))
    #expect(!NotchFullScreenFocus.hides(bundleID: "com.apple.Safari"))
    #expect(!NotchFullScreenFocus.hides(bundleID: "com.apple.dt.Xcode"))
    #expect(!NotchFullScreenFocus.hides(bundleID: nil))
}

@Test func notchlessBuiltInDisplayGetsTheTopPanelOnceAndKeepsTheUsersChoice() throws {
    let builtIn = DisplayInfo(id: "built-in", name: "Built-in", width: 1440, height: 900, isBuiltIn: true)
    let external = DisplayInfo(id: "external", name: "Studio Display", width: 2560, height: 1440)
    var preferences = NotchPreferences()
    // A closed lid hides the built-in display: nothing is decided yet.
    let lidClosed = preferences.adoptBuiltInTopPanel(for: [external])
    #expect(!lidClosed)
    #expect(preferences.additionalDisplayIDs.isEmpty && !preferences.builtInTopPanelDecided)
    let firstSeen = preferences.adoptBuiltInTopPanel(for: [builtIn, external])
    #expect(firstSeen)
    #expect(preferences.additionalDisplayIDs == ["built-in"])
    // The user turns it off; later launches leave it off and external displays stay opt-in.
    preferences.additionalDisplayIDs = []
    var reloaded = try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(preferences))
    let relaunched = reloaded.adoptBuiltInTopPanel(for: [builtIn, external])
    #expect(!relaunched)
    #expect(reloaded.additionalDisplayIDs.isEmpty)
}

@Test func notchedBuiltInDisplayNeedsNoTopPanelEntry() {
    let notched = DisplayInfo(id: "built-in", name: "Built-in", width: 1512, height: 982, notchWidth: 185, notchHeight: 32, isBuiltIn: true)
    var preferences = NotchPreferences()
    let decided = preferences.adoptBuiltInTopPanel(for: [notched])
    #expect(decided)
    #expect(preferences.additionalDisplayIDs.isEmpty && preferences.builtInTopPanelDecided)
}
