import CoreML
import Foundation

/// The loaded AuraFace model. Predictions run only on the scanner's serial queue, one at a time.
final class FaceEmbeddingModel: @unchecked Sendable {
    let model: MLModel
    init(_ model: MLModel) { self.model = model }
}

/// One loaded copy of the embedding model, shared by every scan. Loading takes hundreds of milliseconds
/// (seconds the first time, while Core ML prepares the Neural Engine), so it happens once and is kept
/// for two idle minutes, then released; a memory-pressure warning releases it at once.
actor FaceModelCache {
    static let shared = FaceModelCache()
    static let idleRelease: Duration = .seconds(120)

    private var loaded: (url: URL, model: FaceEmbeddingModel)?
    private var loading: (url: URL, task: Task<FaceEmbeddingModel, Error>)?
    private var idleTimer: Task<Void, Never>?
    private var pressure: DispatchSourceMemoryPressure?

    /// The model at `url`, loading it if needed. Concurrent callers share one load.
    func model(at url: URL) async throws -> FaceEmbeddingModel {
        watchMemoryPressure()
        defer { scheduleRelease() }
        if let loaded, loaded.url == url { return loaded.model }
        if let loading, loading.url == url { return try await loading.task.value }
        let task = Task.detached(priority: .userInitiated) { () throws -> FaceEmbeddingModel in
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .all
            return FaceEmbeddingModel(try MLModel(contentsOf: url, configuration: configuration))
        }
        loading = (url, task)
        do {
            let model = try await task.value
            // A purge or a different model while this one loaded wins; the caller still gets its copy.
            if loading?.url == url { loaded = (url, model) }
            if loading?.url == url { loading = nil }
            return model
        } catch {
            if loading?.url == url { loading = nil }
            throw error
        }
    }

    /// Loads the model ahead of the first scan (after an install, or when a lock prompt is about to appear).
    func prewarm(at url: URL) async {
        _ = try? await model(at: url)
    }

    /// Restarts the idle clock; scans call it when they finish with the model.
    func touch() {
        if loaded != nil { scheduleRelease() }
    }

    /// Drops the cached model. A scan holding its own reference keeps working until it ends.
    func purge() {
        loaded = nil
        loading = nil
        idleTimer?.cancel(); idleTimer = nil
    }

    var isLoaded: Bool { loaded != nil }

    private func scheduleRelease() {
        idleTimer?.cancel()
        idleTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.idleRelease)
            guard !Task.isCancelled else { return }
            await self?.purge()
        }
    }

    private func watchMemoryPressure() {
        guard pressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { Task { await FaceModelCache.shared.purge() } }
        source.resume()
        pressure = source
    }
}
