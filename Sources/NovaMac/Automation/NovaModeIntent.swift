import AppIntents
import Foundation

/// Live runtime bridge. Root installs the actual store during App.init, before any view
/// appears, and removes it on shutdown. It never constructs a second store or reads files.
@MainActor
enum NovaModeAutomation {
    private static weak var store: AppStore?

    static func install(store: AppStore) { self.store = store }
    static func remove(store: AppStore) {
        if self.store === store { self.store = nil }
    }
    static func entities() throws -> [NovaModeEntity] {
        guard let store else { throw NovaModeSelectionError.paused }
        return store.document.modes.prefix(100).map { mode in
            NovaModeEntity(id: mode.id.uuidString, name: mode.nameKey.map { L($0) } ?? mode.name)
        }
    }
    static func select(identifier: String) throws {
        guard let store else { throw NovaModeSelectionError.paused }
        guard let id = UUID(uuidString: identifier), store.document.modes.contains(where: { $0.id == id }) else {
            throw NovaModeSelectionError.unavailableMode
        }
        try store.selectModeFromAutomation(id)
    }
}

struct NovaModeEntity: AppEntity, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "automation.modeEntity"
    static let defaultQuery = NovaModeEntityQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "square.grid.2x2"))
    }
}

struct NovaModeEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [NovaModeEntity] {
        let existing = try await NovaModeAutomation.entities()
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var seen = Set<String>()
        return identifiers.compactMap { identifier in
            guard seen.insert(identifier).inserted else { return nil }
            return byID[identifier]
        }
    }
    func suggestedEntities() async throws -> [NovaModeEntity] {
        try await NovaModeAutomation.entities()
    }
    func entities(matching string: String) async throws -> [NovaModeEntity] {
        let query = String(string.prefix(100)).trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = try await NovaModeAutomation.entities()
        guard !query.isEmpty else { return existing }
        return existing.filter { $0.name.localizedStandardContains(query) }
    }
}

struct SelectNovaModeIntent: AppIntent {
    static let title: LocalizedStringResource = "automation.selectMode"
    // A mode change should not activate the Studio window or steal focus.
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "automation.mode") var mode: NovaModeEntity
    static var parameterSummary: some ParameterSummary { Summary("automation.selectModeSummary \(\.$mode)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try NovaModeAutomation.select(identifier: mode.id)
        return .result()
    }
}

/// Opens Nova's standby surface from Shortcuts. It is a Nova window, not the macOS lock screen.
struct OpenNovaStandbyIntent: AppIntent {
    static let title: LocalizedStringResource = "standby.open"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRuntime.shared.openStandby()
        return .result()
    }
}
