import Foundation
import Observation
import UniformTypeIdentifiers

/// The Convert surface's flow: a tile, then its choice, then quality for lossy formats, then the run.
enum ShelfConvertStep: Equatable {
    case pick
    case options(TransformIntent)
    case confirm(TransformAction)
    case run(ShelfConvertRun)
}

/// One started Convert action and, once every file has finished, what it produced.
struct ShelfConvertRun: Equatable {
    var action: TransformAction
    var items: [UUID]
    var started: Date
    var outcome: Outcome?

    struct Outcome: Equatable {
        var outputs: [URL]
        var failures: [TransformError]
        var cancelled: Int
        var sourceBytes: Int64
        var outputBytes: Int64
        /// Set when the result could not be saved next to the source.
        var relocatedTo: URL?
    }
}

/// Runs shelf transforms and holds each shelf item's progress for the notch. Work happens off the main
/// actor, at most `concurrentJobs` at a time; the rest wait with an indeterminate spinner.
/// Finished files join the shelf, so they can be dragged straight out.
@MainActor @Observable final class ShelfTransformer {
    static let shared = ShelfTransformer()
    static let concurrentJobs = 2

    enum Phase: Equatable {
        /// Nil while waiting for a slot or while the work has no measurable progress (zip, background removal).
        case running(Double?)
        /// The folder the result went to when the source's folder refused it; nil when saved next to the source.
        case done(relocatedTo: URL?)
        case failed(TransformError)
    }

    private struct Job: Sendable {
        let id: UUID
        let request: FileTransforms.Request
        let items: [UUID]
    }

