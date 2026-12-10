import Foundation
import Testing
import NovaCore

@Test func mutedAppNeedsNoIOUnlessMetered() {
    let muted = AppVolumeSettings.Choice(muted: true)
    #expect(!AppTapIOGate.wantsIO(outputting: true, choice: muted, metering: false))
    #expect(AppTapIOGate.wantsIO(outputting: true, choice: muted, metering: true))
    #expect(!AppTapIOGate.wantsIO(outputting: false, choice: muted, metering: true))
    let zero = AppVolumeSettings.Choice(volume: 0)
    #expect(!AppTapIOGate.wantsIO(outputting: true, choice: zero, metering: false))
}

@Test func audibleTapRunsOnlyWhileAppOutputs() {
    let half = AppVolumeSettings.Choice(volume: 0.5)
    #expect(AppTapIOGate.wantsIO(outputting: true, choice: half, metering: false))
    #expect(!AppTapIOGate.wantsIO(outputting: false, choice: half, metering: false))
    let eq = AppVolumeSettings.Choice(equalizer: Equalizer(low: 3, mid: 0, high: 0), equalizerEnabled: true)
    #expect(AppTapIOGate.wantsIO(outputting: true, choice: eq, metering: false))
    #expect(!AppTapIOGate.wantsIO(outputting: true, choice: AppVolumeSettings.Choice(), metering: true))
}

@Test func gateStartsAtOnceAndStopsAfterGrace() {
    var gate = AppTapIOGate()
    #expect(gate.update(wanted: false, now: 0) == (.none, nil))
    #expect(gate.update(wanted: true, now: 1) == (.start, nil))
    #expect(gate.running)
    #expect(gate.update(wanted: true, now: 2) == (.none, nil))
    let pending = gate.update(wanted: false, now: 10)
    #expect(pending.action == .none)
    #expect(pending.recheckAfter == AppTapIOGate.stopGrace)
    #expect(gate.update(wanted: false, now: 11).recheckAfter == AppTapIOGate.stopGrace - 1)
    #expect(gate.update(wanted: false, now: 10 + AppTapIOGate.stopGrace) == (.stop, nil))
    #expect(!gate.running)
    #expect(gate.update(wanted: false, now: 20) == (.none, nil))
}

@Test func gateGapShorterThanGraceKeepsRunning() {
    var gate = AppTapIOGate()
    _ = gate.update(wanted: true, now: 0)
    _ = gate.update(wanted: false, now: 5)
    #expect(gate.update(wanted: true, now: 6) == (.none, nil))
    // The idle clock restarts after the gap.
    #expect(gate.update(wanted: false, now: 7).recheckAfter == AppTapIOGate.stopGrace)
}

@Test func gateResetRestartsOnNextDemand() {
    var gate = AppTapIOGate()
    _ = gate.update(wanted: true, now: 0)
    gate.reset()
    #expect(gate.update(wanted: true, now: 1) == (.start, nil))
}

@Test func audibleChoiceWaitsLongerBeforeStopping() {
    let half = AppVolumeSettings.Choice(volume: 0.5)
    let muted = AppVolumeSettings.Choice(muted: true)
    let zero = AppVolumeSettings.Choice(volume: 0)
    #expect(AppTapIOGate.stopGrace(for: half) == AppTapIOGate.audibleStopGrace)
    #expect(AppTapIOGate.stopGrace(for: muted) == AppTapIOGate.stopGrace)
    #expect(AppTapIOGate.stopGrace(for: zero) == AppTapIOGate.stopGrace)
    #expect(AppTapIOGate.audibleStopGrace >= 15)

    var gate = AppTapIOGate()
    let grace = AppTapIOGate.stopGrace(for: half)
    _ = gate.update(wanted: true, now: 0, grace: grace)
    // A notification sound 10 s after the last one still finds the IO running.
    #expect(gate.update(wanted: false, now: 1, grace: grace).recheckAfter == grace)
    #expect(gate.update(wanted: false, now: 1 + AppTapIOGate.stopGrace, grace: grace).action == .none)
    #expect(gate.update(wanted: true, now: 11, grace: grace) == (.none, nil))
    _ = gate.update(wanted: false, now: 12, grace: grace)
    #expect(gate.update(wanted: false, now: 12 + grace, grace: grace) == (.stop, nil))
}

