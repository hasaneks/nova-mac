import CoreML
import CryptoKit
import Foundation
import Observation
import os

/// The AuraFace embedding model (fal.ai, Apache-2.0), converted to Core ML by `scripts/convert_auraface.py`.
/// It is downloaded only when the user asks (face unlock on, or the model card), verified against a SHA-256
/// before anything is unpacked, compiled on this Mac, warmed for the Neural Engine and removed again when
/// face unlock is turned off. Without a published address the store says so; it never pretends.
@MainActor @Observable final class FaceModelStore {
    static let shared = FaceModelStore()

    typealias State = FaceModelPhase

    nonisolated static let modelID = "auraface-v1-fp16"
    /// SHA-256 of `AuraFace-v1.mlpackage.zip` as produced by the conversion script; used when the
    /// Info.plist leaves `NovaFaceModelSHA256` empty, and by the debug local install.
    nonisolated static let archiveSHA256 = "0b542e1cbe32acda9aacb0281e29e4e4ac163ceafb29bae0bc057c4386aa076e"
    nonisolated static let archiveBytes: Int64 = 120_417_494
    /// Where the archive is published: `NovaFaceModelURL` / `NovaFaceModelSHA256` in Info.plist
    /// (Resources/Info-Additions.plist). An empty address means the model is unavailable.
    nonisolated static let source: FaceModelSource? = FaceModelSource(
        url: Bundle.main.object(forInfoDictionaryKey: "NovaFaceModelURL") as? String,
        sha256: Bundle.main.object(forInfoDictionaryKey: "NovaFaceModelSHA256") as? String,
        pinnedSHA256: archiveSHA256)

    private var machine = FaceModelMachine()
    /// Bytes on disk once installed.
    private(set) var installedBytes: Int64?
    /// The archive's size: the server's Content-Length once known, the conversion script's size before.
    private(set) var downloadBytes: Int64 = FaceModelStore.archiveBytes

    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    /// The running download's token; a cancelled download still unwinding must not touch a newer one's state.
    @ObservationIgnored private var downloadID: UUID?
    @ObservationIgnored private let log = Logger(subsystem: "com.limoncreatif.nova", category: "face")

    private init() { refresh() }

