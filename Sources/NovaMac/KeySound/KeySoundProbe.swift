#if DEBUG
import AVFoundation
import AppKit
import SwiftUI

/// Debug-only check: `Nova --keysound-probe [folder]` renders every pack's buffers to WAV files, prints
/// peak, RMS and duration for each, measures the engine's cold and warm start with the mixer at zero
/// (nothing is heard), plays synthetic keys through the real controller path at a low volume and checks the
/// mixer output, renders the settings page in light and dark, and quits. No key listener is installed.
@MainActor enum KeySoundProbe {
    static var requested: Bool { CommandLine.arguments.contains("--keysound-probe") }

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let index = CommandLine.arguments.firstIndex(of: "--keysound-probe").map { $0 + 1 }
        let parent = index.flatMap { $0 < CommandLine.arguments.count ? URL(fileURLWithPath: CommandLine.arguments[$0], isDirectory: true) : nil }
            ?? FileManager.default.temporaryDirectory
        let folder = parent.appendingPathComponent("NovaKeySound-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("folder:", folder.path)
        Task { @MainActor in
            var failures = renderSounds(into: folder)
            failures += await measureEngine()
            failures += await measureController()
            failures += await measureSingleSound()
            await renderSettings(into: folder)
            print(failures == 0 ? "KEYSOUND OK" : "KEYSOUND FAILED \(failures)")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static func renderSounds(into folder: URL) -> Int {
        let rate = 48_000.0
        var failures = 0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return 1 }
        let started = ProcessInfo.processInfo.systemUptime
        var written = 0
        for pack in KeySoundPack.allCases {
            for key in KeyClass.allCases {
                for phase in KeyPhase.allCases {
                    for variant in 0..<KeySoundJitter.variantCount {
                        let render = KeySoundSynthesis.render(pack: pack, key: key, phase: phase, variant: variant, sampleRate: rate)
                        let mono = render.mono
                        let peak = render.peak
                        let rms = (mono.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(1, mono.count))).squareRoot()
                        let duration = Double(render.frameCount) / rate
                        let ok = peak <= KeySoundSynthesis.peak + 0.0001 && rms > 0.003 && KeySoundSynthesis.durationRange.contains(duration)
                            && render.left.last == 0 && render.right.last == 0
                        if !ok { failures += 1 }
                        let name = "\(pack.rawValue)-\(key.rawValue)-\(phase.rawValue)-\(variant)"
                        // One line per class and phase; every variant is still checked and written.
                        if variant == 0 || !ok {
                            print(ok ? "PASS" : "FAIL", name, String(format: "peak=%.1fdBFS rms=%.3f duration=%.1fms centroid=%.0fHz",
                                                                    20 * log10(Double(peak)), rms, duration * 1000,
                                                                    KeySoundAnalysis.spectralCentroid(mono, sampleRate: rate)))
                        }
                        guard let buffer = KeySoundEngine.buffer(render, format: format) else { failures += 1; continue }
                        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
                        do {
                            let file = try AVAudioFile(forWriting: folder.appendingPathComponent(name + ".wav"), settings: settings,
                                                       commonFormat: .pcmFormatFloat32, interleaved: false)
                            try file.write(from: buffer)
                            written += 1
                        } catch {
                            print("FAIL wav", name, String(describing: error)); failures += 1
                        }
                    }
                }
            }
        }
        print(String(format: "rendered and wrote %d WAV files in %.1f ms", written, (ProcessInfo.processInfo.systemUptime - started) * 1000))
        // The packs must differ in tone, not only in level: spectral centroid of a normal press, averaged over variants.
        var centroids: [KeySoundPack: Double] = [:]
        for pack in KeySoundPack.allCases {
            let values = (0..<KeySoundJitter.variantCount).map { variant in
                KeySoundAnalysis.spectralCentroid(KeySoundSynthesis.render(pack: pack, key: .normal, phase: .down, variant: variant,
                                                                           sampleRate: rate).mono, sampleRate: rate)
            }
            centroids[pack] = values.reduce(0, +) / Double(values.count)
            let release = KeySoundAnalysis.spectralCentroid(KeySoundSynthesis.render(pack: pack, key: .normal, phase: .up, variant: 0,
                                                                                     sampleRate: rate).mono, sampleRate: rate)
            let space = KeySoundAnalysis.spectralCentroid(KeySoundSynthesis.render(pack: pack, key: .space, phase: .down, variant: 0,
                                                                                   sampleRate: rate).mono, sampleRate: rate)
            print(String(format: "centroid %@: press=%.0fHz (min %.0f max %.0f) release=%.0fHz space=%.0fHz", pack.rawValue,
                         centroids[pack] ?? 0, values.min() ?? 0, values.max() ?? 0, release, space))
        }
        let ordered = (centroids[.linear] ?? 0) < (centroids[.tactile] ?? 0) && (centroids[.tactile] ?? 0) < (centroids[.clicky] ?? 0)
            && (centroids[.linear] ?? 0) < (centroids[.typewriter] ?? 0)
        if !ordered { failures += 1 }
        print(ordered ? "PASS" : "FAIL", "centroid order thock < tactile < clicky, thock < typewriter")
        // Modifiers: a quieter, lower click than a letter in every pack.
        for pack in KeySoundPack.allCases {
            let letter = KeySoundSynthesis.render(pack: pack, key: .normal, phase: .down, variant: 0, sampleRate: rate)
            let modifier = KeySoundSynthesis.render(pack: pack, key: .modifier, phase: .down, variant: 0, sampleRate: rate)
            let letterCentroid = KeySoundAnalysis.spectralCentroid(letter.mono, sampleRate: rate)
            let modifierCentroid = KeySoundAnalysis.spectralCentroid(modifier.mono, sampleRate: rate)
            let ok = modifier.peak < 0.6 * letter.peak && modifierCentroid < letterCentroid
            if !ok { failures += 1 }
            print(ok ? "PASS" : "FAIL", String(format: "modifier %@: peak %.1f dB under the letter, centroid %.0f < %.0f Hz", pack.rawValue,
                                              20 * log10(Double(letter.peak / max(modifier.peak, 1e-6))), modifierCentroid, letterCentroid))
        }
        // One press, one sound: distinct transients (strikes closer than the fusion window count once) and the
        // press/release level for every pack; the dry press of each key class has one dominant onset.
        for pack in KeySoundPack.allCases {
            var counts: [String] = []
            for key in KeyClass.allCases {
                for phase in KeyPhase.allCases {
                    let render = KeySoundSynthesis.render(pack: pack, key: key, phase: phase, variant: 0, sampleRate: rate)
                    let onsets = KeySoundAnalysis.onsets(render.mono, sampleRate: rate)
                    counts.append("\(key.rawValue).\(phase.rawValue)=\(onsets.count)")
                    let second = onsets.dropFirst().map(\.level).max() ?? 0
                    let single = onsets.count == 1 || (onsets.first?.level ?? 0) >= 4 * second
                    if phase == .down, !single {
                        failures += 1
                        print("FAIL onsets", pack.rawValue, key.rawValue, onsets.map { String(format: "%.1fms@%.2f", $0.time * 1000, $0.level) }.joined(separator: " "))
                    }
                }
            }
            let press = KeySoundSynthesis.level(key: .normal, phase: .down), release = KeySoundSynthesis.level(key: .normal, phase: .up)
            print("onsets \(pack.rawValue):", counts.joined(separator: " "),
                  String(format: "press/release level %.2f/%.2f (%.1f dB)", press, release, 20 * log10(Double(press / release))))
        }
        for key in KeyClass.allCases {
            let worst = (0..<KeySoundJitter.variantCount).map { variant in
                KeySoundAnalysis.onsets(KeySoundSynthesis.render(pack: .typewriter, key: key, phase: .down, variant: variant, sampleRate: rate).mono,
                                        sampleRate: rate).count
            }.max() ?? 0
            let ok = worst == 1
            if !ok { failures += 1 }
            print(ok ? "PASS" : "FAIL", "typewriter \(key.rawValue) press: one onset in every variant (max \(worst))")
        }
        let wet = KeySoundSynthesis.render(pack: .typewriter, key: .normal, phase: .down, variant: 0, sampleRate: rate, roomEcho: true)
        let dry = KeySoundSynthesis.render(pack: .typewriter, key: .normal, phase: .down, variant: 0, sampleRate: rate)
        let roomOK = wet != dry && dry.left == dry.right
        if !roomOK { failures += 1 }
        print(roomOK ? "PASS" : "FAIL", "room echo only when asked; dry center key is identical on both sides")
        let curve = [0.1, 0.25, 0.5, 0.75, 1].map { String(format: "%.0f%%=%.1fdB", $0 * 100, 20 * log10(Double(KeySoundVolume.gain($0)))) }
        print("volume curve:", curve.joined(separator: " "))
        return failures
    }

