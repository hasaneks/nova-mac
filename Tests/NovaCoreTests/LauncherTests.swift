import Foundation
import Testing
@testable import NovaCore

// MARK: Calculator

@Test func launcherCalculatorFollowsPrecedenceAndAssociativity() {
    #expect(LauncherCalculator.evaluate("2+3*4") == 14)
    #expect(LauncherCalculator.evaluate("(2+3)*4") == 20)
    #expect(LauncherCalculator.evaluate("2^3^2") == 512) // right-associative
    #expect(LauncherCalculator.evaluate("-2^2") == -4)
    #expect(LauncherCalculator.evaluate("2*-3") == -6)
    #expect(LauncherCalculator.evaluate("10 - 4 - 3") == 3)
    #expect(LauncherCalculator.evaluate("100 / 8") == 12.5)
    #expect(LauncherCalculator.evaluate("=7*6") == 42)
    #expect(LauncherCalculator.evaluate("3 x 4") == 12)
    #expect(LauncherCalculator.evaluate("8 ÷ 2 × 3") == 12)
}

@Test func launcherCalculatorReadsBothDecimalSeparatorsAndConstants() {
    #expect(LauncherCalculator.evaluate("1,5 + 1,5") == 3)
    #expect(LauncherCalculator.evaluate("1.5 * 2") == 3)
    #expect(LauncherCalculator.evaluate("1.000,5 + 0,5") == 1001)
    #expect(LauncherCalculator.evaluate("1,000.5 + 0.5") == 1001)
    #expect(LauncherCalculator.evaluate("1.000.000 / 1000") == 1000)
    #expect(LauncherCalculator.evaluate(",5 * 4") == 2)
    #expect(LauncherCalculator.evaluate("2 * pi") == 2 * Double.pi)
    #expect(LauncherCalculator.evaluate("π * 1") == Double.pi)
    #expect(LauncherCalculator.evaluate("e ^ 1") == M_E)
}

@Test func launcherCalculatorPercentIsPostfixAndRemainderBetweenOperands() {
    #expect(LauncherCalculator.evaluate("50%") == 0.5)
    #expect(LauncherCalculator.evaluate("200 * 15%") == 30)
    #expect(LauncherCalculator.evaluate("10 % 3") == 1)
    #expect(LauncherCalculator.evaluate("10%3") == 1)
    #expect(LauncherCalculator.evaluate("(10)%(4)") == 2)
    // Adding or taking off a percentage scales the left side.
    #expect(LauncherCalculator.evaluate("200 + 10%") == 220)
    #expect(LauncherCalculator.evaluate("200 - 25%") == 150)
    #expect(LauncherCalculator.evaluate("100 + 10% + 10%") == 121)
    #expect(LauncherCalculator.evaluate("50% + 1") == 1.5)
    #expect(LauncherCalculator.evaluate("200 + 2 * 10%") == 200.2) // a product is not a bare percentage
    #expect(LauncherCalculator.evaluate("(200 + 10%) * 2") == 440)
}

@Test func launcherCalculatorReadsGroupingByLocale() {
    let us = Locale(identifier: "en_US")
    let tr = Locale(identifier: "tr_TR")
    #expect(LauncherCalculator.evaluate("1,000 * 3", locale: us) == 3000)
    #expect(LauncherCalculator.evaluate("1.000 + 1", locale: us) == 2)
    #expect(LauncherCalculator.evaluate("2,5 * 2", locale: us) == 5)
    #expect(LauncherCalculator.evaluate("1,0000 + 1", locale: us) == 2)
    #expect(LauncherCalculator.evaluate("1.234.567 + 1", locale: us) == 1_234_568)
    #expect(LauncherCalculator.evaluate("1.000 + 1", locale: tr) == 1001)
    #expect(LauncherCalculator.evaluate("1,000 * 3", locale: tr) == 3)
    #expect(LauncherCalculator.evaluate("2.5 * 2", locale: tr) == 5)
    #expect(LauncherCalculator.evaluate("1.234.567 + 1", locale: tr) == 1_234_568)
    #expect(LauncherCalculator.evaluate("1.234,5 + 0,5", locale: tr) == 1235)
    #expect(close(LauncherUnits.parse("1,000 m to km", locale: us)?.result, 1))
    #expect(close(LauncherUnits.parse("1.000 m to km", locale: tr)?.result, 1))
    #expect(close(LauncherUnits.parse("1,5 km to m", locale: us)?.result, 1500))
}

