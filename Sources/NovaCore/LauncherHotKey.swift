import Foundation

/// The system-wide shortcut that opens the launcher.
public enum LauncherHotKey: String, Codable, CaseIterable, Sendable {
    /// No ⌃Space or ⌃⌥Space: macOS uses both to switch input sources.
    case optionSpace, commandShiftSpace, off

    /// Documents saved with a retired input-source combination move to ⌥Space; unknown values still throw,
    /// so the containing preferences fall back to their default.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "controlSpace" || raw == "controlOptionSpace" { self = .optionSpace; return }
        guard let value = LauncherHotKey(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown launcher shortcut"))
        }
        self = value
    }

    public var symbol: String {
        switch self {
        case .optionSpace: "⌥Space"
        case .commandShiftSpace: "⇧⌘Space"
        case .off: ""
        }
    }
}
