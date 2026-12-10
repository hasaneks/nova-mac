import AppKit
import Foundation
import Observation

/// Browser downloads in the Downloads folder, read from the file progress browsers publish
/// (`Progress.addSubscriber(forFileURL:)`, the same source Finder's progress bars use). Nova only observes:
/// it never starts, pauses or cancels a download, reads no browser data and keeps no history.
/// A browser that publishes no progress simply never shows here.
@MainActor @Observable final class DownloadMonitor {
    static let shared = DownloadMonitor()

    enum Access: Equatable { case unknown, allowed, denied }

    private(set) var state = DownloadActivityState()
    private(set) var access: Access = .unknown
    /// A finished file under its final name; the hub posts the notice and puts it on the shelf.
    @ObservationIgnored var onFinish: ((URL) -> Void)?

    @ObservationIgnored private var subscriber: Any?
    @ObservationIgnored private var observations: [String: NSKeyValueObservation] = [:]
    @ObservationIgnored private var folder: URL?

    var isRunning: Bool { subscriber != nil }

    /// Subscribes to `folder` (Downloads by default). Reading the folder once is what asks for macOS's
    /// Downloads permission; without it nothing is subscribed and the wings never show a download.
    /// Called again on every settings change, so a permission granted later takes effect then.
    func start(folder override: URL? = nil) {
        guard subscriber == nil else { return }
        guard let folder = override ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            access = .allowed
        } catch {
            access = .denied
            return
        }
        self.folder = folder
        subscriber = Progress.addSubscriber(forFileURL: folder) { progress in
            let handle = ProgressHandle(progress)
            let name = (progress.fileURL ?? progress.userInfo[.fileURLKey] as? URL)?.lastPathComponent ?? ""
            Task { @MainActor in DownloadMonitor.shared.published(handle, fileName: name) }
            return {
                let total = handle.progress.totalUnitCount
                let completed = handle.progress.isFinished || (total > 0 && handle.progress.completedUnitCount >= total)
                let url = handle.progress.fileURL ?? handle.progress.userInfo[.fileURLKey] as? URL
                Task { @MainActor in DownloadMonitor.shared.unpublished(handle, url: url, completed: completed) }
            }
        }
    }

    func stop() {
        if let subscriber { Progress.removeSubscriber(subscriber) }
        subscriber = nil
        folder = nil
        observations.values.forEach { $0.invalidate() }
        observations = [:]
        state = DownloadActivityState()
    }

    private func published(_ handle: ProgressHandle, fileName: String) {
        guard subscriber != nil, !fileName.isEmpty else { return }
        let id = handle.id
        state.begin(id: id, fileName: fileName, now: Date())
        observations[id]?.invalidate()
        // Progress reports often; the wings only change when the whole percent does.
        observations[id] = handle.progress.observe(\.fractionCompleted, options: [.initial, .new]) { progress, _ in
            let indeterminate = progress.isIndeterminate
            let fraction = progress.fractionCompleted
            Task { @MainActor in DownloadMonitor.shared.progressed(id: id, fraction: indeterminate ? nil : fraction) }
        }
    }

    private func progressed(id: String, fraction: Double?) {
        guard let fraction, let item = state.items.first(where: { $0.id == id }) else { return }
        guard DownloadActivityState.percent(fraction) != DownloadActivityState.percent(item.fraction) else { return }
        state.update(id: id, fraction: fraction)
    }

    private func unpublished(_ handle: ProgressHandle, url: URL?, completed: Bool) {
        observations.removeValue(forKey: handle.id)?.invalidate()
        guard let item = state.end(id: handle.id), let url else { return }
        let final = url.deletingLastPathComponent().appendingPathComponent(item.name)
        let lastFraction = item.fraction
        // Browsers rename the partial file just after they stop publishing; give the rename a moment.
        Task { @MainActor [weak self] in
            for _ in 0..<6 {
                let exists = FileManager.default.fileExists(atPath: final.path)
                if DownloadCompletion.isFinished(lastFraction: lastFraction, completedFlag: completed, finalFileExists: exists) {
                    self?.onFinish?(final)
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    #if DEBUG
    /// Gallery only: fixed downloads without a subscription.
    func galleryFixture(_ items: [(name: String, fraction: Double?)]) {
        var fixture = DownloadActivityState()
        for (index, item) in items.enumerated() {
            fixture.begin(id: "gallery-\(index)", fileName: item.name, now: Date().addingTimeInterval(Double(index)))
            if let fraction = item.fraction { fixture.update(id: "gallery-\(index)", fraction: fraction) }
        }
        state = fixture
    }
    #endif
}

/// A published `Progress` passed between the subscriber's queue and the main actor. Only its thread-safe
/// properties are read (Progress is documented as thread-safe).
private final class ProgressHandle: @unchecked Sendable {
    let progress: Progress
    let id: String
    init(_ progress: Progress) {
        self.progress = progress
        id = String(UInt(bitPattern: ObjectIdentifier(progress).hashValue))
    }
}
