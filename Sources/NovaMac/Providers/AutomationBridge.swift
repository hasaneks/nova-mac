import AppKit
import Carbon
import Foundation
import OSAKit

enum AutomationBridgeError: Error, Sendable, Equatable {
    case targetNotAllowed, notRunning, permissionRequired, denied, unavailable
    /// The app has no scripting dictionary with the needed terms.
    case notScriptable
    /// A browser refused page JavaScript ("Allow JavaScript from Apple Events" is off).
    case javaScriptBlocked
    case timedOut, outputTooLarge, failed, cancelled
}

typealias AutomationExecutor = @Sendable (String, String, Bool) async throws -> Data

/// Only bundled JXA scripts use this bridge. It is not an arbitrary user-script interface.
actor AutomationBridge {
    private let executor: AutomationExecutor
    static let allowedTargets: Set<String> = Set(MusicPlayer.allCases.map(\.bundleID)).union(["com.apple.Notes"])

    init(executor: @escaping AutomationExecutor = AutomationWorker.execute) { self.executor = executor }

    func execute(source: String, targetBundleID: String, requestPermission: Bool = false) async throws -> Data {
        guard Self.allowedTargets.contains(targetBundleID) else { throw AutomationBridgeError.targetNotAllowed }
        guard source.utf8.count <= 64 * 1024 else { throw AutomationBridgeError.outputTooLarge }
        guard !Task.isCancelled else { throw AutomationBridgeError.cancelled }
        let result = try await executor(source, targetBundleID, requestPermission)
        guard !Task.isCancelled else { throw AutomationBridgeError.cancelled }
        guard result.count <= 256 * 1024 else { throw AutomationBridgeError.outputTooLarge }
        return result
    }
}

/// Scripts run in-process through OSAKit (public `OSAScript` with the JavaScript OSA language), so the
/// Apple Events and the TCC Automation consent are attributed to Nova itself — the same process that runs
/// the `AEDeterminePermissionToAutomateTarget` preflight. A child `osascript` process would be a separate
/// responsible-process chain and could be denied or prompted independently of Nova's grant.
///
/// OSA is not thread-safe, so each script runs on one dedicated worker thread that owns its own
/// `OSALanguageInstance`. An in-process Apple Event cannot be interrupted, so a watchdog answers the caller
/// with `.timedOut` and retires a stuck worker; the next job gets a fresh worker. Abandoned workers exit when
/// their blocked event returns (AppleScript's own event timeout bounds that).
enum AutomationWorker {
    static func execute(source: String, targetBundleID: String, requestPermission: Bool) async throws -> Data {
        let pid = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: targetBundleID).first?.processIdentifier
        }
        guard let pid else { throw AutomationBridgeError.notRunning }
        return try await execute(source: source, pid: pid, requestPermission: requestPermission)
    }

    static func execute(source: String, pid: pid_t, requestPermission: Bool) async throws -> Data {
        // A consent prompt waits for the user; reads and controls must answer quickly.
        let timeout: Duration = requestPermission ? .seconds(120) : .seconds(6)
        let job = ScriptJob(source: source, pid: pid, requestPermission: requestPermission, timeout: timeout)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                job.onFinish { continuation.resume(with: $0) }
                ScriptRunner.shared.submit(job)
            }
        } onCancel: { job.finish(.failure(.cancelled)) }
    }

    /// Runs on the worker thread.
    fileprivate static func run(_ job: ScriptJob, language: OSALanguageInstance) -> Result<Data, AutomationBridgeError> {
        do {
            try preflight(pid: job.pid, requestPermission: job.requestPermission)
            guard !job.isFinished else { return .failure(.cancelled) }
            let script = OSAScript(source: job.source, from: nil, languageInstance: language, using: [])
            var errorInfo: NSDictionary?
            guard let result = script.executeAndReturnError(&errorInfo) else {
                return .failure(classify(errorInfo))
            }
            // Raw script errors and results are never logged: they can contain track titles or note text.
            let data = Data((result.stringValue ?? "").utf8)
            guard data.count <= 256 * 1024 else { return .failure(.outputTooLarge) }
            return .success(data)
        } catch let error as AutomationBridgeError {
            return .failure(error)
        } catch { return .failure(.failed) }
    }

    private static func preflight(pid: pid_t, requestPermission: Bool) throws {
        var address = AEAddressDesc()
        var processID = pid
        let created = withUnsafePointer(to: &processID) {
            AECreateDesc(DescType(typeKernelProcessID), $0, MemoryLayout<pid_t>.size, &address)
        }
        guard created == noErr else { throw AutomationBridgeError.failed }
        defer { AEDisposeDesc(&address) }
        let permission = AEDeterminePermissionToAutomateTarget(&address, AEEventClass(typeWildCard), AEEventID(typeWildCard), requestPermission)
        switch permission {
        case noErr: return
        case OSStatus(errAEEventWouldRequireUserConsent): throw AutomationBridgeError.permissionRequired
        case OSStatus(errAEEventNotPermitted): throw AutomationBridgeError.denied
        case OSStatus(procNotFound): throw AutomationBridgeError.notRunning
        default: throw AutomationBridgeError.failed
        }
    }

    static func classify(_ info: NSDictionary?) -> AutomationBridgeError {
        let rawNumber = info?[OSAScriptErrorNumberKey]
        let number = (rawNumber as? NSNumber)?.intValue ?? (rawNumber as? String).flatMap { Int($0) }
        let message = info?[OSAScriptErrorMessageKey] as? String ?? ""
        if message.contains("NOVA_NOT_RUNNING") { return .notRunning }
        if message.contains("NOVA_JS_BLOCKED") { return .javaScriptBlocked }
        switch number {
        case -600, -609: return .notRunning
        case -1743: return .denied
        case -1744: return .permissionRequired
        case -1712: return .timedOut
        case -1708: return .notScriptable
        default: return .failed
        }
    }
}

