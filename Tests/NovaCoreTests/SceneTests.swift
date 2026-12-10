import Foundation
import Testing
@testable import NovaCore

struct SceneTests {
    @Test func legacyModeMigrationIsDeterministicAndPreservesEveryWidgetField() throws {
        let modeID = UUID()
        let note = WidgetInstance(kind: .note, x: 0.2, y: 0.3, width: 0.4, height: 0.5,
                                  text: "Fixture: \"Nova\"\nİkinci satır", opacity: 0.7, theme: .dark)
        let layouts = ["fixture-display": DisplayLayout(widgets: [note])]
        let legacy: [String: Any] = [
            "id": modeID.uuidString, "name": "Fixture", "theme": "matte", "accent": "purple",
            "layouts": try JSONSerialization.jsonObject(with: JSONEncoder().encode(layouts))
        ]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        let first = try JSONDecoder().decode(Mode.self, from: data)
        let second = try JSONDecoder().decode(Mode.self, from: data)
        #expect(first == second)
        #expect(first.scenes.count == 1)
        #expect(first.currentScene.id == modeID && first.selectedSceneID == modeID)
        #expect(first.currentScene.nameKey == "scene.main")
        #expect(first.layouts == layouts)
        #expect(first.theme == .matte && first.accent == "purple")
        #expect(first.currentScene.appearance.accent == .purple)
    }

    @Test func selectedLayoutsForwardWithoutChangingOtherScenesOrMonitors() throws {
        let first = Scene(name: "First", layouts: [
            "built-in": .init(widgets: [.init(kind: .clock)]),
            "external": .init(widgets: [.init(kind: .note, text: "First external")])
        ])
        let second = Scene(name: "Second", layouts: [
            "built-in": .init(widgets: [.init(kind: .note, text: "Second built in")]),
            "external": .init(widgets: [.init(kind: .system)], privacyEnabled: true)
        ])
        var mode = Mode(scenes: [first, second], selectedSceneID: second.id)
        let replacement = WidgetInstance(kind: .note, text: "Changed fixture")
        mode.layouts["built-in"] = .init(widgets: [replacement])
        #expect(mode.scenes[0] == first)
        #expect(mode.scenes[1].layouts["external"] == second.layouts["external"])
        #expect(mode.currentScene.layouts["built-in"]?.widgets == [replacement])
        mode.selectedSceneID = first.id
        #expect(mode.layouts == first.layouts)
        try mode.validate()
    }

    @Test func encodingCarriesLegacyAliasButDecoderTrustsScenes() throws {
        let first = Scene(name: "First", layouts: ["display": .init(widgets: [.init(kind: .clock)])])
        let selected = Scene(name: "Selected", layouts: ["display": .init(widgets: [.init(kind: .note, text: "Selected")])])
        let mode = Mode(scenes: [first, selected], selectedSceneID: selected.id)
        let encoded = try JSONEncoder().encode(mode)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let alias = try JSONDecoder().decode([String: DisplayLayout].self,
                                            from: JSONSerialization.data(withJSONObject: object["layouts"]!))
        #expect(alias == selected.layouts)
        object["layouts"] = ["ignored": "malformed legacy alias"]
        let decoded = try JSONDecoder().decode(Mode.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded == mode)
    }

    @Test func reopenedDocumentRestoresModeSceneDisplayAndPrivacySelection() throws {
        try withRepository { repository in
            let first = Mode(name: "First")
            let scene = Scene(name: "Selected", layouts: ["external": .init(widgets: [.init(kind: .note)], privacyEnabled: true)],
                              appearance: .init(accent: .mint, background: .solid, cornerRadius: 40, textScale: 1.4))
            let selected = Mode(name: "Second", scenes: [Scene(), scene], selectedSceneID: scene.id)
            let document = NovaDocument(modes: [first, selected], lastSelectedModeID: selected.id,
                                        lastSelectedDisplayID: "external")
            try repository.save(document)
            let loaded = try repository.load()
            #expect(loaded == document)
            #expect(loaded.modes[1].currentScene == scene)
            #expect(loaded.modes[1].layouts["external"]?.privacyEnabled == true)
        }
    }

