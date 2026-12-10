#if DEBUG
import AppKit

/// Debug-only check: `Nova --audio-tap-probe` runs the volume tap decisions the controller uses (mute mode,
/// retire rule, `AppTapSupervisor` gate and watchdog) against a mock IO on a virtual clock. No process tap or
/// aggregate device is created. Asserts that an audible choice is never left silenced by a tap whose IO is
/// not running, that the watchdog retries and gives up, and that silent choices tap `muted` without IO.
@MainActor enum AudioTapProbe {
    static var requested: Bool { CommandLine.arguments.contains("--audio-tap-probe") }

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        var failures = 0
        failures += audibleWorks()
        failures += ioNeverStarts()
        failures += ioRefused()
        failures += lateStartRecovers()
        failures += choiceCrossesSilence()
        failures += outputDeviceChanges()
        failures += silentChoices()
        failures += retiredFollowsChoice()
        failures += retiredStopsOnNewOutput()
        failures += handoverWaitsForDelivery()
        failures += deniedCaptureReleasesApp()
        failures += refusedStartStopsIO()
        failures += giveUpRetriesLater()
        failures += unwatchedPolls()
        print(failures == 0 ? "AUDIOTAP OK" : "AUDIOTAP FAILED \(failures)")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: Scenarios

    private static func audibleWorks() -> Int {
        var app = MockApp(choice: .init(volume: 1.46))
        app.build(now: 0)
        var failures = app.expect(app.tap?.mode == .mutedWhenTapped, "boosted choice taps mutedWhenTapped")
        app.outputting = true
        for step in 0...20 { app.tick(now: Double(step) * 0.25); failures += app.checkNeverSilent("boosted playing") }
        failures += app.expect(app.tap?.delivering == true && app.retries == 0, "boosted IO runs without retries")
        app.outputting = false
        app.tick(now: 6)
        failures += app.expect(app.tap?.requested == true, "IO waits out the grace")
        app.tick(now: 6 + AppTapIOGate.audibleStopGrace)
        failures += app.expect(app.tap?.requested == false, "IO stops after the grace")
        failures += app.checkSettled("boosted idle")
        return report("audible", failures, app)
    }

    private static func ioNeverStarts() -> Int {
        var app = MockApp(choice: .init(volume: 1.46), behavior: .never)
        app.build(now: 0)
        app.outputting = true
        var failures = 0
        var t = 0.0
        while t <= 5 {
            app.tick(now: t)
            failures += app.checkNeverSilent("IO never starts t=\(t)")
            t += 0.25
        }
        failures += app.expect(app.retries == AppTapWatchdog.maxAttempts - 1, "two retries before giving up (got \(app.retries))")
        failures += app.expect(app.tap == nil && app.gaveUpAt.map { $0 <= 3.25 } == true, "tap removed within ~3 s")
        failures += app.expect(app.issue == "volume.failed", "row shows volume.failed")
        failures += app.expect(!app.appMuted, "app plays on its own")
        return report("never-starts", failures, app)
    }

    private static func ioRefused() -> Int {
        var app = MockApp(choice: .init(volume: 0.5), behavior: .refused)
        app.build(now: 0)
        app.outputting = true
        var failures = 0
        var t = 0.0
        while t <= 2, app.tap != nil {
            app.tick(now: t)
            failures += app.checkNeverSilent("IO refused t=\(t)")
            t += 0.05
        }
        failures += app.expect(app.tap == nil && app.issue == "volume.failed", "refused starts give up")
        failures += app.expect(app.gaveUpAt.map { $0 < 1 } == true, "refusals count at once")
        return report("refused", failures, app)
    }

    private static func lateStartRecovers() -> Int {
        var app = MockApp(choice: .init(volume: 1.46), behavior: .never)
        app.build(now: 0)
        app.outputting = true
        app.tick(now: 0)
        app.tick(now: 1) // first retry
        app.behavior = .works
        app.tick(now: 2) // second retry starts for real
        app.tick(now: 2.5)
        var failures = app.expect(app.tap?.delivering == true && app.issue == nil, "a retry that starts keeps the tap")
        failures += app.expect(app.supervisor?.watchdog.failures == 0, "watchdog resets after a start")
        failures += app.checkNeverSilent("recovered")
        return report("late-start", failures, app)
    }

