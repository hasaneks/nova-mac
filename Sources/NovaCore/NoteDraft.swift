import Foundation

/// A note being typed: the text on screen, the text last written to the document, and when typing last changed it.
/// Typing commits once it pauses for `commitDelay` and again when editing ends, so a burst is one write and one
/// undo step. Text that changes outside the editor (undo, a mode switch) replaces the draft unless the user is
/// mid-edit with uncommitted typing.
public struct NoteDraft: Equatable, Sendable {
    public static let commitDelay: TimeInterval = 0.4

    public private(set) var text: String
    public private(set) var committed: String
    public private(set) var lastEdit: Date?

    public init(_ text: String) { self.text = text; committed = text }

    public var isDirty: Bool { text != committed }

    public mutating func edit(_ newText: String, at date: Date) {
        guard newText != text else { return }
        text = newText
        lastEdit = date
    }

    /// Typing has paused long enough to write.
    public func commitDue(at date: Date, delay: TimeInterval = commitDelay) -> Bool {
        guard isDirty, let lastEdit else { return false }
        return date.timeIntervalSince(lastEdit) >= delay
    }

    /// The text to write now, if any; the draft then counts it as committed.
    public mutating func takeCommit() -> String? {
        guard isDirty else { return nil }
        committed = text
        lastEdit = nil
        return text
    }

    /// Adopts document text that changed elsewhere. Returns whether the draft changed.
    @discardableResult public mutating func receiveExternal(_ external: String, focused: Bool) -> Bool {
        guard external != committed else { return false }
        if focused && isDirty { return false }
        text = external
        committed = external
        lastEdit = nil
        return true
    }
}
