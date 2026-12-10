import AVFoundation
import AudioToolbox
import CoreAudio
import OSLog

/// Plays the synthesized key sounds: one `AVAudioEngine` with a single source node that mixes pre-rendered
/// stereo clips (six variants per key class and phase) for the current pack. A key is one lock-free trigger
/// that the next render cycle picks up (`KeySoundVoices`), so it sounds within one IO buffer and never waits
/// for a player node to start.
/// The engine exists only while the module is on and stops after a typing pause, so an idle
/// keyboard keeps no audio device running; the next key starts it again. Graph and buffers are rebuilt
/// ahead of time (output or format change, new pack), so a key only ever pays the device start.
@MainActor final class KeySoundEngine {
    /// Replaced clips stay allocated at least this long, and until the render thread has provably moved past
    /// every frame a voice of theirs could read (`retiredReleasable`); a stopped device frees them at once.
    static let clipGrace: TimeInterval = 0.25
    /// The largest slice the render thread is asked for (AVAudioEngine's default maximum frames to render).
    static let maxRenderSlice = 4096
    /// About 11 ms at 48 kHz. The device IO buffer size is shared: the HAL runs the device at the smallest
    /// size any client asks for, so this request lowers it for every app on that output. It is made on the
    /// output unit and counts only while the engine runs; the idle stop withdraws it.
    static let ioBufferFrames: UInt32 = 512
    /// Long enough that ordinary typing pauses keep the device warm; short enough that it is not held all day.
    static let idleStop: TimeInterval = 20

    private static let log = Logger(subsystem: "com.limoncreatif.nova", category: "KeySound")

    /// A new pack's clips are built off the main thread; the old ones keep playing until they are swapped in.
    var pack: KeySoundPack = .tactile {
        didSet { if pack != oldValue { requestClips() } }
    }
    /// The early reflections; a change rebuilds the clips off the main thread like a new pack.
    var roomEcho = false {
        didSet { if roomEcho != oldValue { requestClips() } }
    }
    /// Linear mixer gain; the controller maps the slider through `KeySoundVolume` (a dB curve).
    var volume: Float = 0.5 {
        didSet { engine?.mainMixerNode.outputVolume = volume }
    }
    /// Nil follows the system default output.
    var outputDeviceUID: String? {
        didSet { if outputDeviceUID != oldValue { rebuild() } }
    }
    /// The picked output this engine actually plays on; nil while it follows (or fell back to) the default.
    private(set) var routedUID: String?
    /// Called after the graph was built or released, so the owner can watch for a missing output.
    var onRouteChange: (() -> Void)?
    /// The picked output was missing at build time and the engine fell back to the default.
    var isOnFallbackRoute: Bool { engine != nil && outputDeviceUID != nil && routedUID != outputDeviceUID }

    private var engine: AVAudioEngine?
    private var source: AVAudioSourceNode?
    private var voices: KeySoundVoices?
    private var format: AVAudioFormat?
    private var clips: KeySoundClips?
    private var retired: [(clips: KeySoundClips, at: TimeInterval, frame: Int)] = []
    /// The clip build in flight; a newer request or a synchronous build makes an older result stale.
    private var clipBuild: (pack: KeySoundPack, roomEcho: Bool, sampleRate: Double, generation: Int)?
    private var clipGeneration = 0
    private var lastPlay: TimeInterval = 0
    private var idleTask: Task<Void, Never>?
    private var configurationObserver: NSObjectProtocol?
    private var lastConfigurationRebuild: TimeInterval = -.infinity
    /// Wall time of the last cold start and buffer build, for the debug probe.
    private(set) var lastStartSeconds: TimeInterval?
    private(set) var lastBuildSeconds: TimeInterval?

    var isRunning: Bool { engine?.isRunning == true }

    /// Called when typing paused and the device was stopped.
    var onIdleStop: (() -> Void)?

    /// False when nothing could be scheduled (the engine did not start).
    @discardableResult func play(_ key: KeyClass, _ phase: KeyPhase) -> Bool {
        guard ensureRunning(), let voices, let variants = clips?.variants(key, phase), !variants.isEmpty else { return false }
        let clip = variants[min(variants.count - 1, KeySoundJitter.variant(unit: .random(in: 0..<1)))]
        guard voices.trigger(clip, gain: KeySoundJitter.volume(unit: .random(in: 0..<1))) else { return false }
        lastPlay = ProcessInfo.processInfo.systemUptime
        #if DEBUG
        probePlayCount &+= 1
        #endif
        if !retired.isEmpty { purgeRetired() }
        scheduleIdleStop()
        return true
    }

