import AppIntents
import Foundation

// Widget taps run here, in the sandboxed extension. They never edit Nova's data directly: each queues a
// command file in the App Group container and posts a distributed notification; Nova applies it, writes a
// new snapshot and reloads the widget. Until then the widget shows the queued tap (WidgetSnapshot.applying).

/// Checks off (or reopens) one to-do.
struct ToggleTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "widgetkit.intent.toggleTodo"
    static let isDiscoverable = false

    @Parameter(title: "widget.todo")
    var todoID: String

    init() {}
    init(todoID: UUID) { self.todoID = todoID.uuidString }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: todoID) else { return .result() }
        try SharedStore.enqueue(.toggleTodo(id))
        return .result()
    }
}

/// Starts, pauses or resumes the pomodoro or the water reminder.
struct ToggleRoutineIntent: AppIntent {
    static let title: LocalizedStringResource = "widgetkit.intent.toggleRoutine"
    static let isDiscoverable = false

    /// A `WidgetCommand.RoutineTarget` raw value.
    @Parameter(title: "widgetkit.routines")
    var target: String

    init() {}
    init(target: WidgetCommand.RoutineTarget) { self.target = target.rawValue }

    func perform() async throws -> some IntentResult {
        guard let routine = WidgetCommand.RoutineTarget(rawValue: target) else { return .result() }
        try SharedStore.enqueue(.toggleRoutine(routine))
        return .result()
    }
}
