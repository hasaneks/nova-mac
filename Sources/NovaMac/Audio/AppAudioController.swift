import AppKit
import CoreAudio
import Observation
import Synchronization
import os

/// One app currently producing audio (helper processes are grouped under their owning app).
struct AppAudioEntry: Identifiable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let icon: NSImage?
    let pids: [pid_t]
    let isPlaying: Bool
}

/// Per-app volume, boost and EQ using the documented Core Audio process taps (macOS 14.2+).
/// Apps at 100 %, unmuted and without an active EQ are never tapped for sound; any other choice gets
/// one private tap + aggregate device. While a volume UI is visible, playing apps may get a meter-only tap.
@MainActor @Observable final class AppAudioController {
    static let shared = AppAudioController()

    private(set) var apps: [AppAudioEntry] = []
    /// Tap creation was refused, or taps stay silent while the app plays; the UI offers System Settings.
    private(set) var permissionDenied = false
    /// Apps whose tap could not be set up, with the reason shown on their row (never a silent no-op).
    private(set) var tapIssues: [String: String] = [:]
    private(set) var settings: AppVolumeSettings
    /// Meter bar (0…1) per app with a measuring tap, sampled at 15 Hz only while a volume UI is visible.
    /// Apps without one have no entry, so the UI shows no meter rather than a silent one.
    private(set) var levels: [String: Double] = [:]

    @ObservationIgnored private var taps: [String: AppAudioTap] = [:]
    /// Replaced volume taps kept while their successor is built: a silent (`muted`) tap keeps the app
    /// silent, an audible one keeps playing it back on the same output. Released once the new tap is
    /// installed, or as soon as no build is pending.
    @ObservationIgnored private var retiring: [String: AppAudioTap] = [:]
    /// Replaced audible taps still playing their app back until the successor's IO delivers
    /// (`AppTapIOGate.handoverTimeout` at most).
    @ObservationIgnored private var handingOver: [String: AppAudioTap] = [:]
    /// Watchdog give-ups, retried while their app keeps outputting (`AppTapGiveUpRetry`).
    @ObservationIgnored private var giveUps: [String: AppTapGiveUpRetry] = [:]
    @ObservationIgnored private var giveUpRecheck: Task<Void, Never>?
    /// System uptime when each app was last seen outputting (pruned after `AppTapIOGate.recentOutputWindow`).
    @ObservationIgnored private var lastOutput: [String: TimeInterval] = [:]
    /// System uptime since which each tapped app has been outputting without a break.
    @ObservationIgnored private var outputSince: [String: TimeInterval] = [:]
    /// Whether each volume tap's IO runs (only while its app outputs and the choice needs playback or a
    /// meter), and whether an audible tap's IO actually started.
    @ObservationIgnored private var supervisors: [String: AppTapSupervisor] = [:]
    /// Audible taps whose latest IO start was refused; the watchdog counts it on its next update.
    @ObservationIgnored private var ioStartFailed: Set<String> = []
    /// Taps whose IO has delivered a buffer since its latest start (logged once per start).
    @ObservationIgnored private var ioConfirmed: Set<String> = []
    @ObservationIgnored private var ioRecheck: Task<Void, Never>?
    /// Bundles whose volume tap is being created off the main thread (tap and aggregate creation can take
    /// a noticeable time; the main thread never waits for it).
    @ObservationIgnored private var tapBuilds: Set<String> = []
    /// Process objects of tapped apps whose `IsRunningOutput` is observed.
    @ObservationIgnored private var watchedProcesses: Set<AudioObjectID> = []
    /// Meter-only taps (unmuted, silent IOProc) for visible apps without a volume tap.
    @ObservationIgnored private var meters: [String: AppAudioTap] = [:]
    @ObservationIgnored private var meterFailures: [String: Set<AudioObjectID>] = [:]
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    /// Bundles whose meter tap is being created off the main thread.
    @ObservationIgnored private var meterBuilds: Set<String> = []
    /// A meter tap that stayed silent while its app reported output is retried only after this.
    @ObservationIgnored private var meterRetryAfter: [String: ContinuousClock.Instant] = [:]
    /// When the first volume UI appeared; meter taps wait until its open animation is over.
    @ObservationIgnored private var visibleSince: ContinuousClock.Instant?
    /// The output device whose nominal sample rate is observed.
    @ObservationIgnored private var rateDevice: AudioDeviceID?
    /// The nominal rate the taps were built for; a notification that leaves it unchanged rebuilds nothing.
    @ObservationIgnored private var observedRate: Float64?
    @ObservationIgnored private var gallery = false
    /// Process sets that failed for a bundle; retried only when the set, device or choice changes.
    @ObservationIgnored private var failures: [String: Set<AudioObjectID>] = [:]
    @ObservationIgnored private var groups: [String: Set<AudioObjectID>] = [:]
    @ObservationIgnored private var iconCache: [String: NSImage] = [:]
    @ObservationIgnored private var visibleCount = 0
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var listening = false
    @ObservationIgnored private var signalConfirmed = false
    @ObservationIgnored private let defaults: UserDefaults

