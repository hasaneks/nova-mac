import Foundation

/// How a per-app tap silences its app (mirrors `CATapMuteBehavior`).
public enum AppTapMuteMode: String, Equatable, Sendable {
    /// Silent while the tap exists, read or not.
    case muted
    /// Silent only while the tap's IO actually runs; otherwise the app plays normally.
    case mutedWhenTapped
    /// Never silenced (meter-only taps).
    case unmuted
}

/// When a per-app volume tap's aggregate IO runs. An audible choice taps `mutedWhenTapped`, so the app
/// is replaced by Nova's playback only while the IO runs and plays on its own otherwise; a silent choice
/// taps `muted` and needs IO only for a visible meter. IO runs only while the app is actually outputting.
/// Starting is immediate; stopping waits a grace so track gaps do not restart the device. An audible
/// choice waits longer, so short sounds (notifications, UI clicks) do not jump between levels.
public struct AppTapIOGate: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case none, start, stop }

    /// Grace for a silent choice, whose IO only feeds a visible meter.
    public static let stopGrace: TimeInterval = 3
    /// Grace for a choice that plays the app back.
    public static let audibleStopGrace: TimeInterval = 20
    /// A tap installed for an app that output this recently starts its IO at once.
    public static let recentOutputWindow: TimeInterval = 60

    public private(set) var running = false
    private var idleSince: TimeInterval?

    public init() {}

    /// A silent choice (muted, or volume at 0) needs no playback; it reads the tap only for a visible meter.
    public static func wantsIO(outputting: Bool, choice: AppVolumeSettings.Choice, metering: Bool) -> Bool {
        guard outputting, choice.needsTap else { return false }
        return isAudible(choice) || metering
    }

    public static func isAudible(_ choice: AppVolumeSettings.Choice) -> Bool { choice.needsTap && choice.gain >= 0.005 }

    /// Audible choices are never silenced by a tap whose IO is not running; silent ones need no IO at all.
    public static func muteMode(for choice: AppVolumeSettings.Choice) -> AppTapMuteMode {
        isAudible(choice) ? .mutedWhenTapped : .muted
    }

    /// A replaced tap kept while its successor is built: a `mutedWhenTapped` tap keeps playing the app
    /// back on the same output (else the app would jump to its own level); a silent tap needs no IO; a
    /// tap for an output that is no longer the default stops, so nothing plays on the old device.
    public static func retiredTapKeepsIO(mode: AppTapMuteMode, sameOutput: Bool) -> Bool {
        mode == .mutedWhenTapped && sameOutput
    }

    /// A replaced tap that plays its app back stays until its successor delivers a buffer, at most this
    /// long, so the hand-over neither drops the app to its own level nor plays it twice for long.
    public static let handoverTimeout: TimeInterval = 0.5

    public static func handoverDone(newDelivering: Bool, elapsed: TimeInterval) -> Bool {
        newDelivering || elapsed >= handoverTimeout
    }

    /// An audible tap whose process objects could not all be observed re-reads their output this often.
    public static let unwatchedRecheck: TimeInterval = 5

    public static func outputRecheck(choice: AppVolumeSettings.Choice, watched: Bool) -> TimeInterval? {
        !watched && isAudible(choice) ? unwatchedRecheck : nil
    }

    /// How long both the IO and the app's output run before a tap that has carried no sound counts as
    /// silent (a sound that has just begun is never taken for denied capture).
    public static let silenceWindow: TimeInterval = 5

    public static func silentWhilePlaying(ioRunningFor: TimeInterval?, outputtingFor: TimeInterval?,
                                          outputting: Bool) -> Bool {
        guard let ioRunningFor, let outputtingFor, outputting else { return false }
        return ioRunningFor >= silenceWindow && outputtingFor >= silenceWindow
    }

    /// Once capture is taken as denied, an audible tap that reads only zeros while its app outputs would
    /// keep the app silent: it is removed so the app plays on its own.
    public static func dropsOnDeniedCapture(mode: AppTapMuteMode, ioRunning: Bool, outputting: Bool, signalSeen: Bool) -> Bool {
        mode == .mutedWhenTapped && ioRunning && outputting && !signalSeen
    }

    public static func stopGrace(for choice: AppVolumeSettings.Choice) -> TimeInterval {
        isAudible(choice) ? audibleStopGrace : stopGrace
    }

    /// A newly installed tap for an audible choice runs IO before the next output notification when its
    /// app played within `recentOutputWindow` (a rebuilt tap, or an app between short sounds). Silent
    /// choices never start this way.
    public static func startsOnInstall(choice: AppVolumeSettings.Choice, lastOutput: TimeInterval?, now: TimeInterval) -> Bool {
        guard isAudible(choice), let lastOutput else { return false }
        return now - lastOutput <= recentOutputWindow
    }

    /// `recheckAfter`: seconds until a pending stop is due, so the caller can call again.
    public mutating func update(wanted: Bool, now: TimeInterval,
                                grace: TimeInterval = AppTapIOGate.stopGrace) -> (action: Action, recheckAfter: TimeInterval?) {
        if wanted {
            idleSince = nil
            guard !running else { return (.none, nil) }
            running = true
            return (.start, nil)
        }
        guard running else { idleSince = nil; return (.none, nil) }
        let since = idleSince ?? now
        idleSince = since
        let elapsed = now - since
        guard elapsed >= grace else { return (.none, grace - elapsed) }
        running = false
        idleSince = nil
        return (.stop, nil)
    }

    /// The IO could not start (or was torn down): the next wanted update starts it again.
    public mutating func reset() {
        running = false
        idleSince = nil
    }
}

