import Foundation

/// One upcoming reminder. `id` is stable while the item and its time stay the same, so an unchanged
/// reminder keeps its scheduled notification across replans.
public struct TodoReminder: Equatable, Identifiable, Sendable {
    public let id: String
    public let itemID: UUID
    public let title: String
    public let fireDate: Date

    /// `<item uuid>.<unix seconds>`; the item id can be read back from a notification identifier.
    public static func identifier(itemID: UUID, fireDate: Date) -> String {
        itemID.uuidString + "." + String(Int64(fireDate.timeIntervalSince1970.rounded(.down)))
    }

    /// The item id from an identifier, with or without a leading prefix (`nova.todo.`).
    public static func itemID(from identifier: String, prefix: String = "") -> UUID? {
        guard identifier.hasPrefix(prefix) else { return nil }
        let rest = identifier.dropFirst(prefix.count)
        guard let dot = rest.firstIndex(of: ".") else { return nil }
        return UUID(uuidString: String(rest[..<dot]))
    }
}

public enum TodoReminderPlanner {
    /// macOS keeps 64 pending notifications per app; prayer and routine reminders need room too.
    public static let defaultLimit = 40

    /// Open items whose reminder is still ahead, earliest first, at most `limit`.
    public static func plan(items: [TodoItem], now: Date, limit: Int = defaultLimit) -> [TodoReminder] {
        items.compactMap { item -> TodoReminder? in
            guard !item.done, let date = item.remindAt, date.timeIntervalSince1970.isFinite, date > now else { return nil }
            return TodoReminder(id: TodoReminder.identifier(itemID: item.id, fireDate: date), itemID: item.id,
                                title: item.title, fireDate: date)
        }
        .sorted { $0.fireDate != $1.fireDate ? $0.fireDate < $1.fireDate : $0.id < $1.id }
        .prefix(max(0, limit))
        .map { $0 }
    }

    /// An open item whose reminder time has passed (shown as overdue).
    public static func isOverdue(_ item: TodoItem, now: Date) -> Bool {
        guard !item.done, let date = item.remindAt else { return false }
        return date <= now
    }
}
