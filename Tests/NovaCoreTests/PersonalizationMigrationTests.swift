import Foundation
import Testing
@testable import NovaCore

struct PersonalizationMigrationTests {
    @Test func legacyWidgetKeepsCardWhileNewClockCanFloat() throws {
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WidgetInstance(kind: .clock))) as? [String: Any])
        fields.removeValue(forKey: "presentation")
        let old = try JSONDecoder().decode(WidgetInstance.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(old.presentation == .card)
        #expect(WidgetInstance(kind: .clock).presentation == .floating)
        #expect(WidgetInstance(kind: .note).presentation == .card)
    }
    @Test func presentationSurvivesSaveAndTemplateExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let widgets = [WidgetInstance(kind: .clock, presentation: .card), WidgetInstance(kind: .note, presentation: .floating)]
        let mode = Mode(layouts: ["display": .init(widgets: widgets)])
        let repository = DocumentRepository(url: directory.appendingPathComponent("layouts.json"))
        try repository.save(NovaDocument(modes: [mode]))
        #expect(try repository.load().modes.first?.layouts["display"]?.widgets.map(\.presentation) == [.card, .floating])
        let exported = try LayoutTemplateCodec.export(mode: mode)
        let restored = try LayoutTemplateCodec.decode(exported).instantiate(displayBindings: ["display-1": "chosen"])
        #expect(restored.layouts["chosen"]?.widgets.map(\.presentation) == [.card, .floating])
    }
    @Test func oldPreferencesAndWidgetsKeepNewFeaturesInert() throws {
        var appearance = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(AppearancePreferences())) as? [String: Any])
        appearance.removeValue(forKey: "waterEnabled")
        let old = try JSONDecoder().decode(AppearancePreferences.self, from: JSONSerialization.data(withJSONObject: appearance))
        #expect(!old.waterEnabled)
        appearance["waterEnabled"] = NSNull()
        #expect(throws: (any Error).self) { try JSONDecoder().decode(AppearancePreferences.self, from: JSONSerialization.data(withJSONObject: appearance)) }
        var widget = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WidgetInstance(kind: .clock))) as? [String: Any])
        widget.removeValue(forKey: "clock")
        let decoded = try JSONDecoder().decode(WidgetInstance.self, from: JSONSerialization.data(withJSONObject: widget))
        #expect(decoded.clock == ClockPreferences())
        widget["clock"] = NSNull()
        #expect(throws: (any Error).self) { try JSONDecoder().decode(WidgetInstance.self, from: JSONSerialization.data(withJSONObject: widget)) }
    }
    @Test func wallpaperMigrationAndValidationPreserveOldScenes() throws {
        let bytes = Data(#"{"accent":"mint","background":"solid","cornerRadius":18,"textScale":1}"#.utf8)
        let old = try JSONDecoder().decode(SceneAppearance.self, from: bytes)
        #expect(old.wallpaperID == nil && old.wallpaperDim == 0.2)
        var invalid = old; invalid.wallpaperDim = .nan
        #expect(throws: (any Error).self) { try invalid.validate() }
        invalid.wallpaperDim = 0.81
        #expect(throws: (any Error).self) { try invalid.validate() }
    }
    @Test func templatesCarryClockStylingButExcludePrivateWallpaperReferences() throws {
        let photo = UUID()
        let clock = ClockPreferences(format: .h24, timezoneIdentifier: "Asia/Tokyo", showDate: false, showSeconds: true, typography: .monospaced, weight: .semibold, sizeScale: 1.3)
        let scene = Scene(layouts: ["private-display": .init(widgets: [.init(kind: .clock, clock: clock), .init(kind: .water)])], appearance: .init(wallpaperID: photo, wallpaperDim: 0.5))
        let data = try LayoutTemplateCodec.export(mode: Mode(scenes: [scene]))
        #expect(!String(decoding: data, as: UTF8.self).contains(photo.uuidString))
        let template = try LayoutTemplateCodec.decode(data)
        let restored = try template.instantiate(displayBindings: ["display-1": "chosen-display"])
        #expect(restored.currentScene.appearance.wallpaperID == nil)
        #expect(restored.currentScene.appearance.wallpaperDim == 0.5)
        #expect(restored.layouts["chosen-display"]?.widgets.first?.clock == clock)
        #expect(restored.layouts["chosen-display"]?.widgets.last?.kind == .water)
        var root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var scenes = try #require(root["scenes"] as? [[String: Any]])
        var appearance = try #require(scenes[0]["appearance"] as? [String: Any])
        appearance["wallpaperID"] = photo.uuidString
        scenes[0]["appearance"] = appearance; root["scenes"] = scenes
        #expect(throws: LayoutTemplateError.malformed) { try LayoutTemplateCodec.decode(JSONSerialization.data(withJSONObject: root)) }
    }
    @Test func invalidClockCannotEnterValidatedDocumentOrStrictTemplate() throws {
        var document = NovaDocument(modes: [Mode(layouts: ["display": .init(widgets: [.init(kind: .clock)])])])
        document.modes[0].layouts["display"]!.widgets[0].clock.timezoneIdentifier = "Invalid/Zone"
        #expect(throws: (any Error).self) { try document.validate() }
        let valid = Mode(layouts: ["display": .init(widgets: [.init(kind: .clock)])])
        let data = try LayoutTemplateCodec.export(mode: valid)
        var root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var scenes = try #require(root["scenes"] as? [[String: Any]])
        var layouts = try #require(scenes[0]["layouts"] as? [String: [String: Any]])
        var widgets = try #require(layouts["display-1"]?["widgets"] as? [[String: Any]])
        var clock = try #require(widgets[0]["clock"] as? [String: Any]); clock["secret"] = "fixture-only"
        widgets[0]["clock"] = clock; layouts["display-1"]?["widgets"] = widgets
        scenes[0]["layouts"] = layouts; root["scenes"] = scenes
        #expect(throws: LayoutTemplateError.malformed) { try LayoutTemplateCodec.decode(JSONSerialization.data(withJSONObject: root)) }
    }
}