@Test func launcherFormatKeepsSmallUnitResultsVisible() throws {
    let us = Locale(identifier: "en_US")
    let tr = Locale(identifier: "tr_TR")
    let millimeter = LauncherCalculator.format(try #require(LauncherUnits.parse("1 mm to km", locale: us)).result,
                                               locale: us, significantDigits: 6)
    #expect(millimeter != "0")
    #expect(millimeter.uppercased().contains("E"))
    #expect(Double(millimeter.uppercased()) == 1e-6)
    #expect(LauncherCalculator.format(3.106855961, locale: us, significantDigits: 6) == "3.10686")
    #expect(LauncherCalculator.format(0.000123456, locale: tr, significantDigits: 6) == "0,000123456")
    #expect(LauncherCalculator.format(1_234_567.891, locale: us, significantDigits: 6) == "1234568")
    #expect(LauncherCalculator.format(0.5, locale: us, significantDigits: 6) == "0.5")
    #expect(LauncherCalculator.format(0, locale: us, significantDigits: 6) == "0")
    #expect(LauncherCalculator.format(2e15, locale: us, significantDigits: 6).uppercased().contains("E"))
    #expect(LauncherCalculator.format(246_913_578, locale: us) == "246913578") // integers are never rounded
}

@Test func launcherCalculatorRejectsSearchesAndMalformedInput() {
    for input in ["", "42", "pi", "-", "safari", "2+", "(2+3", "2+3)", "2**3", "1/0", "5 % 0", "1..2", "1.2.3 + 1",
                  "10^400", "2 + abc", "sqrt(4)", "1,2,3 + 1", "NSExpression", "FUNCTION(1,'x')", "2 + 3 km"] {
        #expect(LauncherCalculator.evaluate(input) == nil, "\(input)")
    }
    // Deep nesting fails safely instead of overflowing the stack.
    #expect(LauncherCalculator.evaluate(String(repeating: "(", count: 500) + "1" + String(repeating: ")", count: 500) + "+1") == nil)
    #expect(LauncherCalculator.evaluate(String(repeating: "-", count: 150) + "1+1") == nil)
    #expect(LauncherCalculator.evaluate(String(repeating: "1+", count: 150) + "1") == nil) // over the length cap
}

@Test func launcherCalculatorFormatsForTheLocaleWithoutGrouping() {
    #expect(LauncherCalculator.format(1234.5, locale: Locale(identifier: "tr_TR")) == "1234,5")
    #expect(LauncherCalculator.format(1234.5, locale: Locale(identifier: "en_US")) == "1234.5")
    #expect(LauncherCalculator.format(0.1 + 0.2, locale: Locale(identifier: "en_US")) == "0.3")
    #expect(LauncherCalculator.evaluate("0*-1") == 0)
    #expect(LauncherCalculator.format(2e20, locale: Locale(identifier: "en_US")).contains("E"))
}

// MARK: Units

private func convert(_ text: String) -> Double? { LauncherUnits.parse(text)?.result }
private func close(_ value: Double?, _ expected: Double, _ tolerance: Double = 1e-3) -> Bool {
    guard let value else { return false }
    return abs(value - expected) <= tolerance
}

@Test func launcherUnitsParseEnglishPhrasings() {
    #expect(close(convert("5 km to mi"), 3.10686))
    #expect(close(convert("5 km in mi"), 3.10686))
    #expect(close(convert("5km mi"), 3.10686))
    #expect(close(convert("10 in cm"), 25.4)) // "in" as the inch
    #expect(close(convert("2 lbs to kg"), 0.907185))
    #expect(close(convert("1 gallon to liters"), 3.78541))
    #expect(close(convert("60 mph km/h"), 96.5606))
    #expect(close(convert("1 gb mb"), 1000))
    #expect(close(convert("1 gib mib"), 1024))
    #expect(close(convert("8 bits to bytes"), 1))
    #expect(close(convert("2 weeks to days"), 14))
    #expect(close(convert("1 fl oz to ml"), 29.5735))
    #expect(close(convert("3 nautical miles -> km"), 5.556))
}