@Test func recentlyPlayingAudibleAppStartsOnInstall() {
    let half = AppVolumeSettings.Choice(volume: 0.5)
    let boosted = AppVolumeSettings.Choice(equalizer: Equalizer(low: 3, mid: 0, high: 0), equalizerEnabled: true)
    #expect(AppTapIOGate.startsOnInstall(choice: half, lastOutput: 100, now: 130))
    #expect(AppTapIOGate.startsOnInstall(choice: boosted, lastOutput: 100, now: 100))
    #expect(!AppTapIOGate.startsOnInstall(choice: half, lastOutput: 100, now: 100 + AppTapIOGate.recentOutputWindow + 1))
    #expect(!AppTapIOGate.startsOnInstall(choice: half, lastOutput: nil, now: 100))
    // Silent choices never run IO for playback.
    #expect(!AppTapIOGate.startsOnInstall(choice: AppVolumeSettings.Choice(muted: true), lastOutput: 100, now: 101))
    #expect(!AppTapIOGate.startsOnInstall(choice: AppVolumeSettings.Choice(volume: 0), lastOutput: 100, now: 101))
    #expect(!AppTapIOGate.startsOnInstall(choice: AppVolumeSettings.Choice(), lastOutput: 100, now: 101))
}

@Test func audibleChoicesAreMutedOnlyWhileTapped() {
    #expect(AppTapIOGate.muteMode(for: AppVolumeSettings.Choice(volume: 1.46)) == .mutedWhenTapped)
    #expect(AppTapIOGate.muteMode(for: AppVolumeSettings.Choice(volume: 0.5)) == .mutedWhenTapped)
    let eq = AppVolumeSettings.Choice(equalizer: Equalizer(low: 3, mid: 0, high: 0), equalizerEnabled: true)
    #expect(AppTapIOGate.muteMode(for: eq) == .mutedWhenTapped)
    #expect(AppTapIOGate.muteMode(for: AppVolumeSettings.Choice(muted: true)) == .muted)
    #expect(AppTapIOGate.muteMode(for: AppVolumeSettings.Choice(volume: 1.5, muted: true)) == .muted)
    #expect(AppTapIOGate.muteMode(for: AppVolumeSettings.Choice(volume: 0)) == .muted)
}

@Test func retiredTapKeepsIOOnlyForAudibleSameOutput() {
    #expect(AppTapIOGate.retiredTapKeepsIO(mode: .mutedWhenTapped, sameOutput: true))
    #expect(!AppTapIOGate.retiredTapKeepsIO(mode: .mutedWhenTapped, sameOutput: false))
    #expect(!AppTapIOGate.retiredTapKeepsIO(mode: .muted, sameOutput: true))
    #expect(!AppTapIOGate.retiredTapKeepsIO(mode: .muted, sameOutput: false))
}

@Test func watchdogRetriesThenGivesUp() {
    var dog = AppTapWatchdog()
    #expect(dog.update(expecting: true, running: false, now: 0) == (.none, AppTapWatchdog.startTimeout))
    #expect(dog.update(expecting: true, running: false, now: 0.5).action == .none)
    #expect(dog.update(expecting: true, running: false, now: 1) == (.retry, AppTapWatchdog.startTimeout))
    #expect(dog.update(expecting: true, running: false, now: 1.5).action == .none)
    #expect(dog.update(expecting: true, running: false, now: 2) == (.retry, AppTapWatchdog.startTimeout))
    #expect(dog.update(expecting: true, running: false, now: 3) == (.giveUp, nil))
    #expect(dog.failures == 0)
}

