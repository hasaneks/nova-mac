import Foundation
import Testing
@testable import NovaCore

struct PreferenceMigrationTests {
    @Test func legacyLayoutSurvivesNewProviderPreferences() throws {
        let mode = Mode(name: "Saved", layouts: ["screen": .init(widgets: [.init(kind: .note, text: "Keep")])])
        let encoded = try JSONEncoder().encode(NovaDocument(modes: [mode]))
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["prayer", "routines", "healthEndpoints"] { object.removeValue(forKey: key) }
        let loaded = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(loaded.modes == [mode])
        #expect(loaded.routines == RoutinePreferences())
        #expect(loaded.healthEndpoints.isEmpty)
    }

    @Test func configuredServicesAndRoutinesSurviveRoundTrip() throws {
        var document = NovaDocument()
        document.routines.eyeIntervalMinutes = 45
        document.routines.breathingDurationMinutes = 7
        document.routines.pomodoro.work = 50 * 60
        document.healthEndpoints = [.init(name: "API", url: URL(string: "https://example.com/health")!, method: .head, interval: 90)]
        try document.validate()
        var loaded = try JSONDecoder().decode(NovaDocument.self, from: JSONEncoder().encode(document))
        try loaded.validate()
        #expect(loaded == document)
    }

    @Test func invalidProviderSettingsCannotReplaceSavedDocument() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = DocumentRepository(url: directory.appendingPathComponent("layout.json"))
        let initial = NovaDocument()
        try repository.save(initial)
        var invalid = initial
        invalid.routines.eyeRestSeconds = 0
        #expect(throws: RoutineError.self) { try repository.save(invalid) }
        invalid = initial
        let endpoint = HealthEndpoint(name: "API", url: URL(string: "https://example.com")!)
        invalid.healthEndpoints = [endpoint, endpoint]
        #expect(throws: DocumentError.self) { try repository.save(invalid) }
        #expect(try repository.load() == initial)
    }
}
