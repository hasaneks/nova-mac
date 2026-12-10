import AVFoundation
import Synchronization

/// One pack's pre-rendered stereo clips in memory the render thread can read without locks or allocation.
/// Immutable after init; freed only when no voice can still point into it (see `KeySoundEngine.retire`).
final class KeySoundClips: @unchecked Sendable {
    struct Clip {
        let left: UnsafePointer<Float>
        let right: UnsafePointer<Float>
        let count: Int
    }

    let pack: KeySoundPack
    let roomEcho: Bool
    let sampleRate: Double
    /// The longest clip, in frames: no voice reads these clips longer than this after it starts.
    private(set) var maxFrames = 0
    private let storage: UnsafeMutablePointer<Float>
    private var clips: [String: [Clip]] = [:]

    /// Pure computation; safe off the main thread.
    init(pack: KeySoundPack, roomEcho: Bool, sampleRate: Double) {
        self.pack = pack
        self.roomEcho = roomEcho
        self.sampleRate = sampleRate
        var renders: [(String, [KeySoundRender])] = []
        for key in KeyClass.allCases {
            for phase in KeyPhase.allCases {
                renders.append((Self.slot(key, phase), (0..<KeySoundJitter.variantCount).map {
                    KeySoundSynthesis.render(pack: pack, key: key, phase: phase, variant: $0, sampleRate: sampleRate, roomEcho: roomEcho)
                }))
            }
        }
        let total = renders.reduce(0) { $0 + $1.1.reduce(0) { $0 + 2 * $1.frameCount } }
        storage = .allocate(capacity: max(1, total))
        var offset = 0
        for (slot, variants) in renders {
            clips[slot] = variants.compactMap { render in
                let count = render.frameCount
                guard count > 0 else { return nil }
                let left = storage + offset, right = storage + offset + count
                render.left.withUnsafeBufferPointer { left.update(from: $0.baseAddress!, count: count) }
                render.right.withUnsafeBufferPointer { right.update(from: $0.baseAddress!, count: count) }
                offset += 2 * count
                maxFrames = max(maxFrames, count)
                return Clip(left: UnsafePointer(left), right: UnsafePointer(right), count: count)
            }
        }
    }

    deinit { storage.deallocate() }

    /// Main thread only.
    func variants(_ key: KeyClass, _ phase: KeyPhase) -> [Clip] { clips[Self.slot(key, phase)] ?? [] }

    private static func slot(_ key: KeyClass, _ phase: KeyPhase) -> String { key.rawValue + "." + phase.rawValue }
}

/// The real-time side of the keyboard sound: a single-producer ring of key triggers (main thread → render
/// thread) and a fixed set of voices mixed in the source node's render block. A key costs one ring write; the
/// render cycle that follows picks it up, so a key always sounds within one IO buffer, with no node to start.
final class KeySoundVoices: @unchecked Sendable {
    struct Trigger {
        var left: UnsafePointer<Float>
        var right: UnsafePointer<Float>
        var count: Int
        var gain: Float
    }

    private struct Voice {
        var trigger: Trigger
        var position: Int
    }

    static let ringCapacity = 64
    static let maxVoices = 16

    private let ring: UnsafeMutablePointer<Trigger>
    /// Written by the main thread only.
    private let head = Atomic<Int>(0)
    /// Written by the render thread only (and by `reset` while it is stopped).
    private let tail = Atomic<Int>(0)
    /// Frames rendered so far; written by the render thread at the end of each cycle. The engine frees retired
    /// clips only once this has advanced past every frame a voice of theirs could still read.
    private let rendered = Atomic<Int>(0)
    /// Render thread only (and `reset` while it is stopped).
    private let voices: UnsafeMutablePointer<Voice>
    private var voiceCount = 0

    init() {
        ring = .allocate(capacity: Self.ringCapacity)
        voices = .allocate(capacity: Self.maxVoices)
    }

    deinit {
        ring.deallocate()
        voices.deallocate()
    }

    /// Main thread. False when the ring is full (the render thread is not running).
    @discardableResult func trigger(_ clip: KeySoundClips.Clip, gain: Float) -> Bool {
        let h = head.load(ordering: .relaxed)
        guard h - tail.load(ordering: .acquiring) < Self.ringCapacity else { return false }
        ring[h % Self.ringCapacity] = Trigger(left: clip.left, right: clip.right, count: clip.count, gain: gain)
        head.store(h + 1, ordering: .releasing)
        return true
    }

    /// Main thread, only while the render thread is stopped (before a device start): voices and queued keys may
    /// point into clips freed while it was stopped. Synchronous, so a key queued right after the start survives.
    func reset() {
        voiceCount = 0
        tail.store(head.load(ordering: .acquiring), ordering: .releasing)
    }

    /// Main thread: frames rendered so far.
    var renderedFrames: Int { rendered.load(ordering: .acquiring) }

    /// Above this the mix bends smoothly toward ±1 instead of clipping; a single voice (peak −3 dBFS) stays linear.
    static let softKnee: Float = 0.75

    /// Linear below the knee; above it `knee + r·a/(r + a)` (r = 1 − knee), continuous in slope and never past ±1.
    @inline(__always) static func softClip(_ value: Float) -> Float {
        let magnitude = abs(value)
        guard magnitude > softKnee else { return value }
        let room = 1 - softKnee, over = magnitude - softKnee
        let bent = softKnee + room * over / (room + over)
        return value < 0 ? -bent : bent
    }

    /// Render thread: start queued keys, then mix every voice into the (non-interleaved stereo) output.
    func render(frames: Int, into list: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard buffers.count > 0, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
        let right = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        left.update(repeating: 0, count: frames)
        right?.update(repeating: 0, count: frames)
        defer { rendered.store(rendered.load(ordering: .relaxed) + frames, ordering: .releasing) }
        var t = tail.load(ordering: .relaxed)
        let h = head.load(ordering: .acquiring)
        while t < h {
            let trigger = ring[t % Self.ringCapacity]
            if voiceCount < Self.maxVoices {
                voices[voiceCount] = Voice(trigger: trigger, position: 0)
                voiceCount += 1
            } else {
                // Steal the voice that has played longest.
                var oldest = 0
                for index in 1..<voiceCount where voices[index].position > voices[oldest].position { oldest = index }
                voices[oldest] = Voice(trigger: trigger, position: 0)
            }
            t += 1
        }
        tail.store(t, ordering: .releasing)
        let mixed = voiceCount
        var index = 0
        while index < voiceCount {
            let voice = voices[index]
            let count = min(frames, voice.trigger.count - voice.position)
            let gain = voice.trigger.gain
            for frame in 0..<count {
                left[frame] += voice.trigger.left[voice.position + frame] * gain
                right?[frame] += voice.trigger.right[voice.position + frame] * gain
            }
            if voice.position + count >= voice.trigger.count {
                voiceCount -= 1
                voices[index] = voices[voiceCount]
            } else {
                voices[index].position += count
                index += 1
            }
        }
        // Overlapping voices can sum past full scale; only then is there anything to bend.
        if mixed > 1 {
            for frame in 0..<frames {
                left[frame] = Self.softClip(left[frame])
                if let right { right[frame] = Self.softClip(right[frame]) }
            }
        }
    }

    /// The render block, built outside any actor so it never inherits main-actor isolation.
    nonisolated static func renderBlock(_ voices: KeySoundVoices) -> AVAudioSourceNodeRenderBlock {
        { _, _, frameCount, list in
            voices.render(frames: Int(frameCount), into: list)
            return noErr
        }
    }
}
