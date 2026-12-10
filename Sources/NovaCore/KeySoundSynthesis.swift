import Foundation

/// A rendered key sound: two channels of equal length in -1…1.
public struct KeySoundRender: Equatable, Sendable {
    public var left: [Float]
    public var right: [Float]

    public init(left: [Float], right: [Float]) { self.left = left; self.right = right }

    public static let empty = KeySoundRender(left: [], right: [])
    public var frameCount: Int { left.count }
    public var isEmpty: Bool { left.isEmpty }
    public var peak: Float { max(left.reduce(0) { max($0, abs($1)) }, right.reduce(0) { max($0, abs($1)) }) }
    /// Both channels averaged, for analysis.
    public var mono: [Float] { zip(left, right).map { ($0 + $1) / 2 } }
}

/// Original mechanical keyboard sounds modeled from scratch, no samples. Each press or release is a few
/// strikes (bump, click jacket, bottom-out, stabilizer rattle): a short shaped impulse with a little broadband
/// contact noise that rings a bank of damped resonators (low keycap/case "thock", plastic case, plate, a faint
/// spring). Every strike of a press lands within a few milliseconds, so a press is heard as one sound. The dry
/// sound passes gentle saturation, optionally a few early reflections place it in a small room, and the key
/// class (never the character) sets a slight stereo position. Rendering is deterministic for a given pack, key
/// class, phase, variant, room, sample rate and seed.
public enum KeySoundSynthesis {
    public static let durationRange: ClosedRange<Double> = 0.040...0.200
    /// −3 dBFS: the loudest sample of the loudest variant; the mixer volume scales down from here, so nothing clips.
    public static let peak: Float = 0.708
    public static let defaultSeed: UInt64 = 0x4E6F_7661_4B65_7973

    /// One damped resonator. `fixed` modes (plate, spring, click jacket, bell) keep their pitch on every key size.
    struct Mode {
        var frequency: Double
        var decay: Double
        var gain: Double
        var fixed = false
    }

    struct Strike {
        var start: Double
        /// Extra delay in seconds at the variant's full timing nudge.
        var jitter = 0.0
        /// Width of the raised-cosine excitation: narrower is sharper and brighter.
        var width: Double
        var gain: Double
        /// High-passed contact noise riding on the strike.
        var noise: Double
        var noiseDecay = 0.0007
        var modes: [Mode]
        /// The bottom-out (or top-out) that a larger keycap and its stabilizer add to.
        var main = false
    }

    struct Recipe {
        var length: Double
        var strikes: [Strike]
    }

    /// Key size: pitch, loudness, length, its own keycap resonance, stabilizer rattle and stereo position.
    struct ClassShape {
        var pitch: Double
        var gain: Double
        var length: Double
        var capMode: Mode?
        var rattle: Double
        /// −1 left … 1 right.
        var pan: Double
    }

    static func shape(_ key: KeyClass) -> ClassShape {
        switch key {
        case .normal: ClassShape(pitch: 1, gain: 0.85, length: 1, capMode: nil, rattle: 0, pan: 0)
        // The stabilizer rattle is kept subtle: under the press, never a second click of its own.
        case .space: ClassShape(pitch: 0.80, gain: 1, length: 1.35, capMode: Mode(frequency: 170, decay: 0.014, gain: 0.4), rattle: 0.14, pan: 0)
        case .returnKey: ClassShape(pitch: 0.88, gain: 0.95, length: 1.2, capMode: Mode(frequency: 210, decay: 0.011, gain: 0.3), rattle: 0.07, pan: 0.3)
        case .delete: ClassShape(pitch: 0.93, gain: 0.88, length: 1.1, capMode: Mode(frequency: 230, decay: 0.009, gain: 0.25), rattle: 0, pan: 0.15)
        // A soft, low, short click: a wide key pressed off-center, well under a letter.
        case .modifier: ClassShape(pitch: 0.72, gain: 0.42, length: 0.85, capMode: Mode(frequency: 150, decay: 0.006, gain: 0.3), rattle: 0, pan: -0.2)
        }
    }

