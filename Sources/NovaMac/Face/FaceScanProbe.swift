import AppKit
import os
import QuartzCore

#if DEBUG
/// Debug-only: `Nova --face-scan-probe` runs the real camera pipeline twice — cold, then warm a second
/// later — and prints how long it took to the camera running, the first frame, the first face, the first
/// embedding and, when a face is enrolled, the match decision. Then it quits. It needs camera access and
/// a person in front of the camera; nothing is stored or logged beyond these timings.
@MainActor enum FaceScanProbe {
    static var requested: Bool { CommandLine.arguments.contains("--face-scan-probe") }
    static let timeout: TimeInterval = 8

    struct Timings: Sendable {
        var prepare: TimeInterval?
        var firstFrame: TimeInterval?
        var firstFace: TimeInterval?
        var firstEmbedding: TimeInterval?
        var decision: TimeInterval?
        var frames = 0
        var embeddings = 0
    }

    private struct ProbeState: Sendable {
        var timings = Timings()
        var verification: FaceVerification?
        var done = false
    }

    static func run() {
        Task { @MainActor in
            guard await FaceScanner.cameraAccess() else { print("face-scan-probe: camera access denied"); exit(1) }
            let modelURL = FaceModelStore.isInstalled ? FaceModelStore.compiledURL : nil
            if modelURL == nil { print("face-scan-probe: model not installed; measuring camera and Vision only") }
            let template = await FaceTemplateStore.shared.load().flatMap { $0.modelID == FaceModelStore.modelID ? $0 : nil }
            if template == nil { print("face-scan-probe: no enrolled face; no decision is measured") }
            for pass in ["cold", "warm"] {
                guard let timings = await measure(modelURL: modelURL, template: template) else { exit(1) }
                print(report(pass, timings, hasTemplate: template != nil))
                try? await Task.sleep(for: .seconds(1))
            }
            FaceScanner.shared.shutdown()
            try? await Task.sleep(for: .milliseconds(300))
            exit(0)
        }
    }

    private static func measure(modelURL: URL?, template: FaceTemplate?) async -> Timings? {
        let scanner = FaceScanner.shared
        let start = CACurrentMediaTime()
        do { try await scanner.prepare(modelURL: modelURL) } catch {
            print("face-scan-probe: no camera"); return nil
        }
        let prepared = CACurrentMediaTime() - start
        let verification = template.flatMap { FaceVerification(template: $0, strictness: .balanced) }
        let state = OSAllocatedUnfairLock(initialState: ProbeState(verification: verification))
        let (ended, finish) = AsyncStream<Void>.makeStream()
        let wantsEmbedding = modelURL != nil
        scanner.attach { sample in
            let now = CACurrentMediaTime() - start
            let stop = state.withLock { state -> Bool in
                guard !state.done else { return false }
                state.timings.frames += 1
                if state.timings.firstFrame == nil { state.timings.firstFrame = now }
                if sample.frame != nil, state.timings.firstFace == nil { state.timings.firstFace = now }
                if sample.embedding != nil {
                    state.timings.embeddings += 1
                    if state.timings.firstEmbedding == nil { state.timings.firstEmbedding = now }
                }
                if var check = state.verification {
                    _ = check.add(sample)
                    state.verification = check
                    if check.matched { state.timings.decision = now; state.done = true }
                } else {
                    state.done = wantsEmbedding ? state.timings.firstEmbedding != nil : state.timings.firstFace != nil
                }
                return state.done
            }
            if stop { finish.finish() }
        }
        let timer = Task { try? await Task.sleep(for: .seconds(timeout)); finish.finish() }
        for await _ in ended {}
        timer.cancel()
        scanner.detach(keepWarm: true)
        var timings = state.withLock { state in state.done = true; return state.timings }
        timings.prepare = prepared
        return timings
    }

    private static func report(_ pass: String, _ timings: Timings, hasTemplate: Bool) -> String {
        func ms(_ value: TimeInterval?) -> String { value.map { String(format: "%.0f ms", $0 * 1000) } ?? "—" }
        var line = "face-scan-probe \(pass): camera \(ms(timings.prepare)), first frame \(ms(timings.firstFrame)), "
            + "first face \(ms(timings.firstFace)), first embedding \(ms(timings.firstEmbedding))"
        if hasTemplate { line += ", decision " + (timings.decision.map { ms($0) + " (match)" } ?? "no match in \(Int(timeout)) s") }
        return line + ", frames \(timings.frames), embeddings \(timings.embeddings)"
    }
}
#endif
