import Foundation
import Testing
@testable import NovaCore

@Test func layoutSkipsWidgetsThisBuildCannotRead() throws {
    let known = WidgetInstance(kind: .clock)
    let encoded = try #require(String(data: JSONEncoder().encode(known), encoding: .utf8))
    let future = encoded.replacingOccurrences(of: #""kind":"clock""#, with: #""kind":"hologram""#)
    #expect(future != encoded)
    let json = #"{"widgets":["# + encoded + "," + future + #",{"kind":"note"}],"privacyEnabled":true}"#
    let layout = try JSONDecoder().decode(DisplayLayout.self, from: Data(json.utf8))
    #expect(layout.widgets == [known])
    #expect(layout.privacyEnabled)
    // Still an array of widgets, and a widget that decodes but breaks a rule still fails the document.
    #expect(throws: (any Error).self) { try JSONDecoder().decode(DisplayLayout.self, from: Data(#"{"widgets":7}"#.utf8)) }
    let badNote = encoded.replacingOccurrences(of: #""kind":"clock""#,
                                               with: #""kind":"note","appleNoteID":""# + String(repeating: "x", count: 600) + "\"")
    #expect(throws: DocumentError.self) {
        try JSONDecoder().decode(DisplayLayout.self, from: Data((#"{"widgets":["# + badNote + "]}").utf8))
    }
}

@Test func layoutWritesBackWidgetsThisBuildCannotRead() throws {
    let known = WidgetInstance(kind: .note, text: "a")
    let future = #"{"id":"5B1A1E2C-9C1D-4C64-8F6E-0B9C5B0E7A11","kind":"hologram","x":0.5,"y":0.25,"width":0.3,"height":0.2,"text":"ü","opacity":1,"depth":{"layers":[1,2.5,null,true],"name":"z"},"big":9007199254740993}"#
    let encodedKnown = try #require(String(data: JSONEncoder().encode(known), encoding: .utf8))
    let json = #"{"widgets":["# + encodedKnown + "," + future + #"],"privacyEnabled":false}"#
    var layout = try JSONDecoder().decode(DisplayLayout.self, from: Data(json.utf8))
    #expect(layout.widgets == [known])
    #expect(layout.unreadableWidgets.count == 1)
    // Editing the readable widgets and saving keeps the unknown entry as the same JSON object.
    layout.widgets[0].text = "b"
    let saved = try JSONEncoder().encode(layout)
    let object = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
    let entries = try #require(object["widgets"] as? [[String: Any]])
    #expect(entries.count == 2)
    let original = try #require(try JSONSerialization.jsonObject(with: Data(future.utf8)) as? NSDictionary)
    #expect(NSDictionary(dictionary: entries[1]) == original)
    #expect((entries[1]["big"] as? NSNumber)?.int64Value == 9007199254740993)
    // Reading the saved layout again is stable.
    let reloaded = try JSONDecoder().decode(DisplayLayout.self, from: saved)
    #expect(reloaded.widgets.map(\.text) == ["b"])
    #expect(reloaded.unreadableWidgets == layout.unreadableWidgets)
}

@Test func widgetFallsBackForUnknownOptionalValues() throws {
    let known = WidgetInstance(kind: .note, theme: .dark, presentation: .floating)
    let encoded = try #require(String(data: JSONEncoder().encode(known), encoding: .utf8))
    let future = encoded.replacingOccurrences(of: #""theme":"dark""#, with: #""theme":"aurora""#)
        .replacingOccurrences(of: #""presentation":"floating""#, with: #""presentation":"orbit""#)
        .replacingOccurrences(of: #""noteSource":"nova""#, with: #""noteSource":"cloud""#)
    #expect(future.contains("aurora") && future.contains("orbit") && future.contains("cloud"))
    let layout = try JSONDecoder().decode(DisplayLayout.self, from: Data((#"{"widgets":["# + future + "]}").utf8))
    let widget = try #require(layout.widgets.first)
    #expect(widget.id == known.id && widget.theme == nil && widget.presentation == .card && widget.noteSource == .nova)
    #expect(layout.unreadableWidgets.isEmpty)
}

struct DocumentTests {
    private func withTemporaryDirectory<T>(_ body: (URL) throws -> T) throws -> T {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NovaCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        return try body(directory)
    }

    @Test func saveAndLoadPreservesIndependentMonitorLayouts() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("nova.json")
            let first = WidgetInstance(kind: .clock, x: 0.1, y: 0.2, text: "Built in")
            let second = WidgetInstance(kind: .note, x: 0.65, y: 0.5, text: "External")
            let mode = Mode(name: "Work", layouts: [
                "display-built-in": DisplayLayout(widgets: [first]),
                "display-external": DisplayLayout(widgets: [second])
            ])
            let repository = DocumentRepository(url: url)

            try repository.save(NovaDocument(modes: [mode]))
            let loaded = try repository.load()

            #expect(loaded.modes[0].layouts["display-built-in"]?.widgets == [first])
            #expect(loaded.modes[0].layouts["display-external"]?.widgets == [second])
            #expect(loaded.modes[0].layouts["display-built-in"] != loaded.modes[0].layouts["display-external"])
        }
    }

    @Test func saveConstrainsNonfiniteAndOutOfBoundsWidgetValues() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("nova.json")
            var malformed = WidgetInstance(kind: .clock)
            malformed.x = .infinity
            malformed.y = -4
            malformed.width = .nan
            malformed.height = 4
            malformed.opacity = -.infinity
            var belowOpacityBound = WidgetInstance(kind: .note)
            belowOpacityBound.opacity = -0.1
            let repository = DocumentRepository(url: url)

            try repository.save(NovaDocument(modes: [Mode(layouts: [
                "display": DisplayLayout(widgets: [malformed, belowOpacityBound])
            ])]))
            let loadedWidgets = try repository.load().modes[0].layouts["display"]!.widgets
            let loaded = loadedWidgets[0]

            #expect(loaded.x == 0)
            #expect(loaded.y == 0)
            #expect(loaded.width == 0.28)
            #expect(loaded.height == 1)
            #expect(loaded.opacity == 1)
            #expect(loadedWidgets[1].opacity == 0.2)
            #expect(loaded.x.isFinite && loaded.y.isFinite && loaded.width.isFinite)
        }
    }

    @Test func schemaOneDocumentWithoutPrayerPreferencesUsesDefaults() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("nova.json")
            let encoded = try JSONEncoder().encode(NovaDocument())
            var legacyObject = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            legacyObject.removeValue(forKey: "prayer")
            let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
            try legacyData.write(to: url, options: .atomic)

            let loaded = try DocumentRepository(url: url).load()

            #expect(loaded.schemaVersion == 1)
            #expect(loaded.prayer == PrayerPreferences())
        }
    }

    @Test func duplicateWidgetIdentitiesAreRejected() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("nova.json")
            let duplicateID = UUID()
            let widgets = [
                WidgetInstance(id: duplicateID, kind: .clock),
                WidgetInstance(id: duplicateID, kind: .note)
            ]
            let repository = DocumentRepository(url: url)

            #expect(throws: DocumentError.self) {
                try repository.save(NovaDocument(modes: [Mode(layouts: [
                    "display": DisplayLayout(widgets: widgets)
                ])]))
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func invalidSchemaAndCorruptFilesFailWithoutDeletingSource() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("nova.json")
            let repository = DocumentRepository(url: url)
            var invalidSchema = NovaDocument()
            invalidSchema.schemaVersion = 99
            let invalidData = try JSONEncoder().encode(invalidSchema)
            try invalidData.write(to: url, options: .atomic)

            #expect(throws: DocumentError.self) { try repository.load() }
            #expect(try Data(contentsOf: url) == invalidData)

            let corruptData = Data("{ definitely not valid JSON".utf8)
            try corruptData.write(to: url, options: .atomic)
            #expect(throws: (any Error).self) { try repository.load() }
            #expect(try Data(contentsOf: url) == corruptData)
        }
    }

    @Test func initialWidgetIdentitiesAreStableAcrossReads() {
        let first = DisplayLayout.initial.widgets
        let second = DisplayLayout.initial.widgets

        #expect(first.map(\.id) == second.map(\.id))
        #expect(first.map(\.kind) == second.map(\.kind))
    }
}
