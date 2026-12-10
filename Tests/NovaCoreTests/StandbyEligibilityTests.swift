import Foundation
import Testing
import NovaCore

@Test func standbyOpensBeforeDisplaySleepWhenTheChosenTimeWouldLose() {
    let preferences = StandbyPreferences(trigger: .idle, idleMinutes: 5)
    // macOS turns the display off at 5 minutes: open 30 s earlier.
    #expect(preferences.effectiveIdleSeconds(systemDisplaySleepMinutes: 5) == 270)
    #expect(preferences.displaySleepsFirst(systemDisplaySleepMinutes: 5))
    #expect(preferences.shouldOpen(StandbyConditions(idleSeconds: 270, onExternalPower: false, systemDisplaySleepMinutes: 5)))
    #expect(!preferences.shouldOpen(StandbyConditions(idleSeconds: 255, onExternalPower: false, systemDisplaySleepMinutes: 5)))
    // A later display sleep or "never" keeps the chosen time.
    #expect(preferences.effectiveIdleSeconds(systemDisplaySleepMinutes: 10) == 300)
    #expect(preferences.effectiveIdleSeconds(systemDisplaySleepMinutes: 0) == 300)
    #expect(preferences.effectiveIdleSeconds(systemDisplaySleepMinutes: nil) == 300)
    #expect(!preferences.displaySleepsFirst(systemDisplaySleepMinutes: 10))
    // A one-minute display sleep never drops below the minimum.
    #expect(preferences.effectiveIdleSeconds(systemDisplaySleepMinutes: 1) == StandbyPreferences.minimumIdleSeconds)
}

@Test func standbyBlockerReportsTheFirstReason() {
    let onPower = StandbyPreferences(trigger: .idleOnPower, idleMinutes: 1)
    #expect(StandbyPreferences(trigger: .manual).blocker(StandbyConditions(idleSeconds: 0, onExternalPower: true)) == .manual)
    #expect(onPower.blocker(StandbyConditions(idleSeconds: 0, onExternalPower: true, suspended: true)) == .suspended)
    #expect(onPower.blocker(StandbyConditions(idleSeconds: 0, onExternalPower: true, locked: true)) == .locked)
    #expect(onPower.blocker(StandbyConditions(idleSeconds: 0, onExternalPower: false)) == .onBattery)
    #expect(onPower.blocker(StandbyConditions(idleSeconds: 0, onExternalPower: true, frontAppHoldsDisplay: true)) == .frontAppHoldsDisplay)
    #expect(onPower.blocker(StandbyConditions(idleSeconds: 0, onExternalPower: true)) == nil)
    #expect(!onPower.shouldOpen(StandbyConditions(idleSeconds: 600, onExternalPower: true, locked: true)))
    #expect(onPower.shouldOpen(StandbyConditions(idleSeconds: 600, onExternalPower: true)))
}

@Test func onlyTheFrontAppsDisplayAssertionBlocksStandby() {
    let caffeinate = StandbyAssertionOwner(pid: 1416, processName: "caffeinate")
    #expect(!caffeinate.blocksStandby(ownPID: 10, frontmostPID: 500, frontmostName: "Finder"))
    let nova = StandbyAssertionOwner(pid: 10, processName: "Nova")
    #expect(!nova.blocksStandby(ownPID: 10, frontmostPID: 10, frontmostName: "Nova"))
    let player = StandbyAssertionOwner(pid: 500, processName: "IINA")
    #expect(player.blocksStandby(ownPID: 10, frontmostPID: 500, frontmostName: "IINA"))
    let chromeHelper = StandbyAssertionOwner(pid: 777, processName: "Google Chrome Helper (GPU)")
    #expect(chromeHelper.blocksStandby(ownPID: 10, frontmostPID: 600, frontmostName: "Google Chrome"))
    let webKit = StandbyAssertionOwner(pid: 888, processName: "com.apple.WebKit.GPU")
    #expect(webKit.blocksStandby(ownPID: 10, frontmostPID: 601, frontmostName: "Safari"))
    #expect(!webKit.blocksStandby(ownPID: 10, frontmostPID: 602, frontmostName: "Xcode"))
    #expect(!player.blocksStandby(ownPID: 10, frontmostPID: nil, frontmostName: nil))
}

@Test func pmsetDisplaySleepIsParsedFromActiveSettings() {
    let output = """
    System-wide power settings:
    Currently in use:
     standby              1
     displaysleep         5 (display sleep prevented by caffeinate)
     sleep                1
    """
    #expect(PMSetOutput.displaySleepMinutes(output) == 5)
    #expect(PMSetOutput.displaySleepMinutes(" displaysleep\t0\n") == 0)
    #expect(PMSetOutput.displaySleepMinutes("sleep 1") == nil)
}
