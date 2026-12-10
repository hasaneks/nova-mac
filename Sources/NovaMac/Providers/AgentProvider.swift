import Foundation
import Observation
import Dispatch
import Darwin

@MainActor @Observable final class AgentProvider {
    private(set) var snapshots: [AgentSnapshot] = []
    private(set) var statusKey: String?
    /// Plan limits are account-wide: the most recent report per tool, raw. Views apply `planWindows(at:)`
    /// so reset windows read as unknown and readings older than an hour disappear.
    private(set) var planUsage: [AgentProviderKind: AgentUsage] = [:]
    /// Claude hooks are connected but Claude's status line (its only source of plan limits) is not Nova's.
    private(set) var claudeStatusLineMissing = false
    /// Claude's status line runs Nova's observer (the badge reads "Installed"; otherwise it offers "Install").
    private(set) var claudeStatusLineInstalled = false
    /// The observer's daily counts (turns, steps, active minutes, cost) for history, streak and today's totals.
    private(set) var activity = AgentActivityLog()
    /// Last context share each session's status line reported while the session is listed; it is not
    /// time-critical like plan limits, so an idle session keeps showing it.
    private(set) var contextPercent: [String: Double] = [:]
    /// Listening local servers; scanned only after the user turns it on and while its view is shown.
    let devServers = DevServerMonitor()
    /// The notch AI module's chosen view; kept while Nova runs, not saved.
    var panelView: AgentPanelView = .progress
    @ObservationIgnored private var enabled = false
    /// Development gallery: fixed sessions only; the real event folder is never read.
    @ObservationIgnored private var fixtureOnly = false
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var eventRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var rawSnapshots: [AgentSnapshot] = []
    @ObservationIgnored private var watcherGeneration = UUID()
    @ObservationIgnored let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/NovaMac/AgentEvents", isDirectory: true)
    }
    #if DEBUG
    /// Development gallery only: fixed sessions for a disposable store. Marking the provider
    /// enabled first keeps the later document change from watching the real event folder.
    func galleryFixture(_ values: [AgentSnapshot], activity: AgentActivityLog? = nil, statusLineMissing: Bool = false,
                        statusLineInstalled: Bool = true) {
        if let activity { self.activity = activity }
        claudeStatusLineMissing = statusLineMissing
        claudeStatusLineInstalled = statusLineInstalled && !statusLineMissing
        enabled = true; fixtureOnly = true
        watcherGeneration = UUID()
        watcher?.cancel(); watcher = nil
        refreshTask?.cancel(); refreshTask = nil
        eventRefreshTask?.cancel(); eventRefreshTask = nil
        rawSnapshots = values; publish()
    }
    #endif
    func configure(enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if enabled { beginWatching(); refresh() } else { stop() }
    }
    func refresh() {
        guard enabled, !fixtureOnly else { return }
        if watcher == nil { beginWatching() }
        let path = directory.path
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let scan = Task.detached(priority: .utility) {
                var result = AgentFileReader.scan(path: path)
                let statusLine = AgentFileReader.claudeStatusLine()
                result.claudeStatusLineMissing = statusLine.missing
                result.claudeStatusLineInstalled = statusLine.installed
                return result
            }
            let result = await withTaskCancellationHandler(operation: { await scan.value }, onCancel: { scan.cancel() })
            guard !Task.isCancelled, let self, enabled else { return }
            rawSnapshots = result.values
            if activity != result.activity { activity = result.activity }
            claudeStatusLineMissing = result.claudeStatusLineMissing
            claudeStatusLineInstalled = result.claudeStatusLineInstalled
            statusKey = result.accessible ? nil : "ai.status.unavailable"
            publish()
        }
    }
    func stop() {
        enabled = false
        watcherGeneration = UUID()
        watcher?.cancel(); watcher = nil
        expiry?.cancel(); expiry = nil
        refreshTask?.cancel(); refreshTask = nil
        eventRefreshTask?.cancel(); eventRefreshTask = nil
        rawSnapshots = []; snapshots = []; planUsage = [:]; statusKey = nil; claudeStatusLineMissing = false; claudeStatusLineInstalled = false
        activity = AgentActivityLog(); contextPercent = [:]
        devServers.suspend()
    }
    private func beginWatching() {
        guard watcher == nil, let fd = AgentFileReader.openDirectory(path: directory.path, create: true) else {
            statusKey = "ai.status.unavailable"; return
        }
        watcherGeneration = UUID()
        let generation = watcherGeneration
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename, .attrib], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let deleted = source?.data.contains(.delete) == true || source?.data.contains(.rename) == true
            Task { @MainActor [weak self] in
                self?.handleWatcherEvent(deleted: deleted, generation: generation)
            }
        }
        source.setCancelHandler { close(fd) }
        watcher = source
        source.resume()
    }
    private func handleWatcherEvent(deleted: Bool, generation: UUID) {
        guard enabled, watcherGeneration == generation else { return }
        if deleted {
            watcherGeneration = UUID()
            watcher?.cancel(); watcher = nil
            refreshTask?.cancel(); refreshTask = nil
            eventRefreshTask?.cancel(); eventRefreshTask = nil
            rawSnapshots = []; publish(); statusKey = "ai.status.unavailable"
        } else { queueRefresh() }
    }
    private func queueRefresh() {
        eventRefreshTask?.cancel()
        eventRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, let self, enabled else { return }
            refresh()
        }
    }
    private func publish() {
        expiry?.cancel()
        let now = Date()
        // Closed sessions leave at once; open ones after 30 min without activity. Plan usage below still reads every record.
        snapshots = rawSnapshots.filter { $0.isVisible(at: now) }.map { snapshot in
            var shown = snapshot
            shown.state = snapshot.effectiveState(at: now)
            shown.usage = snapshot.freshUsage(at: now)
            return shown
        }.sorted { $0.updatedAt > $1.updatedAt }
        planUsage = AgentSnapshot.freshestPlanUsage(rawSnapshots, now: now)
        var contexts: [String: Double] = [:]
        for snapshot in rawSnapshots where snapshot.isVisible(at: now) {
            if let usage = snapshot.usage, let value = usage.contextUsedPercent, (try? usage.validate(now: now)) != nil { contexts[snapshot.id] = value }
        }
        if contexts != contextPercent { contextPercent = contexts }
        let deadlines = rawSnapshots.compactMap { $0.nextUpdateDate(at: now) } + planUsage.values.compactMap {
            PlanLimitReading.nextChange(readAt: $0.updatedAt, resets: [$0.fiveHourResetsAt, $0.sevenDayResetsAt], now: now)
        }
        if let next = deadlines.min() {
            expiry = Task { [weak self] in
                // Bound the Double-to-Duration conversion even if a future model bypasses validation.
                try? await Task.sleep(for: .seconds(min(3600, max(0.05, next.timeIntervalSinceNow))))
                guard !Task.isCancelled, let self, enabled else { return }
                publish()
            }
        }
    }
}

