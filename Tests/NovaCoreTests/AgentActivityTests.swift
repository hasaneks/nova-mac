import Foundation
import Testing
import NovaCore

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
}
private func day(_ text: String) -> Date {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
}
private func log(_ days: [String: [AgentProviderKind: AgentDayTotals]]) -> AgentActivityLog { AgentActivityLog(days: days) }

@Test func activityLogDecodesLenientlyAndRejectsWrongSchema() throws {
    let json = #"""
    {"schemaVersion":1,"marks":{"claude":1},"days":{
      "2026-10-19":{"claude":{"turns":3,"steps":40,"minutes":25,"failures":1,"costUSD":1.5,"tokens":120000},"codex":{"turns":1,"steps":4,"minutes":3,"failures":0},"grok":{"turns":9}},
      "2026-10-18":{"cursor":{"turns":-1}},
      "2026-13-01":{"claude":{"turns":1}},
      "2026-10-17":{"claude":{"turns":1,"prompt":"secret"}}
    }}
    """#
    let value = try AgentActivityLog.decode(Data(json.utf8))
    #expect(value.days.keys.sorted() == ["2026-10-19"])
    #expect(value.totals(onKey: "2026-10-19") == AgentDayTotals(turns: 4, steps: 44, minutes: 28, failures: 1, costUSD: 1.5, tokens: 120000))
    #expect(value.totals(onKey: "2026-10-19", provider: .codex).costUSD == nil)
    #expect(throws: (any Error).self) { try AgentActivityLog.decode(Data(#"{"schemaVersion":2,"days":{}}"#.utf8)) }
    #expect(throws: (any Error).self) { try AgentActivityLog.decode(Data(repeating: 32, count: AgentActivityLog.maximumBytes + 1)) }
}

@Test func dayKeysFollowTheCalendar() {
    #expect(AgentActivityLog.dayKey(day("2026-01-05"), calendar: utc) == "2026-01-05")
    #expect(AgentActivityLog.isDayKey("2026-02-28"))
    #expect(!AgentActivityLog.isDayKey("2026-2-28"))
    #expect(!AgentActivityLog.isDayKey("2026-00-10"))
    #expect(!AgentActivityLog.isDayKey("abcd-ef-gh"))
}

@Test func totalsOverRecentDaysAndProviderRanking() {
    let value = log(["2026-10-19": [.claude: .init(turns: 2, minutes: 10)], "2026-10-18": [.codex: .init(turns: 1, minutes: 30)],
                     "2026-10-01": [.claude: .init(turns: 9, minutes: 90)]])
    #expect(value.totals(lastDays: 7, endingAt: day("2026-10-19"), calendar: utc).turns == 3)
    #expect(value.totals(lastDays: 30, endingAt: day("2026-10-19"), calendar: utc).minutes == 130)
    #expect(value.providers(lastDays: 7, endingAt: day("2026-10-19"), calendar: utc).map(\.0) == [.codex, .claude])
}

@Test func streakCountsConsecutiveDaysAndToleratesAQuietToday() {
    let active = AgentDayTotals(turns: 1, minutes: 1)
    let value = log(["2026-10-18": [.claude: active], "2026-10-17": [.codex: active], "2026-10-16": [.claude: active],
                     "2026-10-14": [.claude: active], "2026-10-13": [.claude: active]])
    // Nothing yet today: yesterday's run still counts.
    #expect(value.currentStreak(at: day("2026-10-19"), calendar: utc) == 3)
    #expect(value.currentStreak(at: day("2026-10-18"), calendar: utc) == 3)
    // Two quiet days break it.
    #expect(value.currentStreak(at: day("2026-10-20"), calendar: utc) == 0)
    #expect(value.longestStreak(calendar: utc) == 3)
    #expect(log([:]).currentStreak(at: day("2026-10-19"), calendar: utc) == 0)
    // A day holding only zero counts is not active.
    #expect(log(["2026-10-19": [.claude: .init()]]).currentStreak(at: day("2026-10-19"), calendar: utc) == 0)
}

@Test func heatmapAlignsWeeksAndBucketsLevels() {
    // 2026-10-19 is a Monday; weeks start on Monday in this calendar.
    let value = log(["2026-10-19": [.claude: .init(minutes: 100)], "2026-10-18": [.claude: .init(minutes: 50)],
                     "2026-10-12": [.codex: .init(minutes: 1)], "2026-10-11": [.claude: .init(turns: 1)]])
    let map = AgentHeatmap(log: value, endingAt: day("2026-10-19"), weeks: 3, calendar: utc)
    #expect(map.weeks.count == 3)
    #expect(map.weeks.allSatisfy { $0.count == 7 })
    #expect(map.weeks[2][0].key == "2026-10-19")
    #expect(map.weeks[2][1].isFuture)
    #expect(map.weeks[0][0].key == "2026-10-05")
    #expect(map.maximum == 100)
    #expect(map.weeks[2][0].level == 4)
    #expect(map.weeks[1][6].level == 2) // 18th: 50 of 100
    #expect(map.weeks[1][0].level == 1) // 12th: 1 minute
    #expect(map.weeks[0][6].value == 1) // 11th: a turn without minutes still shows
    #expect(map.weeks[2][3].level == 0)
    #expect(AgentHeatmap.level(0, maximum: 10) == 0)
    #expect(AgentHeatmap.level(10, maximum: 10) == 4)
    #expect(AgentHeatmap.level(3, maximum: 10) == 2)
    // Provider filter.
    #expect(AgentHeatmap(log: value, endingAt: day("2026-10-19"), weeks: 3, provider: .codex, calendar: utc).maximum == 1)
    // Month labels start where the 1st falls.
    let year = AgentHeatmap(log: value, endingAt: day("2026-10-19"), weeks: 10, calendar: utc)
    #expect(year.monthStarts(calendar: utc).map { utc.component(.month, from: $0.date) } == [9, 10])
}

@Test func devServersMergeFamiliesAndSkipHelpers() {
    let sockets = [
        DevServerSocket(pid: 10, process: "node", port: 5173, loopbackOnly: true),
        DevServerSocket(pid: 10, process: "node", port: 5173, loopbackOnly: false),
        DevServerSocket(pid: 11, process: "ControlCe", port: 7000, loopbackOnly: false),
        DevServerSocket(pid: 12, process: "Nova", port: 3000, loopbackOnly: true),
        DevServerSocket(pid: 13, process: "postgres", port: 5432, loopbackOnly: true),
        DevServerSocket(pid: 14, process: "Code Helper", port: 61000, loopbackOnly: true),
        DevServerSocket(pid: 15, process: "python3", port: 8000, loopbackOnly: true),
        DevServerSocket(pid: 16, process: "mDNS", port: 53, loopbackOnly: true),
        DevServerSocket(pid: 99, process: "next-server", port: 3001, loopbackOnly: true)
    ]
    let list = DevServerList.servers(from: sockets, excludingPID: 99)
    #expect(list.map(\.port) == [5173, 5432, 8000])
    #expect(list[0].loopbackOnly == false)
    #expect(list[0].kind == "Vite")
    #expect(list[1].kind == "PostgreSQL" && !list[1].speaksHTTP)
    #expect(list[2].kind == nil && list[2].speaksHTTP)
    #expect(DevServerList.kind(port: 3000, process: "next-server (v15)") == "Next.js")
    // A port alone does not name a framework for another runtime.
    #expect(DevServerList.kind(port: 5173, process: "Python") == nil)
    #expect(DevServerList.servers(from: [DevServerSocket(pid: 1, process: "Google Chrome", port: 9222, loopbackOnly: true),
                                         DevServerSocket(pid: 2, process: "adb", port: 5037, loopbackOnly: true)], excludingPID: 0).isEmpty)
}

@Test func dayKeysStayGregorianUnderABuddhistCalendar() {
    var buddhist = Calendar(identifier: .buddhist)
    buddhist.locale = Locale(identifier: "th_TH")
    buddhist.timeZone = TimeZone(identifier: "Asia/Bangkok")!
    buddhist.firstWeekday = 1
    // 2026-10-19 12:00 UTC is 19:00 in Bangkok; the Buddhist year is 2569 but the key stays Gregorian.
    #expect(buddhist.component(.year, from: day("2026-10-19")) == 2569)
    #expect(AgentActivityLog.dayKey(day("2026-10-19"), calendar: buddhist) == "2026-10-19")
    // 20:00 UTC is already the next day in Bangkok: the key follows the calendar's time zone.
    #expect(AgentActivityLog.dayKey(day("2026-10-19").addingTimeInterval(8 * 3600), calendar: buddhist) == "2026-10-20")
    let active = AgentDayTotals(turns: 1, minutes: 5)
    let value = log(["2026-10-17": [.claude: active], "2026-10-18": [.claude: active], "2026-10-19": [.codex: active]])
    #expect(value.totals(on: day("2026-10-19"), calendar: buddhist).minutes == 5)
    #expect(value.totals(lastDays: 3, endingAt: day("2026-10-19"), calendar: buddhist).minutes == 15)
    #expect(value.currentStreak(at: day("2026-10-19"), calendar: buddhist) == 3)
    #expect(value.longestStreak(calendar: buddhist) == 3)
    let map = AgentHeatmap(log: value, endingAt: day("2026-10-19"), weeks: 2, calendar: buddhist)
    #expect(map.weeks.joined().filter { $0.value > 0 }.map(\.key) == ["2026-10-17", "2026-10-18", "2026-10-19"])
    // The user's first weekday still orders the rows (Sunday first here).
    var bangkok = Calendar(identifier: .gregorian)
    bangkok.timeZone = buddhist.timeZone
    #expect(bangkok.component(.weekday, from: map.weeks[0][0].date) == 1)
}

@Test func ipv6OnlyServersAreProbedOnIPv6Loopback() {
    let sockets = [
        DevServerSocket(pid: 20, process: "node", port: 5173, loopbackOnly: true, acceptsIPv4: false),
        DevServerSocket(pid: 21, process: "python3", port: 8000, loopbackOnly: true, acceptsIPv4: false),
        DevServerSocket(pid: 21, process: "python3", port: 8000, loopbackOnly: true, acceptsIPv4: true),
        DevServerSocket(pid: 22, process: "ruby", port: 3000, loopbackOnly: false)
    ]
    let list = DevServerList.servers(from: sockets, excludingPID: 0)
    #expect(list.map(\.port) == [3000, 5173, 8000])
    #expect(list.map(\.acceptsIPv4) == [true, false, true])
    #expect(list.map { $0.probeURL?.absoluteString } == ["http://127.0.0.1:3000/", "http://[::1]:5173/", "http://127.0.0.1:8000/"])
    #expect(list[1].probeURL?.host() == "::1")
}

@Test func devServerProbeHealth() {
    #expect(DevServerProbe(status: 200, latency: 0.01).health == .ok)
    #expect(DevServerProbe(status: 302, latency: 0.01).health == .redirect)
    #expect(DevServerProbe(status: 404, latency: 0.01).health == .clientError)
    #expect(DevServerProbe(status: 503, latency: 0.01).health == .serverError)
    #expect(DevServerProbe(status: nil, latency: nil).health == .noResponse)
}

@Test func appLinkAcceptsBundleIdentifiersOnly() {
    #expect(AgentAppLink.isValidBundleID("com.apple.Terminal"))
    #expect(AgentAppLink.isValidBundleID("com.todesktop.230313mzl4w4u92"))
    #expect(AgentAppLink.isValidBundleID("dev.warp.Warp-Stable"))
    #expect(!AgentAppLink.isValidBundleID("Terminal"))
    #expect(!AgentAppLink.isValidBundleID("/Applications/Terminal.app"))
    #expect(!AgentAppLink.isValidBundleID("com..apple"))
    #expect(!AgentAppLink.isValidBundleID("com.apple.Terminal; rm"))
    #expect(!AgentAppLink.isValidBundleID("a." + String(repeating: "b", count: 120)))
}

@Test func snapshotCarriesModelAppAndTokens() throws {
    let base = #"{"schemaVersion":1,"provider":"claude","sessionID":"\#(String(repeating: "e", count: 64))","label":"nova","state":"working","event":"StatusLine","updatedAt":1999999990,"activityUpdatedAt":1999999990"#
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let value = try AgentSnapshot.decode(Data((base + #","model":"Opus 4.1","app":"com.apple.Terminal","tokens":1800}"#).utf8), now: now)
    #expect(value.model == "Opus 4.1" && value.app == "com.apple.Terminal" && value.tokens == 1800)
    for bad in [#","model":"<b>x</b>"}"#, #","app":"Terminal"}"#, #","tokens":-1}"#, #","model":""}"#] {
        #expect(throws: (any Error).self) { try AgentSnapshot.decode(Data((base + bad).utf8), now: now) }
    }
}
