import Accelerate
import Foundation

// Pure, per-frame parts of the face scan. The camera queue runs them; the main actor only hears
// about changes (a new hint, a progress step, the end of the scan).

/// What one camera frame showed.
public struct FaceSample: Sendable, Equatable {
    public var faceCount = 0
    /// The face is too small in the frame to measure reliably.
    public var tooFar = false
    public var frame: FaceFrame?
    public var embedding: [Float]?
    /// The embedding model could not be loaded; the scan cannot recognise anyone.
    public var modelFailed = false
    /// Vision found the eyes, nose and mouth needed to align the face.
    public var hasPoints = false
    /// Vision's capture quality for the frame (0…1), when it was measured.
    public var quality: Float?

    public init(faceCount: Int = 0, tooFar: Bool = false, frame: FaceFrame? = nil, embedding: [Float]? = nil,
                modelFailed: Bool = false, hasPoints: Bool = false, quality: Float? = nil) {
        self.faceCount = faceCount; self.tooFar = tooFar; self.frame = frame; self.embedding = embedding
        self.modelFailed = modelFailed; self.hasPoints = hasPoints; self.quality = quality
    }
}

/// The short instruction shown while the camera looks.
public enum FaceScanHint: Equatable, Sendable {
    case lookStraight, turnSide, turnOtherSide, closer, oneFace, scanning

    /// A hint the frame itself demands, before any pose logic.
    public static func required(by sample: FaceSample) -> FaceScanHint? {
        if sample.faceCount > 1 { return .oneFace }
        if sample.tooFar { return .closer }
        if sample.faceCount == 0 { return .lookStraight }
        return nil
    }
}

// MARK: - Embedding gate

/// Decides which frames are worth an embedding: at most `maximumRate` per second, and only frames Vision
/// rates at or above `minimumQuality` (blurred, half-turned or badly lit faces only waste the Neural Engine).
public struct FaceEmbeddingGate: Sendable, Equatable {
    public static let maximumRate: Double = 8
    /// `VNFaceObservation.faceCaptureQuality` is comparative, not absolute; webcam frames of a still,
    /// lit face sit well above this, motion blur and steep turns fall below it.
    public static let minimumQuality: Float = 0.2
    /// Enrolment asks for turned poses, which Vision rates lower; the agreement check there drops bad ones.
    public static let enrolmentQuality: Float = 0.12

    public let minimumQuality: Float
    public private(set) var lastEmbedding: TimeInterval?
    public var interval: TimeInterval { 1 / Self.maximumRate }

    public init(minimumQuality: Float = Self.minimumQuality) { self.minimumQuality = minimumQuality }

    /// Whether enough time has passed since the last embedding to measure quality at all.
    public func isDue(at time: TimeInterval) -> Bool {
        guard let lastEmbedding else { return true }
        // A small tolerance so a 15 fps camera (66.7 ms) settles at every second frame, not every third.
        return time - lastEmbedding >= interval - 0.004
    }

    /// Admits the frame for an embedding and records it. A missing quality (the request failed) admits on rate alone.
    public mutating func admit(at time: TimeInterval, quality: Float?) -> Bool {
        guard isDue(at: time) else { return false }
        if let quality, !(quality >= minimumQuality) { return false }
        lastEmbedding = time
        return true
    }
}

// MARK: - Frame rate

/// 30 fps while looking for a face, 15 fps once one is in view (Vision and liveness need no more),
/// back to 30 when the face has been gone for a second.
public struct FaceFrameRatePolicy: Sendable, Equatable {
    public static let searching: Double = 30
    public static let tracking: Double = 15
    public static let faceLostAfter: TimeInterval = 1

    public private(set) var current: Double?
    private var lastFace: TimeInterval?

    /// `preset` is the rate the camera was configured with before it started, so the first frame changes nothing.
    public init(preset: Double? = nil) { current = preset }

    /// The rate to switch to, or nil when the current one is right. Without a preset the first frame sets one.
    public mutating func update(faceFound: Bool, at time: TimeInterval) -> Double? {
        if faceFound { lastFace = time }
        let tracking = lastFace.map { time - $0 < Self.faceLostAfter } ?? false
        let wanted = tracking ? Self.tracking : Self.searching
        guard wanted != current else { return nil }
        current = wanted
        return wanted
    }

    public mutating func reset(preset: Double? = nil) { self = .init(preset: preset) }

    /// The supported rate closest to `fps` among the device's ranges, and which range holds it.
    public static func supported(_ fps: Double, in ranges: [ClosedRange<Double>]) -> (rate: Double, range: Int)? {
        var best: (rate: Double, range: Int)?
        for (index, range) in ranges.enumerated() {
            let rate = min(max(fps, range.lowerBound), range.upperBound)
            if let current = best, abs(current.rate - fps) <= abs(rate - fps) { continue }
            best = (rate, index)
        }
        return best
    }
}

