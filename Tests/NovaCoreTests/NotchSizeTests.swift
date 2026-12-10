import Foundation
import Testing
import NovaCore

@Test func notchSizeMissingFromAnOlderDocumentKeepsTodaysGeometry() throws {
    let stored = try JSONDecoder().decode(NotchPreferences.self, from: Data("{\"hideSensitiveData\":true}".utf8))
    #expect(stored.size == .standard)
    #expect(stored.displaySizes.isEmpty)
    for (cutout, screen) in [(0.0, 1512.0), (185.0, 1512.0), (0.0, 1920.0), (0.0, 600.0)] {
        let old = min(screen - 24, max(700, cutout + 470))
        #expect(NotchSizing.expandedWidth(cutoutWidth: cutout, screenWidth: screen, size: stored.size(for: "ext")) == old)
    }
    #expect(NotchSizing.maxBodyHeight(size: .standard) == 330)
    let idle = NotchSizing.idleBand(cutoutWidth: 0, cutoutHeight: 0, size: .standard, compactVisible: false)
    #expect(idle.width == 96 && idle.height == 8)
    #expect(NotchSizing.idleBand(cutoutWidth: 0, cutoutHeight: 0, size: .standard, compactVisible: true).height == 26)
}

@Test func notchSizeClampsOutOfRangeAndDropsInvalidValues() throws {
    let wild = NotchSize(expandedWidth: 99_999, maxBodyHeight: -5, idleWidth: 1, idleHeight: 500)
    #expect(wild.expandedWidth == NotchSize.expandedWidthRange.upperBound)
    #expect(wild.maxBodyHeight == NotchSize.maxBodyHeightRange.lowerBound)
    #expect(wild.idleWidth == NotchSize.idleWidthRange.lowerBound)
    #expect(wild.idleHeight == NotchSize.idleHeightRange.upperBound)
    let decoded = try JSONDecoder().decode(NotchSize.self, from: Data(
        "{\"expandedWidth\":\"wide\",\"maxBodyHeight\":9000,\"idleWidth\":150,\"future\":1}".utf8))
    #expect(decoded.expandedWidth == nil)
    #expect(decoded.maxBodyHeight == NotchSize.maxBodyHeightRange.upperBound)
    #expect(decoded.idleWidth == 150 && decoded.idleHeight == 8)
    // A broken size from a newer build does not fail the other notch settings.
    let preferences = try JSONDecoder().decode(NotchPreferences.self, from: Data(
        "{\"size\":7,\"displaySizes\":{\"\":{\"idleWidth\":200},\"ext\":{\"idleWidth\":200}},\"reverseSwipe\":true}".utf8))
    #expect(preferences.reverseSwipe)
    #expect(preferences.size == .standard)
    #expect(Array(preferences.displaySizes.keys) == ["ext"])
}

@Test func notchSizeDisplayEntryOverridesSharedUntilReset() throws {
    var preferences = NotchPreferences()
    preferences.setSize(NotchSize(maxBodyHeight: 400), for: nil)
    var external = NotchSize(expandedWidth: 900)
    external.apply(.large)
    preferences.setSize(external, for: "ext")
    #expect(preferences.size(for: "builtin").maxBodyHeight == 400)
    #expect(preferences.size(for: "ext") == external)
    #expect(preferences.size(for: nil).maxBodyHeight == 400)
    #expect(preferences.hasOwnSize("ext") && !preferences.hasOwnSize("builtin"))
    let roundTrip = try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(preferences))
    #expect(roundTrip == preferences)
    preferences.resetSize(for: "ext")
    #expect(preferences.size(for: "ext").maxBodyHeight == 400)
    #expect(preferences.size(for: "ext").expandedWidth == nil)
}

@Test func notchSizeWidthStaysOnScreenAndHousingWinsTheClosedBand() {
    let wide = NotchSize(expandedWidth: 1200, idleWidth: 250, idleHeight: 30)
    #expect(NotchSizing.expandedWidth(cutoutWidth: 0, screenWidth: 1024, size: wide) == 1000)
    #expect(NotchSizing.expandedWidth(cutoutWidth: 0, screenWidth: 2560, size: wide) == 1200)
    // A custom width never squeezes the header beside the camera housing.
    #expect(NotchSizing.expandedWidth(cutoutWidth: 185, screenWidth: 1512, size: NotchSize(expandedWidth: 560)) == 560)
    // The housing sets the closed height; a closed width wider than the housing still applies there.
    let housing = NotchSizing.idleBand(cutoutWidth: 185, cutoutHeight: 32, size: wide, compactVisible: true)
    #expect(housing.width == 250 && housing.height == 32)
    let standardHousing = NotchSizing.idleBand(cutoutWidth: 185, cutoutHeight: 32, size: .standard, compactVisible: false)
    #expect(standardHousing.width == 185)
    let band = NotchSizing.idleBand(cutoutWidth: 0, cutoutHeight: 0, size: wide, compactVisible: false)
    #expect(band.width == 250 && band.height == 30)
}

@Test func notchSizeIdlePresetsAreRecognized() {
    var size = NotchSize()
    #expect(size.idlePreset == .small)
    size.apply(.medium)
    #expect(size.idlePreset == .medium)
    size.idleWidth = 101
    #expect(size.idlePreset == nil)
    for preset in NotchSize.IdlePreset.allCases {
        #expect(NotchSize.idleWidthRange.contains(preset.width) && NotchSize.idleHeightRange.contains(preset.height))
    }
}

@Test func notchClosedWidthCoversWingsAndNeverHidesTheHousing() {
    let wide = NotchSize(idleWidth: 320)
    #expect(NotchSizing.closedWidth(cutoutWidth: 185, size: .standard) == 185)
    #expect(NotchSizing.closedWidth(cutoutWidth: 185, size: wide) == 320)
    #expect(NotchSizing.closedWidth(cutoutWidth: 0, size: wide) == 320)
    // Narrow wings stretch to the closed width; wide wing content still widens the notch.
    #expect(NotchSizing.compactWidth(contentWidth: 260, cutoutWidth: 185, size: wide) == 320)
    #expect(NotchSizing.compactWidth(contentWidth: 360, cutoutWidth: 185, size: wide) == 360)
    #expect(NotchSizing.compactWidth(contentWidth: 140, cutoutWidth: 0, size: .standard) == 140)
    #expect(NotchSize(idleWidth: 999).idleWidth == NotchSize.idleWidthRange.upperBound)
}
