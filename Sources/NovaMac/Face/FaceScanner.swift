import AVFoundation
import CoreImage
import CoreML
import QuartzCore
import Vision

/// The shared camera pipeline for face unlock: frames → Vision face box and landmarks (+ capture quality) →
/// aligned 112×112 crop → AuraFace embedding. The session starts for a scan and stays warm for
/// `warmHold` afterwards, so a second check right after the first skips the camera's cold start;
/// nothing runs otherwise. All mutable state lives on `queue`; callers never block on it.
final class FaceScanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let shared = FaceScanner()
    enum Failure: Error { case noCamera }

    /// How long the camera keeps running after a scan, for back-to-back checks.
    static let warmHold: TimeInterval = 8
    /// Exposure and white balance settle during the first frames after a cold start; they are skipped.
    private static let warmUp: CFTimeInterval = 0.15
    private static let minimumFaceWidth: CGFloat = 0.12
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Configured once on `queue`; hand it to a preview only after `prepare()` has returned.
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.nova.mac.face.scanner", qos: .userInteractive)

    // Queue-confined state.
    private var device: AVCaptureDevice?
    private var model: FaceEmbeddingModel?
    private var modelLoading = false
    private var modelFailed = false
    /// Bumped on every stop, so a model that finishes loading after the camera stopped is dropped.
    private var generation = 0
    private var handler: (@Sendable (FaceSample) -> Void)?
    private var runningSince: CFTimeInterval = 0
    private var attachedAt: CFTimeInterval = 0
    private var coolDown: DispatchWorkItem?
    private var gate = FaceEmbeddingGate()
    private var rate = FaceFrameRatePolicy()
    /// Verification drops to 15 fps while a face is in view; enrolment keeps the rate the camera started with.
    private var adaptiveRate = true
    private var crop: CVPixelBuffer?
    // Reused for every frame; Vision replaces their results on each perform.
    // Revision 3 face rectangles carry a continuous yaw and roll; landmarks then reuse those faces.
    private let rectanglesRequest: VNDetectFaceRectanglesRequest = {
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        return request
    }()
    private let landmarksRequest: VNDetectFaceLandmarksRequest = {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        return request
    }()
    private let qualityRequest = VNDetectFaceCaptureQualityRequest()
    private let context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: FaceScanner.sRGB])

    static func cameraAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }
    static var cameraDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }
    static var hasCamera: Bool { camera() != nil }

    private static func camera() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video)
    }

    // MARK: Lifecycle

    /// Starts the camera (or keeps the warm one) and begins loading the model in parallel.
    /// Returns once the session runs; frames before the model is ready carry no embedding.
    /// The frame rate is set before the session starts, so no frame waits on a format change.
    func prepare(modelURL: URL?, adaptiveRate: Bool = true) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                coolDown?.cancel(); coolDown = nil
                do {
                    // The model loads off this queue while the camera spins up on it.
                    if let modelURL { loadModel(modelURL) }
                    try configureIfNeeded()
                    self.adaptiveRate = adaptiveRate
                    if !session.isRunning {
                        setFrameRate(FaceFrameRatePolicy.searching)
                        rate.reset(preset: FaceFrameRatePolicy.searching)
                        session.startRunning()
                        runningSince = CACurrentMediaTime()
                    } else if !adaptiveRate, rate.current != FaceFrameRatePolicy.searching {
                        // A warm camera left at 15 fps by a check goes back to the enrolment rate.
                        setFrameRate(FaceFrameRatePolicy.searching)
                        rate.reset(preset: FaceFrameRatePolicy.searching)
                    }
                    continuation.resume()
                } catch {
                    stopNow()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Delivers analysed frames to `handler` on the camera queue until `detach`.
    func attach(minimumQuality: Float = FaceEmbeddingGate.minimumQuality, _ handler: @escaping @Sendable (FaceSample) -> Void) {
        queue.async { [self] in
            self.handler = handler
            attachedAt = CACurrentMediaTime()
            gate = FaceEmbeddingGate(minimumQuality: minimumQuality)
        }
    }

    /// Stops delivering frames. The camera keeps running for `warmHold` unless `keepWarm` is false.
    func detach(keepWarm: Bool = true) {
        queue.async { [self] in
            handler = nil
            coolDown?.cancel(); coolDown = nil
            guard keepWarm, session.isRunning else { stopNow(); return }
            let item = DispatchWorkItem { [weak self] in self?.stopNow() }
            coolDown = item
            queue.asyncAfter(deadline: .now() + Self.warmHold, execute: item)
        }
    }

    /// Stops the camera now and lets the model go (face unlock turned off, model removed).
    func shutdown() { detach(keepWarm: false) }

    private func stopNow() {
        coolDown?.cancel(); coolDown = nil
        handler = nil
        if session.isRunning { session.stopRunning() }
        generation += 1
        model = nil
        modelLoading = false
        modelFailed = false
        crop = nil
        rate.reset()
        Task { await FaceModelCache.shared.touch() }
    }

    private func loadModel(_ url: URL) {
        guard model == nil, !modelLoading else { return }
        modelLoading = true
        modelFailed = false
        let generation = generation
        Task.detached(priority: .userInitiated) { [self] in
            let result: FaceEmbeddingModel?
            do { result = try await FaceModelCache.shared.model(at: url) } catch { result = nil }
            queue.async { [self] in
                guard generation == self.generation else { return }
                modelLoading = false
                if let result { model = result } else { modelFailed = true }
            }
        }
    }

    private func configureIfNeeded() throws {
        if let device, device.isConnected, !session.inputs.isEmpty, !session.outputs.isEmpty { return }
        guard let camera = Self.camera(), let input = try? AVCaptureDeviceInput(device: camera) else { throw Failure.noCamera }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        // 640×480 is plenty for a 112-pixel face crop and starts faster than HD.
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        guard session.canAddInput(input) else { throw Failure.noCamera }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        // The camera's own biplanar YUV: no per-frame BGRA conversion; Vision and Core Image read it directly.
        let native = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let format = output.availableVideoPixelFormatTypes.contains(native) ? native : kCVPixelFormatType_32BGRA
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw Failure.noCamera }
        session.addOutput(output)
        device = camera
    }

    /// Caps the frame rate (`activeVideoMinFrameDuration`) within what the active format supports.
    private func setFrameRate(_ fps: Double) {
        guard let device else { return }
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        guard let choice = FaceFrameRatePolicy.supported(fps, in: ranges.map { $0.minFrameRate...$0.maxFrameRate }) else { return }
        let range = ranges[choice.range]
        // Clamp in CMTime so rounding can never step outside the range (which would raise).
        var duration = CMTime(value: 1000, timescale: CMTimeScale((choice.rate * 1000).rounded()))
        duration = CMTimeMaximum(range.minFrameDuration, CMTimeMinimum(range.maxFrameDuration, duration))
        do { try device.lockForConfiguration() } catch { return }
        device.activeVideoMinFrameDuration = duration
        device.unlockForConfiguration()
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // A warm camera with no scan attached costs one early return per frame.
        guard let handler, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CACurrentMediaTime()
        guard now - runningSince >= Self.warmUp else { return }
        let time = now - attachedAt
        var sample = analyze(pixels, time: time)
        sample.modelFailed = modelFailed
        if adaptiveRate, let fps = rate.update(faceFound: sample.faceCount > 0, at: time) { setFrameRate(fps) }
        handler(sample)
    }

    private func analyze(_ pixels: CVPixelBuffer, time: CFTimeInterval) -> FaceSample {
        // One handler per frame: face boxes, landmarks on that one face, then quality on the same face.
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        try? handler.perform([rectanglesRequest])
        let boxes = rectanglesRequest.results ?? []
        var sample = FaceSample(faceCount: boxes.count)
        guard boxes.count == 1, let box = boxes.first else { return sample }
        guard box.boundingBox.width >= Self.minimumFaceWidth else { sample.tooFar = true; return sample }
        landmarksRequest.inputFaceObservations = [box]
        try? handler.perform([landmarksRequest])
        // Landmarks return the face with its yaw and roll from the rectangles pass.
        guard let face = landmarksRequest.results?.first, let landmarks = face.landmarks else { return sample }
        let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        let points = Self.fivePoints(landmarks, size: size)
        let estimate = points.flatMap(FaceGeometry.estimatedPose)
        let yaw = (face.yaw ?? box.yaw)?.doubleValue ?? estimate?.yaw ?? .nan
        let roll = (face.roll ?? box.roll)?.doubleValue ?? estimate?.roll ?? .nan
        sample.frame = FaceFrame(time: time, yaw: yaw, roll: roll, eyeOpenness: Self.eyeOpenness(landmarks, size: size))
        sample.hasPoints = points != nil
        // Quality and the embedding only when an embedding is due (≤ 8 Hz) and the model is loaded.
        guard let points, let model, gate.isDue(at: time) else { return sample }
        qualityRequest.inputFaceObservations = [face]
        try? handler.perform([qualityRequest])
        sample.quality = qualityRequest.results?.first?.faceCaptureQuality
        guard gate.admit(at: time, quality: sample.quality) else { return sample }
        sample.embedding = embedding(pixels, points: points, model: model)
        return sample
    }

    /// Eye centres, nose tip and mouth corners in image coordinates (Vision's: origin bottom-left),
    /// ordered as the ArcFace template: image-left eye, image-right eye, nose, image-left and image-right mouth corner.
    private static func fivePoints(_ landmarks: VNFaceLandmarks2D, size: CGSize) -> [CGPoint]? {
        guard let left = landmarks.leftPupil?.pointsInImage(imageSize: size).first,
              let right = landmarks.rightPupil?.pointsInImage(imageSize: size).first,
              let crest = landmarks.noseCrest?.pointsInImage(imageSize: size), let crestTip = crest.last,
              let nose = landmarks.nose?.pointsInImage(imageSize: size), !nose.isEmpty,
              let lips = landmarks.outerLips?.pointsInImage(imageSize: size), lips.count >= 2 else { return nil }
        let eyes = [left, right].sorted { $0.x < $1.x }
        let noseCenter = CGPoint(x: nose.map(\.x).reduce(0, +) / CGFloat(nose.count),
                                 y: nose.map(\.y).reduce(0, +) / CGFloat(nose.count))
        let noseTip = CGPoint(x: (crestTip.x + noseCenter.x) / 2, y: (crestTip.y + noseCenter.y) / 2)
        guard let mouthLeft = lips.min(by: { $0.x < $1.x }), let mouthRight = lips.max(by: { $0.x < $1.x }) else { return nil }
        return [eyes[0], eyes[1], noseTip, mouthLeft, mouthRight]
    }

    private static func eyeOpenness(_ landmarks: VNFaceLandmarks2D, size: CGSize) -> Double {
        func ratio(_ region: VNFaceLandmarkRegion2D?) -> Double? {
            guard let points = region?.pointsInImage(imageSize: size), points.count >= 4 else { return nil }
            let xs = points.map(\.x), ys = points.map(\.y)
            let width = (xs.max() ?? 0) - (xs.min() ?? 0)
            guard width > 1 else { return nil }
            return Double(((ys.max() ?? 0) - (ys.min() ?? 0)) / width)
        }
        let values = [ratio(landmarks.leftEye), ratio(landmarks.rightEye)].compactMap { $0 }
        return values.isEmpty ? .nan : values.reduce(0, +) / Double(values.count)
    }

    private func embedding(_ pixels: CVPixelBuffer, points: [CGPoint], model: FaceEmbeddingModel) -> [Float]? {
        // The template is y-down; Core Image and Vision are y-up, so flip it into the crop's y-up space.
        let side = FaceGeometry.cropSide
        let target = FaceGeometry.arcFaceTemplate.map { CGPoint(x: $0.x, y: side - $0.y) }
        guard let transform = FaceGeometry.similarity(from: points, to: target), let buffer = cropBuffer() else { return nil }
        let aligned = CIImage(cvPixelBuffer: pixels).transformed(by: transform)
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        context.render(aligned, to: buffer, bounds: CGRect(x: 0, y: 0, width: side, height: side), colorSpace: Self.sRGB)
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["face": MLFeatureValue(pixelBuffer: buffer)]),
              let output = try? model.model.prediction(from: input),
              let array = output.featureValue(for: "embedding")?.multiArrayValue else { return nil }
        return FaceMatcher.normalized(Self.floats(array))
    }

    /// The model's FP16 output widened in one vImage pass instead of 512 boxed `NSNumber` reads.
    private static func floats(_ array: MLMultiArray) -> [Float] {
        let count = array.count
        if FaceVectorConversion.isContiguous(shape: array.shape.map(\.intValue), strides: array.strides.map(\.intValue)) {
            switch array.dataType {
            case .float16:
                return array.withUnsafeBytes { raw in
                    FaceVectorConversion.floats(fromHalfBits: UnsafeRawBufferPointer(rebasing: raw.prefix(count * 2)))
                }
            case .float32:
                return array.withUnsafeBufferPointer(ofType: Float.self) { Array($0.prefix(count)) }
            default:
                break
            }
        }
        return (0..<count).map { array[$0].floatValue }
    }

    private func cropBuffer() -> CVPixelBuffer? {
        if let crop { return crop }
        let side = Int(FaceGeometry.cropSide)
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        CVPixelBufferCreate(kCFAllocatorDefault, side, side, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        crop = buffer
        return buffer
    }
}
