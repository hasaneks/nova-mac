import Foundation
import Testing
@testable import NovaCore

struct CapacityTemplateTests {
    @Test func capacityGatesAdditionsAtTechnicalBounds() throws {
        var document = NovaDocument()
        #expect(Capacity.canCreateMode(in: document).isAllowed)
        document.modes = (0..<Capacity.modes).map { _ in Mode() }
        #expect(Capacity.canCreateMode(in: document) == .limitReached(100))
        var mode = Mode()
        #expect(Capacity.canCreateScene(in: mode).isAllowed)
        mode.scenes = (0..<Capacity.scenesPerMode).map { _ in Scene() }
        #expect(Capacity.canCreateScene(in: mode) == .limitReached(100))
        document.healthEndpoints = (0..<Capacity.healthEndpoints).map { index in
            HealthEndpoint(name: "Fixture \(index)", url: URL(string: "https://example.com")!)
        }
        #expect(Capacity.canAddEndpoint(in: document) == .limitReached(20))
    }

    @Test func formerFreeLimitsNoLongerApply() throws {
        var document = NovaDocument(modes: (0..<4).map { _ in
            Mode(theme: .matte, scenes: (0..<3).map { _ in
                Scene(layouts: ["display-one": .init(widgets: WidgetKind.allCases.map { .init(kind: $0) }),
                                "display-two": .init(widgets: [.init(kind: .prayer, theme: .light), .init(kind: .breathing, theme: .dark)])])
            })
        })
        let original = document
        try document.validate()
        #expect(Capacity.canCreateMode(in: document).isAllowed)
        #expect(Capacity.canCreateScene(in: document.modes[0]).isAllowed)
        #expect(document == original)
        let decoded = try JSONDecoder().decode(NovaDocument.self, from: JSONEncoder().encode(document))
        #expect(decoded == document)
    }

    @Test func templateExportRedactsLocalNotesAppleIDsAndPhysicalDisplayIDs() throws {
        let mode = fixtureMode()
        let data = try LayoutTemplateCodec.export(mode: mode)
        let serialized = String(decoding: data, as: UTF8.self)
        for sensitive in ["PRIVATE_FIXTURE_NOTE", "PRIVATE_FIXTURE_APPLE_ID", "fixture-physical-display", "noteSource", "appleNoteID", "\"text\"", "healthEndpoints", "integrations"] {
            #expect(!serialized.contains(sensitive))
        }
        let template = try LayoutTemplateCodec.decode(data)
        #expect(template.displaySlots == ["display-1", "display-2"])
        #expect(template.scenes[0].appearance == mode.scenes[0].appearance)
        #expect(template.theme == mode.theme)
        #expect(template.scenes[0].id != mode.scenes[0].id)
    }

    @Test func importsRekeyEveryIDPreserveSelectionAndRequireExplicitDistinctBindings() throws {
        let source = fixtureMode()
        let template = try LayoutTemplateCodec.decode(LayoutTemplateCodec.export(mode: source))
        let bindings = ["display-1": "chosen-main", "display-2": "chosen-external"]
        let first = try template.instantiate(displayBindings: bindings)
        let second = try template.instantiate(displayBindings: bindings)
        #expect(first.id != source.id && first.id != second.id)
        #expect(first.scenes.map(\.id) != second.scenes.map(\.id))
        #expect(first.currentScene.name == source.currentScene.name)
        #expect(first.currentScene.appearance == source.currentScene.appearance)
        #expect(Set(first.layouts.keys) == Set(bindings.values))
        let sourceIDs = Set(source.scenes.flatMap { $0.layouts.values.flatMap { $0.widgets.map(\.id) } })
        let firstWidgets = first.scenes.flatMap { $0.layouts.values.flatMap(\.widgets) }
        let secondIDs = Set(second.scenes.flatMap { $0.layouts.values.flatMap { $0.widgets.map(\.id) } })
        #expect(firstWidgets.allSatisfy { !sourceIDs.contains($0.id) && !secondIDs.contains($0.id) && $0.text.isEmpty && $0.appleNoteID == nil && $0.noteSource == .nova })
        for bindings in [[String: String](), ["display-1": "chosen-main"],
                         ["display-1": "same", "display-2": "same"],
                         ["display-1": "main", "display-2": "external", "extra": "other"],
                         ["display-1": "main", "display-2": "unsafe\nID"]] {
            #expect(throws: LayoutTemplateError.self) { try template.instantiate(displayBindings: bindings) }
        }
    }