    static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!
    /// Bundle id and event only; never audio content.
    private static let log = Logger(subsystem: "com.limoncreatif.nova", category: "AppAudio")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = AppVolumeSettings.decoded(defaults.data(forKey: AppVolumeSettings.defaultsKey))
    }

    // MARK: Lifecycle

    /// Call once at launch so saved choices apply when those apps start playing. Cheap: two HAL listeners, no polling.
    func start() {
        guard !listening else { return }
        listening = true
        var processAddress = HAL.address(kAudioHardwarePropertyProcessObjectList)
        var outputAddress = HAL.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListener(HAL.system, &processAddress, halListener, nil)
        AudioObjectAddPropertyListener(HAL.system, &outputAddress, halListener, nil)
        refresh()
    }

    /// Tears down every tap and listener; call from `applicationWillTerminate`. Taps are private, so a crash also releases them.
    func stopAll() {
        pollTask?.cancel(); pollTask = nil
        meterTask?.cancel(); meterTask = nil
        ioRecheck?.cancel(); ioRecheck = nil
        giveUpRecheck?.cancel(); giveUpRecheck = nil
        for tap in taps.values { tap.stop(wait: true) }
        for tap in retiring.values { tap.stop(wait: true) }
        for tap in handingOver.values { tap.stop(wait: true) }
        for meter in meters.values { meter.stop(wait: true) }
        taps.removeAll()
        retiring.removeAll()
        handingOver.removeAll()
        giveUps.removeAll()
        meters.removeAll()
        supervisors.removeAll()
        ioStartFailed.removeAll()
        ioConfirmed.removeAll()
        outputSince.removeAll()
        tapBuilds.removeAll()
        watchProcesses([])
        observeSampleRate(of: nil)
        if listening {
            var processAddress = HAL.address(kAudioHardwarePropertyProcessObjectList)
            var outputAddress = HAL.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListener(HAL.system, &processAddress, halListener, nil)
            AudioObjectRemovePropertyListener(HAL.system, &outputAddress, halListener, nil)
        }
        listening = false
    }

    /// Demand API: while any volume UI is visible, `IsRunningOutput` is re-read every 1.5 s and the
    /// meters run. Hiding the last one removes the meter taps and stops sampling.
    func setVisible(_ visible: Bool) {
        visibleCount = max(0, visibleCount + (visible ? 1 : -1))
        guard !gallery else { return }
        if visibleCount > 0 {
            if visibleSince == nil {
                visibleSince = .now
                // Meter taps (an aggregate device each) start once the panel has finished opening.
                Task { [weak self] in
                    try? await Task.sleep(for: Self.meterDelay)
                    guard let self, self.visibleCount > 0 else { return }
                    self.reconcileMeters(device: HAL.defaultOutputDevice)
                    self.updateMeterLoop()
                }
            }
            if listening { refresh() } else { start() }
            updateTapIO()
            guard pollTask == nil else { return }
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard !Task.isCancelled else { return }
                    self?.refresh()
                }
            }
        } else {
            visibleSince = nil
            pollTask?.cancel(); pollTask = nil
            reconcileMeters(device: nil)
            updateMeterLoop()
            updateTapIO()
        }
    }

    // MARK: Choices

    func volume(for bundleID: String) -> Double { settings.volume(for: bundleID) }
    func isMuted(_ bundleID: String) -> Bool { settings.isMuted(bundleID) }

    func setVolume(_ volume: Double, for bundleID: String) {
        settings.setVolume(volume, for: bundleID)
        choiceChanged(bundleID)
    }

    func toggleMute(for bundleID: String) {
        settings.toggleMute(for: bundleID)
        choiceChanged(bundleID)
    }

    func equalizer(for bundleID: String) -> Equalizer { settings.equalizer(for: bundleID) }
    func isEqualizerEnabled(_ bundleID: String) -> Bool { settings.isEqualizerEnabled(bundleID) }
    func isEqualizerActive(_ bundleID: String) -> Bool { settings.choice(for: bundleID).equalizerActive }

    func setEqualizer(_ equalizer: Equalizer, for bundleID: String) {
        settings.setEqualizer(equalizer, for: bundleID)
        choiceChanged(bundleID)
    }

    func setEqualizerEnabled(_ enabled: Bool, for bundleID: String) {
        settings.setEqualizerEnabled(enabled, for: bundleID)
        choiceChanged(bundleID)
    }

    func openPrivacySettings() { NSWorkspace.shared.open(Self.privacySettingsURL) }

    #if DEBUG
    /// Gallery renders only: draws the permission state without touching taps.
    func galleryPermissionDenied(_ denied: Bool) { permissionDenied = denied }

    /// Gallery renders only: fixture rows, meter levels and choices held in memory (never saved,
    /// never tapped). Nil restores the real state.
    func galleryFixture(_ fixture: (apps: [AppAudioEntry], levels: [String: Double], settings: AppVolumeSettings)?) {
        if let fixture {
            gallery = true
            apps = fixture.apps; levels = fixture.levels; settings = fixture.settings; tapIssues = [:]
        } else {
            gallery = false
            settings = AppVolumeSettings.decoded(defaults.data(forKey: AppVolumeSettings.defaultsKey))
            levels = [:]
            refresh()
        }
    }
    #endif

    private func choiceChanged(_ bundleID: String) {
        guard !gallery else { return }
        if let data = settings.encoded() { defaults.set(data, forKey: AppVolumeSettings.defaultsKey) }
        let choice = settings.choice(for: bundleID)
        // A replaced tap still playing the app back (kept while its successor is built, or until the
        // successor delivers) follows the slider too, so the app never sits at a stale level.
        for old in [retiring[bundleID], handingOver[bundleID]].compactMap({ $0 }) {
            old.state.targetGain = Float(choice.gain)
            old.state.equalizer = choice.equalizerActive ? choice.equalizer : nil
        }
        giveUps[bundleID] = nil
        if let tap = taps[bundleID] {
            // Slider drags only move atomics (gain, EQ bands); the tap stays unless the choice crosses
            // between audible and silent, which needs the other mute mode (a rebuild below).
            tap.state.targetGain = Float(choice.gain)
            tap.state.equalizer = choice.equalizerActive ? choice.equalizer : nil
            if settings.needsTap(bundleID), tap.muteMode == AppTapIOGate.muteMode(for: choice) {
                updateTapIO()
                return
            }
        }
        failures[bundleID] = nil
        reconcile()
    }

    // MARK: Meters

    /// Meters for apps without a volume tap need their own unmuted tap, and so audio-capture access.
    /// There is no public preflight, so they start only after a tap has carried sound once on this Mac;
    /// opening the sound tab never triggers the permission prompt by itself.
    private var meteringAllowed: Bool {
        get { defaults.bool(forKey: Self.meteringKey) }
        set { if newValue != meteringAllowed { defaults.set(newValue, forKey: Self.meteringKey) } }
    }
    private static let meteringKey = "NovaAudioCaptureConfirmed"
    private static let meterInterval: Duration = .milliseconds(66)
    private static let meterDelay: Duration = .milliseconds(400)
    private static let silentMeterRetry: Duration = .seconds(30)

    /// 15 Hz while visible and something is measured; stops itself otherwise.
    private func updateMeterLoop() {
        let wanted = visibleCount > 0 && !gallery && (!taps.isEmpty || !meters.isEmpty)
        if !wanted {
            meterTask?.cancel(); meterTask = nil
            let measured = Set(taps.keys).union(meters.keys)
            if levels.keys.contains(where: { !measured.contains($0) }) { levels = levels.filter { measured.contains($0.key) } }
            return
        }
        guard meterTask == nil else { return }
        meterTask = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.meterInterval)
                guard !Task.isCancelled, let self else { return }
                let now = ContinuousClock.now
                let elapsed = (now - last) / .seconds(1)
                last = now
                self.sampleMeters(elapsed: elapsed)
            }
        }
    }

    private func sampleMeters(elapsed: Double) {
        var next: [String: Double] = [:]
        for (bundleID, tap) in taps { next[bundleID] = Double(tap.state.takeRMS()) }
        for (bundleID, tap) in meters where next[bundleID] == nil { next[bundleID] = Double(tap.state.takeRMS()) }
        var updated: [String: Double] = [:]
        for (bundleID, rms) in next {
            updated[bundleID] = AudioMeter.smoothed(previous: levels[bundleID] ?? 0, next: AudioMeter.fraction(rms: rms), elapsed: elapsed)
        }
        // Silent rows stop invalidating the view once their bars have fallen.
        let changed = updated.count != levels.count || updated.contains { abs($0.value - (levels[$0.key] ?? -1)) > 0.004 }
        if changed { levels = updated }
    }

    /// Meter-only taps for visible, playing apps that have no volume tap. Each is created off the main
    /// thread (an aggregate device can take a while) and only rebuilt when the app's processes or the output change.
    private func reconcileMeters(device: AudioDeviceID?) {
        let now = ContinuousClock.now
        let wanted: Set<String> = {
            guard visibleCount > 0, meteringAllowed, !gallery, device != nil else { return [] }
            return Set(apps.filter {
                $0.isPlaying && taps[$0.bundleID] == nil && !tapBuilds.contains($0.bundleID) && tapIssues[$0.bundleID] == nil
                    && (meterRetryAfter[$0.bundleID].map { now >= $0 } ?? true)
            }.map(\.bundleID))
        }()
        for (bundleID, meter) in meters {
            let objects = groups[bundleID] ?? []
            if !wanted.contains(bundleID) || objects != meter.processObjects || meter.outputDevice != device {
                Self.retire(meter)
                meters[bundleID] = nil
            }
        }
        // A silent meter tap is not proof that access was withdrawn (idle WebAudio or call apps report
        // output while writing zeros): only that meter goes, and it is tried again later.
        for (bundleID, meter) in meters where !meter.state.signalSeen && Date().timeIntervalSince(meter.startedAt) >= 4 {
            Self.retire(meter)
            meters[bundleID] = nil
            meterRetryAfter[bundleID] = now + Self.silentMeterRetry
        }
        guard let device, let visibleSince, now - visibleSince >= Self.meterDelay else { return }
        for bundleID in wanted where meters[bundleID] == nil && !meterBuilds.contains(bundleID) {
            guard let objects = groups[bundleID], !objects.isEmpty, meterFailures[bundleID] != objects else { continue }
            meterBuilds.insert(bundleID)
            Task.detached(priority: .utility) { [weak self] in
                let meter = try? AppAudioTap(processObjects: objects, outputDevice: device, gain: 1, mute: .unmuted)
                await self?.meterBuilt(bundleID, objects: objects, device: device, meter: meter)
            }
        }
    }

    /// Main actor: keeps a finished meter tap only if it is still wanted for the same processes and output.
    private func meterBuilt(_ bundleID: String, objects: Set<AudioObjectID>, device: AudioDeviceID, meter: AppAudioTap?) {
        meterBuilds.remove(bundleID)
        guard let meter else { meterFailures[bundleID] = objects; return }
        let stillWanted = visibleCount > 0 && !gallery && meteringAllowed && meters[bundleID] == nil && taps[bundleID] == nil
            && !tapBuilds.contains(bundleID)
            && groups[bundleID] == objects && HAL.defaultOutputDevice == device
            && apps.contains { $0.bundleID == bundleID && $0.isPlaying }
        guard stillWanted else { Self.retire(meter); return }
        meters[bundleID] = meter
        meterFailures[bundleID] = nil
        meterRetryAfter[bundleID] = nil
        updateMeterLoop()
    }

    /// Teardown runs on the tap's own queue.
    private static func retire(_ meter: AppAudioTap) { meter.stop() }

    // MARK: Discovery

    private struct AudioProcess {
        let object: AudioObjectID
        let pid: pid_t
        let bundleID: String
        let playing: Bool
    }

    func refresh() {
        guard !gallery else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let processes: [AudioProcess] = HAL.objectList(HAL.system, kAudioHardwarePropertyProcessObjectList).compactMap { object in
            guard let pid = HAL.value(object, kAudioProcessPropertyPID, initial: pid_t(-1)), pid > 0, pid != ownPID else { return nil }
            let bundle = HAL.string(object, kAudioProcessPropertyBundleID).flatMap { $0.isEmpty ? nil : $0 }
                ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            guard let bundle else { return nil }
            let playing = (HAL.value(object, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) ?? 0) != 0
            return AudioProcess(object: object, pid: pid, bundleID: bundle, playing: playing)
        }

        var regular: Set<String> = [], accessory: Set<String> = []
        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier else { continue }
            switch app.activationPolicy {
            case .regular: regular.insert(bundleID)
            case .accessory: accessory.insert(bundleID)
            default: break
            }
        }
        var grouped: [String: [AudioProcess]] = [:]
        for process in processes {
            // Helpers join their Dock app's row; system daemons stay out of the list and are never tapped.
            guard let owner = AppVolumeSettings.owner(for: process.bundleID, regularApps: regular, accessoryApps: accessory)
            else { continue }
            grouped[owner, default: []].append(process)
        }
        groups = grouped.mapValues { Set($0.map(\.object)) }
        let uptime = ProcessInfo.processInfo.systemUptime
        lastOutput = lastOutput.filter { uptime - $0.value <= AppTapIOGate.recentOutputWindow }
        for (owner, members) in grouped where members.contains(where: \.playing) { lastOutput[owner] = uptime }
        retryGivenUpTaps(playing: Set(grouped.filter { $0.value.contains(where: \.playing) }.keys), now: uptime)

        let entries = grouped.compactMap { bundleID, members -> AppAudioEntry? in
            let playing = members.contains(where: \.playing)
            guard playing || taps[bundleID] != nil || retiring[bundleID] != nil else { return nil }
            return entry(bundleID: bundleID, pids: members.map(\.pid).sorted(), playing: playing)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if entries != apps { apps = entries }
        reconcile()
        // While a volume tap plays back, every refresh (and so every 1.5 s poll of a visible volume UI)
        // also checks whether it stays silent while its app outputs.
        updatePermissionHint(checkSilence: taps.values.contains { $0.ioStartedAt != nil })
    }

    private func entry(bundleID: String, pids: [pid_t], playing: Bool) -> AppAudioEntry {
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
            ?? pids.lazy.compactMap { NSRunningApplication(processIdentifier: $0) }.first
        let name = app?.localizedName ?? bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        if iconCache[bundleID] == nil, let icon = app?.icon { iconCache[bundleID] = icon }
        return AppAudioEntry(bundleID: bundleID, name: name, icon: iconCache[bundleID], pids: pids, isPlaying: playing)
    }

    // MARK: Taps

    /// Default output or its sample rate changed: every tap is rebuilt for the new device and rate.
    /// The HAL also posts this while devices are reconfigured with the same rate; only a real change rebuilds.
    fileprivate func sampleRateChanged() {
        guard let device = rateDevice else { return }
        let rate = HAL.value(device, kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        guard rate != observedRate else { return }
        observedRate = rate
        outputDeviceChanged()
    }

    fileprivate func outputDeviceChanged() {
        // Silent taps keep their app silent until the rebuild for the new output lands (or fails); audible
        // ones stop their IO, so the app plays on its own on the new output meanwhile. Taps already retired
        // or handing over for the old output stop their IO in `reconcile`.
        for (bundleID, tap) in taps { retire(tap, for: bundleID, keepIO: false) }
        for meter in meters.values { Self.retire(meter) }
        taps.removeAll()
        supervisors.removeAll()
        ioStartFailed.removeAll()
        ioConfirmed.removeAll()
        outputSince.removeAll()
        meters.removeAll()
        failures.removeAll()
        meterFailures.removeAll()
        reconcile()
    }

    /// Follows the default output's nominal sample rate: the EQ coefficients and the rate check are
    /// built for one rate, so a change rebuilds the taps.
    private func observeSampleRate(of device: AudioDeviceID?) {
        guard device != rateDevice else { return }
        observedRate = device.flatMap { HAL.value($0, kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) }
        var address = HAL.address(kAudioDevicePropertyNominalSampleRate)
        if let old = rateDevice { AudioObjectRemovePropertyListener(old, &address, sampleRateListener, nil) }
        rateDevice = nil
        if let device, AudioObjectAddPropertyListener(device, &address, sampleRateListener, nil) == noErr { rateDevice = device }
    }

    private func reconcile() {
        guard !gallery else { return }
        let device = HAL.defaultOutputDevice
        if listening { observeSampleRate(of: device) }
        // Volume taps first, so a meter tap is never left beside the app's new volume tap.
        defer {
            // A replaced tap stays only while its successor is being built.
            for (bundleID, old) in retiring where taps[bundleID] != nil || !tapBuilds.contains(bundleID) {
                old.stop()
                retiring[bundleID] = nil
            }
            // Nothing plays on an output that is no longer the default (or with a mode that needs no IO).
            for old in Array(retiring.values) + Array(handingOver.values)
            where !AppTapIOGate.retiredTapKeepsIO(mode: old.muteMode, sameOutput: old.outputDevice == device) {
                old.stopIO()
            }
            watchProcesses(listening ? taps.values.reduce(into: Set<AudioObjectID>()) { $0.formUnion($1.processObjects) } : [])
            updateTapIO()
            reconcileMeters(device: device); updateMeterLoop()
        }
        for (bundleID, tap) in taps {
            let objects = groups[bundleID] ?? []
            let needed = settings.needsTap(bundleID) && !objects.isEmpty
            let mode = AppTapIOGate.muteMode(for: settings.choice(for: bundleID))
            guard !needed || objects != tap.processObjects || tap.outputDevice != device || tap.muteMode != mode else { continue }
            taps[bundleID] = nil
            forgetIO(bundleID)
            outputSince[bundleID] = nil
            // Still needed for new processes, a new output or the other mute mode: the old tap keeps the app
            // at its level until the replacement is installed.
            if needed && device != nil {
                let keep = AppTapIOGate.retiredTapKeepsIO(mode: tap.muteMode, sameOutput: tap.outputDevice == device)
                retire(tap, for: bundleID, keepIO: keep)
            } else {
                Self.log.notice("tap removed \(bundleID, privacy: .public)")
                tap.stop()
            }
        }
        for bundleID in Array(tapIssues.keys) where !settings.needsTap(bundleID) || (groups[bundleID] ?? []).isEmpty {
            tapIssues[bundleID] = nil
        }
        guard let device else { return }
        for (bundleID, objects) in groups where settings.needsTap(bundleID) && taps[bundleID] == nil && !objects.isEmpty {
            guard failures[bundleID] != objects, !tapBuilds.contains(bundleID) else { continue }
            // Two taps on one app would double it; the meter tap goes before the volume tap starts.
            if let meter = meters.removeValue(forKey: bundleID) { Self.retire(meter) }
            let choice = settings.choice(for: bundleID)
            let gain = Float(choice.gain)
            let equalizer = choice.equalizerActive ? choice.equalizer : nil
            let mode = AppTapIOGate.muteMode(for: choice)
            tapBuilds.insert(bundleID)
            Task.detached(priority: .userInitiated) { [weak self] in
                let result: Result<AppAudioTap, AppAudioTap.Failure>
                do throws(AppAudioTap.Failure) {
                    result = .success(try AppAudioTap(processObjects: objects, outputDevice: device, gain: gain,
                                                      equalizer: equalizer, mute: mode))
                }
                catch { result = .failure(error) }
                await self?.tapBuilt(bundleID, objects: objects, device: device, result: result)
            }
        }
    }

    /// Main actor: keeps a finished volume tap only if the choice, the app's processes and the output still match;
    /// a slider moved meanwhile is applied before the first buffer.
    private func tapBuilt(_ bundleID: String, objects: Set<AudioObjectID>, device: AudioDeviceID,
                          result: Result<AppAudioTap, AppAudioTap.Failure>) {
        tapBuilds.remove(bundleID)
        switch result {
        case .success(let tap):
            let choice = settings.choice(for: bundleID)
            let stillWanted = listening && !gallery && taps[bundleID] == nil && settings.needsTap(bundleID)
                && groups[bundleID] == objects && HAL.defaultOutputDevice == device
                && tap.muteMode == AppTapIOGate.muteMode(for: choice)
            guard stillWanted else { tap.stop(); reconcile(); return }
            tap.state.targetGain = Float(choice.gain)
            tap.state.currentGain = Float(choice.gain)
            tap.state.equalizer = choice.equalizerActive ? choice.equalizer : nil
            taps[bundleID] = tap
            Self.log.notice("tap created \(bundleID, privacy: .public) mode=\(tap.muteMode.rawValue, privacy: .public)")
            var supervisor = AppTapSupervisor(mode: tap.muteMode)
            // An app that just played is likely to play again (a rebuilt tap, a notification sound): IO runs
            // at once rather than after the next output notification, so its first buffers are not lost.
            let started = supervisor.install(choice: choice, lastOutput: lastOutput[bundleID],
                                             now: ProcessInfo.processInfo.systemUptime) == .start
            if started { startIO(tap, for: bundleID) }
            // Only now does the old tap go (a silent one kept the app silent, an audible one played it back).
            // One still playing back stays until the new IO delivers, so there is no gap.
            if let old = retiring.removeValue(forKey: bundleID) {
                if started, old.ioStartedAt != nil { handOver(bundleID, from: old, to: tap) } else { old.stop() }
            }
            supervisors[bundleID] = supervisor
            failures[bundleID] = nil
            tapIssues[bundleID] = nil
        case .failure(let error):
            Self.log.notice("tap failed \(bundleID, privacy: .public)")
            failures[bundleID] = objects
            switch error {
            case .permission: permissionDenied = true; tapIssues[bundleID] = "volume.permission"
            case .unsupportedFormat: tapIssues[bundleID] = "volume.unsupported"
            case .processGone: tapIssues[bundleID] = nil
            case .hal: tapIssues[bundleID] = "volume.failed"
            }
        }
        reconcile()
    }

    // MARK: Tap IO

    /// Starts a volume tap's IO the moment its app outputs, and stops it a grace after the app goes quiet
    /// (or when only a hidden meter would read it). An audible tap whose IO does not deliver within a second
    /// is restarted, and given up after three attempts, so the app is never left without sound.
    private func updateTapIO() {
        guard !gallery else { return }
        ioRecheck?.cancel(); ioRecheck = nil
        let now = ProcessInfo.processInfo.systemUptime
        var recheck: TimeInterval?
        var givenUp: [(String, AppAudioTap)] = []
        for (bundleID, tap) in taps {
            let outputting = Self.isOutputting(tap)
            if outputting {
                lastOutput[bundleID] = now
                if outputSince[bundleID] == nil { outputSince[bundleID] = now }
            } else {
                outputSince[bundleID] = nil
            }
            let delivering = tap.ioStartedAt != nil && tap.state.ioDelivering
            if delivering, ioConfirmed.insert(bundleID).inserted {
                Self.log.notice("IO started \(bundleID, privacy: .public)")
            }
            var supervisor = supervisors[bundleID] ?? AppTapSupervisor(mode: tap.muteMode)
            let (action, after) = supervisor.update(outputting: outputting, choice: settings.choice(for: bundleID),
                                                    metering: visibleCount > 0, ioRunning: delivering,
                                                    startFailed: ioStartFailed.remove(bundleID) != nil, now: now)
            supervisors[bundleID] = supervisor
            // Output changes of objects without a listener are only seen by re-reading them.
            if let poll = AppTapIOGate.outputRecheck(choice: settings.choice(for: bundleID),
                                                     watched: tap.processObjects.isSubset(of: watchedProcesses)) {
                recheck = min(recheck ?? poll, poll)
            }
            switch action {
            case .none: break
            case .start: startIO(tap, for: bundleID)
            case .stop:
                tap.stopIO()
                ioConfirmed.remove(bundleID)
                Self.log.notice("IO stopped \(bundleID, privacy: .public)")
            case .retry:
                Self.log.notice("watchdog retry \(bundleID, privacy: .public) attempt=\(supervisor.watchdog.failures + 1, privacy: .public)")
                tap.stopIO()
                ioConfirmed.remove(bundleID)
                startIO(tap, for: bundleID)
            case .giveUp:
                givenUp.append((bundleID, tap))
            }
            if let after { recheck = min(recheck ?? after, after) }
        }
        if !givenUp.isEmpty {
            // Removal reconciles, which runs this again and schedules the next check.
            for (bundleID, tap) in givenUp {
                Self.log.notice("watchdog gave up \(bundleID, privacy: .public)")
                giveUps[bundleID, default: AppTapGiveUpRetry()].gaveUp(now: now)
                removeFailedTap(bundleID, tap: tap)
            }
            scheduleGiveUpRetry()
            return
        }
        guard let recheck else { return }
        ioRecheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(recheck + 0.05))
            guard !Task.isCancelled else { return }
            self?.updateTapIO()
        }
    }

    /// Keeps `old` playing until `new` delivers a buffer (or the hand-over times out), then releases it.
    private func handOver(_ bundleID: String, from old: AppAudioTap, to new: AppAudioTap) {
        handingOver.updateValue(old, forKey: bundleID)?.stop()
        let begun = ContinuousClock.now
        Task { [weak self] in
            while true {
                let elapsed = (ContinuousClock.now - begun) / .seconds(1)
                let delivering = new.ioStartedAt != nil && new.state.ioDelivering
                if AppTapIOGate.handoverDone(newDelivering: delivering, elapsed: elapsed) { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            old.stop()
            guard let self, self.handingOver[bundleID] === old else { return }
            self.handingOver[bundleID] = nil
        }
    }

    private func startIO(_ tap: AppAudioTap, for bundleID: String) {
        tap.startIO { [weak self] in
            Task { @MainActor in self?.tapIOStartFailed(bundleID, tap: tap) }
        }
        scheduleSignalCheck()
    }

    private func forgetIO(_ bundleID: String) {
        supervisors[bundleID] = nil
        ioStartFailed.remove(bundleID)
        ioConfirmed.remove(bundleID)
    }

    /// Keeps a replaced volume tap until its successor is installed. `keepIO`: an audible tap on the
    /// same output keeps playing the app back, so it does not jump to its own level in between.
    private func retire(_ tap: AppAudioTap, for bundleID: String, keepIO: Bool) {
        if !keepIO { tap.stopIO() }
        retiring.updateValue(tap, forKey: bundleID)?.stop()
    }

    private static func isOutputting(_ tap: AppAudioTap) -> Bool {
        tap.processObjects.contains { (HAL.value($0, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) ?? 0) != 0 }
    }

    /// Observes `IsRunningOutput` on exactly the given process objects (a HAL notification, no polling).
    private func watchProcesses(_ objects: Set<AudioObjectID>) {
        guard objects != watchedProcesses else { return }
        var address = HAL.address(kAudioProcessPropertyIsRunningOutput)
        for object in watchedProcesses.subtracting(objects) {
            AudioObjectRemovePropertyListener(object, &address, processOutputListener, nil)
        }
        var added: Set<AudioObjectID> = []
        for object in objects.subtracting(watchedProcesses)
        where AudioObjectAddPropertyListener(object, &address, processOutputListener, nil) == noErr {
            added.insert(object)
        }
        watchedProcesses = watchedProcesses.intersection(objects).union(added)
    }

    fileprivate func processOutputChanged() { updateTapIO() }

    /// A refused start leaves no IO running (so no silence is taken for denied capture): an audible tap
    /// counts it toward the watchdog at once; a silent tap keeps its app silent without IO and its meter
    /// starts again on the next update.
    private func tapIOStartFailed(_ bundleID: String, tap: AppAudioTap) {
        guard taps[bundleID] === tap else { return }
        Self.log.notice("IO failed \(bundleID, privacy: .public)")
        tap.stopIO()
        ioConfirmed.remove(bundleID)
        guard tap.muteMode == .mutedWhenTapped else {
            supervisors[bundleID]?.ioStopped()
            return
        }
        ioStartFailed.insert(bundleID)
        updateTapIO()
    }

    /// Never leave the app with a tap that cannot play it back: without the tap it plays on its own.
    private func removeFailedTap(_ bundleID: String, tap: AppAudioTap, issue: String = "volume.failed") {
        guard taps[bundleID] === tap else { return }
        tap.stop()
        taps[bundleID] = nil
        forgetIO(bundleID)
        outputSince[bundleID] = nil
        failures[bundleID] = tap.processObjects
        tapIssues[bundleID] = issue
        reconcile()
    }

    /// A given-up tap is tried again while its app still plays (`AppTapGiveUpRetry`).
    private func retryGivenUpTaps(playing: Set<String>, now: TimeInterval) {
        guard !giveUps.isEmpty else { return }
        // `refresh` reconciles right after this, which rebuilds the cleared taps.
        for bundleID in Array(giveUps.keys) {
            // Entries stay (one per app at most) so the per-minute bound outlives a rebuild that fails again.
            guard taps[bundleID] == nil, failures[bundleID] != nil else { continue }
            guard giveUps[bundleID]?.takeRetry(outputting: playing.contains(bundleID), now: now) == true else { continue }
            Self.log.notice("watchdog retry after give-up \(bundleID, privacy: .public)")
            failures[bundleID] = nil
        }
        scheduleGiveUpRetry()
    }

    private func scheduleGiveUpRetry() {
        giveUpRecheck?.cancel(); giveUpRecheck = nil
        let now = ProcessInfo.processInfo.systemUptime
        guard let after = giveUps.values.compactMap({ $0.retryAfter(now: now) }).min() else { return }
        giveUpRecheck = Task { [weak self] in
            // A due retry waits for the app to output, re-read at a slow pace within the watch window.
            try? await Task.sleep(for: .seconds((after > 0 ? after : AppTapGiveUpRetry.pollInterval) + 0.05))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    /// There is no public preflight for audio capture, and a denied tap delivers silence.
    /// If no tap has ever carried sound while its app reports output, show the settings hint.
    private func scheduleSignalCheck() {
        guard !signalConfirmed else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.updatePermissionHint(checkSilence: true)
        }
    }

    private func updatePermissionHint(checkSilence: Bool = false) {
        if taps.values.contains(where: \.state.signalSeen) {
            signalConfirmed = true
            meteringAllowed = true
            if permissionDenied { permissionDenied = false }
            return
        }
        guard checkSilence, !signalConfirmed else { return }
        // Read live from the tapped processes (the app list can be seconds old), and only after both the IO
        // and the app's output have run for a while, so a sound that has just begun is not taken for silence.
        let now = ProcessInfo.processInfo.systemUptime
        let silentWhilePlaying = taps.contains { bundleID, tap in
            AppTapIOGate.silentWhilePlaying(ioRunningFor: tap.ioStartedAt.map { Date().timeIntervalSince($0) },
                                            outputtingFor: outputSince[bundleID].map { now - $0 },
                                            outputting: Self.isOutputting(tap))
        }
        // Only a silent volume tap withdraws the saved confirmation; meter taps never do.
        guard silentWhilePlaying else { return }
        permissionDenied = true
        meteringAllowed = false
        // Audible taps that read only zeros would keep their apps silent: they go, so the apps play on their own.
        let silenced = taps.filter { _, tap in
            AppTapIOGate.dropsOnDeniedCapture(mode: tap.muteMode, ioRunning: tap.ioStartedAt != nil,
                                              outputting: Self.isOutputting(tap), signalSeen: tap.state.signalSeen)
        }
        for (bundleID, tap) in silenced {
            Self.log.notice("tap removed, capture denied \(bundleID, privacy: .public)")
            removeFailedTap(bundleID, tap: tap, issue: "volume.permission")
        }
    }
}

/// A C listener (not a block) so removal matches registration. HAL calls it on its own
/// notification thread; work hops to the main actor.
private func halListener(_ object: AudioObjectID, _ count: UInt32, _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
                         _ context: UnsafeMutableRawPointer?) -> OSStatus {
    var outputChanged = false
    for index in 0..<Int(count) where addresses[index].mSelector == kAudioHardwarePropertyDefaultOutputDevice { outputChanged = true }
    Task { @MainActor in
        if outputChanged { AppAudioController.shared.outputDeviceChanged() } else { AppAudioController.shared.refresh() }
    }
    return noErr
}

/// A tapped app's process started or stopped output (HAL notification thread).
private func processOutputListener(_ object: AudioObjectID, _ count: UInt32, _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
                                   _ context: UnsafeMutableRawPointer?) -> OSStatus {
    Task { @MainActor in AppAudioController.shared.processOutputChanged() }
    return noErr
}

/// The default output's nominal sample rate changed (HAL notification thread).
private func sampleRateListener(_ object: AudioObjectID, _ count: UInt32, _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
                                _ context: UnsafeMutableRawPointer?) -> OSStatus {
    Task { @MainActor in AppAudioController.shared.sampleRateChanged() }
    return noErr
}

// MARK: - Tap engine


/// Shared between the main actor and the HAL I/O thread. The render side only uses
/// lock-free atomics and immutable values, so it never blocks or allocates.
final class TapRenderState: Sendable {
    /// Number of trailing input buffers that belong to the tap (the main sub-device may add its own inputs first).
    let tapBufferCount: Int
    /// False for a meter-only tap: the app keeps playing itself and the IOProc writes silence.
    let audible: Bool
    let sampleRate: Double
    private let target = Atomic<UInt32>(Float(1).bitPattern)
    /// Written only by the I/O thread; read on the main actor for diagnostics.
    private let current = Atomic<UInt32>(Float(1).bitPattern)
    private let signal = Atomic<Bool>(false)
    /// Loudest buffer RMS since the UI last took it (positive floats order like their bit patterns).
    private let peakRMS = Atomic<UInt32>(0)
    private let eqOn = Atomic<Bool>(false)
    private let eqLow = Atomic<UInt32>(0)
    private let eqMid = Atomic<UInt32>(0)
    private let eqHigh = Atomic<UInt32>(0)
    private let filterReset = Atomic<Bool>(false)
    /// Set by the I/O thread on every buffer; cleared on the tap's queue around each IO start and stop.
    private let delivered = Atomic<Bool>(false)

    init(tapBufferCount: Int, gain: Float, audible: Bool, sampleRate: Double, equalizer: Equalizer?) {
        self.tapBufferCount = tapBufferCount
        self.audible = audible
        self.sampleRate = sampleRate
        target.store(gain.bitPattern, ordering: .relaxed)
        current.store(gain.bitPattern, ordering: .relaxed)
        self.equalizer = equalizer
    }

    /// Nil switches the filters off. The three bands are separate atomics; a torn read only
    /// mixes two consecutive slider positions for one buffer.
    var equalizer: Equalizer? {
        get {
            guard eqOn.load(ordering: .relaxed) else { return nil }
            return Equalizer(low: Double(Float(bitPattern: eqLow.load(ordering: .relaxed))),
                             mid: Double(Float(bitPattern: eqMid.load(ordering: .relaxed))),
                             high: Double(Float(bitPattern: eqHigh.load(ordering: .relaxed))))
        }
        set {
            if let newValue {
                eqLow.store(Float(newValue.low).bitPattern, ordering: .relaxed)
                eqMid.store(Float(newValue.mid).bitPattern, ordering: .relaxed)
                eqHigh.store(Float(newValue.high).bitPattern, ordering: .relaxed)
            }
            eqOn.store(newValue != nil, ordering: .releasing)
        }
    }

    /// Raw band gains for the I/O thread, without building an `Equalizer`.
    var equalizerBands: (on: Bool, low: Float, mid: Float, high: Float) {
        (eqOn.load(ordering: .acquiring), Float(bitPattern: eqLow.load(ordering: .relaxed)),
         Float(bitPattern: eqMid.load(ordering: .relaxed)), Float(bitPattern: eqHigh.load(ordering: .relaxed)))
    }

    func offerRMS(_ rms: Float) {
        let bits = rms.bitPattern
        if bits > peakRMS.load(ordering: .relaxed) { peakRMS.store(bits, ordering: .relaxed) }
    }

    /// Main actor: the loudest RMS since the previous call, then resets it.
    func takeRMS() -> Float { Float(bitPattern: peakRMS.exchange(0, ordering: .relaxed)) }

    var targetGain: Float {
        get { Float(bitPattern: target.load(ordering: .relaxed)) }
        set { target.store(newValue.bitPattern, ordering: .relaxed) }
    }
    var currentGain: Float {
        get { Float(bitPattern: current.load(ordering: .relaxed)) }
        set { current.store(newValue.bitPattern, ordering: .relaxed) }
    }
    var signalSeen: Bool { signal.load(ordering: .relaxed) }
    /// Main actor before an IO restart; the I/O thread clears the filter memory on its next buffer.
    func requestFilterReset() { filterReset.store(true, ordering: .releasing) }
    func takeFilterReset() -> Bool { filterReset.exchange(false, ordering: .acquiringAndReleasing) }
    func markSignal() { if !signal.load(ordering: .relaxed) { signal.store(true, ordering: .relaxed) } }
    /// Whether the IO has delivered a buffer since it was last (re)started.
    var ioDelivering: Bool { delivered.load(ordering: .relaxed) }
    func markDelivered() { if !delivered.load(ordering: .relaxed) { delivered.store(true, ordering: .relaxed) } }
    func clearDelivered() { delivered.store(false, ordering: .relaxed) }
}

/// Filter memory owned by one tap's I/O thread: allocated once at setup, never touched by the main actor.
/// Holds the three sections' coefficients (current and previous, for click-free band moves), the band
/// gains they were built for, and per-channel state.
final class TapFilterMemory: @unchecked Sendable {
    static let maxChannels = 16
    /// low, mid, high.
    let sections = UnsafeMutablePointer<Biquad>.allocate(capacity: 3)
    /// The set before the latest band move; blended into `sections` across one buffer.
    let previous = UnsafeMutablePointer<Biquad>.allocate(capacity: 3)
    /// [on, low, mid, high] the sections were last computed for; NaN forces the first computation.
    let built = UnsafeMutablePointer<Float>.allocate(capacity: 4)
    /// z1/z2 for each band of each channel.
    let state = UnsafeMutablePointer<Float>.allocate(capacity: maxChannels * 6)
    private static let steady = EqualizerTransition.between(wasOn: true, isOn: true, bandsChanged: false)

    init() {
        sections.initialize(repeating: .identity, count: 3)
        previous.initialize(repeating: .identity, count: 3)
        built.initialize(repeating: .nan, count: 4)
        state.initialize(repeating: 0, count: Self.maxChannels * 6)
    }

    deinit {
        sections.deallocate(); previous.deallocate(); built.deallocate(); state.deallocate()
    }

    /// I/O thread: forgets the coefficients and history, so the next buffer rebuilds them from zero.
    func reset() {
        built.update(repeating: .nan, count: 4)
        state.update(repeating: 0, count: Self.maxChannels * 6)
    }

    /// I/O thread: rebuilds the coefficients only when a band moved, and says how this buffer
    /// fades between dry and filtered or between the old and new coefficients.
    func prepare(_ bands: (on: Bool, low: Float, mid: Float, high: Float), sampleRate: Double) -> EqualizerTransition {
        let on: Float = bands.on ? 1 : 0
        let wasOn = built[0] == 1
        let sameBands = built[1] == bands.low && built[2] == bands.mid && built[3] == bands.high
        if built[0] == on, !bands.on || sameBands { return bands.on ? Self.steady : .off }
        let transition = EqualizerTransition.between(wasOn: wasOn, isOn: bands.on, bandsChanged: !sameBands)
        if bands.on {
            if transition.rampsCoefficients { for band in 0..<3 { previous[band] = sections[band] } }
            let eq = Equalizer(low: Double(bands.low), mid: Double(bands.mid), high: Double(bands.high))
            let (low, mid, high) = eq.sections(sampleRate: sampleRate)
            sections[0] = low; sections[1] = mid; sections[2] = high
        }
        if transition.resetsState { state.update(repeating: 0, count: Self.maxChannels * 6) }
        built[0] = on; built[1] = bands.low; built[2] = bands.mid; built[3] = bands.high
        return transition
    }

    /// `fraction`: position in the buffer (0…1), driving the coefficient blend and the dry/wet fade.
    @inline(__always) func process(_ x: Float, channel: Int, transition: EqualizerTransition, fraction: Float) -> Float {
        let z = state + channel * 6
        var y: Float
        if transition.rampsCoefficients {
            y = Biquad.interpolated(from: previous[0], to: sections[0], fraction: fraction).process(x, &z[0], &z[1])
            y = Biquad.interpolated(from: previous[1], to: sections[1], fraction: fraction).process(y, &z[2], &z[3])
            y = Biquad.interpolated(from: previous[2], to: sections[2], fraction: fraction).process(y, &z[4], &z[5])
        } else {
            y = sections[0].process(x, &z[0], &z[1])
            y = sections[1].process(y, &z[2], &z[3])
            y = sections[2].process(y, &z[4], &z[5])
        }
        let wet = transition.mix(at: fraction)
        return wet >= 1 ? y : x + (y - x) * wet
    }
}

/// Small typed wrappers around the documented AudioObject property API.
enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: T) -> T? {
        var address = address(selector, scope)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &result) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? result : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &result) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        guard status == noErr, let result else { return nil }
        return result.takeRetainedValue() as String
    }

    static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                           scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static var defaultOutputDevice: AudioDeviceID? {
        guard let device = value(system, kAudioHardwarePropertyDefaultOutputDevice, initial: AudioDeviceID(kAudioObjectUnknown)),
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    /// Aggregate, auto-aggregate and Multi-Output Devices (all of the aggregate class).
    static func isAggregate(_ device: AudioDeviceID) -> Bool {
        let transport = value(device, kAudioDevicePropertyTransportType, initial: UInt32(0)) ?? 0
        let objectClass = value(device, kAudioObjectPropertyClass, initial: AudioClassID(0)) ?? 0
        return transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeAutoAggregate
            || objectClass == kAudioAggregateDeviceClassID
    }

    static func isFloat32PCM(_ format: AudioStreamBasicDescription) -> Bool {
        format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
    }
}