    static func recipe(_ pack: KeySoundPack, _ key: KeyClass, _ phase: KeyPhase) -> Recipe {
        switch (pack, phase) {
        case (.linear, .down):
            // Thock: a lubed linear bottoming out; deep body, soft plastic, almost no spring.
            return Recipe(length: 0.095, strikes: [
                Strike(start: 0, width: 0.0004, gain: 1, noise: 0.16, noiseDecay: 0.0006, modes: [
                    Mode(frequency: 240, decay: 0.008, gain: 0.45), Mode(frequency: 410, decay: 0.006, gain: 0.4),
                    Mode(frequency: 1250, decay: 0.005, gain: 0.55), Mode(frequency: 2100, decay: 0.0035, gain: 0.35),
                    Mode(frequency: 4600, decay: 0.0018, gain: 0.10, fixed: true),
                    Mode(frequency: 3900, decay: 0.035, gain: 0.012, fixed: true)
                ], main: true)
            ])
        case (.linear, .up):
            return Recipe(length: 0.060, strikes: [
                Strike(start: 0, width: 0.0003, gain: 0.5, noise: 0.12, modes: [
                    Mode(frequency: 520, decay: 0.005, gain: 0.4), Mode(frequency: 1500, decay: 0.005, gain: 0.4),
                    Mode(frequency: 2600, decay: 0.003, gain: 0.2), Mode(frequency: 3900, decay: 0.020, gain: 0.01, fixed: true)
                ], main: true)
            ])
        case (.tactile, .down):
            // The bump a few milliseconds before bottoming out, then a brighter mid-range case.
            return Recipe(length: 0.090, strikes: [
                Strike(start: 0, width: 0.0012, gain: 0.3, noise: 0.25, noiseDecay: 0.0015, modes: [
                    Mode(frequency: 1700, decay: 0.003, gain: 0.35), Mode(frequency: 2600, decay: 0.002, gain: 0.2)
                ]),
                Strike(start: 0.006, jitter: 0.002, width: 0.0003, gain: 1, noise: 0.2, modes: [
                    Mode(frequency: 300, decay: 0.007, gain: 0.35), Mode(frequency: 620, decay: 0.005, gain: 0.3),
                    Mode(frequency: 1800, decay: 0.005, gain: 0.6), Mode(frequency: 2900, decay: 0.0035, gain: 0.4),
                    Mode(frequency: 5600, decay: 0.002, gain: 0.1, fixed: true),
                    Mode(frequency: 4300, decay: 0.030, gain: 0.02, fixed: true)
                ], main: true)
            ])
        case (.tactile, .up):
            return Recipe(length: 0.060, strikes: [
                Strike(start: 0, width: 0.00025, gain: 0.5, noise: 0.15, modes: [
                    Mode(frequency: 650, decay: 0.005, gain: 0.35), Mode(frequency: 1900, decay: 0.004, gain: 0.45),
                    Mode(frequency: 3100, decay: 0.003, gain: 0.25), Mode(frequency: 4300, decay: 0.020, gain: 0.015, fixed: true)
                ], main: true)
            ])
        case (.clicky, .down):
            // The click jacket snaps twice in quick succession, then the stem bottoms out.
            return Recipe(length: 0.085, strikes: [
                Strike(start: 0, width: 0.00012, gain: 0.8, noise: 0.45, noiseDecay: 0.0005, modes: [
                    Mode(frequency: 5400, decay: 0.0025, gain: 0.8, fixed: true), Mode(frequency: 6300, decay: 0.0018, gain: 0.5, fixed: true),
                    Mode(frequency: 3700, decay: 0.003, gain: 0.3)
                ]),
                Strike(start: 0.0032, jitter: 0.0008, width: 0.00012, gain: 0.55, noise: 0.35, noiseDecay: 0.0004, modes: [
                    Mode(frequency: 5650, decay: 0.002, gain: 0.8, fixed: true), Mode(frequency: 6550, decay: 0.0015, gain: 0.4, fixed: true)
                ]),
                Strike(start: 0.0085, jitter: 0.0015, width: 0.0003, gain: 0.75, noise: 0.12, modes: [
                    Mode(frequency: 290, decay: 0.007, gain: 0.4), Mode(frequency: 1500, decay: 0.005, gain: 0.4),
                    Mode(frequency: 2500, decay: 0.0035, gain: 0.25), Mode(frequency: 4500, decay: 0.025, gain: 0.02, fixed: true)
                ], main: true)
            ])
        case (.clicky, .up):
            return Recipe(length: 0.055, strikes: [
                Strike(start: 0, width: 0.00015, gain: 0.6, noise: 0.35, noiseDecay: 0.0004, modes: [
                    Mode(frequency: 5000, decay: 0.002, gain: 0.6, fixed: true), Mode(frequency: 5900, decay: 0.0015, gain: 0.35, fixed: true)
                ]),
                Strike(start: 0.002, jitter: 0.0006, width: 0.0005, gain: 0.35, noise: 0.08, modes: [
                    Mode(frequency: 700, decay: 0.006, gain: 0.4), Mode(frequency: 2000, decay: 0.004, gain: 0.3)
                ], main: true)
            ])
        case (.typewriter, .down):
            // A type bar striking the platen: a wooden thud with short, soft metal partials, so the strike reads as
            // one sound and nothing rings on behind it. No carriage ratchet or margin bell.
            var main = Strike(start: 0, width: 0.0003, gain: 1, noise: 0.3, noiseDecay: 0.0010, modes: [
                Mode(frequency: 150, decay: 0.012, gain: 0.45), Mode(frequency: 620, decay: 0.009, gain: 0.4),
                Mode(frequency: 1870, decay: 0.010, gain: 0.30), Mode(frequency: 2930, decay: 0.008, gain: 0.22),
                Mode(frequency: 4110, decay: 0.006, gain: 0.14, fixed: true), Mode(frequency: 5730, decay: 0.004, gain: 0.08, fixed: true)
            ], main: true)
            // Return: the carriage lands on the platen a little heavier and lower.
            if key == .returnKey { main.modes.append(Mode(frequency: 105, decay: 0.018, gain: 0.55)) }
            return Recipe(length: 0.110, strikes: [
                main,
                Strike(start: 0.0025, jitter: 0.001, width: 0.001, gain: 0.3, noise: 0.04, modes: [
                    Mode(frequency: 260, decay: 0.010, gain: 0.4), Mode(frequency: 900, decay: 0.007, gain: 0.3)
                ])
            ])
        case (.typewriter, .up):
            return Recipe(length: 0.070, strikes: [
                Strike(start: 0, width: 0.0006, gain: 0.4, noise: 0.2, noiseDecay: 0.001, modes: [
                    Mode(frequency: 950, decay: 0.007, gain: 0.4), Mode(frequency: 2400, decay: 0.006, gain: 0.3),
                    Mode(frequency: 3500, decay: 0.012, gain: 0.1, fixed: true)
                ], main: true)
            ])
        }
    }