@Test func launcherUnitsReadDataSymbolCaseAndTons() {
    #expect(close(convert("100 Mb to MB"), 12.5))
    #expect(close(convert("1 MB to Mb"), 8))
    #expect(close(convert("8 b to B"), 1))
    #expect(close(convert("1 GB to Gb"), 8))
    #expect(close(convert("1 kB to Kb"), 8))
    #expect(close(convert("1 KB to B"), 1000))
    #expect(close(convert("1 gb mb"), 1000)) // lower-case names stay bytes
    #expect(close(convert("1 ton to kg"), 1000))
    #expect(close(convert("1 short ton to kg"), 907.18474))
    #expect(close(convert("1 long ton to kg"), 1016.0469))
    #expect(close(convert("1 long ton to lb"), 2240, 0.01))
}

@Test func launcherUnitsHandleTemperatureOffsets() {
    #expect(close(convert("100 f c"), 37.7778))
    #expect(close(convert("0 c to f"), 32))
    #expect(close(convert("-40 °C °F"), -40))
    #expect(close(convert("300 k c"), 26.85))
}

@Test func launcherUnitsParseTurkishPhrasings() {
    #expect(close(convert("3 saat dakika"), 180))
    #expect(close(convert("5 kilometre kaç mil"), 3.10686))
    #expect(close(convert("5 km'den mil'e"), 3.10686))
    #expect(close(convert("2,5 kilo gram"), 2500))
    #expect(close(convert("1 gün saat"), 24))
    #expect(close(convert("90 dakika saat"), 1.5))
    #expect(close(convert("1 yemek kaşığı çay kaşığı"), 3))
    #expect(close(convert("100 santigrat fahrenhayt"), 212))
    #expect(close(convert("1 GB kaç MB eder"), 1000))
}

@Test func launcherUnitsRejectMismatchedOrIncompleteInput() {
    for input in ["", "5", "5 km", "km to mi", "5 km to kg", "5 km to banana", "5 apples to pears", "2 + 3", "safari",
                  String(repeating: "5 km to mi ", count: 20)] {
        #expect(LauncherUnits.parse(input) == nil, "\(input)")
    }
}

@Test func launcherUnitSymbolsFollowTheLanguage() throws {
    let hours = try #require(LauncherUnits.parse("120 dakika saat"))
    #expect(LauncherUnits.symbol(for: hours.to, language: "tr") == "sa")
    #expect(LauncherUnits.symbol(for: hours.to, language: "en") == "h")
    let days = try #require(LauncherUnits.parse("48 hours days"))
    #expect(LauncherUnits.symbol(for: days.to, language: "tr") == "gün")
    let miles = try #require(LauncherUnits.parse("5 km mi"))
    #expect(LauncherUnits.symbol(for: miles.to, language: "tr") == "mi")
}

// MARK: Ranking

@Test func launcherRankingOrdersPrefixWordStartInitialsAndSubsequence() throws {
    let prefix = try #require(LauncherRanking.score(query: "saf", candidate: "Safari"))
    let wordStart = try #require(LauncherRanking.score(query: "stu", candidate: "Visual Studio Code"))
    let initials = try #require(LauncherRanking.score(query: "vsc", candidate: "Visual Studio Code"))
    let substring = try #require(LauncherRanking.score(query: "fari", candidate: "Safari"))
    let subsequence = try #require(LauncherRanking.score(query: "sfr", candidate: "Safari"))
    #expect(prefix > wordStart)
    #expect(wordStart > initials)
    #expect(initials > substring)
    #expect(substring > subsequence)
    #expect(LauncherRanking.score(query: "xyz", candidate: "Safari") == nil)
    #expect(LauncherRanking.score(query: "safari", candidate: "Safari") == 1000)
    // Shorter names win ties.
    #expect(LauncherRanking.score(query: "no", candidate: "Notes")! > LauncherRanking.score(query: "no", candidate: "Notes Helper")!)
    // Camel case splits words.
    #expect(LauncherRanking.score(query: "cap", candidate: "ScreenCapture")! >= 700)
    #expect(LauncherRanking.score(query: "visual code", candidate: "Visual Studio Code")! >= 650)
}

@Test func launcherRankingFoldsTurkishCaseAndDiacritics() {
    #expect(LauncherRanking.fold("İSTANBUL") == "istanbul")
    #expect(LauncherRanking.fold("Işık") == "isik")
    #expect(LauncherRanking.fold("ŞÇĞÜÖ") == "scguo")
    #expect(LauncherRanking.score(query: "hesap", candidate: "Hesap Makinesi") != nil)
    #expect(LauncherRanking.score(query: "gorsel", candidate: "Görsel Önizleme")! >= 850)
    #expect(LauncherRanking.score(query: "ONIZ", candidate: "Görsel Önizleme")! >= 700)
    #expect(LauncherRanking.score(query: "isik", candidate: "IŞIK")! == 1000)
    #expect(LauncherRanking.score(query: "", candidate: "Safari") == nil)
}

