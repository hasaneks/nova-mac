import Foundation
import Testing
import NovaCore

private let istanbul = TimeZone(identifier: "Europe/Istanbul")!
private var calendar: Calendar {
    var value = Calendar(identifier: .gregorian); value.timeZone = istanbul; return value
}
/// Tuesday 20 October 2026, 14:00 in Istanbul.
private let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 14, minute: 0))!

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 10) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}
private func parse(_ text: String, defaultHour: Int = 9) -> TodoQuickEntry {
    TodoQuickParser.parse(text, now: now, calendar: calendar, defaultHour: defaultHour)
}

// MARK: - List

private func add(_ list: inout TodoList, title: String, remindAt: Date? = nil, now: Date) throws -> TodoItem {
    let item = list.add(title: title, remindAt: remindAt, now: now)
    return try #require(item)
}

@Test func todoListAddsOnTopAndTrimsTitles() throws {
    var list = TodoList()
    let first = try add(&list, title: "  rapor  ", now: now)
    let second = try add(&list, title: "spor\nsalonu", now: now.addingTimeInterval(1))
    #expect(first.title == "rapor")
    #expect(second.title == "spor salonu")
    #expect(list.visible().map(\.id) == [second.id, first.id])
    let blank = list.add(title: "   \n ", now: now)
    #expect(blank == nil)
    let long = try add(&list, title: String(repeating: "a", count: 900), now: now)
    #expect(long.title.count == TodoItem.titleLimit)
}

@Test func todoListTogglesAndSortsDoneNewestFirst() throws {
    var list = TodoList()
    let a = try add(&list, title: "a", now: now)
    let b = try add(&list, title: "b", now: now)
    let c = try add(&list, title: "c", now: now)
    list.toggle(id: a.id, now: now.addingTimeInterval(10))
    list.toggle(id: c.id, now: now.addingTimeInterval(20))
    #expect(list.visible().map(\.id) == [b.id, c.id, a.id])
    #expect(list.visible(hideCompleted: true).map(\.id) == [b.id])
    #expect(list.item(c.id)?.completedAt == now.addingTimeInterval(20))
    #expect(list.openCount == 1)
    // Reopened goes back on top, without a completion date.
    list.toggle(id: a.id, now: now)
    #expect(list.visible(hideCompleted: true).map(\.id) == [a.id, b.id])
    #expect(list.item(a.id)?.completedAt == nil)
}

@Test func todoListRenamesDeletesAndMoves() throws {
    var list = TodoList()
    let a = try add(&list, title: "a", now: now)
    let b = try add(&list, title: "b", now: now)
    let c = try add(&list, title: "c", now: now)
    // Visible order: c, b, a
    let blank = list.rename(id: a.id, title: "  ")
    let renamed = list.rename(id: a.id, title: " A ")
    #expect(!blank && renamed)
    #expect(list.item(a.id)?.title == "A")
    list.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
    #expect(list.visible().map(\.id) == [b.id, a.id, c.id])
    list.move(id: c.id, by: -1)
    #expect(list.visible().map(\.id) == [b.id, c.id, a.id])
    list.move(id: b.id, by: 1)
    #expect(list.visible().map(\.id) == [c.id, b.id, a.id])
    list.move(id: c.id, by: -1)
    #expect(list.visible().map(\.id) == [c.id, b.id, a.id])
    list.delete(id: b.id)
    #expect(list.visible().map(\.id) == [c.id, a.id])
    #expect(list.visible().map(\.order) == [0, 1])
}

@Test func todoListRemindersAndSnooze() throws {
    var list = TodoList()
    let a = try add(&list, title: "a", remindAt: date(20, 15), now: now)
    list.setReminder(id: a.id, at: nil)
    #expect(list.item(a.id)?.remindAt == nil)
    let snoozed = list.snooze(id: a.id, minutes: 10, now: now)
    #expect(snoozed == now.addingTimeInterval(600))
    #expect(list.item(a.id)?.remindAt == snoozed)
    list.toggle(id: a.id, now: now)
    let again = list.snooze(id: a.id, minutes: 10, now: now)
    #expect(again == nil)
}

@Test func todoListArchivesOldFinishedItems() throws {
    var list = TodoList()
    let old = try add(&list, title: "old", now: now)
    let recent = try add(&list, title: "recent", now: now)
    let open = try add(&list, title: "open", now: now)
    list.toggle(id: old.id, now: now.addingTimeInterval(-25 * 3600))
    list.toggle(id: recent.id, now: now.addingTimeInterval(-3600))
    let archived = list.archived(now: now, afterHours: 24)
    #expect(Set(archived.items.map(\.id)) == [recent.id, open.id])
    #expect(list.archived(now: now, afterHours: 0) == list)
}