    /// Early reflections per channel: (delay s, gain). Different on each side, so the room adds width.
    static let reflections: [[(delay: Double, gain: Double)]] = [
        [(0.0061, 0.126), (0.0113, 0.089), (0.0142, 0.063)],
        [(0.0073, 0.126), (0.0094, 0.089), (0.0131, 0.063)]
    ]
    static let saturationDrive = 1.5

    /// Length in seconds, inside `durationRange`.
    public static func duration(pack: KeySoundPack, key: KeyClass, phase: KeyPhase) -> Double {
        let value = recipe(pack, key, phase).length * shape(key).length
        return min(durationRange.upperBound, max(durationRange.lowerBound, value))
    }

    /// Relative loudness of a class and phase; releases are quieter than presses.
    public static func level(key: KeyClass, phase: KeyPhase) -> Float {
        Float(shape(key).gain * (phase == .up ? 0.55 : 1))
    }

    /// Stereo position by key class only: space centered, delete slightly right, return right, modifiers slightly left.
    public static func pan(_ key: KeyClass) -> Double { shape(key).pan }

    /// Peak of the render: −3 dBFS × class level × the variant's level (at most 0 dB).
    public static func targetPeak(key: KeyClass, phase: KeyPhase, variant: Int) -> Float {
        let variantGain = pow(10, (KeySoundJitter.gainDB(variant: variant) - KeySoundJitter.gainSpreadDB) / 20)
        return peak * level(key: key, phase: phase) * Float(variantGain)
    }

