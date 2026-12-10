import Foundation

/// A tap on an interactive native widget. The extension's App Intent writes one JSON file per command into
/// the App Group's command directory and posts `WidgetSharedContainer.commandNotificationName`; the app
/// applies the queued files in issue order, rewrites the snapshot and deletes them. A file per command means
/// two quick taps never overwrite each other and the app may be closed meanwhile.
public struct WidgetCommand: Codable, Equatable, Sendable, Identifiable {
    public enum RoutineTarget: String, Codable, Sendable { case pomodoro, water }

    public enum Action: Codable, Equatable, Sendable {
        case toggleTodo(UUID)
        case toggleRoutine(RoutineTarget)
        /// A home tile's opaque ID (`WidgetSnapshot.HomeTileSnapshot.id`).
        case toggleHome(String)
        case activateHomeScene(String)
    }

    public let id: UUID
    public let action: Action
    public let issuedAt: Date

    public init(id: UUID = UUID(), action: Action, issuedAt: Date) {
        self.id = id; self.action = action; self.issuedAt = issuedAt
    }

    /// Sorts by issue time when listed.
    public var fileName: String { String(format: "%013.0f", issuedAt.timeIntervalSince1970 * 1000) + "-" + id.uuidString + ".json" }

    /// A finished task stays finished even when Nova opens hours later; starting a timer late would be wrong.
    public var maxAge: TimeInterval {
        switch action {
        case .toggleTodo: 24 * 3600
        case .toggleRoutine: 120
        // A light switched minutes after the tap would surprise; a tap Nova could not apply in time is dropped.
        case .toggleHome, .activateHomeScene: 30
        }
    }

    /// Not too old for its action and not from the future (a clock jump or a forged file).
    public func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(issuedAt)
        return age <= maxAge && age >= -60
    }

    public static let maxFileBytes = 4096

    public func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) -> WidgetCommand? {
        guard data.count <= maxFileBytes else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetCommand.self, from: data)
    }

    /// The commands to apply now, oldest first, each id once.
    public static func pending(_ commands: [WidgetCommand], now: Date) -> [WidgetCommand] {
        var seen = Set<UUID>()
        return commands.filter { $0.isFresh(at: now) && seen.insert($0.id).inserted }.sorted { $0.issuedAt < $1.issuedAt }
    }
}
