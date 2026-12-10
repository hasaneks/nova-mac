internal import WidgetKit

/// The only place Nova.app touches WidgetKit. It lives in its own small module (library evolution on, WidgetKit
/// imported non-publicly) because importing WidgetKit into the app module leaks extra SwiftUI overloads into
/// every file and pushes long existing modifier chains past the type checker's limit.
public enum WidgetTimelines {
    public static func reloadTimelines(ofKind kind: String) {
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }

    /// The kinds of the widgets currently placed; nil when WidgetKit cannot say.
    public static func currentKinds(_ completion: @escaping @Sendable (Set<String>?) -> Void) {
        WidgetCenter.shared.getCurrentConfigurations { result in
            completion((try? result.get()).map { Set($0.map(\.kind)) })
        }
    }
}