    /// `roomEcho` adds the early reflections; without it the sound is dry and both sides differ only by pan.
    public static func render(pack: KeySoundPack, key: KeyClass, phase: KeyPhase, variant: Int,
                              sampleRate: Double, roomEcho: Bool = false, seed: UInt64 = defaultSeed) -> KeySoundRender {
        guard sampleRate.isFinite, sampleRate >= 8000 else { return .empty }
        let classShape = shape(key)
        let variantPitch = KeySoundJitter.pitch(variant: variant)
        let timing = KeySoundJitter.timing(variant: variant)
        var strikes = recipe(pack, key, phase).strikes
        if let mainIndex = strikes.firstIndex(where: \.main) {
            if let capMode = classShape.capMode { strikes[mainIndex].modes.append(capMode) }
            if classShape.rattle > 0 {
                // Stabilizer wire: two quick, quiet impulses 6–10 ms apart after the keycap lands.
                let main = strikes[mainIndex]
                let first = main.start + 0.0015
                let gap = 0.006 + 0.004 * timing
                let wire = [Mode(frequency: 2100, decay: 0.003, gain: 0.5, fixed: true), Mode(frequency: 3300, decay: 0.002, gain: 0.35, fixed: true),
                            Mode(frequency: 900, decay: 0.004, gain: 0.3)]
                let gain = main.gain * classShape.rattle * (phase == .up ? 0.7 : 1)
                strikes.append(Strike(start: first, width: 0.00015, gain: gain, noise: 0.4, noiseDecay: 0.0004, modes: wire))
                strikes.append(Strike(start: first + gap, width: 0.00015, gain: gain * 0.5, noise: 0.4, noiseDecay: 0.0004, modes: wire))
            }
        }
        let count = Int((duration(pack: pack, key: key, phase: phase) * sampleRate).rounded())
        var dry = [Double](repeating: 0, count: count)
        var random = SynthRandom(seed: mix(seed, pack: pack, key: key, phase: phase, variant: variant))
        let nyquistGuard = sampleRate * 0.45
        for strike in strikes {
            let first = Int(((strike.start + strike.jitter * timing) * sampleRate).rounded())
            guard first < count else { continue }
            // The excitation: a raised-cosine pulse of unit area with a little grain, slightly wider or narrower per variant.
            let width = max(1, Int((strike.width * (0.9 + 0.2 * timing) * sampleRate).rounded()))
            var excitation = [Double](repeating: 0, count: width)
            var area = 0.0
            for index in 0..<width {
                let shape = width == 1 ? 1 : 0.5 * (1 - cos(2 * Double.pi * Double(index + 1) / Double(width + 1)))
                excitation[index] = shape * (1 + 0.4 * random.bipolar())
                area += shape
            }
            for index in 0..<width { excitation[index] *= strike.gain / max(area, 1e-9) }
            for mode in strike.modes {
                let follows = !mode.fixed
                let keyScale = follows ? (mode.frequency < 2500 ? classShape.pitch : classShape.pitch.squareRoot()) : 1
                let frequency = min(nyquistGuard, mode.frequency * keyScale * variantPitch)
                // Bigger keycaps ring a little longer.
                let decay = mode.decay / (follows ? classShape.pitch.squareRoot() : 1)
                resonate(excitation, into: &dry, from: first, frequency: frequency, decay: decay, gain: mode.gain, sampleRate: sampleRate)
            }
            if strike.noise > 0 {
                var highpass = SynthHighpass(cutoff: min(nyquistGuard, 2500), sampleRate: sampleRate)
                let end = min(count, first + Int(strike.noiseDecay * 9 * sampleRate) + 1)
                for index in first..<end {
                    let t = Double(index - first) / sampleRate
                    dry[index] += highpass.process(random.bipolar()) * exp(-t / strike.noiseDecay) * strike.noise * strike.gain
                }
            }
        }
        // Gentle saturation on the dry sound: rounds the loudest transient a little, adds a touch of density.
        let dryPeak = dry.reduce(0) { max($0, abs($1)) }
        guard dryPeak > 1e-9 else { return KeySoundRender(left: [Float](repeating: 0, count: count), right: [Float](repeating: 0, count: count)) }
        let drive = saturationDrive, norm = tanh(drive)
        for index in dry.indices { dry[index] = tanh(drive * dry[index] / dryPeak) / norm }
        // Position by key class, then (with the room) each side's early reflections through a soft wall low-pass.
        let pan = classShape.pan
        let sideGains = [min(1, 1 - pan), min(1, 1 + pan)]
        var channels: [[Double]] = []
        for side in 0..<2 {
            var channel = dry.map { $0 * sideGains[side] }
            guard roomEcho else { channels.append(channel); continue }
            var wet = [Double](repeating: 0, count: count)
            for tap in reflections[side] {
                let offset = Int((tap.delay * sampleRate).rounded())
                guard offset < count else { continue }
                for index in offset..<count { wet[index] += dry[index - offset] * tap.gain }
            }
            var lowpass = SynthLowpass(cutoff: min(nyquistGuard, 5000), sampleRate: sampleRate)
            for index in 0..<count { channel[index] += lowpass.process(wet[index]) }
            channels.append(channel)
        }
        var output = KeySoundRender(left: channels[0].map(Float.init), right: channels[1].map(Float.init))
        normalize(&output, to: targetPeak(key: key, phase: phase, variant: variant), sampleRate: sampleRate)
        return output
    }