// MARK: - Change filter

/// Passes a value only when it differs from the last one passed, so the main actor hears changes, not frames.
public struct FaceChangeFilter<Value: Equatable & Sendable>: Sendable {
    private var last: Value?
    public init() {}
    public mutating func pass(_ value: Value) -> Bool {
        guard value != last else { return false }
        last = value
        return true
    }
}

// MARK: - Processors

/// What the main actor shows for a scan; equal updates are filtered out on the camera queue.
public struct FaceScanUpdate: Equatable, Sendable {
    public var hint: FaceScanHint
    /// Enrolment progress, 0…1; nil while verifying.
    public var progress: Double?
    public var finished: Bool
    public init(hint: FaceScanHint, progress: Double? = nil, finished: Bool = false) {
        self.hint = hint; self.progress = progress; self.finished = finished
    }
}

/// Per-frame scan logic, run on the camera queue.
public protocol FaceScanProcessor: Sendable {
    mutating func add(_ sample: FaceSample) -> FaceScanUpdate
}

/// Looks for the enrolled face: two matching embeddings and liveness.
public struct FaceVerification: FaceScanProcessor {
    public let index: FaceTemplateIndex
    public let strictness: FaceMatchStrictness
    public private(set) var liveness = FaceLiveness()
    public private(set) var frames = 0
    public private(set) var embeddings = 0
    public private(set) var matches = 0
    public private(set) var bestCentroid: Float = -1
    public private(set) var bestPose: Float = -1
    /// Scan time of the first frame with a measurable face, the first embedding and the match.
    public private(set) var firstFace: TimeInterval?
    public private(set) var firstEmbedding: TimeInterval?
    public private(set) var matchedAt: TimeInterval?

    public init?(template: FaceTemplate, strictness: FaceMatchStrictness) {
        guard let index = FaceTemplateIndex(template) else { return nil }
        self.index = index
        self.strictness = strictness
    }

    public var matched: Bool { matchedAt != nil }

    public mutating func add(_ sample: FaceSample) -> FaceScanUpdate {
        frames += 1
        if let frame = sample.frame {
            liveness.add(frame)
            if firstFace == nil { firstFace = frame.time }
        }
        if let embedding = sample.embedding, let score = index.score(embedding) {
            embeddings += 1
            if firstEmbedding == nil { firstEmbedding = sample.frame?.time }
            bestCentroid = max(bestCentroid, score.centroid)
            bestPose = max(bestPose, score.best)
            if score.centroid >= strictness.threshold && score.best >= strictness.threshold { matches += 1 }
        }
        if matchedAt == nil, matches >= 2, liveness.isLive(strictness: strictness) { matchedAt = sample.frame?.time ?? 0 }
        return FaceScanUpdate(hint: FaceScanHint.required(by: sample) ?? .scanning, finished: matched)
    }
}

/// Records the face from three head poses: straight, then one side, then the other.
/// Each embedding must agree with the straight pose as it arrives; one that does not (blur, a second face)
/// is dropped and replaced, so a single bad frame never throws the whole enrolment away.
public struct FaceEnrolment: FaceScanProcessor {
    public static let perPose = 4
    /// Every pose must look like the same person, so a second face cannot slip into the template.
    public static let minimumAgreement: Float = 0.4
    /// Straight is under this yaw (radians); a side pose lies between `sideYaw`, beyond which landmarks and quality fall off.
    public static let straightYaw = 0.12
    public static let sideYaw = 0.14...0.6
    /// After this many dropped embeddings in a row the hint asks for one face in view.
    public static let disagreementHint = 3

    public private(set) var straight: [[Float]] = []
    public private(set) var sideA: [[Float]] = []
    public private(set) var sideB: [[Float]] = []
    private var straightCenter: [Float]?
    private var firstSideSign: Double = 0
    private var progress: Double = 0
    private var disagreeingInRow = 0
    public private(set) var frames = 0, faceFrames = 0, pointFrames = 0, embedded = 0
    /// Embeddings dropped for not agreeing with the straight pose; frames measured but below the quality gate.
    public private(set) var disagreed = 0, lowQuality = 0
    public private(set) var qualities: [Float] = []
    public private(set) var firstEmbedding: TimeInterval?
    public private(set) var yawLow = Double.infinity, yawHigh = -Double.infinity

    public init() {}

    public var isComplete: Bool { sideB.count >= Self.perPose }
    public var embeddings: [[Float]] { straight + sideA + sideB }