@Test func watchdogClearsOnStartAndIgnoresIdleApps() {
    var dog = AppTapWatchdog()
    _ = dog.update(expecting: true, running: false, now: 0)
    #expect(dog.update(expecting: true, running: false, now: 1).action == .retry)
    #expect(dog.update(expecting: true, running: true, now: 1.2) == (.none, nil))
    #expect(dog.failures == 0)
    // The app stopped outputting: nothing to wait for.
    var idle = AppTapWatchdog()
    #expect(idle.update(expecting: false, running: false, now: 0) == (.none, nil))
    #expect(idle.update(expecting: false, running: false, now: 10) == (.none, nil))
    // A refused start counts at once.
    var refused = AppTapWatchdog()
    _ = refused.update(expecting: true, running: false, now: 0)
    #expect(refused.update(expecting: true, running: false, failed: true, now: 0.1).action == .retry)
}

@Test func supervisorStartsAudibleIOAndWatchesIt() {
    let boosted = AppVolumeSettings.Choice(volume: 1.46)
    var supervisor = AppTapSupervisor(mode: AppTapIOGate.muteMode(for: boosted))
    let start = supervisor.update(outputting: true, choice: boosted, metering: false, ioRunning: false, now: 0)
    #expect(start == (.start, AppTapWatchdog.startTimeout))
    #expect(supervisor.update(outputting: true, choice: boosted, metering: false, ioRunning: false, now: 1).action == .retry)
    #expect(supervisor.update(outputting: true, choice: boosted, metering: false, ioRunning: false, now: 2).action == .retry)
    #expect(supervisor.update(outputting: true, choice: boosted, metering: false, ioRunning: false, now: 3) == (.giveUp, nil))
    #expect(!supervisor.gate.running)
}

@Test func supervisorRunningIOStaysQuietAndStopsAfterGrace() {
    let half = AppVolumeSettings.Choice(volume: 0.5)
    var supervisor = AppTapSupervisor(mode: .mutedWhenTapped)
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: false, now: 0).action == .start)
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: true, now: 0.3) == (.none, nil))
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: true, now: 5) == (.none, nil))
    #expect(supervisor.update(outputting: false, choice: half, metering: false, ioRunning: true, now: 6).recheckAfter == AppTapIOGate.audibleStopGrace)
    #expect(supervisor.update(outputting: false, choice: half, metering: false, ioRunning: true, now: 6 + AppTapIOGate.audibleStopGrace).action == .stop)
}

@Test func supervisorSilentChoiceNeedsNoIOAndNoWatchdog() {
    let muted = AppVolumeSettings.Choice(muted: true)
    var supervisor = AppTapSupervisor(mode: AppTapIOGate.muteMode(for: muted))
    #expect(supervisor.mode == .muted)
    #expect(supervisor.update(outputting: true, choice: muted, metering: false, ioRunning: false, now: 0) == (.none, nil))
    // A meter runs IO, but a meter that never starts never removes the silent tap.
    #expect(supervisor.update(outputting: true, choice: muted, metering: true, ioRunning: false, now: 1).action == .start)
    for second in 2...10 {
        #expect(supervisor.update(outputting: true, choice: muted, metering: true, ioRunning: false, now: TimeInterval(second)).action == .none)
    }
}

@Test func supervisorInstallStartsRecentlyPlayingAudibleApp() {
    let half = AppVolumeSettings.Choice(volume: 0.5)
    var supervisor = AppTapSupervisor(mode: .mutedWhenTapped)
    #expect(supervisor.install(choice: half, lastOutput: 99, now: 100) == .start)
    #expect(supervisor.gate.running)
    // Already running: the next update starts nothing; the watchdog waits from the first output it sees.
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: false, now: 100.2) == (.none, AppTapWatchdog.startTimeout))
    var silent = AppTapSupervisor(mode: .muted)
    #expect(silent.install(choice: AppVolumeSettings.Choice(volume: 0), lastOutput: 99, now: 100) == .none)
}