    private static func choiceCrossesSilence() -> Int {
        var app = MockApp(choice: .init(volume: 0.6))
        app.build(now: 0)
        app.outputting = true
        app.tick(now: 0); app.tick(now: 0.5)
        // Audible -> muted: the old tap keeps playing at gain 0 until the silent tap lands.
        app.setChoice(.init(volume: 0.6, muted: true), now: 1)
        var failures = app.expect(app.retiring?.requested == true && app.retiring?.gain == 0, "old audible tap plays silence while rebuilding")
        app.build(now: 1.1)
        app.tick(now: 1.2)
        failures += app.expect(app.tap?.mode == .muted && app.tap?.requested == false && app.retiring == nil, "muted choice taps muted without IO")
        failures += app.expect(app.appMuted, "muted app is silent")
        // Muted -> audible: rebuilt as mutedWhenTapped and played back.
        app.setChoice(.init(volume: 0.8), now: 2)
        app.build(now: 2.1)
        app.tick(now: 2.2); app.tick(now: 2.5)
        failures += app.expect(app.tap?.mode == .mutedWhenTapped && app.tap?.delivering == true, "audible again plays back")
        failures += app.checkSettled("after crossing")
        failures += app.checkNeverSilent("after crossing")
        // Volume 0 counts as silent.
        app.setChoice(.init(volume: 0), now: 3)
        app.build(now: 3.1)
        app.tick(now: 3.2)
        failures += app.expect(app.tap?.mode == .muted && app.tap?.requested == false, "0 % taps muted without IO")
        return report("crossing", failures, app)
    }

    private static func outputDeviceChanges() -> Int {
        var app = MockApp(choice: .init(volume: 1.46))
        app.build(now: 0)
        app.outputting = true
        app.tick(now: 0); app.tick(now: 0.5)
        app.changeOutput(now: 1)
        var failures = app.expect(app.retiring?.requested == false, "old output's IO stops")
        failures += app.checkNeverSilent("while rebuilding for a new output")
        app.build(now: 1.2)
        app.tick(now: 1.3); app.tick(now: 1.6)
        failures += app.expect(app.tap?.delivering == true && app.tap?.device == 2, "rebuilt on the new output")
        failures += app.checkSettled("new output")
        return report("device", failures, app)
    }

    private static func silentChoices() -> Int {
        var failures = 0
        for choice in [AppVolumeSettings.Choice(muted: true), AppVolumeSettings.Choice(volume: 0)] {
            var app = MockApp(choice: choice, behavior: .never)
            app.build(now: 0)
            app.outputting = true
            for step in 0...20 { app.tick(now: Double(step) * 0.5) }
            failures += app.expect(app.tap?.mode == .muted && app.tap?.requested == false, "silent choice: muted, IO off")
            failures += app.expect(app.appMuted && app.retries == 0 && app.issue == nil, "silent choice stays silent, no watchdog")
            // A meter that never starts never removes the silent tap.
            app.metering = true
            for step in 21...40 { app.tick(now: Double(step) * 0.5) }
            failures += app.expect(app.tap != nil && app.appMuted, "silent tap survives a dead meter")
        }
        return report("silent", failures, nil)
    }

    private static func retiredFollowsChoice() -> Int {
        var app = MockApp(choice: .init(volume: 0.6))
        app.build(now: 0)
        app.outputting = true
        app.tick(now: 0); app.tick(now: 0.5)
        app.changeProcesses(now: 1)
        var failures = app.expect(app.retiring?.requested == true, "retired audible tap keeps playing on the same output")
        app.setChoice(.init(volume: 0.3), now: 1.1)
        failures += app.expect(app.retiring?.gain == 0.3, "retired tap follows the slider")
        failures += app.checkNeverSilent("rebuilding with a moved slider")
        return report("retired-gain", failures, app)
    }

    private static func retiredStopsOnNewOutput() -> Int {
        var app = MockApp(choice: .init(volume: 0.6))
        app.build(now: 0)
        app.outputting = true
        app.tick(now: 0); app.tick(now: 0.5)
        app.changeProcesses(now: 1)
        app.changeOutput(now: 1.1)
        var failures = app.expect(app.retiring?.requested == false, "retired tap stops on the old output")
        failures += app.checkNeverSilent("retired tap after output change")
        app.build(now: 1.3)
        app.tick(now: 1.4)
        failures += app.expect(app.tap?.device == 2 && app.tap?.delivering == true, "rebuilt on the new output")
        return report("retired-output", failures, app)
    }

