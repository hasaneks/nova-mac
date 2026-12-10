import Foundation

/// Pure parts of Nova's webcam face unlock: alignment, matching and liveness. A convenience
/// unlock on a plain RGB camera, never Face ID: a good photo or video may pass.
public enum FaceGeometry {
    /// The five-point ArcFace template in a 112×112 crop (eye centres, nose tip, mouth corners), y down.
    public static let arcFaceTemplate: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), CGPoint(x: 73.5318, y: 51.5014), CGPoint(x: 56.0252, y: 71.7366),
        CGPoint(x: 41.5493, y: 92.3655), CGPoint(x: 70.7299, y: 92.2041),
    ]
    public static let cropSide: CGFloat = 112

    /// Least-squares similarity transform (rotation, uniform scale, translation) mapping `source`
    /// onto `target` (Umeyama). Returns nil for degenerate input.
    public static func similarity(from source: [CGPoint], to target: [CGPoint]) -> CGAffineTransform? {
        guard source.count == target.count, source.count >= 2 else { return nil }
        let n = CGFloat(source.count)
        let sx = source.reduce(0) { $0 + $1.x } / n, sy = source.reduce(0) { $0 + $1.y } / n
        let tx = target.reduce(0) { $0 + $1.x } / n, ty = target.reduce(0) { $0 + $1.y } / n
        var a: CGFloat = 0, b: CGFloat = 0, variance: CGFloat = 0
        for (s, t) in zip(source, target) {
            let px = s.x - sx, py = s.y - sy, qx = t.x - tx, qy = t.y - ty
            a += px * qx + py * qy
            b += px * qy - py * qx
            variance += px * px + py * py
        }
        guard variance > 1e-9 else { return nil }
        let c = a / variance, s = b / variance   // scale·cos, scale·sin
        guard c.isFinite, s.isFinite, c * c + s * s > 1e-12 else { return nil }
        // x' = c·x − s·y + ex, y' = s·x + c·y + ey
        let ex = tx - (c * sx - s * sy), ey = ty - (s * sx + c * sy)
        return CGAffineTransform(a: c, b: s, c: -s, d: c, tx: ex, ty: ey)
    }

    /// Head pose from the five points when Vision reports none. Yaw: the nose tip's sideways offset from
    /// the eye midpoint, relative to the eye distance (a nose sits about 0.6 eye-distances in front of the
    /// eyes, so offset ≈ 0.6·sin yaw). Roll: the eye line's angle. Radians; the sign of yaw is arbitrary.
    public static func estimatedPose(_ points: [CGPoint]) -> (yaw: Double, roll: Double)? {
        guard points.count == 5 else { return nil }
        let left = points[0], right = points[1], nose = points[2]
        let dx = Double(right.x - left.x), dy = Double(right.y - left.y)
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance > 1e-6 else { return nil }
        let roll = atan2(dy, dx)
        // Project the nose offset onto the eye line so a tilted head does not read as a turn.
        let midX = Double(left.x + right.x) / 2, midY = Double(left.y + right.y) / 2
        let along = ((Double(nose.x) - midX) * dx + (Double(nose.y) - midY) * dy) / distance
        let yaw = asin(max(-1, min(1, along / distance / 0.6)))
        return (yaw, roll)
    }
}

/// How strict a face match must be. Thresholds are cosine similarities on L2-normalised embeddings.
public enum FaceMatchStrictness: String, Codable, CaseIterable, Sendable {
    case balanced, strict
    public var threshold: Float { self == .strict ? 0.55 : 0.45 }
    /// Head motion (yaw or roll range, radians) that counts as alive: natural micro-motion when balanced (~1.4°),
    /// a deliberate small turn when strict (~3°).
    public var motionRange: Double { self == .strict ? 0.052 : 0.025 }
}

/// An enrolled face: a few normalised embeddings from different head poses. Stored only in this
/// Mac's Keychain; never synced, never sent anywhere.
public struct FaceTemplate: Codable, Equatable, Sendable {
    public static let maxEmbeddings = 40
    public var modelID: String
    public private(set) var embeddings: [[Float]]
    public var createdAt: Date

    public init(modelID: String, embeddings: [[Float]], createdAt: Date = Date()) {
        self.modelID = modelID
        self.embeddings = Array(embeddings.compactMap(FaceMatcher.normalized).suffix(Self.maxEmbeddings))
        self.createdAt = createdAt
    }
    public var isUsable: Bool { embeddings.count >= 3 && Set(embeddings.map(\.count)).count == 1 }
}