@Test func supervisorRefusedStartRestartsAndCountsTowardGiveUp() {
    let half = AppVolumeSettings.Choice(volume: 0.5)
    var supervisor = AppTapSupervisor(mode: .mutedWhenTapped)
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: false, now: 0).action == .start)
    // The refused IO was stopped: the gate starts it again, and the watchdog counts each refusal.
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: false, startFailed: true, now: 0.1).action == .start)
    #expect(supervisor.watchdog.failures == 1)
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: false, startFailed: true, now: 0.2).action == .start)
    #expect(supervisor.update(outputting: true, choice: half, metering: false, ioRunning: false, startFailed: true, now: 0.3) == (.giveUp, nil))
    // A refusal after the app went quiet starts nothing.
    var quiet = AppTapSupervisor(mode: .mutedWhenTapped)
    _ = quiet.update(outputting: true, choice: half, metering: false, ioRunning: false, now: 0)
    #expect(quiet.update(outputting: false, choice: half, metering: false, ioRunning: false, startFailed: true, now: 0.1).action == .none)
    #expect(!quiet.gate.running)
}

@Test func silentTapRefusedMeterResetsGate() {
    let muted = AppVolumeSettings.Choice(muted: true)
    var supervisor = AppTapSupervisor(mode: .muted)
    #expect(supervisor.update(outputting: true, choice: muted, metering: true, ioRunning: false, now: 0).action == .start)
    supervisor.ioStopped()
    #expect(!supervisor.gate.running)
    #expect(supervisor.update(outputting: true, choice: muted, metering: true, ioRunning: false, now: 1.5).action == .start)
}

@Test func handoverWaitsForDeliveryWithinTimeout() {
    #expect(!AppTapIOGate.handoverDone(newDelivering: false, elapsed: 0.2))
    #expect(AppTapIOGate.handoverDone(newDelivering: true, elapsed: 0))
    #expect(AppTapIOGate.handoverDone(newDelivering: false, elapsed: AppTapIOGate.handoverTimeout))
}

@Test func deniedCaptureDropsOnlySilentAudibleTaps() {
    #expect(AppTapIOGate.silentWhilePlaying(ioRunningFor: 5, outputtingFor: 5, outputting: true))
    #expect(!AppTapIOGate.silentWhilePlaying(ioRunningFor: nil, outputtingFor: 9, outputting: true))
    #expect(!AppTapIOGate.silentWhilePlaying(ioRunningFor: 9, outputtingFor: 4, outputting: true))
    #expect(AppTapIOGate.dropsOnDeniedCapture(mode: .mutedWhenTapped, ioRunning: true, outputting: true, signalSeen: false))
    #expect(!AppTapIOGate.dropsOnDeniedCapture(mode: .mutedWhenTapped, ioRunning: true, outputting: true, signalSeen: true))
    #expect(!AppTapIOGate.dropsOnDeniedCapture(mode: .muted, ioRunning: true, outputting: true, signalSeen: false))
}

@Test func unwatchedAudibleTapPollsOutput() {
    let half = AppVolumeSettings.Choice(volume: 0.5)
    #expect(AppTapIOGate.outputRecheck(choice: half, watched: false) == AppTapIOGate.unwatchedRecheck)
    #expect(AppTapIOGate.outputRecheck(choice: half, watched: true) == nil)
    #expect(AppTapIOGate.outputRecheck(choice: AppVolumeSettings.Choice(muted: true), watched: false) == nil)
}

@Test func giveUpRetriesAfterDelayAtMostOncePerMinute() {
    var policy = AppTapGiveUpRetry()
    #expect(policy.retryAfter(now: 0) == nil)
    policy.gaveUp(now: 0)
    #expect(policy.retryAfter(now: 10) == AppTapGiveUpRetry.retryDelay - 10)
    do { let taken = policy.takeRetry(outputting: true, now: 10); #expect(!taken) }
    do { let taken = policy.takeRetry(outputting: false, now: 30); #expect(!taken) }
    do { let taken = policy.takeRetry(outputting: true, now: 30); #expect(taken) }
    policy.gaveUp(now: 33)
    #expect(policy.retryAfter(now: 63) == 27)
    do { let taken = policy.takeRetry(outputting: true, now: 90); #expect(taken) }
    policy.gaveUp(now: 100)
    #expect(policy.retryAfter(now: 100 + AppTapGiveUpRetry.watchWindow + 1) == nil)
}