    nonisolated static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NovaMac/Models", isDirectory: true)
    }
    nonisolated static var compiledURL: URL { directory.appendingPathComponent("AuraFace-v1.mlmodelc", isDirectory: true) }
    nonisolated static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: compiledURL.appendingPathComponent("coremldata.bin").path)
    }

    var state: FaceModelPhase { machine.phase }
    var isReady: Bool { state == .ready }
    var isAvailable: Bool { Self.source != nil }

    func refresh() {
        let installed = Self.isInstalled
        if machine.handle(.refreshed(installed: installed, sourceAvailable: isAvailable)) || installed {
            installedBytes = installed ? Self.size(of: Self.compiledURL) : nil
        }
    }

    // MARK: Download

    /// Starts a download in the background; does nothing while one runs or when the model is installed.
    func startDownload() {
        refresh()
        guard let source = Self.source, machine.handle(.startDownload) else { return }
        let id = UUID()
        downloadID = id
        downloadTask = Task { [weak self] in await self?.performDownload(source, id: id) }
    }

    /// Downloads, verifies and installs the model, returning when it is done (or failed, or was cancelled).
    func download() async {
        startDownload()
        await downloadTask?.value
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    private func performDownload(_ source: FaceModelSource, id: UUID) async {
        defer { if downloadID == id { downloadTask = nil; downloadID = nil } }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let progress = DownloadProgress { fraction, expected in
            Task { @MainActor in FaceModelStore.shared.reportProgress(fraction, expected: expected) }
        }
        var attempt = 0
        while true {
            // Removed (and maybe restarted) while this attempt waited: a newer download owns the state now.
            guard downloadID == id else { return }
            machine.handle(.progress(0))
            var retryAfter: TimeInterval?
            do {
                let (file, response) = try await session.download(from: source.url, delegate: progress)
                defer { try? FileManager.default.removeItem(at: file) }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 {
                    guard downloadID == id, machine.handle(.downloaded) else { return }   // removed while the last bytes arrived
                    try? await installVerified(file, sha256: source.sha256)
                    return
                }
                retryAfter = FaceModelRetryPolicy.delay(afterAttempt: attempt, urlErrorCode: nil, httpStatus: status)
                log.info("face model download HTTP \(status, privacy: .public), attempt \(attempt + 1, privacy: .public)")
            } catch {
                let code = (error as? URLError)?.code
                if Task.isCancelled || error is CancellationError || code == .cancelled {
                    if downloadID == id { machine.handle(.cancelled) }
                    return
                }
                retryAfter = FaceModelRetryPolicy.delay(afterAttempt: attempt, urlErrorCode: code?.rawValue, httpStatus: nil)
                log.info("face model download error \(code?.rawValue ?? 0, privacy: .public), attempt \(attempt + 1, privacy: .public)")
            }
            guard downloadID == id else { return }
            guard let retryAfter else { machine.handle(.failed(.network)); return }
            do { try await Task.sleep(for: .seconds(retryAfter)) } catch { if downloadID == id { machine.handle(.cancelled) }; return }
            attempt += 1
        }
    }

    private func reportProgress(_ fraction: Double, expected: Int64?) {
        if let expected, expected > 0, expected != downloadBytes { downloadBytes = expected }
        machine.handle(.progress(fraction))
    }

    // MARK: Install

    /// Verifies a local archive's SHA-256, unpacks the `.mlpackage`, compiles it and moves it into place
    /// (the debug `--install-face-model` path; the download uses the same steps).
    func install(archive: URL) async throws {
        downloadTask?.cancel()
        guard machine.handle(.installLocal) else { throw FaceModelError.busy }
        try await installVerified(archive, sha256: Self.source?.sha256 ?? Self.archiveSHA256)
    }

    private func installVerified(_ archive: URL, sha256: String) async throws {
        do {
            try await Self.verify(archive: archive, sha256: sha256)
        } catch {
            machine.handle(.failed(.checksum)); throw error
        }
        machine.handle(.verified)
        do {
            try await Self.unpackAndCompile(archive: archive)
        } catch {
            machine.handle(.failed(error as? FaceModelError == .unpack ? .unpack : .compile)); throw error
        }
        machine.handle(.installed)
        installedBytes = Self.size(of: Self.compiledURL)
        // The first load prepares the model for the Neural Engine (seconds); do it now, not during the first scan,
        // and keep it cached for the enrolment that usually follows.
        await FaceModelCache.shared.purge()
        await FaceModelCache.shared.prewarm(at: Self.compiledURL)
    }

    func remove() {
        downloadTask?.cancel()
        downloadTask = nil; downloadID = nil
        FaceScanner.shared.shutdown()
        Task { await FaceModelCache.shared.purge() }
        try? FileManager.default.removeItem(at: Self.directory)
        machine.handle(.removed(sourceAvailable: isAvailable))
        installedBytes = nil
        refresh()
    }

    // MARK: Files

    private nonisolated static func verify(archive: URL, sha256: String) async throws {
        try await Task.detached(priority: .utility) {
            guard FaceModelSource.matches(try digest(of: archive), expected: sha256) else { throw FaceModelError.checksum }
        }.value
    }

    private nonisolated static func unpackAndCompile(archive: URL) async throws {
        try await Task.detached(priority: .utility) {
            let fileManager = FileManager.default
            let scratch = fileManager.temporaryDirectory.appendingPathComponent("NovaFaceModel-\(UUID().uuidString)", isDirectory: true)
            try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? fileManager.removeItem(at: scratch) }
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", archive.path, scratch.path]
            do { try unzip.run() } catch { throw FaceModelError.unpack }
            unzip.waitUntilExit()
            guard unzip.terminationStatus == 0 else { throw FaceModelError.unpack }
            let package = scratch.appendingPathComponent("AuraFace.mlpackage", isDirectory: true)
            guard fileManager.fileExists(atPath: package.path) else { throw FaceModelError.unpack }
            let compiled: URL
            do { compiled = try await MLModel.compileModel(at: package) } catch { throw FaceModelError.compile }
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
            if fileManager.fileExists(atPath: compiledURL.path) { try fileManager.removeItem(at: compiledURL) }
            try fileManager.moveItem(at: compiled, to: compiledURL)
        }.value
    }

    private nonisolated static func digest(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func size(of directory: URL) -> Int64? {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return nil }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total > 0 ? total : nil
    }
}

enum FaceModelError: Error { case download, checksum, unpack, compile, busy }

/// Download progress, reported at most every half percent so the main actor is not flooded.
private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, Sendable {
    let report: @Sendable (Double, Int64?) -> Void
    private let last = OSAllocatedUnfairLock(initialState: -1.0)
    init(report: @escaping @Sendable (Double, Int64?) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        let fraction = min(1, Double(totalBytesWritten) / Double(expected ?? FaceModelStore.archiveBytes))
        let due = last.withLock { last in
            guard fraction - last >= 0.005 || fraction >= 1 || fraction < last else { return false }
            last = fraction
            return true
        }
        if due { report(fraction, expected) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