/// One script execution. Completion is delivered exactly once: by the worker, the watchdog or cancellation.
private final class ScriptJob: @unchecked Sendable {
    let source: String
    let pid: pid_t
    let requestPermission: Bool
    /// Measured from the moment the worker starts the job; time spent queued has its own deadline in `ScriptRunner`.
    let timeout: Duration
    private let lock = NSLock()
    private var completion: (@Sendable (Result<Data, AutomationBridgeError>) -> Void)?
    private var pending: Result<Data, AutomationBridgeError>?
    private var finished = false

    init(source: String, pid: pid_t, requestPermission: Bool, timeout: Duration) {
        self.source = source; self.pid = pid; self.requestPermission = requestPermission; self.timeout = timeout
    }

    var isFinished: Bool { lock.withLock { finished } }

    func onFinish(_ handler: @escaping @Sendable (Result<Data, AutomationBridgeError>) -> Void) {
        let early: Result<Data, AutomationBridgeError>? = lock.withLock {
            if let pending { self.pending = nil; return pending }
            completion = handler
            return nil
        }
        if let early { handler(early) }
    }

    func finish(_ result: Result<Data, AutomationBridgeError>) {
        let handler: (@Sendable (Result<Data, AutomationBridgeError>) -> Void)? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            if let completion { self.completion = nil; return completion }
            pending = result
            return nil
        }
        handler?(result)
    }
}

private final class ScriptRunner: @unchecked Sendable {
    static let shared = ScriptRunner()
    private let condition = NSCondition()
    private var queue: [ScriptJob] = []
    private var worker: ScriptWorkerThread?
    private var running: ScriptJob?
    private var abandoned = 0
    private static let maximumAbandoned = 3
    /// A job that has not started within this long fails with `.timedOut`, unless the job ahead is a
    /// consent prompt (it waits for the user and is bounded by its own timeout).
    private static let queuedDeadline: Double = 20

    func submit(_ job: ScriptJob) {
        condition.lock()
        if abandoned >= Self.maximumAbandoned {
            condition.unlock()
            job.finish(.failure(.timedOut))
            return
        }
        queue.append(job)
        if worker == nil { spawn() }
        condition.signal()
        condition.unlock()
        scheduleQueuedCheck(job)
    }