@Test func todoListCapsAtFiveHundred() throws {
    var list = TodoList()
    for index in 0..<TodoList.maxItems { list.add(title: "item \(index)", now: now) }
    let refused = list.add(title: "one more", now: now)
    #expect(refused == nil)
    let finished = try #require(list.visible().last)
    list.toggle(id: finished.id, now: now)
    let added = try add(&list, title: "one more", now: now)
    #expect(list.items.count == TodoList.maxItems)
    #expect(list.item(finished.id) == nil)
    #expect(list.visible().first?.id == added.id)
}

@Test func todoListRoundTripsAndDropsInvalidItems() throws {
    var list = TodoList()
    let a = try add(&list, title: "rapor", remindAt: date(21, 9), now: now)
    list.add(title: "spor", now: now)
    list.toggle(id: a.id, now: now)
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    let data = try encoder.encode(list)
    #expect(try decoder.decode(TodoList.self, from: data) == list)

    let id = UUID().uuidString
    let json = """
    {"version":1,"items":[
      {"id":"\(id)","title":"geçerli","done":false,"createdAt":"2026-10-20T10:00:00Z","order":3},
      {"id":"\(id)","title":"aynı kimlik","done":false,"createdAt":"2026-10-20T10:00:00Z"},
      {"id":"not-a-uuid","title":"x","createdAt":"2026-10-20T10:00:00Z"},
      {"id":"\(UUID().uuidString)","title":"   ","createdAt":"2026-10-20T10:00:00Z"},
      {"id":"\(UUID().uuidString)","createdAt":"2026-10-20T10:00:00Z"},
      {"id":"\(UUID().uuidString)","title":"bitti","done":true,"createdAt":"2026-10-20T10:00:00Z"}
    ]}
    """
    let decoded = try decoder.decode(TodoList.self, from: Data(json.utf8))
    #expect(decoded.visible().map(\.title) == ["geçerli", "bitti"])
    #expect(decoded.items.first?.order == 0)
    #expect(decoded.item(UUID(uuidString: id)!)?.title == "geçerli")
    // Finished without a date counts as finished when it was created.
    #expect(decoded.visible().last?.completedAt != nil)
    #expect(try decoder.decode(TodoList.self, from: Data("{}".utf8)).items.isEmpty)
}

@Test func todoReminderPresetsFollowTheCalendar() {
    #expect(TodoReminderPreset.in15Minutes.date(now: now, calendar: calendar, morningHour: 9) == now.addingTimeInterval(900))
    #expect(TodoReminderPreset.in1Hour.date(now: now, calendar: calendar, morningHour: 9) == date(20, 15))
    #expect(TodoReminderPreset.thisEvening.date(now: now, calendar: calendar, morningHour: 9) == date(20, 18))
    #expect(TodoReminderPreset.thisEvening.date(now: date(20, 19), calendar: calendar, morningHour: 9) == nil)
    #expect(TodoReminderPreset.tomorrowMorning.date(now: now, calendar: calendar, morningHour: 8) == date(21, 8))
}

// MARK: - Quick entry

@Test func quickParserReadsTurkishDaysAndTimes() {
    #expect(parse("yarın 15:00 rapor gönder") == .init(title: "rapor gönder", remindAt: date(21, 15)))
    #expect(parse("rapor 14:30") == .init(title: "rapor", remindAt: date(20, 14, 30)))
    #expect(parse("bugün 18:00 spor") == .init(title: "spor", remindAt: date(20, 18)))
    #expect(parse("Yarın rapor") == .init(title: "rapor", remindAt: date(21, 9)))
    #expect(parse("öbür gün diş hekimi") == .init(title: "diş hekimi", remindAt: date(22, 9)))
    #expect(parse("ertesi gün saat 10 toplantı") == .init(title: "toplantı", remindAt: date(22, 10)))
    #expect(parse("faturayı öde saat 16:45'te") == .init(title: "faturayı öde", remindAt: date(20, 16, 45)))
    // Tuesday now: Friday is this week, Tuesday is next week.
    #expect(parse("cuma sunum", defaultHour: 10) == .init(title: "sunum", remindAt: date(23, 10)))
    #expect(parse("Salı 9.30 ekip") == .init(title: "ekip", remindAt: date(27, 9, 30)))
    #expect(parse("salı 16:00 ekip") == .init(title: "ekip", remindAt: date(20, 16)))
    #expect(parse("pazartesi rapor") == .init(title: "rapor", remindAt: date(26, 9)))
    #expect(parse("pazar kahvaltı") == .init(title: "kahvaltı", remindAt: date(25, 9)))
}

