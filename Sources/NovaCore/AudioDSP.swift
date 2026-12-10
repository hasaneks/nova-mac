import Foundation

/// Second-order IIR section (RBJ Audio EQ Cookbook), normalised so a0 = 1.
/// Coefficients are computed off the audio thread's hot loop and only when a band changes.
public struct Biquad: Equatable, Sendable {
    public var b0: Float, b1: Float, b2: Float, a1: Float, a2: Float

    public static let identity = Biquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    public init(b0: Float, b1: Float, b2: Float, a1: Float, a2: Float) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    /// Shelf slope S = 1 (the steepest without overshoot); peaking Q ≈ 0.9 (about 1.5 octaves).
    public static func lowShelf(frequency: Double, gainDB: Double, sampleRate: Double) -> Biquad {
        shelf(frequency: frequency, gainDB: gainDB, sampleRate: sampleRate, high: false)
    }

    public static func highShelf(frequency: Double, gainDB: Double, sampleRate: Double) -> Biquad {
        shelf(frequency: frequency, gainDB: gainDB, sampleRate: sampleRate, high: true)
    }

    public static func peaking(frequency: Double, gainDB: Double, q: Double = 0.9, sampleRate: Double) -> Biquad {
        guard let w0 = omega(frequency, sampleRate), abs(gainDB) > 0.01 else { return .identity }
        let a = pow(10, gainDB / 40)
        let alpha = sin(w0) / (2 * q)
        let cosw = cos(w0)
        return normalised(b0: 1 + alpha * a, b1: -2 * cosw, b2: 1 - alpha * a,
                          a0: 1 + alpha / a, a1: -2 * cosw, a2: 1 - alpha / a)
    }

    private static func shelf(frequency: Double, gainDB: Double, sampleRate: Double, high: Bool) -> Biquad {
        guard let w0 = omega(frequency, sampleRate), abs(gainDB) > 0.01 else { return .identity }
        let a = pow(10, gainDB / 40)
        let cosw = cos(w0)
        // S = 1: alpha = sin(w0)/2 * sqrt(2).
        let alpha = sin(w0) / 2 * 2.0.squareRoot()
        let root = 2 * a.squareRoot() * alpha
        if high {
            return normalised(b0: a * ((a + 1) + (a - 1) * cosw + root), b1: -2 * a * ((a - 1) + (a + 1) * cosw),
                              b2: a * ((a + 1) + (a - 1) * cosw - root), a0: (a + 1) - (a - 1) * cosw + root,
                              a1: 2 * ((a - 1) - (a + 1) * cosw), a2: (a + 1) - (a - 1) * cosw - root)
        }
        return normalised(b0: a * ((a + 1) - (a - 1) * cosw + root), b1: 2 * a * ((a - 1) - (a + 1) * cosw),
                          b2: a * ((a + 1) - (a - 1) * cosw - root), a0: (a + 1) + (a - 1) * cosw + root,
                          a1: -2 * ((a - 1) + (a + 1) * cosw), a2: (a + 1) + (a - 1) * cosw - root)
    }

    /// Nil for a frequency at or above Nyquist or a bad rate; the band then passes through.
    private static func omega(_ frequency: Double, _ sampleRate: Double) -> Double? {
        guard sampleRate.isFinite, sampleRate > 0, frequency > 0, frequency < sampleRate / 2 else { return nil }
        return 2 * Double.pi * frequency / sampleRate
    }

    private static func normalised(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double) -> Biquad {
        Biquad(b0: Float(b0 / a0), b1: Float(b1 / a0), b2: Float(b2 / a0), a1: Float(a1 / a0), a2: Float(a2 / a0))
    }

    /// |H(e^jw)| at `frequency`; used by tests and to sanity-check bands.
    public func magnitude(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
        let nr = Double(b0) + Double(b1) * c1 + Double(b2) * c2, ni = -(Double(b1) * s1 + Double(b2) * s2)
        let dr = 1 + Double(a1) * c1 + Double(a2) * c2, di = -(Double(a1) * s1 + Double(a2) * s2)
        return ((nr * nr + ni * ni) / (dr * dr + di * di)).squareRoot()
    }