/// One per-app tap: a private process tap inside a private aggregate device whose main sub-device is the
/// current default output, plus an IOProc that plays it back with gain. An audible tap mutes the app only
/// while its IO runs (`mutedWhenTapped`); a silent one mutes it while it exists; a meter never does. Created on a background task and handed to the main actor; afterwards only its owner calls
/// `startIO`, `stopIO` and `stop`, and the HAL work behind them runs in order on the tap's own queue.
final class AppAudioTap: @unchecked Sendable {
    enum Failure: Error {
        case permission(OSStatus)
        case processGone
        case unsupportedFormat
        case hal(OSStatus)
    }

    private static let log = Logger(subsystem: "com.limoncreatif.nova", category: "AppAudio")

    let processObjects: Set<AudioObjectID>
    let outputDevice: AudioDeviceID
    let muteMode: AppTapMuteMode
    let state: TapRenderState
    let startedAt = Date()
    /// Device start, stop and teardown run here, in order, off the main thread. The IDs below are touched only
    /// by `init` and this queue.
    private let queue = DispatchQueue(label: "com.limoncreatif.nova.app-tap", qos: .userInitiated)
    private var tapID: AudioObjectID
    private var aggregateID: AudioObjectID
    private var procID: AudioDeviceIOProcID?

    /// `mute: .unmuted` builds a meter-only tap: the app is never touched, and the IOProc writes silence.
    init(processObjects: Set<AudioObjectID>, outputDevice: AudioDeviceID, gain: Float,
         equalizer: Equalizer? = nil, mute: AppTapMuteMode) throws(Failure) {
        var tap = AudioObjectID(kAudioObjectUnknown)
        var device = AudioObjectID(kAudioObjectUnknown)
        var proc: AudioDeviceIOProcID?
        do {
            state = try Self.build(processObjects: processObjects, outputDevice: outputDevice, gain: gain,
                                   equalizer: equalizer, mute: mute, tap: &tap, device: &device, proc: &proc)
        } catch {
            Self.log.error("App volume tap failed: \(String(describing: error), privacy: .public)")
            Self.destroy(tap: tap, device: device, proc: proc)
            throw error
        }
        self.processObjects = processObjects
        self.outputDevice = outputDevice
        muteMode = mute
        tapID = tap; aggregateID = device; procID = proc
    }