@Test func quickParserPastTimesRollOrDrop() {
    // A time alone that has passed means tomorrow.
    #expect(parse("rapor 09:00") == .init(title: "rapor", remindAt: date(21, 9)))
    // An explicit day in the past gives no reminder, and the day word still leaves the title.
    #expect(parse("bugün 08:00 spor") == .init(title: "spor", remindAt: nil))
    #expect(parse("bugün spor") == .init(title: "spor", remindAt: nil))
    #expect(parse("bugün spor", defaultHour: 20) == .init(title: "spor", remindAt: date(20, 20)))
}

@Test func quickParserReadsRelativeTimes() {
    #expect(parse("30 dk sonra çay") == .init(title: "çay", remindAt: now.addingTimeInterval(1800)))
    #expect(parse("çay 2 saat sonra") == .init(title: "çay", remindAt: now.addingTimeInterval(7200)))
    #expect(parse("45dk sonra ara") == .init(title: "ara", remindAt: now.addingTimeInterval(2700)))
    #expect(parse("in 30 min tea") == .init(title: "tea", remindAt: now.addingTimeInterval(1800)))
    #expect(parse("In 2 hours call back") == .init(title: "call back", remindAt: now.addingTimeInterval(7200)))
}

@Test func quickParserReadsEnglishPhrases() {
    #expect(parse("tomorrow 9am call Ali") == .init(title: "call Ali", remindAt: date(21, 9)))
    #expect(parse("call Ali tomorrow at 3:30 pm") == .init(title: "call Ali", remindAt: date(21, 15, 30)))
    #expect(parse("today 6pm gym") == .init(title: "gym", remindAt: date(20, 18)))
    #expect(parse("review on friday") == .init(title: "review", remindAt: date(23, 9)))
    #expect(parse("day after tomorrow dentist at 11") == .init(title: "dentist", remindAt: date(22, 11)))
    #expect(parse("standup 12am") == .init(title: "standup", remindAt: date(21, 0)))
}

@Test func quickParserLeavesPlainTextAlone() {
    #expect(parse("süt al") == .init(title: "süt al", remindAt: nil))
    #expect(parse("3 elma al") == .init(title: "3 elma al", remindAt: nil))
    #expect(parse("  ") == .init(title: "", remindAt: nil))
    // Only a date: the text stays as the title.
    #expect(parse("yarın 15:00") == .init(title: "yarın 15:00", remindAt: date(21, 15)))
}

@Test func quickParserFallsBackToTheDetectorForOtherEnglishDates() throws {
    let entry = parse("send invoice on December 24 at 3pm")
    let remind = try #require(entry.remindAt)
    let parts = calendar.dateComponents([.month, .day, .hour], from: remind)
    #expect(parts.month == 12 && parts.day == 24 && parts.hour == 15)
    #expect(entry.title == "send invoice")
}

// MARK: - Reminders

@Test func todoReminderPlannerKeepsFutureOpenRemindersWithStableIDs() throws {
    var list = TodoList()
    let later = try add(&list, title: "later", remindAt: date(21, 9), now: now)
    let soon = try add(&list, title: "soon", remindAt: date(20, 15), now: now)
    list.add(title: "past", remindAt: date(20, 13), now: now)
    list.add(title: "none", now: now)
    let done = try add(&list, title: "done", remindAt: date(20, 16), now: now)
    list.toggle(id: done.id, now: now)

    let plan = TodoReminderPlanner.plan(items: list.items, now: now)
    #expect(plan.map(\.itemID) == [soon.id, later.id])
    #expect(plan == TodoReminderPlanner.plan(items: list.items, now: now))
    #expect(plan.first?.id == TodoReminder.identifier(itemID: soon.id, fireDate: date(20, 15)))
    #expect(TodoReminder.itemID(from: "nova.todo." + plan[0].id, prefix: "nova.todo.") == soon.id)
    #expect(TodoReminder.itemID(from: "nova.prayer.x", prefix: "nova.todo.") == nil)
    #expect(TodoReminderPlanner.plan(items: list.items, now: now, limit: 1).count == 1)

    // A new time is a new reminder.
    list.setReminder(id: soon.id, at: date(20, 17))
    #expect(TodoReminderPlanner.plan(items: list.items, now: now).first?.id != plan.first?.id)

    let overdue = try #require(list.visible().first { $0.title == "past" })
    #expect(TodoReminderPlanner.isOverdue(overdue, now: now))
    #expect(!TodoReminderPlanner.isOverdue(later, now: now))
}
