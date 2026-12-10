import Foundation

/// An item as a remote list (Apple Reminders) stores it.
public struct TodoSyncRecord: Equatable, Sendable {
    public var externalID: String
    public var title: String
    public var done: Bool
    public var remindAt: Date?
    public var modifiedAt: Date

    public init(externalID: String, title: String, done: Bool, remindAt: Date?, modifiedAt: Date) {
        self.externalID = externalID; self.title = title; self.done = done
        self.remindAt = remindAt; self.modifiedAt = modifiedAt
    }
}

/// A local change to send. `externalID` is nil for an item the remote list has not seen yet.
public enum TodoSyncChange: Equatable, Sendable {
    case upsert(TodoItem, externalID: String?)
    case delete(externalID: String)
}

/// A future two-way sync (Apple Reminders through EventKit). Not implemented yet: the list is local only.
public protocol TodoSyncBackend: Sendable {
    /// Stable name for the stored mapping of local ids to external ids.
    var identifier: String { get }
    /// Every record in the synced list.
    func pull() async throws -> [TodoSyncRecord]
    /// Applies the changes; returns the external id for each upserted local item.
    func push(_ changes: [TodoSyncChange]) async throws -> [UUID: String]
}