    private static func handoverWaitsForDelivery() -> Int {
        var app = MockApp(choice: .init(volume: 0.6))
        app.build(now: 0)
        app.outputting = true
        app.tick(now: 0); app.tick(now: 0.5)
        app.changeProcesses(now: 1)
        // The new IO delivers only after a delay: the old tap plays meanwhile.
        app.behavior = .late
        app.build(now: 1.2)
        var failures = app.expect(app.handingOver?.requested == true, "old tap plays until the new IO delivers")
        app.tick(now: 1.3)
        failures += app.checkNeverSilent("hand-over pending")
        app.tap?.deliverNow()
        app.tick(now: 1.35)
        failures += app.expect(app.handingOver == nil, "old tap released once the new IO delivers")
        // A new IO that never delivers releases the old tap after the timeout.
        app.changeProcesses(now: 1.4)
        app.build(now: 1.5)
        app.tick(now: 1.5 + AppTapIOGate.handoverTimeout / 2)
        failures += app.expect(app.handingOver != nil, "hand-over waits within its timeout")
        app.tick(now: 1.5 + AppTapIOGate.handoverTimeout)
        failures += app.expect(app.handingOver == nil, "hand-over bounded by its timeout")
        return report("handover", failures, app)
    }

    private static func deniedCaptureReleasesApp() -> Int {
        var app = MockApp(choice: .init(volume: 0.6), behavior: .zeros)
        app.build(now: 0)
        app.outputting = true
        var t = 0.0
        while t <= 7 { app.tick(now: t); t += 0.5 }
        var failures = app.expect(app.permissionDenied, "zeros while playing conclude denied capture")
        failures += app.expect(app.tap == nil && app.issue == "volume.permission", "audible zero tap removed")
        failures += app.expect(!app.appMuted, "app plays on its own after denied capture")
        failures += app.expect(!AppTapIOGate.silentWhilePlaying(ioRunningFor: 4, outputtingFor: 9, outputting: true)
                               && !AppTapIOGate.silentWhilePlaying(ioRunningFor: 6, outputtingFor: 6, outputting: false),
                               "a sound that has just begun, or a quiet app, is not taken for silence")
        failures += app.expect(!AppTapIOGate.dropsOnDeniedCapture(mode: .muted, ioRunning: true, outputting: true, signalSeen: false),
                               "silent taps stay on denied capture")
        return report("denied", failures, app)
    }

    private static func refusedStartStopsIO() -> Int {
        // A silent tap's meter whose start is refused stops its IO and starts again on the next update.
        var app = MockApp(choice: .init(muted: true), behavior: .refused)
        app.build(now: 0)
        app.outputting = true
        app.metering = true
        app.tick(now: 0)
        var failures = app.expect(app.tap?.requested == false && app.supervisor?.gate.running == false,
                                  "refused meter start leaves no IO and a reset gate")
        app.behavior = .works
        app.tick(now: 1.5)
        failures += app.expect(app.tap?.delivering == true, "meter retries on the next update")
        failures += app.expect(app.tap != nil && app.appMuted && !app.permissionDenied, "silent tap stays, no permission hint")
        return report("refused-io", failures, app)
    }

    private static func giveUpRetriesLater() -> Int {
        var app = MockApp(choice: .init(volume: 1.46), behavior: .never)
        app.build(now: 0)
        app.outputting = true
        var t = 0.0
        while app.tap != nil, t < 10 { app.tick(now: t); t += 0.25 }
        let gaveUp = app.gaveUpAt ?? 0
        var failures = app.expect(app.tap == nil, "gave up")
        app.behavior = .works
        app.pollRetry(now: gaveUp + 10)
        failures += app.expect(app.tap == nil, "no retry before 30 s")
        app.pollRetry(now: gaveUp + AppTapGiveUpRetry.retryDelay)
        failures += app.expect(app.tap != nil, "retried after 30 s while outputting")
        // Bounded: a second give-up within the minute waits for the window.
        var policy = AppTapGiveUpRetry()
        policy.gaveUp(now: 0)
        failures += app.expect(policy.takeRetry(outputting: true, now: 30), "first retry at 30 s")
        policy.gaveUp(now: 33)
        failures += app.expect(!policy.takeRetry(outputting: true, now: 63) && policy.takeRetry(outputting: true, now: 90),
                               "at most one retry per minute")
        policy.gaveUp(now: 100)
        failures += app.expect(!policy.takeRetry(outputting: false, now: 200), "no retry while the app is quiet")
        failures += app.expect(policy.retryAfter(now: 100 + AppTapGiveUpRetry.watchWindow + 1) == nil, "watch window ends")
        return report("giveup-retry", failures, app)
    }