    private(set) var phases: [UUID: Phase] = [:]
    /// Each item's latest result file, kept after its tile badge clears so the Convert surface can reveal it.
    @ObservationIgnored private(set) var results: [UUID: URL] = [:]
    /// How each item's latest job ended, kept after its tile badge clears: a Convert run that finished
    /// while the notch was closed still shows its failures and the folder its result went to.
    @ObservationIgnored private var records: [UUID: FinishRecord] = [:]
    private struct FinishRecord {
        var time: Date
        var failure: TransformError?
        var relocatedTo: URL?
    }
    var quality: TransformQuality {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: Self.qualityKey) }
    }
    /// Where results go when the source's folder refuses them: Downloads, then Nova's own folder.
    @ObservationIgnored var fallbackFolders: [URL] = ShelfTransformer.defaultFallbackFolders

    @ObservationIgnored private var queue = TransformJobQueue<Job>(limit: ShelfTransformer.concurrentJobs)
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var jobOfItem: [UUID: UUID] = [:]
    @ObservationIgnored private var sources: [URL: TransformSource] = [:]
    @ObservationIgnored private var facts: [URL: ShelfFileFacts] = [:]
    /// Video containers each file reaches only by re-encoding (ProRes or LPCM into MP4); filled in once read.
    private var reencodedContainers: [URL: Set<TransformVideoContainer>] = [:]
    private static let qualityKey = "shelfTransformQuality"

    static var defaultFallbackFolders: [URL] {
        let manager = FileManager.default
        var folders: [URL] = []
        if let downloads = manager.urls(for: .downloadsDirectory, in: .userDomainMask).first { folders.append(downloads) }
        if let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            folders.append(support.appendingPathComponent("NovaMac/Converted", isDirectory: true))
        }
        return folders
    }

    init() {
        quality = UserDefaults.standard.string(forKey: Self.qualityKey).flatMap(TransformQuality.init(rawValue:)) ?? .high
    }

    func kind(of item: ShelfItem) -> TransformFileKind { source(of: item).kind }

    /// The item's kind and exact type, read once per file.
    func source(of item: ShelfItem) -> TransformSource {
        if let known = sources[item.url] { return known }
        let values = try? item.url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey])
        // A privacy-protected folder may hide the file's metadata; its extension still names the type.
        let type = values?.contentType ?? UTType(filenameExtension: item.url.pathExtension)
        let source = TransformSource(kind: TransformFileKind.of(type: type, isDirectory: values?.isDirectory == true,
                                                                fileName: item.url.lastPathComponent),
                                     typeIdentifier: type?.identifier)
        sources[item.url] = source
        if source.kind == .video { readReencodedContainers(item.url) }
        return source
    }

    /// Whether converting these files to the action's container re-encodes at least one of them.
    func reencodes(_ action: TransformAction, items: [ShelfItem]) -> Bool {
        guard case .convertVideo(let container) = action else { return false }
        return items.contains { reencodedContainers[$0.url]?.contains(container) == true }
    }

    private func readReencodedContainers(_ url: URL) {
        Task { [weak self] in
            let containers = await FileTransforms.reencodedContainers(url)
            guard !containers.isEmpty else { return }
            self?.reencodedContainers[url] = containers
        }
    }

    /// Size on disk and pixel size, read once per file for the Convert surface.
    func facts(of item: ShelfItem) -> ShelfFileFacts {
        if let known = facts[item.url] { return known }
        let read = ShelfFileFacts.read(item, kind: kind(of: item))
        facts[item.url] = read
        return read
    }

    func actions(for items: [ShelfItem]) -> [TransformAction] {
        TransformAction.available(for: items.map(source(of:)), writableImages: FileTransforms.writableImageFormats)
    }

    /// Where one item of a Convert run stands; a cleared badge counts as done when a result was recorded.
    func itemState(_ id: UUID, startedAt start: Date) -> TransformItemState {
        switch phases[id] {
        case .running(let value)?: return .running(value)
        case .done?: return .done
        case .failed?: return .failed
        case nil:
            guard let record = record(id, since: start) else { return .cancelled }
            return record.failure == nil ? .done : .failed
        }
    }

    /// The item's finish record when it belongs to a run started at `start` (not an older one).
    private func record(_ id: UUID, since start: Date) -> FinishRecord? {
        records[id].flatMap { $0.time >= start ? $0 : nil }
    }

    /// The run's summary for the progress line.
    func summary(of run: ShelfConvertRun) -> TransformRunSummary {
        TransformRunSummary(run.items.map { itemState($0, startedAt: run.started) })
    }

    /// What the run produced, or nil while any of its files is still working.
    func outcome(of run: ShelfConvertRun, items shelfItems: [ShelfItem]) -> ShelfConvertRun.Outcome? {
        let states = run.items.map { ($0, itemState($0, startedAt: run.started)) }
        guard !states.contains(where: { if case .running = $0.1 { true } else { false } }) else { return nil }
        let done = states.filter { $0.1 == .done }.map(\.0)
        var outputs: [URL] = []
        for id in done { if let url = results[id], !outputs.contains(url) { outputs.append(url) } }
        let failures = run.items.compactMap { id -> TransformError? in
            if case .failed(let error)? = phases[id] { return error }
            return phases[id] == nil ? record(id, since: run.started)?.failure : nil
        }
        let relocated = run.items.lazy.compactMap { id -> URL? in
            if case .done(let folder?)? = self.phases[id] { return folder }
            return self.phases[id] == nil ? self.record(id, since: run.started)?.relocatedTo : nil
        }.first
        let sources = shelfItems.filter { done.contains($0.id) }.map(\.url)
        // A folder has no file size of its own; no before/after for it.
        let hasFolder = sources.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        return .init(outputs: outputs, failures: failures, cancelled: states.filter { $0.1 == .cancelled }.count,
                     sourceBytes: hasFolder ? 0 : Self.bytes(sources), outputBytes: Self.bytes(outputs), relocatedTo: relocated)
    }

    private static func bytes(_ urls: [URL]) -> Int64 {
        urls.reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Single-file actions run once per matching item; merge and zip run once over all of them.
    /// Returns how many items were started: 0 when none accepts the action or all are busy.
    @discardableResult func run(_ action: TransformAction, on items: [ShelfItem], archiveName: String) -> Int {
        let accepted = items.filter { action.accepts(source(of: $0)) }
        // An archive or merge never silently leaves out a file that is still converting.
        if action.isCombining, accepted.contains(where: { jobOfItem[$0.id] != nil }) { return 0 }
        let idle = accepted.filter { jobOfItem[$0.id] == nil }
        guard !idle.isEmpty else { return 0 }
        if action.isCombining {
            if action == .mergePDF && idle.count < 2 { return 0 }
            enqueue(action, items: idle, archiveName: archiveName)
        } else {
            for item in idle { enqueue(action, items: [item], archiveName: archiveName) }
        }
        return idle.count
    }

    /// Stops the item's job: a waiting one is dropped, a running one is cancelled and leaves no file behind.
    func cancel(_ item: ShelfItem) {
        guard let job = jobOfItem[item.id] else { return }
        let dropped = queue.removePending { $0.id == job }
        if dropped.isEmpty {
            tasks[job]?.cancel()
        } else {
            for id in dropped.flatMap(\.items) where jobOfItem[id] == job {
                jobOfItem[id] = nil
                phases[id] = nil
            }
        }
    }

    func dismiss(_ item: ShelfItem) {
        if case .running = phases[item.id] { return }
        phases[item.id] = nil
    }

    private func enqueue(_ action: TransformAction, items: [ShelfItem], archiveName: String) {
        let job = Job(id: UUID(), request: FileTransforms.Request(action: action, sources: items.map(\.url), quality: quality,
                                                                   archiveName: archiveName, fallbackFolders: fallbackFolders),
                      items: items.map(\.id))
        for id in job.items {
            phases[id] = .running(nil)
            jobOfItem[id] = job.id
        }
        queue.enqueue(job)
        startWaiting()
    }

    private func startWaiting() {
        for job in queue.startable() { launch(job) }
    }

    private func launch(_ job: Job) {
        let id = job.id, ids = job.items, request = job.request
        tasks[id] = Task { [weak self] in
            let result: Result<URL, Error>
            do {
                result = .success(try await FileTransforms.run(request) { value in
                    Task { @MainActor in ShelfTransformer.shared.report(value, job: id, items: ids) }
                })
            } catch {
                result = .failure(error)
            }
            self?.finish(job: id, items: ids, source: request.sources.first, result: result)
        }
    }

    private func report(_ value: Double, job: UUID, items: [UUID]) {
        for id in items where jobOfItem[id] == job {
            guard case .running(let old) = phases[id] else { continue }
            // Skip sub-percent steps; each change redraws the ring.
            if let old, abs(old - value) < 0.01 { continue }
            phases[id] = .running(min(max(value, 0), 1))
        }
    }

    private func finish(job: UUID, items: [UUID], source: URL?, result: Result<URL, Error>) {
        tasks[job] = nil
        queue.finished()
        defer { startWaiting() }
        let mine = items.filter { jobOfItem[$0] == job }
        for id in mine { jobOfItem[id] = nil }
        switch result {
        case .success(let output):
            ShelfStore.shared.add([output])
            let folder = output.deletingLastPathComponent().standardizedFileURL
            let relocated = source.map { $0.deletingLastPathComponent().standardizedFileURL.path != folder.path } == true
            let now = Date()
            for id in mine {
                results[id] = output
                records[id] = FinishRecord(time: now, relocatedTo: relocated ? folder : nil)
                phases[id] = .done(relocatedTo: relocated ? folder : nil)
            }
            // A result saved elsewhere keeps its folder label up long enough to read.
            clear(mine, after: .seconds(relocated ? 8 : 2))
        case .failure(is CancellationError):
            for id in mine { phases[id] = nil; records[id] = nil }
        case .failure(let error):
            let failure = error as? TransformError ?? .failed
            let now = Date()
            for id in mine {
                records[id] = FinishRecord(time: now, failure: failure)
                phases[id] = .failed(failure)
            }
            clear(mine, after: .seconds(8))
        }
    }

    private func clear(_ ids: [UUID], after delay: Duration) {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            for id in ids {
                switch phases[id] {
                case .done?, .failed?: phases[id] = nil
                default: break
                }
            }
        }
    }

    #if DEBUG
    /// Gallery renders: fixed states, no work.
    func galleryFixture(_ phases: [UUID: Phase]) { self.phases = phases }
    func galleryResult(_ output: URL, for id: UUID) { results[id] = output }
    /// End-to-end probe: tile badges clear early, as if the 8 s had passed.
    func probeClearBadges() {
        for (id, phase) in phases { if case .running = phase { continue }; phases[id] = nil }
    }
    #endif
}