public enum FaceMatcher {
    public static func normalized(_ vector: [Float]) -> [Float]? {
        guard !vector.isEmpty, vector.allSatisfy(\.isFinite) else { return nil }
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm > 1e-6 else { return nil }
        return vector.map { $0 / norm }
    }
    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }
    public static func centroid(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first, vectors.allSatisfy({ $0.count == first.count }) else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for vector in vectors { for index in vector.indices { sum[index] += vector[index] } }
        return normalized(sum)
    }

    public struct Score: Equatable, Sendable {
        public var centroid: Float
        public var best: Float
    }
    public static func score(_ probe: [Float], against template: FaceTemplate) -> Score? {
        FaceTemplateIndex(template)?.score(probe)
    }
    /// Both the centroid and the closest enrolled pose must clear the threshold.
    public static func matches(_ probe: [Float], template: FaceTemplate, strictness: FaceMatchStrictness) -> Bool {
        FaceTemplateIndex(template)?.matches(probe, strictness: strictness) ?? false
    }
}

/// A template prepared once per scan: the centroid is computed here, not on every frame.
public struct FaceTemplateIndex: Sendable {
    public let embeddings: [[Float]]
    public let centroid: [Float]
    public var dimension: Int { centroid.count }

    public init?(_ template: FaceTemplate) {
        guard template.isUsable, let center = FaceMatcher.centroid(template.embeddings) else { return nil }
        embeddings = template.embeddings
        centroid = center
    }

    public func score(_ probe: [Float]) -> FaceMatcher.Score? {
        guard probe.count == dimension, let probe = FaceMatcher.normalized(probe) else { return nil }
        var best: Float = -1
        for pose in embeddings { best = max(best, FaceMatcher.cosine(probe, pose)) }
        return FaceMatcher.Score(centroid: FaceMatcher.cosine(probe, centroid), best: best)
    }

    public func matches(_ probe: [Float], strictness: FaceMatchStrictness) -> Bool {
        guard let score = score(probe) else { return false }
        return score.centroid >= strictness.threshold && score.best >= strictness.threshold
    }
}

/// One camera frame's face measurements, as Vision reports them.
public struct FaceFrame: Equatable, Sendable {
    public var time: TimeInterval
    public var yaw: Double      // radians
    public var roll: Double     // radians
    /// Mean eye aspect ratio (height / width); falls when the eyes close.
    public var eyeOpenness: Double
    public init(time: TimeInterval, yaw: Double, roll: Double, eyeOpenness: Double) {
        self.time = time; self.yaw = yaw; self.roll = roll; self.eyeOpenness = eyeOpenness
    }
}

/// Passive liveness over a short window: a printed photo held still neither blinks nor turns.
/// It raises the bar; it cannot stop a replayed video.
public struct FaceLiveness: Sendable {
    public static let window: TimeInterval = 4
    /// A blink: openness drops below this share of the open-eye baseline, then recovers.
    public static let blinkDrop = 0.65
    public static let blinkRecover = 0.85

    private var frames: [FaceFrame] = []
    public init() {}

    public mutating func add(_ frame: FaceFrame) {
        guard frame.yaw.isFinite, frame.roll.isFinite, frame.eyeOpenness.isFinite else { return }
        frames.append(frame)
        frames.removeAll { frame.time - $0.time > Self.window }
    }
    public func sawMotion(_ strictness: FaceMatchStrictness = .strict) -> Bool {
        guard frames.count >= 4 else { return false }
        let yaws = frames.map(\.yaw), rolls = frames.map(\.roll), range = strictness.motionRange
        return (yaws.max()! - yaws.min()!) >= range || (rolls.max()! - rolls.min()!) >= range
    }
    public var sawBlink: Bool {
        let openness = frames.map(\.eyeOpenness)
        guard openness.count >= 4, let baseline = openness.sorted().dropFirst(openness.count / 2).first, baseline > 0 else { return false }
        var closed = false
        for value in openness {
            if value < baseline * Self.blinkDrop { closed = true } else if closed && value > baseline * Self.blinkRecover { return true }
        }
        return false
    }
    /// Balanced accepts a blink or natural micro-motion; strict needs a blink and a small turn.
    public func isLive(strictness: FaceMatchStrictness) -> Bool {
        strictness == .strict ? (sawBlink && sawMotion(.strict)) : (sawBlink || sawMotion(.balanced))
    }
}
