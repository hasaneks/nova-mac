import Foundation
import Testing
@testable import NovaCore

struct FoundationPhaseTests {
    @Test func olderDocumentGainsTodoAndOnboardingDefaults() throws {
        let encoded = try JSONEncoder().encode(NovaDocument())
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "todo"); object.removeValue(forKey: "onboarding")
        let loaded = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(loaded.todo == TodoPreferences())
        #expect(loaded.onboarding.needsWelcome)
    }

    @Test func todoAndOnboardingRoundTrip() throws {
        var document = NovaDocument()
        document.todo.snoozeMinutes = 30
        document.todo.hideCompleted = true
        document.onboarding = .init(completedVersion: OnboardingState.current, personas: [.developer, .wellbeing])
        try document.validate()
        let loaded = try JSONDecoder().decode(NovaDocument.self, from: JSONEncoder().encode(document))
        #expect(loaded == document)
        #expect(!loaded.onboarding.needsWelcome)
    }

    @Test func malformedTodoValuesFallBackInsteadOfFailing() throws {
        let json = #"{"snoozeMinutes": 9999, "archiveAfterHours": 5, "defaultReminderHour": 40, "hideCompleted": true}"#
        let value = try JSONDecoder().decode(TodoPreferences.self, from: Data(json.utf8))
        #expect(value.snoozeMinutes == 10)
        #expect(value.archiveAfterHours == 24)
        #expect(value.defaultReminderHour == 9)
        #expect(value.hideCompleted)
    }

    @Test func unknownPersonasAreDropped() throws {
        let json = #"{"completedVersion": 1, "personas": ["developer", "astronaut", "developer"]}"#
        let value = try JSONDecoder().decode(OnboardingState.self, from: Data(json.utf8))
        #expect(value.personas == [.developer])
    }

    @Test func todoNotchModuleStaysOptIn() {
        #expect(!NotchPreferences.defaultContents.contains(.todo))
        let decoded = try? JSONDecoder().decode(NotchPreferences.self, from: Data(#"{"enabledContents": ["todo", "music"]}"#.utf8))
        #expect(decoded?.enabledContents == [.todo, .music])
    }

    @Test func primerStepFollowsPermissionState() {
        #expect(PermissionPrimerStep.resolve(.granted) == .done)
        #expect(PermissionPrimerStep.resolve(.notDetermined) == .prime)
        #expect(PermissionPrimerStep.resolve(.denied) == .openSettings)
        #expect(PermissionPrimerStep.resolve(.restricted) == .openSettings)
    }

    @Test func everyPermissionHasASettingsPane() {
        for kind in PermissionKind.allCases {
            #expect(kind.settingsURL.scheme == "x-apple.systempreferences")
            #expect(kind.reasonKeys.count == 2)
        }
        #expect(PermissionKind.accessibility.grantedInSystemSettings)
        #expect(!PermissionKind.notifications.grantedInSystemSettings)
    }
}