    /// Builds the graph without starting the device and the buffers off the main thread, so the first key pays
    /// only the device start.
    func prewarm() {
        if engine == nil { build() }
        requestClips()
    }

    /// The current pack's clips at the current rate are ready (or being played until a swap); for the probe.
    var hasCurrentClips: Bool { clips != nil && clipBuild == nil }

    /// Prewarms and waits (up to `timeout`) for the current pack's clips, so a preview sounds in the pack it names.
    func prepareCurrentClips(timeout: TimeInterval = 1) async {
        prewarm()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !hasCurrentClips, ProcessInfo.processInfo.systemUptime < deadline {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
        }
    }

    /// Rebuilds for the picked output once it is listed again.
    func rerouteIfReturned(availableUIDs: [String]) {
        guard engine != nil,
              KeySoundRouting.shouldReroute(savedUID: outputDeviceUID, routedUID: routedUID, availableUIDs: availableUIDs) else { return }
        rebuild()
    }

    /// Releases the graph and builds it again unstarted when it existed, so the next key only starts the device.
    /// The clips stay when the new output runs at the same sample rate.
    private func rebuild() {
        let wasBuilt = engine != nil
        teardown(keepClips: wasBuilt)
        if wasBuilt { prewarm() }
    }

    /// Stops the device only; the graph and buffers stay for a fast restart.
    func stopDevice() {
        idleTask?.cancel(); idleTask = nil
        haltDevice()
    }

    /// After `stop` the render thread no longer runs, so nothing can read retired clips.
    private func haltDevice() {
        engine?.stop()
        retired.removeAll()
    }

    /// Releases the engine, its device and every buffer.
    func teardown() { teardown(keepClips: false) }

    private func teardown(keepClips: Bool) {
        idleTask?.cancel(); idleTask = nil
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        haltDevice()
        engine = nil
        source = nil; voices = nil; format = nil
        if !keepClips { clips = nil }
        clipBuild = nil
        clipGeneration += 1
        routedUID = nil
        onRouteChange?()
    }

    // MARK: Building

    @discardableResult func ensureRunning() -> Bool {
        if engine == nil { build() }
        guard let engine, let format else { return false }
        // Only a key with no clips at all builds on the main thread; otherwise the background build finishes.
        if clips == nil { makeClipsNow(format: format) }
        if !engine.isRunning {
            let started = ProcessInfo.processInfo.systemUptime
            // The render thread is stopped: clips may have been freed meanwhile, so nothing queued or playing
            // survives, but a key queued after this start does.
            voices?.reset()
            retired.removeAll()
            do {
                try engine.start()
            } catch {
                Self.log.notice("Key sound engine did not start: \(String(describing: error), privacy: .public)")
                teardown()
                return false
            }
            lastStartSeconds = ProcessInfo.processInfo.systemUptime - started
        }
        return true
    }

