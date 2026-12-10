import AVFoundation
import Foundation
import Observation
import os

/// Webcam face unlock for Nova's lock and app curtain. A convenience on a plain RGB camera, not Face ID:
/// a good photo or video may pass, so Touch ID and the password always stay available. The camera and
/// the model run only during a bounded enrolment or scan (the camera stays warm a few seconds after a check).
/// Frames are judged on the camera queue; the main actor hears only changes (a new hint, a progress step, the end).
@MainActor @Observable final class FaceUnlock {
    static let shared = FaceUnlock()

    typealias Hint = FaceScanHint
    enum Problem: Equatable { case cameraDenied, noCamera, model, noMatch, enrolment }
    enum Phase: Equatable {
        case idle
        case enrolling(progress: Double, hint: Hint)
        case scanning(Hint)
        case failed(Problem)
    }
    /// What the notch shows: a scan in progress, then a short success or failure beat.
    enum NotchState: Equatable { case scanning, recognized, failed }

    private(set) var phase: Phase = .idle
    private(set) var notchState: NotchState?
    private(set) var enrolled = false
    /// The camera session for the enrolment preview. It is handed out before the camera starts, so the
    /// preview layer joins the session's first configuration instead of restarting a running one.
    private(set) var previewSession: AVCaptureSession?
    private(set) var isBusy = false

    @ObservationIgnored private var events: AsyncStream<ScanEvent>.Continuation?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var notchReset: Task<Void, Never>?
    /// Counts and scores only (never embeddings or images), so thresholds can be tuned from real scans.
    @ObservationIgnored private let log = Logger(subsystem: "com.limoncreatif.nova", category: "face")

    private init() { Task { await refresh() } }

    /// Face unlock is on, a face is enrolled and the model is installed.
    var isReady: Bool { NovaLock.shared.preferences.faceUnlock && enrolled && FaceModelStore.shared.isReady }

    func refresh() async {
        enrolled = await FaceTemplateStore.shared.load() != nil
        FaceModelStore.shared.refresh()
    }

    func cancel() {
        guard isBusy else { return }
        cancelled = true
        events?.finish()
    }