    /// State below this is flushed to zero, so a decaying tail never reaches denormals (slow on the CPU).
    public static let denormalFloor: Float = 1e-15

    /// One sample through transposed direct form II; `z1`/`z2` are the section's state.
    @inline(__always) public func process(_ x: Float, _ z1: inout Float, _ z2: inout Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        if abs(z1) < Self.denormalFloor { z1 = 0 }
        if abs(z2) < Self.denormalFloor { z2 = 0 }
        return y
    }

    /// Linear blend of two coefficient sets (`fraction` 0 = `from`, 1 = `to`), for click-free band moves
    /// within one buffer. Both ends are stable sections of the same type, so small steps stay stable.
    @inline(__always) public static func interpolated(from: Biquad, to: Biquad, fraction: Float) -> Biquad {
        let t = min(1, max(0, fraction))
        return Biquad(b0: from.b0 + (to.b0 - from.b0) * t, b1: from.b1 + (to.b1 - from.b1) * t,
                      b2: from.b2 + (to.b2 - from.b2) * t, a1: from.a1 + (to.a1 - from.a1) * t,
                      a2: from.a2 + (to.a2 - from.a2) * t)
    }
}

/// What one render buffer does with the equalizer, given the previous and the new state.
/// Switching fades dry/wet across the buffer; a band move blends coefficients across it.
public struct EqualizerTransition: Equatable, Sendable {
    /// Filters run this buffer (also during the fade-out after switching off).
    public var runs: Bool
    /// Filter history is cleared first (switching on starts from silence, not stale state).
    public var resetsState: Bool
    /// Coefficients move from the previous set to the new one across the buffer.
    public var rampsCoefficients: Bool
    /// Wet share at the buffer's start and end (0 = dry, 1 = filtered).
    public var mixFrom: Float
    public var mixTo: Float

    public static let off = EqualizerTransition(runs: false, resetsState: false, rampsCoefficients: false, mixFrom: 0, mixTo: 0)

    public init(runs: Bool, resetsState: Bool, rampsCoefficients: Bool, mixFrom: Float, mixTo: Float) {
        self.runs = runs; self.resetsState = resetsState; self.rampsCoefficients = rampsCoefficients
        self.mixFrom = mixFrom; self.mixTo = mixTo
    }

    public static func between(wasOn: Bool, isOn: Bool, bandsChanged: Bool) -> EqualizerTransition {
        switch (wasOn, isOn) {
        case (false, false): .off
        case (false, true): EqualizerTransition(runs: true, resetsState: true, rampsCoefficients: false, mixFrom: 0, mixTo: 1)
        case (true, false): EqualizerTransition(runs: true, resetsState: false, rampsCoefficients: false, mixFrom: 1, mixTo: 0)
        case (true, true): EqualizerTransition(runs: true, resetsState: false, rampsCoefficients: bandsChanged, mixFrom: 1, mixTo: 1)
        }
    }

    /// Wet share at `fraction` (0…1) of the buffer.
    @inline(__always) public func mix(at fraction: Float) -> Float { mixFrom + (mixTo - mixFrom) * fraction }
}

/// Three-band tone control: low shelf ~100 Hz, peaking ~1 kHz, high shelf ~8 kHz, ±12 dB each.
public struct Equalizer: Codable, Equatable, Sendable {
    public static let range: ClosedRange<Double> = -12...12
    public static let frequencies: (low: Double, mid: Double, high: Double) = (100, 1_000, 8_000)
    public static let flat = Equalizer()

    public var low: Double
    public var mid: Double
    public var high: Double

    public init(low: Double = 0, mid: Double = 0, high: Double = 0) {
        self.low = Self.clamp(low); self.mid = Self.clamp(mid); self.high = Self.clamp(high)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(low: try container.decodeIfPresent(Double.self, forKey: .low) ?? 0,
                  mid: try container.decodeIfPresent(Double.self, forKey: .mid) ?? 0,
                  high: try container.decodeIfPresent(Double.self, forKey: .high) ?? 0)
    }

