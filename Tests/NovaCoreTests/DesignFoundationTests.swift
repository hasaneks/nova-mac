import Foundation
import Testing
import NovaCore

@Test func widgetStyleDefaultsAndRejectsUnknownStyles() throws {
    #expect(WidgetStyleCatalog.defaultStyle(for: .prayer) == "silhouette")
    #expect(WidgetInstance(kind: .clock).resolvedStyle == "digital")
    #expect(WidgetInstance(kind: .clock, style: "flip").resolvedStyle == "flip")
    #expect(WidgetInstance(kind: .clock, style: "nope").resolvedStyle == "digital")
    for kind in WidgetKind.allCases { #expect(!WidgetStyleCatalog.styles(for: kind).isEmpty) }

    let encoded = try JSONEncoder().encode(WidgetInstance(kind: .weather, style: "scene"))
    #expect(try JSONDecoder().decode(WidgetInstance.self, from: encoded).style == "scene")
    var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    object["style"] = "from-the-future"
    let future = try JSONDecoder().decode(WidgetInstance.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(future.style == nil)
    object.removeValue(forKey: "style")
    #expect(try JSONDecoder().decode(WidgetInstance.self, from: JSONSerialization.data(withJSONObject: object)).style == nil)
}

@Test func skyPhaseFollowsSunTimes() {
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    let times = SkyPhase.Times(dawn: base.addingTimeInterval(-3600), sunrise: base, sunset: base.addingTimeInterval(11 * 3600),
                               dusk: base.addingTimeInterval(12.5 * 3600))
    #expect(SkyPhase.at(base.addingTimeInterval(-7200), times: times) == .night)
    #expect(SkyPhase.at(base.addingTimeInterval(-1800), times: times) == .dawn)
    #expect(SkyPhase.at(base.addingTimeInterval(1800), times: times) == .morning)
    #expect(SkyPhase.at(base.addingTimeInterval(5 * 3600), times: times) == .day)
    #expect(SkyPhase.at(base.addingTimeInterval(10 * 3600), times: times) == .golden)
    #expect(SkyPhase.at(base.addingTimeInterval(11 * 3600), times: times) == .sunset)
    #expect(SkyPhase.at(base.addingTimeInterval(12 * 3600), times: times) == .dusk)
    #expect(SkyPhase.at(base.addingTimeInterval(13 * 3600), times: times) == .night)
    #expect(SkyPhase.sunProgress(base.addingTimeInterval(5.5 * 3600), times: times) == 0.5)
    #expect(SkyPhase.sunProgress(base.addingTimeInterval(-60), times: times) == nil)
}

@Test func moonPhaseMatchesKnownDates() {
    // 2026-10-26 ≈ full moon, 2026-11-09 ≈ new moon (published lunar calendar).
    let full = SkyPhase.moonPhase(at: ISO8601DateFormatter().date(from: "2026-10-26T04:00:00Z")!)
    let new = SkyPhase.moonPhase(at: ISO8601DateFormatter().date(from: "2026-11-09T07:00:00Z")!)
    #expect(abs(full - 0.5) < 0.06)
    #expect(new < 0.06 || new > 0.94)
}

@Test func turkishWordClockUsesCaseEndings() {
    #expect(WordClock.phrase(hour: 15, minute: 0, language: "tr").words == ["SAAT", "ÜÇ"])
    #expect(WordClock.phrase(hour: 3, minute: 15, language: "tr").words == ["ÜÇÜ", "ÇEYREK", "GEÇİYOR"])
    #expect(WordClock.phrase(hour: 3, minute: 45, language: "tr").words == ["DÖRDE", "ÇEYREK", "VAR"])
    #expect(WordClock.phrase(hour: 6, minute: 30, language: "tr").words == ["SAAT", "ALTI", "BUÇUK"])
    #expect(WordClock.phrase(hour: 23, minute: 57, language: "tr") == .init(words: ["ON İKİYE", "BEŞ", "VAR"], extraMinutes: 2))
    #expect(WordClock.phrase(hour: 9, minute: 20, language: "tr").words == ["DOKUZU", "YİRMİ", "GEÇİYOR"])
}

@Test func englishWordClock() {
    #expect(WordClock.phrase(hour: 15, minute: 30, language: "en").words == ["HALF", "PAST", "THREE"])
    #expect(WordClock.phrase(hour: 15, minute: 40, language: "en").words == ["TWENTY", "TO", "FOUR"])
    #expect(WordClock.phrase(hour: 0, minute: 2, language: "en") == .init(words: ["IT IS", "TWELVE", "O'CLOCK"], extraMinutes: 2))
}