    private static func unwatchedPolls() -> Int {
        var failures = 0
        let audible = AppVolumeSettings.Choice(volume: 0.5)
        failures += expectStatic(AppTapIOGate.outputRecheck(choice: audible, watched: false) == AppTapIOGate.unwatchedRecheck,
                                 "unwatched audible tap re-reads output")
        failures += expectStatic(AppTapIOGate.outputRecheck(choice: audible, watched: true) == nil, "watched tap needs no poll")
        failures += expectStatic(AppTapIOGate.outputRecheck(choice: .init(muted: true), watched: false) == nil, "silent tap needs no poll")
        return report("unwatched", failures, nil)
    }

    private static func expectStatic(_ condition: Bool, _ label: String) -> Int {
        if !condition { print("  FAIL", label) }
        return condition ? 0 : 1
    }

    private static func report(_ name: String, _ failures: Int, _ app: MockApp?) -> Int {
        let events = app.map { " events=" + $0.events.joined(separator: ",") } ?? ""
        print(failures == 0 ? "PASS" : "FAIL", name + events)
        return failures
    }
}

/// A tap whose IO either delivers at once, never delivers, or is refused.
private final class MockTapIO {
    /// `late`: delivers only when `deliverNow` is called. `zeros`: delivers, but never a non-zero sample.
    enum Behavior { case works, never, refused, late, zeros }
    let mode: AppTapMuteMode
    let device: Int
    var gain: Double
    private(set) var requested = false
    private(set) var delivering = false

    init(mode: AppTapMuteMode, device: Int, gain: Double) {
        self.mode = mode; self.device = device; self.gain = gain
    }

    /// False when the start is refused.
    private(set) var signalSeen = false
    var startedAt: Double?

    func start(_ behavior: Behavior, now: Double) -> Bool {
        requested = true
        startedAt = now
        delivering = behavior == .works || behavior == .zeros
        if behavior == .works { signalSeen = true }
        return behavior != .refused
    }

    func deliverNow() { if requested { delivering = true; signalSeen = true } }

    func stop() { requested = false; delivering = false; startedAt = nil }
}

/// One app and the controller's decisions for it, acting on mock taps.
private struct MockApp {
    var choice: AppVolumeSettings.Choice
    var behavior: MockTapIO.Behavior = .works
    var outputting = false
    var metering = false
    var device = 1
    var tap: MockTapIO?
    var retiring: MockTapIO?
    var handingOver: MockTapIO?
    var handoverSince: Double?
    var permissionDenied = false
    var outputSince: Double?
    var giveUps = AppTapGiveUpRetry()
    var supervisor: AppTapSupervisor?
    var startFailed = false
    var issue: String?
    var retries = 0
    var gaveUpAt: Double?
    var lastOutput: Double?
    var events: [String] = []

    init(choice: AppVolumeSettings.Choice, behavior: MockTapIO.Behavior = .works) {
        self.choice = choice; self.behavior = behavior
    }

    var liveTaps: [MockTapIO] { [tap, retiring, handingOver].compactMap { $0 } }
    var appMuted: Bool { liveTaps.contains { $0.mode == .muted || ($0.mode == .mutedWhenTapped && $0.delivering) } }
    var novaPlays: Bool { liveTaps.contains { $0.mode == .mutedWhenTapped && $0.delivering } }

    /// Mirrors `tapBuilt`: install, release the retired tap, start at once if the app just played.
    mutating func build(now: Double) {
        let mode = AppTapIOGate.muteMode(for: choice)
        let new = MockTapIO(mode: mode, device: device, gain: choice.gain)
        tap = new
        events.append("created:\(mode.rawValue)")
        var supervisor = AppTapSupervisor(mode: mode)
        let started = supervisor.install(choice: choice, lastOutput: lastOutput, now: now) == .start
        self.supervisor = supervisor
        if started { start(new, now: now) }
        if let old = retiring {
            retiring = nil
            if started, old.requested {
                handingOver?.stop()
                handingOver = old
                handoverSince = now
                settleHandover(now: now)
            } else {
                old.stop()
            }
        }
        issue = nil
    }

    /// Mirrors `choiceChanged` + `reconcile`: gain moves at once; another mute mode retires the tap.
    mutating func setChoice(_ new: AppVolumeSettings.Choice, now: Double) {
        choice = new
        for old in [retiring, handingOver].compactMap({ $0 }) { old.gain = new.gain }
        guard let tap else { return }
        tap.gain = new.gain
        guard tap.mode != AppTapIOGate.muteMode(for: new) else { return }
        retire(tap, sameOutput: true)
    }

    /// Mirrors `outputDeviceChanged`.
    mutating func changeOutput(now: Double) {
        device += 1
        if let tap { retire(tap, sameOutput: false) }
        // Mirrors the `reconcile` pass over retired and handing-over taps.
        for old in [retiring, handingOver].compactMap({ $0 })
        where !AppTapIOGate.retiredTapKeepsIO(mode: old.mode, sameOutput: old.device == device) {
            old.stop()
        }
    }