    public mutating func add(_ sample: FaceSample) -> FaceScanUpdate {
        frames += 1
        if sample.frame != nil { faceFrames += 1 }
        if sample.hasPoints { pointFrames += 1 }
        if let quality = sample.quality, quality.isFinite {
            qualities.append(quality)
            if sample.embedding == nil { lowQuality += 1 }
        }
        if sample.embedding != nil {
            embedded += 1
            if firstEmbedding == nil { firstEmbedding = sample.frame?.time }
        }
        if let yaw = sample.frame?.yaw, yaw.isFinite { yawLow = min(yawLow, yaw); yawHigh = max(yawHigh, yaw) }
        if let hint = FaceScanHint.required(by: sample) { return FaceScanUpdate(hint: hint, progress: progress) }
        if let frame = sample.frame, let embedding = sample.embedding, frame.yaw.isFinite { collect(embedding, yaw: frame.yaw) }
        let next: FaceScanHint = disagreeingInRow >= Self.disagreementHint ? .oneFace
            : straight.count < Self.perPose ? .lookStraight : sideA.count < Self.perPose ? .turnSide : .turnOtherSide
        progress = Double(straight.count + sideA.count + sideB.count) / Double(Self.perPose * 3)
        return FaceScanUpdate(hint: next, progress: progress, finished: isComplete)
    }

    private mutating func collect(_ embedding: [Float], yaw: Double) {
        let perPose = Self.perPose
        if straightCenter == nil {
            guard abs(yaw) < Self.straightYaw else { return }
            straight.append(embedding)
            if straight.count == perPose { settleStraight() }
            return
        }
        guard let center = straightCenter, Self.sideYaw.contains(abs(yaw)) else { return }
        guard FaceMatcher.cosine(embedding, center) >= Self.minimumAgreement else {
            disagreed += 1; disagreeingInRow += 1; return
        }
        disagreeingInRow = 0
        if firstSideSign == 0 { firstSideSign = yaw.sign == .minus ? -1 : 1 }
        let onFirst = (yaw < 0) == (firstSideSign < 0)
        if onFirst, sideA.count < perPose { sideA.append(embedding) }
        else if !onFirst, sideA.count >= perPose, sideB.count < perPose { sideB.append(embedding) }
    }

    /// Every pair of straight embeddings must agree; the one that disagrees with the most others is dropped
    /// (the newest on a tie) until they do. Two people taking turns therefore leave only one of them.
    /// The pose is done only when it is full.
    private mutating func settleStraight() {
        while straight.count > 1 {
            let disagreements = straight.indices.map { index in
                straight.indices.filter { $0 != index && FaceMatcher.cosine(straight[index], straight[$0]) < Self.minimumAgreement }.count
            }
            guard let most = disagreements.max(), most > 0, let worst = disagreements.lastIndex(of: most) else { break }
            straight.remove(at: worst)
            disagreed += 1
            disagreeingInRow += 1
        }
        guard straight.count == Self.perPose else { return }
        disagreeingInRow = 0
        straightCenter = FaceMatcher.centroid(straight)
    }

    /// The lowest agreement of any pose with the centroid, or nil when there is nothing to compare.
    public var lowestAgreement: Float? {
        guard let center = FaceMatcher.centroid(embeddings) else { return nil }
        return embeddings.map { FaceMatcher.cosine($0, center) }.min()
    }

    /// The embeddings to store, when all poses agree.
    public var acceptedEmbeddings: [[Float]]? {
        guard isComplete, let lowest = lowestAgreement, lowest >= Self.minimumAgreement else { return nil }
        return embeddings
    }

    /// The median measured capture quality, for tuning the enrolment gate from real scans.
    public var medianQuality: Float? {
        guard !qualities.isEmpty else { return nil }
        return qualities.sorted()[qualities.count / 2]
    }
}

// MARK: - Model output

public enum FaceVectorConversion {
    /// Whether a multi-array's elements sit densely in row-major order, so its buffer can be read in one pass.
    public static func isContiguous(shape: [Int], strides: [Int]) -> Bool {
        guard !shape.isEmpty, shape.count == strides.count, shape.allSatisfy({ $0 > 0 }) else { return false }
        var expected = 1
        for (size, stride) in zip(shape, strides).reversed() {
            if size > 1 && stride != expected { return false }
            expected *= size
        }
        return true
    }

    /// IEEE 754 half-precision values (as raw little-endian bits) widened to Float with vImage.
    public static func floats(fromHalfBits raw: UnsafeRawBufferPointer) -> [Float] {
        let count = raw.count / MemoryLayout<UInt16>.stride
        guard count > 0, let base = raw.baseAddress else { return [] }
        return [Float](unsafeUninitializedCapacity: count) { output, initialized in
            var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: base), height: 1, width: vImagePixelCount(count),
                                       rowBytes: count * MemoryLayout<UInt16>.stride)
            var destination = vImage_Buffer(data: output.baseAddress, height: 1, width: vImagePixelCount(count),
                                            rowBytes: count * MemoryLayout<Float>.stride)
            let error = vImageConvert_Planar16FtoPlanarF(&source, &destination, vImage_Flags(kvImageNoFlags))
            initialized = error == kvImageNoError ? count : 0
        }
    }
}