    private static func build(processObjects: Set<AudioObjectID>, outputDevice: AudioDeviceID, gain: Float,
                              equalizer: Equalizer?, mute: AppTapMuteMode, tap: inout AudioObjectID, device: inout AudioObjectID,
                              proc: inout AudioDeviceIOProcID?) throws(Failure) -> TapRenderState {
        let audible = mute != .unmuted
        // Validate the output path before the tap exists, so a refusal never silences the app.
        guard let outputUID = HAL.string(outputDevice, kAudioDevicePropertyDeviceUID) else { throw .hal(kAudioHardwareBadDeviceError) }
        // A user aggregate or Multi-Output Device as the main sub-device of Nova's own aggregate is unreliable.
        if HAL.isAggregate(outputDevice) { throw .unsupportedFormat }
        let outputStreams = HAL.objectList(outputDevice, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        guard !outputStreams.isEmpty, outputStreams.allSatisfy({ stream in
            HAL.value(stream, kAudioStreamPropertyVirtualFormat, initial: AudioStreamBasicDescription()).map(HAL.isFloat32PCM) ?? false
        }) else { throw .unsupportedFormat }
        let deviceInputStreams = HAL.objectList(outputDevice, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).count

        let description = CATapDescription(stereoMixdownOfProcesses: processObjects.sorted())
        description.name = "Nova"
        description.uuid = UUID()
        description.isPrivate = true
        // An audible choice silences the app only while Nova's IO reads the tap: if that IO is stopped, late
        // or refused, the app plays on its own instead of going silent. A silent choice needs no IO.
        switch mute {
        case .muted: description.muteBehavior = .muted
        case .mutedWhenTapped: description.muteBehavior = .mutedWhenTapped
        case .unmuted: description.muteBehavior = .unmuted
        }
        let tapStatus = AudioHardwareCreateProcessTap(description, &tap)
        guard tapStatus == noErr, tap != kAudioObjectUnknown else {
            throw tapStatus == kAudioHardwareBadObjectError ? .processGone : .permission(tapStatus)
        }

        guard let tapFormat = HAL.value(tap, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription()),
              HAL.isFloat32PCM(tapFormat) else { throw .unsupportedFormat }
        if let rate = HAL.value(outputDevice, kAudioDevicePropertyNominalSampleRate, initial: Float64(0)),
           rate > 0, tapFormat.mSampleRate > 0, abs(rate - tapFormat.mSampleRate) > 1 {
            // Playing a tap at another nominal rate would shift pitch; leave the app untouched instead.
            throw .unsupportedFormat
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Nova App Volume",
            kAudioAggregateDeviceUIDKey: "com.limoncreatif.nova.volume." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true]],
        ]
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard aggregateStatus == noErr, device != kAudioObjectUnknown else { throw .hal(aggregateStatus) }