    /// Mirrors `reconcile` for a new process set on the same output.
    mutating func changeProcesses(now: Double) {
        guard let tap else { return }
        retire(tap, sameOutput: true)
    }

    /// Mirrors `handOver`: the old tap goes once the new IO delivers, or after the timeout.
    private mutating func settleHandover(now: Double) {
        guard let old = handingOver, let since = handoverSince else { return }
        let delivering = tap.map { $0.requested && $0.delivering } ?? false
        guard AppTapIOGate.handoverDone(newDelivering: delivering, elapsed: now - since) else { return }
        old.stop()
        handingOver = nil
        handoverSince = nil
    }

    /// Mirrors `retryGivenUpTaps` from `refresh`.
    mutating func pollRetry(now: Double) {
        guard tap == nil, issue == "volume.failed" else { return }
        if giveUps.takeRetry(outputting: outputting, now: now) {
            events.append("retryAfterGiveUp")
            build(now: now)
        }
    }

    private mutating func retire(_ old: MockTapIO, sameOutput: Bool) {
        if !AppTapIOGate.retiredTapKeepsIO(mode: old.mode, sameOutput: sameOutput) { old.stop() }
        retiring = old
        tap = nil
        supervisor = nil
    }

    /// Mirrors `startIO` + `tapIOStartFailed`: a refused start stops the IO; an audible tap reports it to
    /// the watchdog, a silent one resets its gate.
    private mutating func start(_ tap: MockTapIO, now: Double) {
        guard !tap.start(behavior, now: now) else { return }
        events.append("refused")
        tap.stop()
        if tap.mode == .mutedWhenTapped { startFailed = true } else { supervisor?.ioStopped() }
    }

    /// Mirrors `updateTapIO`.
    mutating func tick(now: Double) {
        settleHandover(now: now)
        guard let tap, var supervisor else { return }
        if outputting { lastOutput = now; if outputSince == nil { outputSince = now } } else { outputSince = nil }
        let failed = startFailed
        startFailed = false
        let (action, _) = supervisor.update(outputting: outputting, choice: choice, metering: metering,
                                            ioRunning: tap.requested && tap.delivering, startFailed: failed, now: now)
        self.supervisor = supervisor
        switch action {
        case .none: break
        case .start:
            events.append("start")
            if failed { retries += 1 }
            start(tap, now: now)
        case .stop: tap.stop(); events.append("stop")
        case .retry: retries += 1; events.append("retry"); tap.stop(); start(tap, now: now)
        case .giveUp:
            tap.stop()
            self.tap = nil
            self.supervisor = nil
            issue = "volume.failed"
            gaveUpAt = now
            giveUps.gaveUp(now: now)
            events.append("giveUp")
            return
        }
        checkCapture(now: now)
    }

    /// Mirrors `updatePermissionHint`: zeros while playing conclude denied capture and drop audible taps.
    private mutating func checkCapture(now: Double) {
        guard let tap, !tap.signalSeen else { return }
        let silent = AppTapIOGate.silentWhilePlaying(ioRunningFor: tap.startedAt.map { now - $0 },
                                                     outputtingFor: outputSince.map { now - $0 }, outputting: outputting)
        guard silent else { return }
        permissionDenied = true
        if AppTapIOGate.dropsOnDeniedCapture(mode: tap.mode, ioRunning: tap.requested, outputting: outputting,
                                             signalSeen: tap.signalSeen) {
            tap.stop()
            self.tap = nil
            supervisor = nil
            issue = "volume.permission"
            events.append("deniedDrop")
        }
    }

    /// An audible app that outputs is either heard on its own or played back by Nova, never silenced.
    func checkNeverSilent(_ label: String) -> Int {
        guard AppTapIOGate.isAudible(choice), outputting else { return 0 }
        return expect(!appMuted || novaPlays, "never silent: \(label)")
    }

    /// No audible choice settles on a `muted` tap, or on any tap that silences the app without IO.
    func checkSettled(_ label: String) -> Int {
        guard AppTapIOGate.isAudible(choice) else { return 0 }
        let bad = liveTaps.contains { $0.mode == .muted || ($0.mode == .mutedWhenTapped && $0.delivering && !$0.requested) }
        return expect(!bad, "settled: \(label)")
    }

    func expect(_ condition: Bool, _ label: String) -> Int {
        if !condition { print("  FAIL", label) }
        return condition ? 0 : 1
    }
}
#endif