    /// Bands within 0.05 dB of zero count as flat, so no filter runs for them.
    public var isFlat: Bool { abs(low) < 0.05 && abs(mid) < 0.05 && abs(high) < 0.05 }

    public static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    public func sections(sampleRate: Double) -> (low: Biquad, mid: Biquad, high: Biquad) {
        (.lowShelf(frequency: Self.frequencies.low, gainDB: low, sampleRate: sampleRate),
         .peaking(frequency: Self.frequencies.mid, gainDB: mid, sampleRate: sampleRate),
         .highShelf(frequency: Self.frequencies.high, gainDB: high, sampleRate: sampleRate))
    }
}

/// Output safety for boosted or equalised audio: unity below the knee, then a tanh curve that
/// approaches full scale smoothly instead of hard clipping.
public enum SoftLimiter {
    public static let knee: Float = 0.9

    @inline(__always) public static func apply(_ x: Float) -> Float {
        let magnitude = abs(x)
        guard magnitude > knee else { return x }
        let headroom = 1 - knee
        let shaped = knee + headroom * tanh((magnitude - knee) / headroom)
        return x < 0 ? -shaped : shaped
    }
}

/// Level meter mapping: RMS (linear, full scale = 1) to dBFS and to a 0…1 bar over a 54 dB window.
public enum AudioMeter {
    public static let floorDB: Double = -54
    /// Fall speed of the bar between UI ticks, in bar fractions per second (~0.4 s from full to empty).
    public static let fallPerSecond: Double = 2.4

    public static func decibels(rms: Double) -> Double {
        guard rms.isFinite, rms > 0 else { return -.infinity }
        return 20 * log10(rms)
    }

    public static func fraction(rms: Double) -> Double {
        let db = decibels(rms: rms)
        guard db.isFinite else { return 0 }
        return min(1, max(0, (db - floorDB) / -floorDB))
    }

    /// Rises immediately, falls at `fallPerSecond`, so short peaks stay readable at 15 Hz.
    public static func smoothed(previous: Double, next: Double, elapsed: Double) -> Double {
        let target = min(1, max(0, next.isFinite ? next : 0))
        if target >= previous { return target }
        return max(target, previous - fallPerSecond * max(0, elapsed))
    }
}

/// How a sound output is connected, from `kAudioDevicePropertyTransportType` (a four-char code).
public enum AudioTransport: Equatable, Sendable {
    case builtIn, headphones, bluetooth, usb, hdmi, displayPort, airPlay, thunderbolt, aggregate, virtual, continuity, other

    /// `headphonesSource`: the built-in device's data source is 'hdpn' (something in the jack).
    public init(code: UInt32, headphonesSource: Bool = false) {
        switch code {
        case Self.fourCC("bltn"): self = headphonesSource ? .headphones : .builtIn
        case Self.fourCC("blue"), Self.fourCC("blea"): self = .bluetooth
        case Self.fourCC("usb "): self = .usb
        case Self.fourCC("hdmi"): self = .hdmi
        case Self.fourCC("dprt"): self = .displayPort
        case Self.fourCC("airp"): self = .airPlay
        case Self.fourCC("thun"): self = .thunderbolt
        case Self.fourCC("grup"), Self.fourCC("fgrp"): self = .aggregate
        case Self.fourCC("virt"): self = .virtual
        case Self.fourCC("ccwd"), Self.fourCC("ccwl"): self = .continuity
        default: self = .other
        }
    }

    public var symbol: String {
        switch self {
        case .builtIn: "laptopcomputer"
        case .headphones, .bluetooth: "headphones"
        case .usb: "hifispeaker"
        case .hdmi: "tv"
        case .displayPort, .thunderbolt: "display"
        case .airPlay: "airplayaudio"
        case .aggregate: "square.stack.3d.up"
        case .virtual: "waveform"
        case .continuity: "iphone"
        case .other: "speaker.wave.2"
        }
    }

    /// Listed first: the Mac's own outputs.
    public var isLocal: Bool { self == .builtIn || self == .headphones }

    public static func fourCC(_ code: StaticString) -> UInt32 {
        code.withUTF8Buffer { $0.reduce(0) { $0 << 8 | UInt32($1) } }
    }
}