        let aggregateInputs = HAL.objectList(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).count
        let state = TapRenderState(tapBufferCount: max(1, aggregateInputs - deviceInputStreams), gain: gain,
                                   audible: audible, sampleRate: tapFormat.mSampleRate, equalizer: equalizer)
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil, makeRenderBlock(state, filters: TapFilterMemory()))
        guard procStatus == noErr, let proc else { throw .hal(procStatus) }
        // Volume taps start their IO only while the app outputs (`startIO`); meters exist only then.
        if !audible {
            let startStatus = AudioDeviceStart(device, proc)
            guard startStatus == noErr else { throw .hal(startStatus) }
        }
        return state
    }

    /// When the owner last asked the IO to run; nil while stopped (no device IO, no power assertion in coreaudiod).
    /// Owner only.
    private(set) var ioStartedAt: Date?
    private var stopped = false

    /// Starts the aggregate IO on the tap's own queue (a device start can take tens of milliseconds, never on
    /// the main thread). The filters and gain ramp begin fresh, so a restart never replays stale state.
    /// `failed` runs on that queue if the device refuses to start.
    func startIO(failed: @escaping @Sendable () -> Void) {
        guard ioStartedAt == nil, !stopped else { return }
        ioStartedAt = Date()
        state.clearDelivered()
        queue.async { [self] in
            guard aggregateID != kAudioObjectUnknown, let procID else { return }
            state.clearDelivered()
            state.requestFilterReset()
            state.currentGain = state.targetGain
            let status = AudioDeviceStart(aggregateID, procID)
            guard status != noErr else { return }
            Self.log.error("App volume IO start failed: \(status, privacy: .public)")
            failed()
        }
    }

    /// Stops the IO only; a silent tap keeps its app silent, an audible one lets it play on its own.
    func stopIO() {
        guard ioStartedAt != nil, !stopped else { return }
        ioStartedAt = nil
        queue.async { [self] in
            guard aggregateID != kAudioObjectUnknown, let procID else { return }
            AudioDeviceStop(aggregateID, procID)
            state.clearDelivered()
        }
    }

    /// Releases IO, device and tap on the tap's queue, after any pending start or stop. `wait` blocks until done
    /// (app termination only).
    func stop(wait: Bool = false) {
        guard !stopped else { return }
        stopped = true
        ioStartedAt = nil
        let work: @Sendable () -> Void = { [self] in
            Self.destroy(tap: tapID, device: aggregateID, proc: procID)
            procID = nil
            aggregateID = AudioObjectID(kAudioObjectUnknown)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        if wait { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    /// Stop first so the tapped app is unmuted, then release device and tap.
    private static func destroy(tap: AudioObjectID, device: AudioObjectID, proc: AudioDeviceIOProcID?) {
        if device != kAudioObjectUnknown, let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
    }

    /// Built outside any actor so the block carries no isolation checks onto the I/O thread.
    /// The block owns the filter memory; it is freed when the IOProc is destroyed.
    private nonisolated static func makeRenderBlock(_ state: TapRenderState, filters: TapFilterMemory) -> AudioDeviceIOBlock {
        { @Sendable _, input, _, output, _ in
            AppAudioTap.render(input: input, output: output, state: state, filters: filters)
        }
    }

    /// Real-time render: Float32 copy with a per-buffer gain ramp, the optional 3-band EQ (faded over one
    /// buffer when switched or moved) and a soft limiter when boosted or equalised, plus the raw tap's RMS for the meter. No allocation, locks
    /// or Swift concurrency.
    private nonisolated static func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>,
                                           state: TapRenderState, filters: TapFilterMemory) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        let firstTap = max(0, inputs.count - state.tapBufferCount)

        var inChannels = 0
        var inFrames = Int.max
        for index in firstTap..<inputs.count {
            let buffer = inputs[index]
            let channels = Int(buffer.mNumberChannels)
            guard channels > 0, buffer.mData != nil else { continue }
            inChannels += channels
            inFrames = min(inFrames, Int(buffer.mDataByteSize) / (4 * channels))
        }
        if inChannels == 0 { inFrames = 0 }
        var outChannels = 0
        for buffer in outputs { outChannels += Int(buffer.mNumberChannels) }

        state.markDelivered()
        let audible = state.audible
        if state.takeFilterReset() { filters.reset() }
        // A meter-only tap measures the app as it plays: unity gain, no EQ.
        let start = audible ? state.currentGain : 1
        let target = audible ? state.targetGain : 1
        let eq = audible ? filters.prepare(state.equalizerBands, sampleRate: state.sampleRate) : .off
        let filtering = eq.runs
        let limiting = filtering || max(start, target) > 1
        var sawSignal = false
        var energy: Float = 0
        var counted = 0
        var globalChannel = 0
        for buffer in outputs {
            let channels = Int(buffer.mNumberChannels)
            guard channels > 0, let raw = buffer.mData else { globalChannel += channels; continue }
            let out = raw.assumingMemoryBound(to: Float.self)
            let frames = Int(buffer.mDataByteSize) / (4 * channels)
            let step = frames > 0 ? (target - start) / Float(frames) : 0
            let fractionStep: Float = frames > 1 ? 1 / Float(frames - 1) : 1
            for channel in 0..<channels {
                let source = globalChannel + channel
                let filtered = filtering && source < TapFilterMemory.maxChannels
                // Mono output gets an average of the stereo tap; extra output channels stay silent.
                let mixDown = outChannels == 1 && inChannels >= 2
                let a = mixDown ? Self.channel(0, in: inputs, from: firstTap) : (source < inChannels ? Self.channel(source, in: inputs, from: firstTap) : nil)
                let b = mixDown ? Self.channel(1, in: inputs, from: firstTap) : nil
                if a != nil { counted += min(frames, inFrames) }
                for frame in 0..<frames {
                    var sample: Float = 0
                    if frame < inFrames, let a {
                        sample = a.base[frame * a.stride]
                        if let b { sample = (sample + b.base[frame * b.stride]) * 0.5 }
                    }
                    if sample != 0 { sawSignal = true }
                    // The meter shows the app's own level, before gain, EQ and limiter.
                    energy += sample * sample
                    sample *= start + step * Float(frame)
                    if filtered {
                        let fraction = frames > 1 ? Float(frame) * fractionStep : 1
                        sample = filters.process(sample, channel: source, transition: eq, fraction: fraction)
                    }
                    if limiting { sample = SoftLimiter.apply(sample) }
                    out[frame * channels + channel] = audible ? sample : 0
                }
            }
            globalChannel += channels
        }
        state.currentGain = target
        if counted > 0 { state.offerRMS((energy / Float(counted)).squareRoot()) }
        if sawSignal { state.markSignal() }
    }

    private nonisolated static func channel(_ index: Int, in inputs: UnsafeMutableAudioBufferListPointer,
                                            from first: Int) -> (base: UnsafeMutablePointer<Float>, stride: Int)? {
        var remaining = index
        for position in first..<inputs.count {
            let buffer = inputs[position]
            let channels = Int(buffer.mNumberChannels)
            guard channels > 0 else { continue }
            if remaining < channels {
                guard let data = buffer.mData else { return nil }
                return (data.assumingMemoryBound(to: Float.self) + remaining, channels)
            }
            remaining -= channels
        }
        return nil
    }
}