    @Test func emptyDuplicateMissingAndForeignSceneSelectionsAreRejected() throws {
        let scene = Scene()
        for var mode in [Mode(scenes: []), Mode(scenes: [scene, scene]),
                         Mode(scenes: [scene], selectedSceneID: UUID())] {
            #expect(throws: DocumentError.self) { try mode.validate() }
        }
        let encoded = try JSONEncoder().encode(Mode(scenes: [scene]))
        let baseline = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for variant in 0..<4 {
            var object = baseline
            switch variant {
            case 0: object.removeValue(forKey: "selectedSceneID")
            case 1: object["selectedSceneID"] = UUID().uuidString
            case 2: object["scenes"] = []
            default:
                let sceneObjects = try #require(object["scenes"] as? [Any])
                object["scenes"] = sceneObjects + sceneObjects
            }
            let data = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: DocumentError.self) { try JSONDecoder().decode(Mode.self, from: data) }
        }
    }

    @Test func inactiveScenesStillEnforceIDsLimitsAndAppearance() throws {
        let selected = Scene()
        let duplicate = WidgetInstance(kind: .note)
        var invalidScenes = [
            Scene(layouts: ["display": .init(widgets: [duplicate, duplicate])]),
            Scene(layouts: ["display": .init(widgets: (0..<101).map { _ in .init(kind: .clock) })]),
            Scene(layouts: Dictionary(uniqueKeysWithValues: (0..<33).map { ("display-\($0)", DisplayLayout()) })),
            Scene(layouts: [String(repeating: "x", count: 257): .init()]),
            Scene(appearance: .init(cornerRadius: 41)),
            Scene(appearance: .init(textScale: 0.79))
        ]
        var invalidID = WidgetInstance(kind: .note)
        invalidID.appleNoteID = String(repeating: "x", count: 513)
        invalidScenes.append(Scene(layouts: ["display": .init(widgets: [invalidID])]))
        for inactive in invalidScenes {
            var document = NovaDocument(modes: [Mode(scenes: [selected, inactive], selectedSceneID: selected.id)])
            #expect(throws: DocumentError.self) { try document.validate() }
        }
        var tooMany = Mode(scenes: (0..<101).map { _ in Scene() })
        #expect(throws: DocumentError.self) { try tooMany.validate() }
        var boundary = Mode(scenes: (0..<100).map { _ in Scene() })
        try boundary.validate()
        var malformed = WidgetInstance(kind: .note)
        malformed.x = .infinity
        malformed.opacity = -10
        let inactive = Scene(layouts: ["display": .init(widgets: [malformed])])
        var document = NovaDocument(modes: [Mode(scenes: [selected, inactive], selectedSceneID: selected.id)])
        try document.validate()
        let normalized = try #require(document.modes[0].scenes[1].layouts["display"]?.widgets.first)
        #expect(normalized.x == 0 && normalized.opacity == 0.2)
        #expect(document.modes[0].currentScene == selected)
    }

    @Test func appearanceAndPrivacyDefaultsAreCompatibleAndBounded() throws {
        let layout = try JSONDecoder().decode(DisplayLayout.self, from: Data(#"{"widgets":[]}"#.utf8))
        #expect(!layout.privacyEnabled)
        #expect(SceneAppearance() == .init(accent: .blue, background: .gradient, cornerRadius: 22, textScale: 1))
        try SceneAppearance(cornerRadius: 0, textScale: 0.8).validate()
        try SceneAppearance(cornerRadius: 40, textScale: 1.4).validate()
        for appearance in [SceneAppearance(cornerRadius: -0.1), .init(cornerRadius: .nan),
                           .init(textScale: .infinity), .init(textScale: 1.401)] {
            #expect(throws: DocumentError.self) { try appearance.validate() }
        }
    }

    @Test func selectionMetadataDefaultsNormalizesForeignModeAndRejectsUnsafeDisplayID() throws {
        var document = NovaDocument(lastSelectedModeID: UUID(), lastSelectedDisplayID: "fixture-unplugged-display")
        try document.validate()
        #expect(document.lastSelectedModeID == nil)
        #expect(document.lastSelectedDisplayID == "fixture-unplugged-display")
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        object.removeValue(forKey: "lastSelectedModeID")
        object.removeValue(forKey: "lastSelectedDisplayID")
        object.removeValue(forKey: "notch")
        let legacy = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(legacy.lastSelectedModeID == nil && legacy.lastSelectedDisplayID == nil)
        #expect(legacy.notch == NotchPreferences())
        for id in ["", String(repeating: "x", count: 257), "fixture\nunsafe"] {
            document.lastSelectedDisplayID = id
            #expect(throws: DocumentError.self) { try document.validate() }
        }
    }

    @Test func modeAndSceneNamesRejectOversizeAndControlCharacters() {
        for name in [String(repeating: "x", count: 101), "fixture\nunsafe"] {
            var mode = Mode(name: name)
            #expect(throws: DocumentError.self) { try mode.validate() }
            var scene = Scene(name: name)
            #expect(throws: DocumentError.self) { try scene.validate() }
        }
    }

    @Test func oversizedSaveCannotOverwriteExistingDocumentAndLoadIsBounded() throws {
        try withRepository { repository in
            let initial = NovaDocument()
            try repository.save(initial)
            let saved = try Data(contentsOf: repository.url)
            let large = WidgetInstance(kind: .note, text: String(repeating: "x", count: 5_000_001))
            let oversized = NovaDocument(modes: [Mode(layouts: ["display": .init(widgets: [large])])])
            #expect(throws: DocumentError.self) { try repository.save(oversized) }
            #expect(try Data(contentsOf: repository.url) == saved)
            #expect(try repository.load() == initial)
            try Data(repeating: 0x20, count: 5_000_001).write(to: repository.url)
            #expect(throws: DocumentError.self) { try repository.load() }
            let attributes = try FileManager.default.attributesOfItem(atPath: repository.url.path)
            #expect((attributes[.size] as? NSNumber)?.intValue == 5_000_001)
        }
    }

    private func withRepository(_ body: (DocumentRepository) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NovaSceneTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(DocumentRepository(url: directory.appendingPathComponent("fixture.json")))
    }
}