    private func scheduleQueuedCheck(_ job: ScriptJob) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.queuedDeadline) { [weak self] in self?.expireQueued(job) }
    }

    /// Fails a job still waiting in the queue; a job that already started is covered by `expire`.
    private func expireQueued(_ job: ScriptJob) {
        condition.lock()
        guard let index = queue.firstIndex(where: { $0 === job }) else { condition.unlock(); return }
        if !job.isFinished, running?.requestPermission == true {
            condition.unlock()
            scheduleQueuedCheck(job)
            return
        }
        queue.remove(at: index)
        condition.unlock()
        job.finish(.failure(.timedOut))
    }

    private func spawn() {
        let thread = ScriptWorkerThread(runner: self)
        thread.name = "nova.automation.osa"
        thread.qualityOfService = .utility
        worker = thread
        thread.start()
    }

    /// Runtime deadline. Runs even when the caller was already answered (cancellation, reset, termination):
    /// the worker may still be blocked in this job's Apple Event and must not hold up the queue.
    private func expire(_ job: ScriptJob) {
        condition.lock()
        // The worker clears `running` before delivering a result, so a match means it is still inside the event:
        // retire it and continue on a fresh one.
        if running === job, let stuck = worker {
            stuck.retired = true
            worker = nil
            running = nil
            abandoned += 1
            if !queue.isEmpty { spawn(); condition.signal() }
        }
        condition.unlock()
        job.finish(.failure(.timedOut))
    }

    /// Worker loop entry: blocks until a job is available; nil tells the thread to exit.
    fileprivate func next(for thread: ScriptWorkerThread) -> ScriptJob? {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if thread.retired { return nil }
            if let job = queue.first {
                queue.removeFirst()
                if job.isFinished { continue }
                running = job
                let seconds = Double(job.timeout.components.seconds)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [weak self] in self?.expire(job) }
                return job
            }
            condition.wait()
        }
    }

    /// Called by the worker after the script returned and before its result is delivered.
    fileprivate func done(_ job: ScriptJob, on thread: ScriptWorkerThread) {
        condition.lock()
        if thread.retired { abandoned = max(0, abandoned - 1) } else if running === job { running = nil }
        condition.unlock()
    }

    /// The worker could not create the JavaScript OSA language: nothing queued can run, so answer it all now.
    fileprivate func unavailable(_ thread: ScriptWorkerThread) {
        condition.lock()
        if worker === thread { worker = nil }
        let failed = queue
        queue.removeAll()
        condition.unlock()
        failed.forEach { $0.finish(.failure(.unavailable)) }
    }
}

private final class ScriptWorkerThread: Thread, @unchecked Sendable {
    private unowned let runner: ScriptRunner
    /// Guarded by the runner's condition lock.
    var retired = false

    init(runner: ScriptRunner) {
        self.runner = runner
        super.init()
    }

    override func main() {
        guard let language = OSALanguage(forName: "JavaScript") else { runner.unavailable(self); return }
        let instance = OSALanguageInstance(language: language)
        while let job = runner.next(for: self) {
            autoreleasepool {
                let result = AutomationWorker.run(job, language: instance)
                runner.done(job, on: self)
                job.finish(result)
            }
        }
    }
}

enum AutomationDictionary {
    /// Reads only the installed application's public scripting definition, never its user data.
    /// Uses the `OSAScriptingDefinition` file when declared, otherwise any `.sdef` in Contents/Resources.
    static func supports(targetBundleID: String, properties: [String], commands: [String]) async -> Bool {
        let appURL = await MainActor.run { NSWorkspace.shared.urlForApplication(withBundleIdentifier: targetBundleID) }
        guard let appURL else { return false }
        return await Task.detached(priority: .utility) {
            guard let bundle = Bundle(url: appURL), let resources = bundle.resourceURL?.standardizedFileURL else { return false }
            var files: [URL] = []
            if let declared = bundle.object(forInfoDictionaryKey: "OSAScriptingDefinition") as? String {
                files.append(resources.appendingPathComponent(declared).standardizedFileURL)
            }
            let listed = (try? FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            files += listed.filter { $0.pathExtension.lowercased() == "sdef" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            let names = DictionaryNames()
            for url in files where url.path.hasPrefix(resources.path + "/") {
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2 * 1024 * 1024,
                      let data = try? Data(contentsOf: url), data.count <= 2 * 1024 * 1024 else { continue }
                let parser = XMLParser(data: data)
                parser.delegate = names
                parser.shouldResolveExternalEntities = false
                _ = parser.parse()
                if Set(properties).isSubset(of: names.properties) && Set(commands).isSubset(of: names.commands) { return true }
            }
            return false
        }.value
    }
}

private final class DictionaryNames: NSObject, XMLParserDelegate {
    var properties: Set<String> = []
    var commands: Set<String> = []
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        guard let name = attributeDict["name"] else { return }
        if elementName == "property" { properties.insert(name) }
        if elementName == "command" { commands.insert(name) }
    }
}