    /// Records the face from three head poses: straight, then one side, then the other.
    @discardableResult func enroll() async -> Bool {
        // Nova's primer comes before the camera prompt, and only here: unlock never asks.
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined, !(await PermissionCenter.shared.prime(.camera)) {
            setPhase(.failed(.cameraDenied)); return false
        }
        setPhase(.enrolling(progress: 0, hint: .lookStraight))
        if FaceModelStore.shared.isReady, AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            previewSession = FaceScanner.shared.session
        }
        // The camera stays warm after a failed try, so "Try again" starts at once; `endEnrolment` turns it off.
        let outcome = await run(timeout: 45, keepWarm: true, adaptiveRate: false,
                                minimumQuality: FaceEmbeddingGate.enrolmentQuality) { FaceEnrolment() } apply: { [weak self] update in
            self?.setPhase(.enrolling(progress: update.progress ?? 0, hint: update.hint))
        }
        guard case .ended(let enrolment, let finished) = outcome else {
            if cancelled, case .enrolling = phase { setPhase(.idle) }
            return false
        }
        let yawLow = enrolment.yawLow.isFinite ? enrolment.yawLow : 0, yawHigh = enrolment.yawHigh.isFinite ? enrolment.yawHigh : 0
        log.info("enrol \(finished ? "done" : (self.cancelled ? "cancelled" : "timeout"), privacy: .public) frames=\(enrolment.frames, privacy: .public) faces=\(enrolment.faceFrames, privacy: .public) points=\(enrolment.pointFrames, privacy: .public) embeddings=\(enrolment.embedded, privacy: .public) firstEmbedding=\(enrolment.firstEmbedding ?? -1, format: .fixed(precision: 2), privacy: .public)s lowQuality=\(enrolment.lowQuality, privacy: .public) quality=\(enrolment.qualities.min() ?? -1, format: .fixed(precision: 2), privacy: .public)/\(enrolment.medianQuality ?? -1, format: .fixed(precision: 2), privacy: .public) disagreed=\(enrolment.disagreed, privacy: .public) yaw=\(yawLow, format: .fixed(precision: 2), privacy: .public)…\(yawHigh, format: .fixed(precision: 2), privacy: .public) straight=\(enrolment.straight.count, privacy: .public) sideA=\(enrolment.sideA.count, privacy: .public) sideB=\(enrolment.sideB.count, privacy: .public)")
        guard finished else {
            // A timeout reads as a failed enrolment; a cancel returns to idle.
            if case .enrolling = phase { setPhase(cancelled ? .idle : .failed(.enrolment)) }
            return false
        }
        // Every pose must look like the same person, so a second face cannot slip into the template.
        guard let embeddings = enrolment.acceptedEmbeddings else {
            log.info("enrol rejected: poses disagree, lowest=\(enrolment.lowestAgreement ?? -1, format: .fixed(precision: 3), privacy: .public)")
            setPhase(.failed(.enrolment)); return false
        }
        do { try await FaceTemplateStore.shared.save(FaceTemplate(modelID: FaceModelStore.modelID, embeddings: embeddings)) }
        catch { setPhase(.failed(.enrolment)); return false }
        FaceScanner.shared.shutdown()
        enrolled = true
        setPhase(.idle)
        return true
    }

    /// Looks for the enrolled face for up to `timeout` seconds. True needs two matching frames and liveness.
    /// The template is read from the Keychain while the camera starts.
    func verify(timeout: TimeInterval = 8) async -> Bool {
        guard isReady, !isBusy, !Task.isCancelled else { return false }
        let strictness = NovaLock.shared.preferences.faceStrictness
        let started = Date()
        setPhase(.scanning(.scanning))
        showInNotch(.scanning)
        let outcome = await run(timeout: timeout, keepWarm: true) { () async -> FaceVerification? in
            guard let template = await FaceTemplateStore.shared.load(), template.modelID == FaceModelStore.modelID else { return nil }
            return FaceVerification(template: template, strictness: strictness)
        } apply: { [weak self] update in
            self?.setPhase(.scanning(update.hint))
        }
        guard case .ended(let check, let matched) = outcome else {
            if case .scanning = phase { setPhase(.idle) }
            showInNotch(nil)
            return false
        }
        let elapsed = Date().timeIntervalSince(started)
        let stopped = cancelled || Task.isCancelled
        let result = matched ? "match" : (stopped ? "cancelled" : "no match")
        log.info("verify \(result, privacy: .public) \(strictness.rawValue, privacy: .public) elapsed=\(elapsed, format: .fixed(precision: 2), privacy: .public)s firstFace=\(check.firstFace ?? -1, format: .fixed(precision: 2), privacy: .public)s firstEmbedding=\(check.firstEmbedding ?? -1, format: .fixed(precision: 2), privacy: .public)s frames=\(check.frames, privacy: .public) embeddings=\(check.embeddings, privacy: .public) matches=\(check.matches, privacy: .public) centroid=\(check.bestCentroid, format: .fixed(precision: 3), privacy: .public) pose=\(check.bestPose, format: .fixed(precision: 3), privacy: .public) blink=\(check.liveness.sawBlink, privacy: .public) motion=\(check.liveness.sawMotion(strictness), privacy: .public)")
        if matched {
            setPhase(.idle)
            showInNotch(.recognized)
        } else if stopped {
            setPhase(.idle)
            showInNotch(nil)
        } else {
            if case .scanning = phase { setPhase(.failed(.noMatch)) }
            showInNotch(.failed)
        }
        return matched
    }

    func removeAll() async {
        cancel()
        FaceScanner.shared.shutdown()
        await FaceTemplateStore.shared.delete()
        FaceModelStore.shared.remove()
        enrolled = false
        setPhase(.idle)
    }

    func clearProblem() { if case .failed = phase { setPhase(.idle) } }

    /// The enrolment sheet closed: the camera stops now instead of staying warm for a retry.
    func endEnrolment() {
        cancel()
        previewSession = nil
        FaceScanner.shared.shutdown()
        clearProblem()
    }

    /// Loads the model ahead of an enrolment or a test, while settings are open.
    func prewarm() {
        guard NovaLock.shared.preferences.faceUnlock, FaceModelStore.shared.isReady else { return }
        Task.detached(priority: .utility) { await FaceModelCache.shared.prewarm(at: FaceModelStore.compiledURL) }
    }

    /// Observation notifies on every assignment; only real changes may reach the views.
    private func setPhase(_ new: Phase) {
        if phase != new { phase = new }
    }

    private func showInNotch(_ state: NotchState?) {
        notchReset?.cancel()
        if notchState != state { notchState = state }
        guard let state, state != .scanning else { return }
        notchReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(state == .recognized ? 0.9 : 1.3))
            guard !Task.isCancelled else { return }
            self?.notchState = nil
        }
    }

    // MARK: Scan loop

    private enum ScanEvent: Sendable { case update(FaceScanUpdate), modelFailed }
    private enum Outcome<Processor> {
        /// The scan ran; `finished` when the processor completed, false on timeout or cancel.
        case ended(Processor, finished: Bool)
        /// It never ran (busy, no model, no camera, no template); the phase already says why where it matters.
        case unavailable
    }

    /// The processor's state, shared by the camera queue (per frame) and the main actor (at the end).
    private struct ScanJob<Processor: FaceScanProcessor>: Sendable {
        var processor: Processor
        var filter = FaceChangeFilter<FaceScanUpdate>()
        var done = false
    }

    /// Runs the camera until the processor finishes, the timeout passes or `cancel()` is called.
    /// `makeProcessor` runs while the camera starts; returning nil ends the scan before it begins.
    private func run<Processor: FaceScanProcessor>(timeout: TimeInterval, keepWarm: Bool, adaptiveRate: Bool = true,
                                                   minimumQuality: Float = FaceEmbeddingGate.minimumQuality,
                                                   _ makeProcessor: @escaping @Sendable () async -> Processor?,
                                                   apply: @escaping (FaceScanUpdate) -> Void) async -> Outcome<Processor> {
        guard !isBusy else { return .unavailable }
        guard FaceModelStore.shared.isReady else { setPhase(.failed(.model)); return .unavailable }
        guard await FaceScanner.cameraAccess() else { setPhase(.failed(.cameraDenied)); return .unavailable }
        // A cancelled caller (the lock's race already won by Touch ID) never starts the camera.
        guard !isBusy, !Task.isCancelled else { return .unavailable }
        let scanner = FaceScanner.shared
        isBusy = true
        cancelled = false
        // Only changes travel here, a handful per scan; the newest (the end) is never dropped.
        let (stream, continuation) = AsyncStream<ScanEvent>.makeStream(bufferingPolicy: .bufferingNewest(16))
        events = continuation
        defer {
            // A cancelled scan (sheet closed, Touch ID won) does not keep the camera on.
            scanner.detach(keepWarm: keepWarm && !cancelled && !Task.isCancelled)
            isBusy = false
            events = nil
        }
        async let made = makeProcessor()
        do {
            try await scanner.prepare(modelURL: FaceModelStore.compiledURL, adaptiveRate: adaptiveRate)
        } catch {
            _ = await made
            setPhase(.failed(.noCamera)); return .unavailable
        }
        guard let processor = await made, !cancelled, !Task.isCancelled else { return .unavailable }
        let job = OSAllocatedUnfairLock(initialState: ScanJob(processor: processor))
        scanner.attach(minimumQuality: minimumQuality) { sample in
            let event: ScanEvent? = job.withLock { job in
                guard !job.done else { return nil }
                if sample.modelFailed { job.done = true; return .modelFailed }
                let update = job.processor.add(sample)
                if update.finished { job.done = true }
                return job.filter.pass(update) ? .update(update) : nil
            }
            if let event { continuation.yield(event) }
        }
        let timer = Task { try? await Task.sleep(for: .seconds(timeout)); continuation.finish() }
        defer { timer.cancel() }
        // Cancelling the calling task ends the stream's iteration, like `cancel()`.
        var finished = false
        loop: for await event in stream {
            switch event {
            case .modelFailed:
                setPhase(.failed(.model))
                continuation.finish()
                return .unavailable
            case .update(let update):
                apply(update)
                if update.finished { finished = true; continuation.finish(); break loop }
            }
        }
        let final = job.withLock { job in job.done = true; return job.processor }
        return .ended(final, finished: finished)
    }
}