private enum AgentFileReader {
    struct Result: Sendable {
        var values: [AgentSnapshot]; var accessible: Bool; var claudeStatusLineMissing = false; var claudeStatusLineInstalled = false
        var activity = AgentActivityLog()
    }
    /// Read-only. `missing`: Claude's hooks run Nova's observer but its `statusLine` command does not, so no plan
    /// limits arrive. `installed`: the status line runs Nova's observer.
    static func claudeStatusLine(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> (missing: Bool, installed: Bool) {
        let hooks = AgentHookInstaller.isInstalled(tool: "claude", home: home)
        guard let data = try? Data(contentsOf: home.appendingPathComponent(".claude/settings.json")), data.count <= 1_048_576,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (hooks, false) }
        let command = (object["statusLine"] as? [String: Any])?["command"] as? String ?? ""
        let ours = command.contains("nova_agent_hook.py") && command.contains("--statusline")
        return (hooks && !ours, ours)
    }
    static func openDirectory(path: String, create: Bool) -> Int32? {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        for part in path.split(separator: "/") {
            let component = String(part)
            var next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0, create, errno == ENOENT {
                if mkdirat(fd, component, 0o700) == 0 || errno == EEXIST {
                    next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
            }
            close(fd); fd = next
            guard fd >= 0 else { return nil }
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFDIR,
              create ? fchmod(fd, 0o700) == 0 : (info.st_mode & 0o077) == 0 else { close(fd); return nil }
        return fd
    }
    static func scan(path: String) -> Result {
        guard let root = openDirectory(path: path, create: false) else { return .init(values: [], accessible: false) }
        defer { close(root) }
        guard let listing = fdopendir(dup(root)) else { return .init(values: [], accessible: false) }
        defer { closedir(listing) }
        var values: [AgentSnapshot] = []
        var inspected = 0
        while !Task.isCancelled, let entry = readdir(listing), inspected < 104, values.count < 100 {
            inspected += 1
            let filename = withUnsafePointer(to: entry.pointee.d_name) {
                String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
            }
            guard filename.hasSuffix(".json"), filename.count <= 96,
                  let provider = AgentProviderKind.allCases.first(where: { filename.hasPrefix($0.rawValue + "-") }) else { continue }
            let fd = openat(root, filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }
            var info = stat()
            guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
                  (info.st_mode & 0o077) == 0, info.st_size >= 0, info.st_size <= 65_536 else { close(fd); continue }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard let data = try? handle.read(upToCount: 65_537), data.count <= 65_536,
                  let snapshot = try? AgentSnapshot.decode(data), snapshot.provider == provider,
                  filename == provider.rawValue + "-" + snapshot.sessionID + ".json" else { try? handle.close(); continue }
            values.append(snapshot)
            try? handle.close()
        }
        return .init(values: values, accessible: true, activity: readActivity(in: root))
    }
    /// The observer's daily counts: a private regular file of this user, bounded; anything else reads as empty.
    static func readActivity(in root: Int32) -> AgentActivityLog {
        let fd = openat(root, AgentActivityLog.filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return AgentActivityLog() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
              (info.st_mode & 0o077) == 0, info.st_size <= AgentActivityLog.maximumBytes,
              let data = try? handle.read(upToCount: AgentActivityLog.maximumBytes + 1),
              let value = try? AgentActivityLog.decode(data) else { return AgentActivityLog() }
        return value
    }
}
