import Foundation
import Testing
import NovaCore

@Test func novaLockIsOffByDefaultAndNeverHides() {
    let preferences = SecurityPreferences()
    #expect(!preferences.lockEnabled)
    #expect(!NovaLockPolicy.hidesPrivateContent(preferences, unlocked: false))
    #expect(!NovaLockPolicy.gatesSettings(preferences, unlocked: false))
    #expect(!NovaLockPolicy.shouldRelock(after: .systemSleep, preferences: preferences))
}

@Test func novaLockHidesAndGatesOnlyWhileLocked() {
    let preferences = SecurityPreferences(lockEnabled: true)
    #expect(NovaLockPolicy.hidesPrivateContent(preferences, unlocked: false))
    #expect(NovaLockPolicy.gatesSettings(preferences, unlocked: false))
    #expect(!NovaLockPolicy.hidesPrivateContent(preferences, unlocked: true))
    #expect(!NovaLockPolicy.gatesSettings(preferences, unlocked: true))
    let contentOnly = SecurityPreferences(lockEnabled: true, protectsSettings: false)
    #expect(NovaLockPolicy.hidesPrivateContent(contentOnly, unlocked: false))
    #expect(!NovaLockPolicy.gatesSettings(contentOnly, unlocked: false))
}

@Test func novaLockRelocksOnEverySleepAndSessionEvent() {
    let preferences = SecurityPreferences(lockEnabled: true, relock: .onSleep)
    for event in [NovaLockEvent.systemSleep, .screensSleep, .sessionResigned, .screenLocked, .appLaunch] {
        #expect(NovaLockPolicy.shouldRelock(after: event, preferences: preferences))
    }
    #expect(!NovaLockPolicy.shouldRelock(after: .idle(seconds: 86_400), preferences: preferences))
}

@Test func novaLockRelocksAfterIdleThreshold() {
    let preferences = SecurityPreferences(lockEnabled: true, relock: .fiveMinutes)
    #expect(!NovaLockPolicy.shouldRelock(after: .idle(seconds: 299), preferences: preferences))
    #expect(NovaLockPolicy.shouldRelock(after: .idle(seconds: 300), preferences: preferences))
}

@Test func novaLockLooseningNeedsAuthenticationTighteningDoesNot() {
    let off = SecurityPreferences()
    let on = SecurityPreferences(lockEnabled: true, relock: .fiveMinutes)
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: off, to: on))
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: on, to: off))
    #expect(!NovaLockPolicy.changeNeedsAuthentication(from: off, to: off))
    var longer = on; longer.relock = .oneHour
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: on, to: longer))
    var never = on; never.relock = .onSleep
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: on, to: never))
    var shorter = on; shorter.relock = .oneMinute
    #expect(!NovaLockPolicy.changeNeedsAuthentication(from: on, to: shorter))
    var unprotected = on; unprotected.protectsSettings = false
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: on, to: unprotected))
    #expect(!NovaLockPolicy.changeNeedsAuthentication(from: unprotected, to: on))
    var noContent = on; noContent.protectsPrivateContent = false
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: on, to: noContent))
}

