import Foundation
import Testing
import NovaCore

@Test func ambiguousDisplaySafetySurvivesSavingAndOlderDocumentsLoad() throws {
    var document = NovaDocument(modes: [storedDisplayMode()])
    document.ambiguousDisplayIDs = ["duplicate-uuid"]
    let encoded = try DocumentRepository.encodedDocument(document)
    let restored = try JSONDecoder().decode(NovaDocument.self, from: encoded)
    #expect(restored.ambiguousDisplayIDs == ["duplicate-uuid"])
    #expect(restored.modes == document.modes)
    var legacy = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    legacy.removeValue(forKey: "ambiguousDisplayIDs")
    let older = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(older.ambiguousDisplayIDs.isEmpty)
    #expect(older.modes == document.modes)
}

@Test func ambiguousDisplaySafetyRejectsInvalidPersistentIdentifiers() throws {
    for identifier in ["", "bad\nidentifier", String(repeating: "x", count: 129)] {
        var document = NovaDocument()
        document.ambiguousDisplayIDs = [identifier]
        #expect(throws: DocumentError.self) { try DocumentRepository.encodedDocument(document) }
    }
    var document = NovaDocument()
    document.ambiguousDisplayIDs = Set((0...1024).map { "display-\($0)" })
    #expect(throws: DocumentError.self) { try DocumentRepository.encodedDocument(document) }
}

private func storedDisplayMode() -> Mode {
    let first = Scene(name: "First", layouts: [
        "missing-display": DisplayLayout(widgets: [.init(kind: .note, x: 0.3, y: 0.4, width: 0.2, height: 0.3, text: "Retain this note")], privacyEnabled: true),
        "actual-display": DisplayLayout(widgets: [.init(kind: .clock)])
    ], appearance: .init(accent: .mint))
    let second = Scene(name: "Second", layouts: [
        "missing-display": DisplayLayout(widgets: [.init(kind: .music)], privacyEnabled: false),
        "actual-display": DisplayLayout(widgets: [.init(kind: .system)])
    ], appearance: .init(background: .solid))
    return Mode(name: "Mode", scenes: [first, second], selectedSceneID: first.id)
}

@Test func displayBindingCopiesCurrentSceneAndPreservesSourcePrivacyAndNotes() throws {
    let original = storedDisplayMode()
    let result = try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: "actual-display", allScenes: false)
    #expect(original.scenes[0].layouts["actual-display"]?.widgets.first?.kind == .clock)
    #expect(result.scenes[0].layouts["missing-display"] == original.scenes[0].layouts["missing-display"])
    #expect(result.scenes[1] == original.scenes[1])
    #expect(result.id == original.id && result.selectedSceneID == original.selectedSceneID)
    #expect(result.scenes[0].appearance == original.scenes[0].appearance)
    #expect(result.scenes[0].layouts["actual-display"]?.privacyEnabled == true)
    let source = original.scenes[0].layouts["missing-display"]!.widgets[0]
    var copied = result.scenes[0].layouts["actual-display"]!.widgets[0]
    #expect(copied.id != source.id)
    copied.id = source.id
    #expect(copied == source)
}

@Test func displayBindingAllScenesCopiesOnlyThoseWithStoredSource() throws {
    var original = storedDisplayMode()
    let untouched = Scene(name: "No stored source", layouts: ["actual-display": DisplayLayout(widgets: [.init(kind: .prayer)])])
    original.scenes.append(untouched)
    let result = try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: "actual-display", allScenes: true)
    #expect(result.scenes[2] == untouched)
    for index in 0...1 {
        let source = original.scenes[index].layouts["missing-display"]!
        let target = result.scenes[index].layouts["actual-display"]!
        #expect(result.scenes[index].layouts["missing-display"] == source)
        #expect(target.widgets.map(\.kind) == source.widgets.map(\.kind))
        #expect(target.privacyEnabled == source.privacyEnabled)
        #expect(Set(target.widgets.map(\.id)).isDisjoint(with: Set(source.widgets.map(\.id))))
    }
}

@Test func displayBindingRejectsInvalidIdentityAndMissingSourceWithoutMutation() throws {
    let original = storedDisplayMode()
    for invalid in ["", " ", "bad\nidentity", String(repeating: "a", count: 257)] {
        #expect(throws: DisplayLayoutBindingError.invalidIdentifier) {
            try DisplayLayoutBinding.copy(in: original, from: invalid, to: "actual-display", allScenes: true)
        }
        #expect(throws: DisplayLayoutBindingError.invalidIdentifier) {
            try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: invalid, allScenes: true)
        }
    }
    #expect(throws: DisplayLayoutBindingError.sameDisplay) {
        try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: "missing-display", allScenes: false)
    }
    #expect(throws: DisplayLayoutBindingError.sourceMissing) {
        try DisplayLayoutBinding.copy(in: original, from: "never-recorded", to: "actual-display", allScenes: true)
    }
    #expect(original.scenes[0].layouts["actual-display"]!.widgets[0].kind == .clock)
}

@Test func displayBindingRejectsAllScenesAtomicallyWhenOneWouldExceedLayoutLimit() throws {
    var original = storedDisplayMode()
    original.scenes[0].layouts.removeValue(forKey: "actual-display")
    original.scenes[1].layouts.removeValue(forKey: "actual-display")
    for index in 0..<31 { original.scenes[1].layouts["another-\(index)"] = DisplayLayout() }
    #expect(throws: DisplayLayoutBindingError.layoutLimit) {
        try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: "new-display", allScenes: true)
    }
    #expect(original.scenes.allSatisfy { $0.layouts["new-display"] == nil })
    // Replacing an existing target at the bound remains valid.
    let result = try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: "another-0", allScenes: true)
    #expect(result.scenes[1].layouts.count == 32)
}

@Test func displayBindingRejectsInvalidModelInsteadOfNormalizingStoredSource() throws {
    var original = storedDisplayMode()
    original.scenes[0].layouts["missing-display"]!.widgets[0].x = -1
    #expect(throws: DisplayLayoutBindingError.invalidMode) {
        try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: "actual-display", allScenes: false)
    }
    #expect(original.scenes[0].layouts["missing-display"]!.widgets[0].x == -1)
    original.scenes = []
    #expect(throws: DisplayLayoutBindingError.invalidMode) {
        try DisplayLayoutBinding.copy(in: original, from: "missing-display", to: "actual-display", allScenes: true)
    }
}

@Test func displayBindingRoundTripRetainsRecoveredAndDisconnectedLayouts() throws {
    let result = try DisplayLayoutBinding.copy(in: storedDisplayMode(), from: "missing-display", to: "new-display", allScenes: true)
    let data = try JSONEncoder().encode(result)
    let loaded = try JSONDecoder().decode(Mode.self, from: data)
    #expect(loaded == result)
    #expect(loaded.scenes.allSatisfy { $0.layouts["missing-display"] != nil && $0.layouts["new-display"] != nil })
}