/// Guards an audible tap whose app outputs: its IO must deliver buffers within `startTimeout` of being
/// asked to run. Otherwise it is restarted; after `maxAttempts` attempts the tap is given up (removed, so
/// the app plays on its own) and the row reports the failure.
public struct AppTapWatchdog: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case none, retry, giveUp }

    public static let startTimeout: TimeInterval = 1
    /// The first start plus two retries.
    public static let maxAttempts = 3

    public private(set) var failures = 0
    private var waitingSince: TimeInterval?

    public init() {}

    /// `expecting`: the IO was asked to run for an audible choice while the app outputs.
    /// `running`: the IO has delivered a buffer since its latest start. `failed`: the latest start was refused.
    public mutating func update(expecting: Bool, running: Bool, failed: Bool = false,
                                now: TimeInterval) -> (action: Action, recheckAfter: TimeInterval?) {
        guard expecting else { waitingSince = nil; return (.none, nil) }
        if running { failures = 0; waitingSince = nil; return (.none, nil) }
        let since = waitingSince ?? now
        waitingSince = since
        let elapsed = now - since
        guard failed || elapsed >= Self.startTimeout else { return (.none, Self.startTimeout - elapsed) }
        failures += 1
        guard failures < Self.maxAttempts else {
            failures = 0
            waitingSince = nil
            return (.giveUp, nil)
        }
        waitingSince = now
        return (.retry, Self.startTimeout)
    }
}

/// One volume tap's IO decisions: the gate (when IO runs) plus the watchdog (IO that does not start).
/// The controller and the `--audio-tap-probe` mock both act on its actions.
public struct AppTapSupervisor: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case none, start, stop, retry, giveUp }

    public let mode: AppTapMuteMode
    public private(set) var gate = AppTapIOGate()
    public private(set) var watchdog = AppTapWatchdog()

    public init(mode: AppTapMuteMode) { self.mode = mode }

    /// A new tap whose app played recently runs IO at once (see `AppTapIOGate.startsOnInstall`).
    public mutating func install(choice: AppVolumeSettings.Choice, lastOutput: TimeInterval?, now: TimeInterval) -> Action {
        guard AppTapIOGate.startsOnInstall(choice: choice, lastOutput: lastOutput, now: now),
              gate.update(wanted: true, now: now).action == .start else { return .none }
        return .start
    }

    /// The IO was stopped outside the gate (a refused start): the next wanted update starts it again.
    public mutating func ioStopped() { gate.reset() }

    /// `ioRunning`: the IO delivered a buffer since its latest start. `startFailed`: the latest start was
    /// refused and its IO stopped; the gate starts it again (counted by the watchdog) if still wanted.
    public mutating func update(outputting: Bool, choice: AppVolumeSettings.Choice, metering: Bool,
                                ioRunning: Bool, startFailed: Bool = false,
                                now: TimeInterval) -> (action: Action, recheckAfter: TimeInterval?) {
        if startFailed { gate.reset() }
        let wanted = AppTapIOGate.wantsIO(outputting: outputting, choice: choice, metering: metering)
        let (gateAction, gateAfter) = gate.update(wanted: wanted, now: now, grace: AppTapIOGate.stopGrace(for: choice))
        let expecting = mode == .mutedWhenTapped && gate.running && outputting
        let fresh = gateAction == .start && !startFailed
        let (dogAction, dogAfter) = watchdog.update(expecting: expecting, running: ioRunning && !fresh && !startFailed,
                                                    failed: startFailed, now: now)
        if dogAction == .giveUp {
            gate.reset()
            return (.giveUp, nil)
        }
        let after = [gateAfter, dogAfter].compactMap { $0 }.min()
        switch gateAction {
        case .start: return (.start, after)
        case .stop: return (.stop, after)
        case .none: break
        }
        return (dogAction == .retry ? .retry : .none, after)
    }
}

/// A tap given up by the watchdog is not rebuilt for the same processes on its own; while the app keeps
/// outputting, one new attempt is allowed `retryDelay` after the give-up, at most `maxRetriesPerMinute`.
public struct AppTapGiveUpRetry: Equatable, Sendable {
    public static let retryDelay: TimeInterval = 30
    public static let maxRetriesPerMinute = 1
    /// An app that stays quiet this long after a give-up is no longer watched for a retry (a new process
    /// set, output or choice still rebuilds it).
    public static let watchWindow: TimeInterval = 300
    /// How often a due retry re-checks whether the app still outputs.
    public static let pollInterval: TimeInterval = 5

    public private(set) var givenUpAt: TimeInterval?
    private var retries: [TimeInterval] = []

    public init() {}

    public mutating func gaveUp(now: TimeInterval) { givenUpAt = now }

    /// Seconds until a retry may run (0: now); nil when nothing was given up or the watch window is over.
    public func retryAfter(now: TimeInterval) -> TimeInterval? {
        guard let givenUpAt, now - givenUpAt <= Self.watchWindow else { return nil }
        var due = givenUpAt + Self.retryDelay
        let recent = retries.filter { now - $0 < 60 }
        if recent.count >= Self.maxRetriesPerMinute, let oldest = recent.min() { due = max(due, oldest + 60) }
        return max(0, due - now)
    }

    /// `outputting`: the app still plays. True records the retry and clears the give-up.
    public mutating func takeRetry(outputting: Bool, now: TimeInterval) -> Bool {
        guard outputting, retryAfter(now: now) == 0 else { return false }
        retries = retries.filter { now - $0 < 60 } + [now]
        givenUpAt = nil
        return true
    }
}
