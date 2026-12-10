import Foundation

public struct AppleNoteReference: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public init(id: String, title: String) { self.id = id; self.title = title }
}
public struct AppleNoteSnapshot: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let text: String
    public init(id: String, title: String, text: String) { self.id = id; self.title = title; self.text = text }
}