    /// A two-pole resonator driven by `excitation`: its unit-impulse response is a damped sine of peak ≈ 1.
    static func resonate(_ excitation: [Double], into output: inout [Double], from first: Int, frequency: Double,
                         decay: Double, gain: Double, sampleRate: Double) {
        guard frequency > 0, decay > 0, gain != 0 else { return }
        let w = 2 * Double.pi * frequency / sampleRate
        let r = exp(-1 / (decay * sampleRate))
        let a1 = 2 * r * cos(w), a2 = -r * r, b = sin(w) * gain
        let end = min(output.count, first + excitation.count + Int(decay * 9 * sampleRate) + 1)
        var y1 = 0.0, y2 = 0.0
        for index in first..<end {
            let offset = index - first
            let x = offset < excitation.count ? excitation[offset] : 0
            let y = a1 * y1 + a2 * y2 + b * x
            y2 = y1; y1 = y
            output[index] += y
        }
    }

    static func normalize(_ render: inout KeySoundRender, to target: Float, sampleRate: Double) {
        let maximum = render.peak
        guard maximum > 0.000_001 else { return }
        let gain = target / maximum
        let count = render.frameCount
        let fade = min(count, Int(0.004 * sampleRate))
        for index in 0..<count {
            // A short fade so the buffer ends exactly at zero.
            let remaining = count - index
            let tail: Float = remaining <= fade ? Float(remaining - 1) / Float(max(1, fade)) : 1
            render.left[index] *= gain * tail
            render.right[index] *= gain * tail
        }
    }

    /// A stable per-buffer seed (Swift's `Hasher` is randomized per process, so it is not used).
    static func mix(_ seed: UInt64, pack: KeySoundPack, key: KeyClass, phase: KeyPhase, variant: Int) -> UInt64 {
        let packIndex = UInt64(KeySoundPack.allCases.firstIndex(of: pack) ?? 0)
        let keyIndex = UInt64(KeyClass.allCases.firstIndex(of: key) ?? 0)
        let phaseIndex: UInt64 = phase == .down ? 0 : 1
        return seed ^ (packIndex << 48) ^ (keyIndex << 32) ^ (phaseIndex << 16) ^ UInt64(max(0, variant))
    }
}

/// Simple spectral and timing measures for checking that packs differ and that a press is one sound.
public enum KeySoundAnalysis {
    /// Strikes closer than this fuse into one perceived sound (clicky's jacket, tactile's bump, the rattle).
    public static let fusionWindow: TimeInterval = 0.015