    @Test func arbitraryDocumentProviderURLAndUnknownNestedKeysAreRejected() throws {
        #expect(throws: LayoutTemplateError.self) { try LayoutTemplateCodec.decode(JSONEncoder().encode(NovaDocument())) }
        let data = try LayoutTemplateCodec.export(mode: fixtureMode())
        let baseline = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["url", "healthEndpoints", "apiKey", "license", "text"] {
            var object = baseline
            object[key] = "https://example.com/fixture"
            #expect(throws: LayoutTemplateError.self) { try LayoutTemplateCodec.decode(JSONSerialization.data(withJSONObject: object)) }
        }
        var object = baseline
        var scenes = try #require(object["scenes"] as? [[String: Any]])
        var layouts = try #require(scenes[0]["layouts"] as? [String: [String: Any]])
        var widgets = try #require(layouts["display-1"]?["widgets"] as? [[String: Any]])
        widgets[0]["appleNoteID"] = "PRIVATE_FIXTURE_APPLE_ID"
        layouts["display-1"]?["widgets"] = widgets
        scenes[0]["layouts"] = layouts
        object["scenes"] = scenes
        #expect(throws: LayoutTemplateError.self) { try LayoutTemplateCodec.decode(JSONSerialization.data(withJSONObject: object)) }
    }

    @Test func templatesRejectDuplicateIDsUnsupportedSchemaBadSelectionAndInvalidGeometry() throws {
        let baseline = try #require(JSONSerialization.jsonObject(with: LayoutTemplateCodec.export(mode: fixtureMode())) as? [String: Any])
        for variant in 0..<5 {
            var object = baseline
            var scenes = try #require(object["scenes"] as? [[String: Any]])
            switch variant {
            case 0: scenes[1]["id"] = scenes[0]["id"]
            case 1: object["schemaVersion"] = 99
            case 2: object["selectedSceneID"] = UUID().uuidString
            default:
                var layouts = try #require(scenes[0]["layouts"] as? [String: [String: Any]])
                var widgets = try #require(layouts["display-1"]?["widgets"] as? [[String: Any]])
                if variant == 3 { widgets.append(widgets[0]) }
                else { widgets[0]["width"] = 1.1 }
                layouts["display-1"]?["widgets"] = widgets
                scenes[0]["layouts"] = layouts
            }
            object["scenes"] = scenes
            #expect(throws: LayoutTemplateError.self) { try LayoutTemplateCodec.decode(JSONSerialization.data(withJSONObject: object)) }
        }
    }

    @Test func templateReadHasByteLimitAndMalformedImportDoesNotMutateDocument() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NovaTemplateTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("fixture.json")
        let document = NovaDocument()
        let original = document
        try Data("{ malformed fixture".utf8).write(to: file)
        #expect(throws: LayoutTemplateError.self) { try LayoutTemplateCodec.read(from: file) }
        #expect(document == original)
        let oversized = Data(repeating: 0x20, count: LayoutTemplateCodec.maximumBytes + 1)
        try oversized.write(to: file)
        #expect(throws: LayoutTemplateError.tooLarge) { try LayoutTemplateCodec.read(from: file) }
        #expect(throws: LayoutTemplateError.tooLarge) { try LayoutTemplateCodec.decode(oversized) }
        let data = try LayoutTemplateCodec.export(mode: fixtureMode())
        try data.write(to: file)
        #expect(try LayoutTemplateCodec.read(from: file) == LayoutTemplateCodec.decode(data))
    }

    @Test func templateImportRespectsSceneCapacity() throws {
        let template = try LayoutTemplateCodec.decode(LayoutTemplateCodec.export(mode: Mode(scenes: [Scene(), Scene(), Scene()])))
        #expect(Capacity.canImport(template, into: NovaDocument()).isAllowed)
        let full = NovaDocument(modes: (0..<Capacity.modes).map { _ in Mode() })
        #expect(Capacity.canImport(template, into: full) == .limitReached(100))
    }

    @Test func duplicateJSONKeysIncludingEscapedSpellingsCannotAmbiguouslyChangeSchema() throws {
        let data = try LayoutTemplateCodec.export(mode: fixtureMode())
        let json = String(decoding: data, as: UTF8.self)
        for prefix in [#""schemaVersion": 99,"#, #""\u0073chemaVersion": 99,"#] {
            let ambiguous = "{" + prefix + String(json.dropFirst())
            #expect(throws: LayoutTemplateError.malformed) { try LayoutTemplateCodec.decode(Data(ambiguous.utf8)) }
        }
        let duplicateNested = json.replacingOccurrences(of: "\"privacyEnabled\" : true",
                                                        with: "\"privacyEnabled\" : false, \"privacyEnabled\" : true")
        #expect(duplicateNested != json)
        #expect(throws: LayoutTemplateError.malformed) { try LayoutTemplateCodec.decode(Data(duplicateNested.utf8)) }
    }

    private func fixtureMode() -> Mode {
        let note = WidgetInstance(kind: .note, text: "PRIVATE_FIXTURE_NOTE", noteSource: .appleNotes,
                                  appleNoteID: "PRIVATE_FIXTURE_APPLE_ID")
        let first = Scene(name: "First", layouts: [
            "fixture-physical-display-one": .init(widgets: [note], privacyEnabled: true),
            "fixture-physical-display-two": .init(widgets: [.init(kind: .clock)])
        ], appearance: .init(accent: .orange, background: .solid, cornerRadius: 30, textScale: 1.2))
        let second = Scene(name: "Selected", layouts: first.layouts, appearance: .init(accent: .mint))
        return Mode(name: "Fixture", theme: .matte, scenes: [first, second], selectedSceneID: second.id)
    }
}
