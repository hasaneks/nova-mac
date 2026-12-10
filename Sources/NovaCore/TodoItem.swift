import Foundation

/// One to-do. `order` ranks open items (0 is the top); finished items sort by `completedAt`.
public struct TodoItem: Codable, Equatable, Identifiable, Sendable {
    public static let titleLimit = 500

    public let id: UUID
    public var title: String
    public var done: Bool
    public let createdAt: Date
    public var completedAt: Date?
    public var remindAt: Date?
    public var order: Int

    /// Nil when `title` is empty after trimming; longer titles are cut to `titleLimit` characters.
    public init?(id: UUID = UUID(), title: String, done: Bool = false, createdAt: Date, completedAt: Date? = nil,
                 remindAt: Date? = nil, order: Int = 0) {
        guard let title = Self.normalizedTitle(title) else { return nil }
        self.id = id; self.title = title; self.done = done; self.createdAt = createdAt
        self.completedAt = done ? (completedAt ?? createdAt) : nil
        self.remindAt = remindAt; self.order = order
    }

    /// One line, trimmed, at most `titleLimit` characters; nil when nothing is left.
    public static func normalizedTitle(_ raw: String) -> String? {
        let line = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        return String(line.prefix(titleLimit))
    }

    private enum CodingKeys: String, CodingKey { case id, title, done, createdAt, completedAt, remindAt, order }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try values.decode(String.self, forKey: .title)
        guard let title = Self.normalizedTitle(raw), raw.count <= Self.titleLimit * 4 else {
            throw DecodingError.dataCorruptedError(forKey: .title, in: values, debugDescription: "Invalid title")
        }
        id = try values.decode(UUID.self, forKey: .id)
        self.title = title
        done = (try? values.decodeIfPresent(Bool.self, forKey: .done)) ?? false
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        let completed = try? values.decodeIfPresent(Date.self, forKey: .completedAt)
        completedAt = done ? (completed ?? createdAt) : nil
        remindAt = try? values.decodeIfPresent(Date.self, forKey: .remindAt)
        order = (try? values.decodeIfPresent(Int.self, forKey: .order)) ?? 0
    }
}

/// The whole list as a value: every edit is a pure function of the old list and `now`, so the store,
/// the notch and the tests share one behavior.
public struct TodoList: Codable, Equatable, Sendable {
    public static let maxItems = 500
    public static let currentVersion = 1

    public private(set) var items: [TodoItem]

    public init(items: [TodoItem] = []) {
        self.items = []
        var seen: Set<UUID> = []
        for item in items where seen.insert(item.id).inserted { self.items.append(item) }
        trimToLimit()
        renumberOpen()
    }

    public var openCount: Int { items.lazy.filter { !$0.done }.count }
    public func item(_ id: UUID) -> TodoItem? { items.first { $0.id == id } }

    /// Open items by `order`, then finished ones newest first; `hideCompleted` leaves the finished out.
    public func visible(hideCompleted: Bool = false) -> [TodoItem] {
        let open = items.filter { !$0.done }.sorted(by: Self.openOrder)
        guard !hideCompleted else { return open }
        let done = items.filter(\.done).sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
        return open + done
    }

    // MARK: Editing

    /// Adds on top of the open items. A full list drops its oldest finished item first; with none, nothing is added.
    @discardableResult
    public mutating func add(title: String, remindAt: Date? = nil, now: Date) -> TodoItem? {
        guard var item = TodoItem(title: title, createdAt: now, remindAt: remindAt) else { return nil }
        if items.count >= Self.maxItems {
            guard let oldest = items.filter(\.done).min(by: { ($0.completedAt ?? $0.createdAt) < ($1.completedAt ?? $1.createdAt) })
            else { return nil }
            items.removeAll { $0.id == oldest.id }
        }
        item.order = (items.filter { !$0.done }.map(\.order).min() ?? 0) - 1
        items.append(item)
        renumberOpen()
        return self.item(item.id)
    }