@Test func securityPreferencesDecodeTolerantly() throws {
    let decoded = try JSONDecoder().decode(SecurityPreferences.self, from: Data(#"{"lockEnabled":true,"relock":"forever"}"#.utf8))
    #expect(decoded.lockEnabled)
    #expect(decoded.relock == .fiveMinutes)
    #expect(decoded.protectsPrivateContent && decoded.protectsSettings)
    let round = try JSONDecoder().decode(SecurityPreferences.self, from: JSONEncoder().encode(decoded))
    #expect(round == decoded)
}

@Test func documentWithoutSecurityKeyKeepsLockOff() throws {
    var document = NovaDocument()
    document.security = SecurityPreferences(lockEnabled: true, relock: .oneHour)
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
    #expect(object["security"] != nil)
    object.removeValue(forKey: "security")
    let legacy = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(legacy.security == SecurityPreferences())
    let restored = try JSONDecoder().decode(NovaDocument.self, from: JSONEncoder().encode(document))
    #expect(restored.security == document.security)
}

@Test func appCurtainCoversShieldedAppsOnlyWhileLocked() {
    var preferences = SecurityPreferences(lockEnabled: true)
    preferences.shield("com.apple.MobileSMS")
    #expect(NovaLockPolicy.curtains("com.apple.MobileSMS", preferences: preferences, unlocked: false))
    #expect(!NovaLockPolicy.curtains("com.apple.MobileSMS", preferences: preferences, unlocked: true))
    #expect(!NovaLockPolicy.curtains("com.apple.Safari", preferences: preferences, unlocked: false))
    #expect(!NovaLockPolicy.curtains(nil, preferences: preferences, unlocked: false))
    preferences.lockEnabled = false
    #expect(!NovaLockPolicy.curtains("com.apple.MobileSMS", preferences: preferences, unlocked: false))
}

@Test func appCurtainListRejectsNovaSystemUIDuplicatesAndJunk() {
    var preferences = SecurityPreferences()
    for id in ["com.apple.Notes", "com.apple.Notes", "com.limoncreatif.nova", "com.apple.loginwindow", "", "bad id", "x/../y"] {
        preferences.shield(id)
    }
    #expect(preferences.shieldedApps == ["com.apple.Notes"])
    for index in 0..<100 { preferences.shield("com.example.app\(index)") }
    #expect(preferences.shieldedApps.count == SecurityPreferences.maxShieldedApps)
    let decoded = try? JSONDecoder().decode(SecurityPreferences.self,
                                           from: Data(#"{"shieldedApps":["com.apple.Notes","com.limoncreatif.nova","a b"]}"#.utf8))
    #expect(decoded?.shieldedApps == ["com.apple.Notes"])
}

@Test func removingACurtainedAppNeedsAuthenticationAddingDoesNot() {
    let base = SecurityPreferences(lockEnabled: true, shieldedApps: ["com.apple.Notes"])
    var more = base; more.shield("com.apple.MobileSMS")
    #expect(!NovaLockPolicy.changeNeedsAuthentication(from: base, to: more))
    var fewer = base; fewer.unshield("com.apple.Notes")
    #expect(NovaLockPolicy.changeNeedsAuthentication(from: base, to: fewer))
}

/// Three screens side by side: primary 1440×900 at the origin, a 1920×1080 on its right, a 1280×800 on its left.
private let curtainScreens = [
    CurtainPlacement.Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)),
    CurtainPlacement.Screen(id: 2, frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080)),
    CurtainPlacement.Screen(id: 3, frame: CGRect(x: -1280, y: 0, width: 1280, height: 800)),
]

@Test func appCurtainCoversOnlyTheScreenShowingTheApp() {
    // Quartz bounds: y grows downwards from the primary screen's top edge.
    let onRight = CGRect(x: 1600, y: -100, width: 1200, height: 800)
    #expect(CurtainPlacement.screens(for: [onRight], screens: curtainScreens, pointer: .zero) == [2])
    let straddling = CGRect(x: 1300, y: 100, width: 400, height: 400)   // mostly on screen 2
    #expect(CurtainPlacement.screens(for: [straddling], screens: curtainScreens, pointer: .zero) == [2])
    let onLeft = CGRect(x: -1000, y: 200, width: 600, height: 400)
    #expect(CurtainPlacement.screens(for: [onLeft, onRight, onRight], screens: curtainScreens, pointer: .zero) == [3, 2])
}

@Test func appCurtainWithoutWindowsUsesThePointerScreen() {
    let palette = CGRect(x: 1600, y: 0, width: 20, height: 20)
    #expect(CurtainPlacement.screens(for: [palette], screens: curtainScreens, pointer: CGPoint(x: -500, y: 400)) == [3])
    #expect(CurtainPlacement.screens(for: [], screens: curtainScreens, pointer: CGPoint(x: 9999, y: 9999)) == [1])
    #expect(CurtainPlacement.screens(for: [], screens: [], pointer: .zero).isEmpty)
}