    /// Distinct transients heard in `samples`: frames (1 ms steps of a 10 ms peak-hold envelope, so a low mode's
    /// own cycle is not a rise) where the level rises at least 6 dB
    /// within 3 ms to at least `threshold` of the overall peak, at least `fusionWindow` after the previous one.
    /// Returns each onset's start time in seconds and its envelope peak relative to the loudest (0…1).
    public static func onsets(_ samples: [Float], sampleRate: Double, threshold: Float = 0.2) -> [(time: Double, level: Float)] {
        guard sampleRate > 0, !samples.isEmpty else { return [] }
        let hop = max(1, Int(sampleRate / 1000))
        let frames = stride(from: 0, to: samples.count, by: hop).map { start in
            samples[start..<min(samples.count, start + hop)].reduce(Float(0)) { max($0, abs($1)) }
        }
        let envelope = frames.indices.map { frame in frames[max(0, frame - 9)...frame].max() ?? 0 }
        guard let peak = envelope.max(), peak > 1e-9 else { return [] }
        let fusion = Int((fusionWindow * 1000).rounded())
        var result: [(time: Double, level: Float)] = []
        var lastFrame = -Int.max / 2
        for frame in envelope.indices where envelope[frame] >= threshold * peak {
            let before = frame >= 3 ? envelope[frame - 3] : 0
            guard envelope[frame] >= 2 * before else { continue }
            if frame - lastFrame < fusion {
                // Still the same sound: keep its loudest frame as its level.
                if let last = result.indices.last { result[last].level = max(result[last].level, envelope[frame] / peak) }
                continue
            }
            // The local maximum within the window is the onset's level.
            let top = envelope[frame..<min(envelope.count, frame + fusion)].max() ?? envelope[frame]
            result.append((Double(frame * hop) / sampleRate, top / peak))
            lastFrame = frame
        }
        return result
    }

    /// Power-weighted mean frequency in Hz; 0 for silence.
    public static func spectralCentroid(_ samples: [Float], sampleRate: Double) -> Double {
        guard !samples.isEmpty, sampleRate > 0 else { return 0 }
        var size = 1
        while size < samples.count { size <<= 1 }
        var real = samples.map(Double.init) + [Double](repeating: 0, count: size - samples.count)
        var imaginary = [Double](repeating: 0, count: size)
        fft(&real, &imaginary)
        var weighted = 0.0, total = 0.0
        for bin in 1..<(size / 2) {
            let power = real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
            weighted += power * Double(bin) * sampleRate / Double(size)
            total += power
        }
        return total > 0 ? weighted / total : 0
    }

    /// In-place iterative radix-2 FFT; the size must be a power of two.
    static func fft(_ real: inout [Double], _ imaginary: inout [Double]) {
        let n = real.count
        guard n > 1 else { return }
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j |= bit
            if i < j { real.swapAt(i, j); imaginary.swapAt(i, j) }
        }
        var length = 2
        while length <= n {
            let angle = -2 * Double.pi / Double(length)
            let wr = cos(angle), wi = sin(angle)
            var start = 0
            while start < n {
                var cr = 1.0, ci = 0.0
                for k in 0..<(length / 2) {
                    let a = start + k, b = a + length / 2
                    let tr = real[b] * cr - imaginary[b] * ci
                    let ti = real[b] * ci + imaginary[b] * cr
                    real[b] = real[a] - tr; imaginary[b] = imaginary[a] - ti
                    real[a] += tr; imaginary[a] += ti
                    let next = cr * wr - ci * wi
                    ci = cr * wi + ci * wr; cr = next
                }
                start += length
            }
            length <<= 1
        }
    }
}

/// Small deterministic generator (SplitMix64).
struct SynthRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// 0..<1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// -1..<1
    mutating func bipolar() -> Double { unit() * 2 - 1 }
}

struct SynthHighpass {
    private let coefficient: Double
    private var previousInput = 0.0, previousOutput = 0.0
    init(cutoff: Double, sampleRate: Double) {
        let rc = 1 / (2 * Double.pi * max(1, cutoff))
        coefficient = rc / (rc + 1 / sampleRate)
    }
    mutating func process(_ x: Double) -> Double {
        let y = coefficient * (previousOutput + x - previousInput)
        previousInput = x; previousOutput = y
        return y
    }
}

struct SynthLowpass {
    private let coefficient: Double
    private var previous = 0.0
    init(cutoff: Double, sampleRate: Double) {
        coefficient = 1 - exp(-2 * Double.pi * max(1, cutoff) / sampleRate)
    }
    mutating func process(_ x: Double) -> Double {
        previous += coefficient * (x - previous)
        return previous
    }
}