// MARK: Nova actions

@Test func launcherActionsMatchTurkishAndEnglishKeywords() {
    let daily = UUID()
    let candidates = [
        LauncherActionCandidate(action: .standby, title: "Bekleme"),
        LauncherActionCandidate(action: .keepAwake, title: "Uyanık tut"),
        LauncherActionCandidate(action: .pomodoro, title: "Pomodoro"),
        LauncherActionCandidate(action: .studio, title: "Düzenleyiciyi aç"),
        LauncherActionCandidate(action: .mode(daily), title: "Günlük")
    ]
    #expect(LauncherActionMatcher.matches("bekle", in: candidates).first?.action == .standby)
    #expect(LauncherActionMatcher.matches("standby", in: candidates).first?.action == .standby)
    #expect(LauncherActionMatcher.matches("uyanik", in: candidates).first?.action == .keepAwake)
    #expect(LauncherActionMatcher.matches("keep awake", in: candidates).first?.action == .keepAwake)
    #expect(LauncherActionMatcher.matches("odak", in: candidates).first?.action == .pomodoro)
    #expect(LauncherActionMatcher.matches("pomo", in: candidates).first?.action == .pomodoro)
    #expect(LauncherActionMatcher.matches("gunluk", in: candidates).first?.action == .mode(daily))
    #expect(LauncherActionMatcher.matches("mod gün", in: candidates).first?.action == .mode(daily))
    #expect(LauncherActionMatcher.matches("zzzz", in: candidates).isEmpty)
    #expect(LauncherActionMatcher.matches("ta", in: candidates).isEmpty) // no mid-keyword hits
    #expect(LauncherActionMatcher.matches("ler", in: candidates).isEmpty)
    #expect(LauncherActionMatcher.matches("rutin", in: candidates, limit: 1).count == 1)
}

@Test func launcherActionScoresIncludeModeNameKeywords() throws {
    let daily = LauncherActionCandidate(action: .mode(UUID()), title: "Günlük")
    let match = try #require(LauncherActionMatcher.scoredMatches("mod gün", in: [daily]).first)
    // The "mod <name>" keyword is what matched; the plain keywords alone score lower or not at all.
    let plain = LauncherActionMatcher.score("mod gün", daily.title, daily.action.keywords) ?? Int.min
    #expect(match.score > plain)
    #expect(LauncherActionMatcher.matches("mod gün", in: [daily]) == [daily])
}

// MARK: Preferences

@Test func launcherHotKeyDefaultsAndDecodesBackwardCompatibly() throws {
    #expect(NotchPreferences().launcherHotKey == .optionSpace)
    // Documents saved before the launcher keep every other setting and get the default shortcut.
    let old = try JSONDecoder().decode(NotchPreferences.self, from: Data(#"{"pinTimeoutSeconds": 20, "reverseSwipe": true}"#.utf8))
    #expect(old.launcherHotKey == .optionSpace)
    #expect(old.pinTimeoutSeconds == 20 && old.reverseSwipe)
    var value = NotchPreferences()
    value.launcherHotKey = .off
    #expect(try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(value)).launcherHotKey == .off)
    // An unknown future shortcut falls back instead of failing the whole document.
    let future = try JSONDecoder().decode(NotchPreferences.self, from: Data(#"{"launcherHotKey": "hyperSpace"}"#.utf8))
    #expect(future.launcherHotKey == .optionSpace)
    // The retired ⌃Space choice (taken by macOS input-source switching) becomes ⌃⌥Space.
    let retired = try JSONDecoder().decode(NotchPreferences.self, from: Data(#"{"launcherHotKey": "controlSpace"}"#.utf8))
    #expect(retired.launcherHotKey == .optionSpace)
    let retiredNext = try JSONDecoder().decode(NotchPreferences.self, from: Data(#"{"launcherHotKey": "controlOptionSpace"}"#.utf8))
    #expect(retiredNext.launcherHotKey == .optionSpace)
    value.launcherHotKey = .commandShiftSpace
    #expect(try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(value)).launcherHotKey == .commandShiftSpace)
    #expect(!LauncherHotKey.allCases.map(\.rawValue).contains("controlSpace"))
}
