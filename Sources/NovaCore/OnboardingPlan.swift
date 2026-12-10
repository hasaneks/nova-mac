import Foundation

/// What the welcome flow turns on for the chosen ways of working. The user can untick any item before applying.
public struct OnboardingRecommendation: Equatable, Sendable {
    public var notchModules: [NotchContent] = []
    public var widgets: [WidgetKind] = []
    public var routines: Set<OnboardingRoutine> = []
    public var prayer = false
    /// Permissions the chosen features use, in the order the checklist asks for them.
    public var permissions: [PermissionKind] = []
    public init() {}
}

public enum OnboardingRoutine: String, CaseIterable, Sendable { case pomodoro, eye, breathing, water }

public enum OnboardingPlan {
    public static func recommend(personas: [WorkPersona]) -> OnboardingRecommendation {
        var result = OnboardingRecommendation()
        var modules: [NotchContent] = [], widgets: [WidgetKind] = [], permissions: [PermissionKind] = []
        for persona in WorkPersona.allCases where personas.contains(persona) {
            let pick = pick(for: persona)
            modules += pick.modules; widgets += pick.widgets; permissions += pick.permissions
            result.routines.formUnion(pick.routines)
        }
        // Music is everyone's first live activity once the notch is on.
        if !personas.isEmpty { modules.append(.music) }
        result.notchModules = unique(modules)
        result.widgets = unique(widgets)
        // Notifications first: reminders of every persona use them.
        if !result.routines.isEmpty || result.notchModules.contains(.todo) || result.prayer { permissions.insert(.notifications, at: 0) }
        result.permissions = PermissionKind.offered.filter(Set(permissions).contains)
        return result
    }

    /// Everything the setup step can offer, recommended items first, then the rest in catalog order.
    public static func catalog<T: Hashable>(_ all: [T], recommended: [T]) -> [T] {
        unique(recommended.filter(all.contains) + all)
    }

    /// Final notch tab list: the picked modules first, then the user's existing tabs, without repeats.
    public static func mergedModules(picked: [NotchContent], existing: [NotchContent]) -> [NotchContent] {
        unique(picked + existing).filter { $0 != .automatic }
    }

    private struct Pick {
        var modules: [NotchContent]; var widgets: [WidgetKind]; var routines: Set<OnboardingRoutine>; var permissions: [PermissionKind]
    }

    private static func pick(for persona: WorkPersona) -> Pick {
        switch persona {
        case .developer:
            Pick(modules: [.ai, .todo, .clipboard, .system, .health], widgets: [.system, .ai, .health], routines: [.pomodoro, .eye], permissions: [.accessibility])
        case .student:
            Pick(modules: [.todo, .routines, .calendar], widgets: [.clock, .note, .pomodoro], routines: [.pomodoro, .water], permissions: [.calendar])
        case .designer:
            Pick(modules: [.shelf, .clipboard, .todo], widgets: [.music, .note], routines: [.eye], permissions: [.accessibility, .automation])
        case .office:
            Pick(modules: [.calendar, .todo, .routines], widgets: [.clock, .weather, .note], routines: [.water, .eye], permissions: [.calendar])
        case .wellbeing:
            Pick(modules: [.routines, .todo, .clock], widgets: [.water, .eye, .breathing], routines: [.eye, .water, .breathing], permissions: [])
        }
    }

    private static func unique<T: Hashable>(_ values: [T]) -> [T] {
        var seen = Set<T>()
        return values.filter { seen.insert($0).inserted }
    }
}
