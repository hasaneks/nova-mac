import Foundation

/// Reads a plain note as a checklist: "- [x]" done, "- [ ]" or "-" open, anything else a heading line.
public enum NoteChecklist {
    public enum Mark: Equatable, Sendable { case done, open, text }

    public struct Line: Equatable, Sendable {
        public var mark: Mark
        public var text: String
        public init(mark: Mark, text: String) { self.mark = mark; self.text = text }
    }

    private static let prefixes: [(String, Mark)] = [("- [x]", .done), ("- [X]", .done), ("- [ ]", .open), ("-", .open), ("•", .open), ("*", .open)]

    public static func parse(_ note: String) -> [Line] {
        note.split(whereSeparator: \.isNewline).compactMap { read($0)?.line }
    }

    /// Flips item `index` of `parse(note)` between open and done, rewriting only that line's marker.
    /// Indentation, other lines and line endings stay as typed. Nil for a heading line or an index out of range.
    public static func toggling(line index: Int, in note: String) -> String? {
        guard index >= 0 else { return nil }
        var position = 0
        var start = note.startIndex
        while true {
            let end = note[start...].firstIndex(where: \.isNewline) ?? note.endIndex
            if let (line, prefix) = read(note[start..<end]) {
                if position == index {
                    guard line.mark != .text, let prefix else { return nil }
                    let markerStart = note[start..<end].firstIndex { !$0.isWhitespace } ?? start
                    let markerEnd = note.index(markerStart, offsetBy: prefix.count)
                    var result = note
                    result.replaceSubrange(markerStart..<markerEnd, with: line.mark == .done ? "- [ ]" : "- [x]")
                    return result
                }
                position += 1
            }
            guard end < note.endIndex else { return nil }
            start = note.index(after: end)
        }
    }

    /// One raw line as shown, with the marker it matched; nil for a blank line or an empty item.
    private static func read(_ raw: Substring) -> (line: Line, prefix: String?)? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        for (prefix, mark) in prefixes where line.hasPrefix(prefix) {
            let rest = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : (Line(mark: mark, text: rest), prefix)
        }
        return (Line(mark: .text, text: line), nil)
    }
}