    /// Cold start builds the graph and buffers; warm starts follow the idle stop. The mixer stays at zero.
    private static func measureEngine() async -> Int {
        let engine = KeySoundEngine()
        engine.volume = 0
        let cold = ProcessInfo.processInfo.systemUptime
        guard engine.ensureRunning() else { print("FAIL engine start"); return 1 }
        let coldTotal = ProcessInfo.processInfo.systemUptime - cold
        print(String(format: "engine cold: total=%.1fms buffers=%.1fms start=%.1fms", coldTotal * 1000,
                     (engine.lastBuildSeconds ?? 0) * 1000, (engine.lastStartSeconds ?? 0) * 1000))
        print("engine io buffer frames:", engine.ioBufferFrameSize.map(String.init) ?? "unknown",
              "requested:", KeySoundEngine.ioBufferFrames, "idle stop s:", Int(KeySoundEngine.idleStop))
        engine.play(.normal, .down)
        var warm: [Double] = []
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(300))
            engine.stopDevice()
            try? await Task.sleep(for: .milliseconds(200))
            let start = ProcessInfo.processInfo.systemUptime
            guard engine.ensureRunning() else { print("FAIL engine restart"); return 1 }
            warm.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            engine.play(.space, .down)
        }
        print("engine warm restarts ms:", warm.map { String(format: "%.1f", $0) }.joined(separator: " "))
        engine.teardown()
        // Overlapping voices bend under ±1: linear up to the knee, monotonic, odd, bounded.
        let samples = stride(from: Float(0), through: 8, by: 0.01).map(KeySoundVoices.softClip)
        let bendOK = KeySoundVoices.softClip(KeySoundSynthesis.peak) == KeySoundSynthesis.peak
            && zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 } && samples.allSatisfy { $0 < 1 }
            && KeySoundVoices.softClip(-1.4) == -KeySoundVoices.softClip(1.4)
        print(bendOK ? "PASS" : "FAIL", String(format: "mix soft clip: 1.0→%.3f 1.4→%.3f 2.0→%.3f", KeySoundVoices.softClip(1),
                                              KeySoundVoices.softClip(1.4), KeySoundVoices.softClip(2)))
        return bendOK ? 0 : 1
    }

    /// Sums squares of what the main mixer outputs; filled on the render tap thread.
    final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var sum: Double = 0
        private var count = 0
        private var armed = false
        private var firstSignal: AVAudioFramePosition?

        func add(_ buffer: AVAudioPCMBuffer, when: AVAudioTime) {
            guard let data = buffer.floatChannelData else { return }
            var local: Double = 0
            var first: Int?
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) {
                    let value = Double(data[channel][frame]); local += value * value
                    if abs(value) > 1e-9, first.map({ frame < $0 }) ?? true { first = frame }
                }
            }
            lock.lock()
            sum += local; count += Int(buffer.frameLength) * Int(buffer.format.channelCount)
            if armed, firstSignal == nil, let first, when.isSampleTimeValid { firstSignal = when.sampleTime + AVAudioFramePosition(first) }
            lock.unlock()
        }

        /// Starts watching for the first non-silent sample (in the mixer's sample timeline).
        func arm() { lock.lock(); armed = true; firstSignal = nil; lock.unlock() }

        func takeFirstSignal() -> AVAudioFramePosition? {
            lock.lock(); defer { armed = false; firstSignal = nil; lock.unlock() }
            return firstSignal
        }

        func take() -> (rms: Double, samples: Int) {
            lock.lock(); defer { sum = 0; count = 0; lock.unlock() }
            return (count > 0 ? (sum / Double(count)).squareRoot() : 0, count)
        }
    }

    nonisolated private static func meterBlock(_ meter: Meter) -> AVAudioNodeTapBlock { { buffer, when in meter.add(buffer, when: when) } }

    /// The real controller path (`receive` → filter → rules → engine) with synthetic keys and no listener, on the
    /// default output at a low volume: about a second of typing, then the same after each of three idle stops.
    /// The main mixer's output must carry signal every round.
    private static func measureController() async -> Int {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaKeySoundPath-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
        defer { store.stopProviders() }
        // Presses and releases both sound here, so the tally counts every event.
        store.updateKeySoundPreferences(KeySoundPreferences(enabled: true, pack: .tactile, volume: 0.3,
                                                            muteDuringCalls: false, respectQuietHours: false, pressOnly: false))
        let controller = KeySoundController.shared
        controller.startSynthetic(store: store)
        defer { controller.stopSynthetic() }
        let engine = controller.probeEngine
        guard let mixer = engine.probeMixer else { print("FAIL path: no engine graph"); return 1 }
        // Clips are built off the main thread; the path rounds start once they are in.
        await engine.prepareCurrentClips(timeout: 3)
        guard engine.hasCurrentClips else { print("FAIL path: clips not built in the background"); return 1 }
        print(String(format: "background clip build: %.1f ms", (engine.lastBuildSeconds ?? 0) * 1000))
        let meter = Meter()
        mixer.installTap(onBus: 0, bufferSize: 1024, format: nil, block: meterBlock(meter))
        defer { mixer.removeTap(onBus: 0) }
        var failures = 0
        for round in 0..<4 {
            _ = meter.take()
            for index in 0..<8 {
                let key: KeyClass = index == 5 ? .space : .normal
                controller.receive(key, .down, isRepeat: false)
                try? await Task.sleep(for: .milliseconds(60))
                controller.receive(key, .up, isRepeat: false)
                try? await Task.sleep(for: .milliseconds(60))
            }
            // Auto-repeat never sounds.
            controller.receive(.normal, .down, isRepeat: true)
            try? await Task.sleep(for: .milliseconds(150))
            let level = meter.take()
            let ok = engine.isRunning && level.rms > 0.0005 && level.samples > 0
            if !ok { failures += 1 }
            print(ok ? "PASS" : "FAIL", "path round \(round)", "running=\(engine.isRunning)",
                  String(format: "rms=%.5f samples=%d", level.rms, level.samples))
            engine.stopDevice()
            try? await Task.sleep(for: .milliseconds(250))
        }
        failures += await measureLatency(controller: controller, mixer: mixer, meter: meter)
        let tally = controller.probeTally
        let counted = tally.received == 4 * 17 + 14 && tally.filtered == 4 && tally.played == 4 * 16 + 14 && tally.failed == 0
        if !counted { failures += 1 }
        print(counted ? "PASS" : "FAIL", "path tally", tally.summary)
        return failures
    }

    /// One key press is one press sound and one release sound, the settings test is one press, and modifier keys
    /// stay silent and unlistened while their option is off. Synthetic keys through the real controller.
    private static func measureSingleSound() async -> Int {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaKeySoundOnce-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
        defer { store.stopProviders() }
        var base = KeySoundPreferences(enabled: true, pack: .linear, volume: 0.2, muteDuringCalls: false, respectQuietHours: false)
        base.pressOnly = false
        store.updateKeySoundPreferences(base)
        let controller = KeySoundController.shared
        var failures = 0
        func check(_ ok: Bool, _ label: String) {
            if !ok { failures += 1 }
            print(ok ? "PASS" : "FAIL", label)
        }
        let flags = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        let ups = CGEventMask(1 << CGEventType.keyUp.rawValue)
        check(KeyEventListener.tapMask(modifiers: false, releases: true) & flags == 0
              && KeyEventListener.tapMask(modifiers: true, releases: true) & flags != 0
              && !KeyEventListener.monitorMask(modifiers: false, releases: true).contains(.flagsChanged)
              && KeyEventListener.monitorMask(modifiers: true, releases: true).contains(.flagsChanged),
              "modifier changes are listened to only with the option on")
        check(KeyEventListener.tapMask(modifiers: false, releases: false) & ups == 0
              && KeyEventListener.tapMask(modifiers: false, releases: true) & ups != 0
              && !KeyEventListener.monitorMask(modifiers: true, releases: false).contains(.keyUp),
              "key releases are listened to only without press only")
        let defaults = KeySoundPreferences()
        check(!defaults.modifierSounds && defaults.pressOnly && !defaults.roomEcho, "defaults: modifiers off, press only on, room echo off")

        controller.startSynthetic(store: store)
        let engine = controller.probeEngine
        await engine.prepareCurrentClips(timeout: 3)
        var before = engine.probePlayCount
        controller.receive(.normal, .down, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(60))
        controller.receive(.normal, .up, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(60))
        check(engine.probePlayCount - before == 2, "one key: one press and one release sound (\(engine.probePlayCount - before))")
        before = engine.probePlayCount
        controller.receive(.modifier, .down, isRepeat: false)
        controller.receive(.modifier, .up, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(60))
        check(engine.probePlayCount == before, "modifier silent with the option off")
        before = engine.probePlayCount
        controller.test()
        try? await Task.sleep(for: .milliseconds(250))
        check(engine.probePlayCount - before == 2, "test button: one press (\(engine.probePlayCount - before) sounds)")
        controller.stopSynthetic()

        var withModifiers = base
        withModifiers.modifierSounds = true
        store.updateKeySoundPreferences(withModifiers)
        controller.startSynthetic(store: store)
        await engine.prepareCurrentClips(timeout: 3)
        before = engine.probePlayCount
        controller.receive(.modifier, .down, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(60))
        controller.receive(.modifier, .up, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(60))
        check(engine.probePlayCount - before == 2, "modifier clicks with the option on")
        controller.stopSynthetic()

        // Press only (the default): every key, modifier included, is exactly one sound; the test is one press.
        for pack in KeySoundPack.allCases {
            var pressOnly = KeySoundPreferences(enabled: true, pack: pack, volume: 0.2, muteDuringCalls: false,
                                                respectQuietHours: false, modifierSounds: true)
            pressOnly.pressOnly = true
            store.updateKeySoundPreferences(pressOnly)
            controller.startSynthetic(store: store)
            await engine.prepareCurrentClips(timeout: 3)
            before = engine.probePlayCount
            let keys: [KeyClass] = [.normal, .space, .returnKey, .delete, .modifier, .normal]
            for key in keys {
                controller.receive(key, .down, isRepeat: false)
                try? await Task.sleep(for: .milliseconds(30))
                controller.receive(key, .up, isRepeat: false)
                try? await Task.sleep(for: .milliseconds(30))
            }
            let plays = engine.probePlayCount - before
            check(plays == keys.count, "press only \(pack.rawValue): \(keys.count) keys → \(plays) sounds")
            before = engine.probePlayCount
            controller.test()
            try? await Task.sleep(for: .milliseconds(250))
            check(engine.probePlayCount - before == 1, "press only \(pack.rawValue): test is one sound (\(engine.probePlayCount - before))")
            controller.stopSynthetic()
        }

        // The "Nova off" window silences keys and the test, counts them as paused, and ends on a second tap.
        controller.startSynthetic(store: store)
        await engine.prepareCurrentClips(timeout: 3)
        controller.togglePause()
        let countdown = controller.pauseRemaining
        before = engine.probePlayCount
        controller.receive(.normal, .down, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(30))
        controller.test()
        try? await Task.sleep(for: .milliseconds(60))
        let pausedPlays = engine.probePlayCount - before
        let pausedResult = controller.testResult
        let pausedCount = controller.probeTally.muted[.paused] ?? 0
        controller.togglePause()
        let cleared = controller.pauseRemaining
        controller.receive(.normal, .down, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(30))
        check(countdown == Int(KeySoundPause.duration) && pausedPlays == 0 && pausedResult == .muted(.paused) && pausedCount == 1
              && cleared == 0 && engine.probePlayCount - before == 1,
              "Nova off: countdown \(countdown) s, \(pausedPlays) sounds while off, resumes on tap")
        controller.stopSynthetic()
        return failures
    }

    /// A key on a running engine must sound in the next render cycle: the first non-silent mixer sample may be at
    /// most one IO buffer after the start of the mixer's last render before the key. Spaced keys, so each starts
    /// from silence. The first key after an idle stop also pays the device start, measured separately.
    private static func measureLatency(controller: KeySoundController, mixer: AVAudioMixerNode, meter: Meter) async -> Int {
        let engine = controller.probeEngine
        guard engine.ensureRunning() else { print("FAIL latency: engine"); return 1 }
        let ioFrames = AVAudioFramePosition(engine.ioBufferFrameSize ?? KeySoundEngine.ioBufferFrames)
        let rate = mixer.outputFormat(forBus: 0).sampleRate
        try? await Task.sleep(for: .milliseconds(300))
        var delays: [AVAudioFramePosition] = []
        var failures = 0
        for _ in 0..<6 {
            meter.arm()
            let rendered = mixer.lastRenderTime
            controller.receive(.normal, .down, isRepeat: false)
            try? await Task.sleep(for: .milliseconds(250))
            controller.receive(.normal, .up, isRepeat: false)
            guard let first = meter.takeFirstSignal(), let rendered, rendered.isSampleTimeValid else {
                print("FAIL latency: no signal"); failures += 1; continue
            }
            delays.append(first - rendered.sampleTime)
            try? await Task.sleep(for: .milliseconds(250))
        }
        // The cycle after `rendered` starts one IO buffer later; the key must already sound in it.
        let worst = delays.max() ?? .max
        let ok = failures == 0 && worst <= ioFrames
        if !ok { failures += 1 }
        print(ok ? "PASS" : "FAIL", "key to first sample (frames after the last render before the key):", delays.map(String.init).joined(separator: " "),
              String(format: "io=%lld frames (%.1f ms) worst=%.1f ms", ioFrames, Double(ioFrames) / rate * 1000, Double(worst) / rate * 1000))
        engine.stopDevice()
        try? await Task.sleep(for: .milliseconds(250))
        // The key that starts the device must itself sound (not only the keys after it): one press, metered alone.
        _ = meter.take()
        let cold = ProcessInfo.processInfo.systemUptime
        controller.receive(.normal, .down, isRepeat: false)
        let handled = ProcessInfo.processInfo.systemUptime - cold
        try? await Task.sleep(for: .milliseconds(150))
        let firstKey = meter.take()
        let firstOK = engine.isRunning && firstKey.rms > 0.0005
        if !firstOK { failures += 1 }
        print(firstOK ? "PASS" : "FAIL", String(format: "first key after idle stop sounds: rms=%.5f samples=%d device start %.1f ms (handled in %.1f ms)",
                                               firstKey.rms, firstKey.samples, (engine.lastStartSeconds ?? 0) * 1000, handled * 1000))
        controller.receive(.normal, .up, isRepeat: false)
        try? await Task.sleep(for: .milliseconds(150))
        return failures
    }

    private static func renderSettings(into folder: URL) async {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaKeySoundProbe-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
        store.setLanguage(.tr)
        store.updateKeySoundPreferences(KeySoundPreferences(enabled: true, pack: .clicky, volume: 0.6,
                                                            excludedBundleIDs: ["com.apple.Terminal", "com.apple.FaceTime", "com.example.missing"]))
        OutputDeviceController.shared.galleryReadOnce()
        var withCalls = store.document.keySound
        withCalls.muteDuringCalls = true
        store.updateKeySoundPreferences(withCalls)
        KeySoundController.shared.attachProbeStore(store)
        PrivacyIndicators.shared.galleryFixture(microphone: true, camera: false, callApp: "com.apple.FaceTime")
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = KeySoundSettingsView(store: store).environment(\.locale, store.locale).frame(width: 640, height: 720)
            let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 640, height: 720),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            let hosting = NSHostingView(rootView: view)
            hosting.frame = CGRect(x: 0, y: 0, width: 640, height: 720)
            window.contentView = hosting
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.5))
            hosting.layoutSubtreeIfNeeded()
            if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                let url = folder.appendingPathComponent("keysound-settings-\(name).png")
                try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
                print("png:", url.path)
            }
            window.orderOut(nil)
            window.close()
        }
        KeySoundController.shared.attachProbeStore(nil)
        store.stopProviders()
    }
}
#endif
