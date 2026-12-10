import Foundation

public enum DisplayLayoutBindingError: Error, Equatable {
    case invalidIdentifier, sameDisplay, sourceMissing, invalidMode, layoutLimit
}

/// Copies explicitly selected stored layouts. It never guesses screen identity or deletes a source.
public enum DisplayLayoutBinding {
    public static func copy(in mode: Mode, from sourceID: String, to targetID: String, allScenes: Bool) throws -> Mode {
        guard validIdentifier(sourceID), validIdentifier(targetID) else { throw DisplayLayoutBindingError.invalidIdentifier }
        guard sourceID != targetID else { throw DisplayLayoutBindingError.sameDisplay }
        var checked = mode
        do { try checked.validate() } catch { throw DisplayLayoutBindingError.invalidMode }
        // Normalizing an invalid input must not silently alter the preserved source layouts.
        guard checked == mode else { throw DisplayLayoutBindingError.invalidMode }
        let indices = mode.scenes.indices.filter { index in
            (allScenes || mode.scenes[index].id == mode.selectedSceneID) && mode.scenes[index].layouts[sourceID] != nil
        }
        guard !indices.isEmpty else { throw DisplayLayoutBindingError.sourceMissing }
        for index in indices {
            guard mode.scenes[index].layouts[targetID] != nil || mode.scenes[index].layouts.count < 32 else {
                throw DisplayLayoutBindingError.layoutLimit
            }
        }
        var result = mode
        for index in indices {
            var target = mode.scenes[index].layouts[sourceID]!
            target.widgets = target.widgets.map { original in
                var widget = original
                widget.id = UUID()
                return widget
            }
            result.scenes[index].layouts[targetID] = target
        }
        return result
    }
    private static func validIdentifier(_ id: String) -> Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && id.count <= 256 &&
        !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}