    private func build() {
        let engine = AVAudioEngine()
        var routed: String?
        if let unit = engine.outputNode.audioUnit {
            if let uid = outputDeviceUID, var device = Self.deviceID(uid: uid),
               AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &device, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr {
                routed = uid
            }
            // A missing or refused size keeps the device's own; only latency changes. Applied when the unit starts IO.
            var frames = Self.ioBufferFrames
            AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0,
                                 &frames, UInt32(MemoryLayout<UInt32>.size))
        }
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard let format = AVAudioFormat(standardFormatWithSampleRate: hardwareRate > 0 ? hardwareRate : 48_000, channels: 2) else { return }
        let voices = KeySoundVoices()
        let source = AVAudioSourceNode(format: format, renderBlock: KeySoundVoices.renderBlock(voices))
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()
        // A device or format change stops the engine; the graph is rebuilt for the new output right away
        // (unstarted), not by the next key.
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                       object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configurationChanged() }
        }
        self.engine = engine
        self.format = format
        self.source = source
        self.voices = voices
        // Clips kept across a rebuild play only at the rate they were rendered for (the render thread is stopped).
        if let clips, clips.sampleRate != format.sampleRate { self.clips = nil }
        routedUID = routed
        onRouteChange?()
    }

    /// A device that keeps changing (a flapping link) gets at most one rebuild a second; otherwise the next key builds.
    private func configurationChanged() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastConfigurationRebuild < 1 { teardown(); return }
        lastConfigurationRebuild = now
        rebuild()
    }

    /// The IO buffer size the output unit reports, for the debug probe.
    var ioBufferFrameSize: UInt32? {
        guard let unit = engine?.outputNode.audioUnit else { return nil }
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioUnitGetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, &size) == noErr ? frames : nil
    }

    /// Fallback for a key that finds no clips at all: builds on the main thread and drops any build in flight.
    private func makeClipsNow(format: AVAudioFormat) {
        let started = ProcessInfo.processInfo.systemUptime
        clipGeneration += 1
        clipBuild = nil
        clips = KeySoundClips(pack: pack, roomEcho: roomEcho, sampleRate: format.sampleRate)
        lastBuildSeconds = ProcessInfo.processInfo.systemUptime - started
    }

    /// Builds the current pack's clips at the graph's rate in a detached task and swaps them in on the main
    /// actor; nothing to do when they exist or are already being built. Needs a built graph (its rate).
    private func requestClips() {
        guard let format else {
            // No graph: the render thread is stopped, so stale clips can go now.
            if let clips, clips.pack != pack || clips.roomEcho != roomEcho { self.clips = nil }
            return
        }
        let pack = self.pack, roomEcho = self.roomEcho, rate = format.sampleRate
        if let clips, clips.pack == pack, clips.roomEcho == roomEcho, clips.sampleRate == rate { clipBuild = nil; clipGeneration += 1; return }
        if let clipBuild, clipBuild.pack == pack, clipBuild.roomEcho == roomEcho, clipBuild.sampleRate == rate { return }
        clipGeneration += 1
        let generation = clipGeneration
        clipBuild = (pack, roomEcho, rate, generation)
        Task.detached(priority: .userInitiated) { [weak self] in
            let started = ProcessInfo.processInfo.systemUptime
            let built = KeySoundClips(pack: pack, roomEcho: roomEcho, sampleRate: rate)
            let seconds = ProcessInfo.processInfo.systemUptime - started
            await self?.install(built, generation: generation, seconds: seconds)
        }
    }

    private func install(_ built: KeySoundClips, generation: Int, seconds: TimeInterval) {
        guard generation == clipGeneration, built.pack == pack, built.roomEcho == roomEcho, built.sampleRate == format?.sampleRate else { return }
        clipBuild = nil
        if let old = clips { retire(old) }
        clips = built
        lastBuildSeconds = seconds
    }

    /// Replaced clips stop being used for new keys; voices still playing them finish first. With the device
    /// stopped nothing can read them, so they go at once.
    private func retire(_ old: KeySoundClips) {
        purgeRetired()
        guard engine?.isRunning == true, let voices else { return }
        retired.append((old, ProcessInfo.processInfo.systemUptime, voices.renderedFrames))
    }

    /// Frees retired clips the render thread can no longer reach: a key queued before the swap starts in the
    /// cycle after the one in progress, then plays at most `maxFrames`. A stalled IO thread keeps them.
    private func purgeRetired() {
        guard let voices else { retired.removeAll(); return }
        let now = ProcessInfo.processInfo.systemUptime, frame = voices.renderedFrames
        retired.removeAll {
            now - $0.at >= Self.clipGrace && frame - $0.frame >= $0.clips.maxFrames + 2 * Self.maxRenderSlice
        }
    }

    /// A non-interleaved buffer of `format` (one or two channels; a mono format gets the left channel).
    static func buffer(_ render: KeySoundRender, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = render.frameCount
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channels = buffer.floatChannelData else { return nil }
        for (index, samples) in [render.left, render.right].prefix(Int(format.channelCount)).enumerated() {
            samples.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                channels[index].update(from: base, count: count)
            }
        }
        buffer.frameLength = AVAudioFrameCount(count)
        return buffer
    }

    // MARK: Idle

    /// One waiting task, not one per key: it re-arms for the remaining time until typing has paused.
    private func scheduleIdleStop() {
        guard idleTask == nil else { return }
        idleTask = Task { @MainActor [weak self] in
            var wait = Self.idleStop
            while true {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                guard let self else { return }
                let idle = ProcessInfo.processInfo.systemUptime - self.lastPlay
                if idle >= Self.idleStop {
                    self.idleTask = nil
                    self.haltDevice()
                    self.onIdleStop?()
                    return
                }
                wait = Self.idleStop - idle
            }
        }
    }

    #if DEBUG
    /// Sounds actually triggered, for the debug probe's one-press-one-sound check.
    private(set) var probePlayCount = 0
    /// The live mixer, for the debug probe's output meter.
    var probeMixer: AVAudioMixerNode? { engine?.mainMixerNode }
    #endif

    // MARK: Devices

    /// Documented UID lookup (`kAudioHardwarePropertyTranslateUIDToDevice`); nil when the device is gone.
    static func deviceID(uid: String) -> AudioDeviceID? {
        var address = HAL.address(kAudioHardwarePropertyTranslateUIDToDevice)
        var qualifier = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &qualifier) { pointer in
            AudioObjectGetPropertyData(HAL.system, &address, UInt32(MemoryLayout<CFString>.size), pointer, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }
}
