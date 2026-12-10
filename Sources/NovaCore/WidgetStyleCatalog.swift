import Foundation

/// Visual styles each widget family offers. Ids are stable storage values; names live in the string catalog
/// as `style.<kind>.<id>`.
public enum WidgetStyleCatalog {
    public static func styles(for kind: WidgetKind) -> [String] {
        switch kind {
        case .clock: ["digital", "swiss", "minimal", "flip", "words", "world"]
        case .prayer: ["silhouette", "ring", "list", "minimal"]
        case .weather: ["scene", "card", "minimal", "weekly"]
        case .music: ["artwork", "vinyl", "compact"]
        case .system: ["rings", "graph", "battery"]
        case .pomodoro: ["tomato", "ring"]
        case .water: ["wave", "ring"]
        case .eye: ["blink", "ring"]
        case .breathing: ["bloom", "ring"]
        case .note: ["paper", "sticky", "list"]
        case .health: ["list", "grid"]
        case .ai: ["sessions"]
        case .home: ["tiles", "list", "rooms"]
        }
    }

    public static func defaultStyle(for kind: WidgetKind) -> String { styles(for: kind)[0] }

    public static func isValid(_ style: String, for kind: WidgetKind) -> Bool { styles(for: kind).contains(style) }

    public static func resolved(_ style: String?, for kind: WidgetKind) -> String {
        style.flatMap { isValid($0, for: kind) ? $0 : nil } ?? defaultStyle(for: kind)
    }
}

extension WidgetInstance {
    public var resolvedStyle: String { WidgetStyleCatalog.resolved(style, for: kind) }
}
