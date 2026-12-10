import Foundation
import Testing
@testable import NovaCore

struct OnboardingPlanTests {
    @Test func noPersonaRecommendsNothing() {
        #expect(OnboardingPlan.recommend(personas: []) == OnboardingRecommendation())
    }

    @Test func developerAndStudentGetDifferentFeatures() {
        let developer = OnboardingPlan.recommend(personas: [.developer])
        let student = OnboardingPlan.recommend(personas: [.student])
        #expect(developer.notchModules.contains(.clipboard))
        #expect(!student.notchModules.contains(.clipboard))
        #expect(student.notchModules.contains(.calendar))
        #expect(student.permissions.contains(.calendar))
        #expect(!developer.permissions.contains(.calendar))
        #expect(developer.notchModules.first == .ai)
        #expect(student.notchModules.first == .todo)
    }

    @Test func combinedPersonasHaveNoDuplicatesAndStableOrder() {
        let a = OnboardingPlan.recommend(personas: [.student, .developer, .office])
        let b = OnboardingPlan.recommend(personas: [.office, .developer, .student])
        #expect(a == b)
        #expect(Set(a.notchModules).count == a.notchModules.count)
        #expect(Set(a.widgets).count == a.widgets.count)
        #expect(a.permissions.first == .notifications)
    }

    @Test func wellbeingRecommendsBreaksAndIsNotAboutPrayer() {
        let plan = OnboardingPlan.recommend(personas: [.wellbeing])
        #expect(!plan.prayer)
        #expect(plan.routines == [.eye, .water, .breathing])
        #expect(plan.permissions == [.notifications])
    }

    @Test func storedPrayerPersonaIsDropped() throws {
        let json = #"{"completedVersion": 2, "personas": ["prayer", "student"]}"#
        let value = try JSONDecoder().decode(OnboardingState.self, from: Data(json.utf8))
        #expect(value.personas == [.student])
        #expect(value.needsWelcome)
    }

    @Test func catalogPutsRecommendedFirstAndKeepsEverything() {
        let all: [NotchContent] = [.music, .ai, .todo, .clock, .shelf]
        let catalog = OnboardingPlan.catalog(all, recommended: [.todo, .ai, .home])
        #expect(catalog == [.todo, .ai, .music, .clock, .shelf])
    }

    @Test func mergingKeepsExistingTabsAndIsIdempotent() {
        let once = OnboardingPlan.mergedModules(picked: [.todo, .music], existing: [.music, .shelf, .automatic])
        #expect(once == [.todo, .music, .shelf])
        #expect(OnboardingPlan.mergedModules(picked: [.todo, .music], existing: once) == once)
    }
}

struct SettingsIndexTests {
    private let index = SettingsIndex<String>([
        .init(id: "general", terms: ["Genel", "Dil", "Tema", "Girişte başlat"]),
        .init(id: "prayer", terms: ["Namaz", "Konum", "Bildirim", "Kılmadıysam"]),
        .init(id: "notch", terms: ["Notch", "Ses göstergesi", "Bildirim"]),
    ])

    @Test func emptyQueryReturnsNothing() { #expect(index.search("  ").isEmpty) }

    @Test func turkishAndAccentInsensitive() {
        #expect(index.search("kilmadiysam") == ["prayer"])
        #expect(index.search("GİRİŞ") == ["general"])
        #expect(index.search("ses gosterge") == ["notch"])
    }

    @Test func titleMatchesComeFirst() {
        #expect(index.search("bildirim") == ["prayer", "notch"])
        #expect(index.search("notch") == ["notch"])
    }
}
