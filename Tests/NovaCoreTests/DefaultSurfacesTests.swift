import Foundation
import Testing
@testable import NovaCore

/// Desktop widgets and standby are opt-in for new users; documents saved earlier keep what they had.
struct DefaultSurfacesTests {
    @Test func newDocumentStartsWithSurfacesOff() {
        let document = NovaDocument()
        #expect(document.preferences.desktopEnabled == false)
        #expect(document.preferences.notchEnabled == false)
        #expect(document.standby.enabled == false)
    }

    @Test func standbyFromBeforeTheSwitchStaysAvailable() throws {
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(StandbyPreferences(trigger: .idle))) as! [String: Any]
        legacy.removeValue(forKey: "enabled")
        let decoded = try JSONDecoder().decode(StandbyPreferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(decoded.enabled)
        #expect(decoded.trigger == .idle)
    }

    @Test func switchedOffStandbyNeverOpensOnIdle() throws {
        var preferences = StandbyPreferences(trigger: .idle, idleMinutes: 1)
        #expect(!preferences.shouldOpen(idleSeconds: 3600, onExternalPower: true, displaySleepBlocked: false))
        preferences.enabled = true
        #expect(preferences.shouldOpen(idleSeconds: 3600, onExternalPower: true, displaySleepBlocked: false))
        let roundTrip = try JSONDecoder().decode(StandbyPreferences.self, from: JSONEncoder().encode(StandbyPreferences()))
        #expect(roundTrip.enabled == false)
    }
}