    /// Checks or unchecks. A reopened item returns to the top of the open list.
    public mutating func toggle(id: UUID, now: Date) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].done.toggle()
        if items[index].done {
            items[index].completedAt = now
        } else {
            items[index].completedAt = nil
            items[index].order = (items.filter { !$0.done && $0.id != id }.map(\.order).min() ?? 0) - 1
        }
        renumberOpen()
    }

    /// False (and unchanged) for an empty title.
    @discardableResult
    public mutating func rename(id: UUID, title: String) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }), let title = TodoItem.normalizedTitle(title) else { return false }
        items[index].title = title
        return true
    }

    public mutating func delete(id: UUID) {
        items.removeAll { $0.id == id }
        renumberOpen()
    }

    /// Reorders the open items, with offsets into `visible()`'s open part (SwiftUI `onMove` semantics).
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var open = items.filter { !$0.done }.sorted(by: Self.openOrder)
        let valid = source.filter { open.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { open[$0] }
        let target = min(max(0, destination), open.count) - valid.filter { $0 < destination }.count
        for index in valid.reversed() { open.remove(at: index) }
        open.insert(contentsOf: moving, at: min(max(0, target), open.count))
        let positions = Dictionary(uniqueKeysWithValues: items.indices.map { (items[$0].id, $0) })
        for (rank, item) in open.enumerated() {
            if let index = positions[item.id] { items[index].order = rank }
        }
    }

    /// One step up (-1) or down (+1) among the open items.
    public mutating func move(id: UUID, by step: Int) {
        let open = items.filter { !$0.done }.sorted(by: Self.openOrder)
        guard let index = open.firstIndex(where: { $0.id == id }) else { return }
        let target = index + step
        guard open.indices.contains(target) else { return }
        move(fromOffsets: IndexSet(integer: index), toOffset: step > 0 ? target + 1 : target)
    }

    public mutating func setReminder(id: UUID, at date: Date?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].remindAt = date
    }

    /// Pushes the reminder `minutes` from now (not from the old time, which has already passed).
    @discardableResult
    public mutating func snooze(id: UUID, minutes: Int, now: Date) -> Date? {
        guard let index = items.firstIndex(where: { $0.id == id }), !items[index].done, minutes > 0 else { return nil }
        let date = now.addingTimeInterval(Double(minutes) * 60)
        items[index].remindAt = date
        return date
    }

    /// Finished items checked at least `afterHours` hours ago are gone; 0 keeps everything.
    public func archived(now: Date, afterHours hours: Int) -> TodoList {
        guard hours > 0 else { return self }
        let cutoff = now.addingTimeInterval(-Double(hours) * 3600)
        var copy = self
        copy.items.removeAll { $0.done && ($0.completedAt ?? $0.createdAt) <= cutoff }
        return copy
    }

    // MARK: Ordering

    private static func openOrder(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        lhs.order != rhs.order ? lhs.order < rhs.order : lhs.createdAt > rhs.createdAt
    }

    /// Open items get 0, 1, 2… in their current order, so orders never drift.
    private mutating func renumberOpen() {
        let ranked = items.indices.filter { !items[$0].done }.sorted { Self.openOrder(items[$0], items[$1]) }
        for (rank, index) in ranked.enumerated() where items[index].order != rank { items[index].order = rank }
    }

    /// A longer list (hand-edited file) keeps the open items first, then the newest finished ones.
    private mutating func trimToLimit() {
        guard items.count > Self.maxItems else { return }
        let keep = Set(visible().prefix(Self.maxItems).map(\.id))
        items.removeAll { !keep.contains($0.id) }
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey { case version, items }

    /// Invalid items are dropped one by one instead of failing the whole file.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = (try? values.decodeIfPresent([Lenient].self, forKey: .items)) ?? []
        self.init(items: decoded.compactMap(\.item))
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(Self.currentVersion, forKey: .version)
        try values.encode(items, forKey: .items)
    }

    private struct Lenient: Decodable {
        let item: TodoItem?
        init(from decoder: Decoder) throws { item = try? TodoItem(from: decoder) }
    }
}

/// Quick reminder choices offered on a row.
public enum TodoReminderPreset: String, CaseIterable, Sendable {
    case in15Minutes, in1Hour, thisEvening, tomorrowMorning

    public static let eveningHour = 18

    /// Nil when the choice has already passed (this evening after 18:00).
    public func date(now: Date, calendar: Calendar, morningHour: Int) -> Date? {
        switch self {
        case .in15Minutes: return now.addingTimeInterval(15 * 60)
        case .in1Hour: return now.addingTimeInterval(3600)
        case .thisEvening:
            guard let date = calendar.date(bySettingHour: Self.eveningHour, minute: 0, second: 0, of: now), date > now else { return nil }
            return date
        case .tomorrowMorning:
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return nil }
            return calendar.date(bySettingHour: min(max(morningHour, 0), 23), minute: 0, second: 0, of: tomorrow)
        }
    }
}
