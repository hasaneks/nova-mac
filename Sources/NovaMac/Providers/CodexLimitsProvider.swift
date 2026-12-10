import Foundation
import Observation

/// Codex plan limits from the documented `codex app-server` JSON-RPC (`account/rateLimits/read`).
/// A short-lived process is started only while AI is enabled; account identifiers are never kept.
@MainActor @Observable final class CodexLimitsProvider {
    /// The last successful reading. Views show it by `readAt` age and drop windows whose reset passed.
    private(set) var limits: CodexRateLimits?
    /// The latest read failed; `limits` is an older reading and must read as stale, not current.
    private(set) var lastReadFailed = false
    /// While any AI surface is on screen, limits are read again at this interval.
    static let visibleInterval: TimeInterval = 300
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var visibleSurfaces: Set<UUID> = []
    /// Reset times per window length, so a window the server leaves out after its reset still shows.
    private var memory = CodexLimitsProvider.loadMemory()
    #if DEBUG
    @ObservationIgnored private var fixtureOnly = false
    func galleryFixture(_ value: CodexRateLimits?, memory: CodexWindowMemory = .init(), failed: Bool = false) {
        fixtureOnly = true
        task?.cancel(); task = nil; poll?.cancel(); poll = nil
        limits = value; self.memory = memory; lastReadFailed = failed
    }
    #endif

    /// The last reading with windows the server left out after their reset added back as fully available.
    func shown(at now: Date) -> CodexRateLimits? { limits?.addingResetWindows(memory, now: now) }

    /// Refreshes when the last attempt is older than `maximumAge`; one request at a time.
    func refresh(maximumAge: TimeInterval = 600) {
        // Back on after `stop()` with a surface still registered: resume the visible-surface poll.
        #if DEBUG
        if fixtureOnly { return }
        #endif
        if !visibleSurfaces.isEmpty { startPoll() }
        guard task == nil, Date().timeIntervalSince(lastAttempt) > maximumAge else { return }
        lastAttempt = Date()
        task = Task { [weak self] in
            let value = await Task.detached(priority: .utility) { () -> CodexRateLimits? in
                guard let location = CodexLocator.shared.resolve() else { return nil }
                return Self.read(location)
            }.value
            // A cancelled read belongs to `stop()`, which already cleared `task`.
            guard let self, !Task.isCancelled else { return }
            task = nil
            if let value {
                limits = value; lastReadFailed = false
                memory.record(value, now: Date()); Self.saveMemory(memory)
            } else { lastReadFailed = limits != nil }
        }
    }

    /// An AI surface (widget or notch AI tab) appeared: read now if needed and keep reading while it is visible.
    func surfaceAppeared(_ id: UUID) {
        visibleSurfaces.insert(id)
        refresh(maximumAge: 120)
    }

    private func startPoll() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.visibleInterval))
                guard !Task.isCancelled, let self else { return }
                refresh(maximumAge: Self.visibleInterval - 10)
            }
        }
    }

    func surfaceDisappeared(_ id: UUID) {
        visibleSurfaces.remove(id)
        if visibleSurfaces.isEmpty { poll?.cancel(); poll = nil }
    }

    func stop() {
        task?.cancel(); task = nil; poll?.cancel(); poll = nil
        visibleSurfaces.removeAll()
        limits = nil; lastReadFailed = false; lastAttempt = .distantPast
    }

    private static let memoryKey = "nova.codex.windowResets"
    private static func loadMemory() -> CodexWindowMemory {
        guard let data = UserDefaults.standard.data(forKey: memoryKey),
              let value = try? JSONDecoder().decode(CodexWindowMemory.self, from: data) else { return .init() }
        return value
    }
    private static func saveMemory(_ memory: CodexWindowMemory) {
        if let data = try? JSONEncoder().encode(memory) { UserDefaults.standard.set(data, forKey: memoryKey) }
    }

    nonisolated private static func read(_ location: CodexLocator.Location) -> CodexRateLimits? {
        let executable = location.executable
        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server"]
        var environment = ProcessInfo.processInfo.environment
        // The npm launcher is a node script: node sits next to it or on the login shell's PATH.
        environment["PATH"] = [executable.deletingLastPathComponent().path, location.shellPath, "/opt/homebrew/bin", "/usr/local/bin",
                               "/usr/bin", "/bin", environment["PATH"]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ":")
        process.environment = environment
        let input = Pipe(), output = Pipe()
        process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        defer { if process.isRunning { process.terminate() } }
        // A stalled server must not block the reader: ending the process closes the pipe.
        let pid = process.processIdentifier
        let watchdog = DispatchWorkItem { kill(pid, SIGTERM) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15, execute: watchdog)
        defer { watchdog.cancel() }
        func send(_ object: [String: Any]) {
            guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
            data.append(0x0A)
            try? input.fileHandleForWriting.write(contentsOf: data)
        }
        send(["jsonrpc": "2.0", "id": 1, "method": "initialize",
              "params": ["clientInfo": ["name": "nova", "title": "Nova", "version": "1.0.1"]]])
        send(["jsonrpc": "2.0", "method": "initialized"])
        send(["jsonrpc": "2.0", "id": 2, "method": "account/rateLimits/read"])
        let deadline = Date().addingTimeInterval(15)
        var buffer = Data()
        let handle = output.fileHandleForReading
        while Date() < deadline, buffer.count < 1_000_000 {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      message["id"] as? Int == 2 else { continue }
                return CodexRateLimits.parse(message["result"] as? [String: Any], readAt: Date())
            }
        }
        return nil
    }
}

/// Finds the `codex` executable. GUI apps do not inherit the shell PATH, so the user's shell is asked once
/// (with a deadline), then the documented install locations and the Codex app bundle are checked.
final class CodexLocator: @unchecked Sendable {
    struct Location: Sendable { var executable: URL; var shellPath: String? }
    static let shared = CodexLocator()
    private let condition = NSCondition()
    private var cached: Location?
    private var lastLookup = Date.distantPast
    private var lookingUp = false
    /// A caller arriving during a lookup waits for it at most this long.
    static let lookupWait: TimeInterval = 6

    /// A found executable is kept while it still exists; a miss is retried after ten minutes. The shell runs
    /// outside the lock; a caller arriving during a lookup waits for its result (bounded by `lookupWait`).
    func resolve() -> Location? {
        condition.lock()
        let waitLimit = Date().addingTimeInterval(Self.lookupWait)
        while lookingUp, condition.wait(until: waitLimit) {}
        if let cached, FileManager.default.isExecutableFile(atPath: cached.executable.path) { condition.unlock(); return cached }
        guard !lookingUp, Date().timeIntervalSince(lastLookup) > 600 || cached != nil else { condition.unlock(); return nil }
        lookingUp = true
        lastLookup = Date()
        condition.unlock()
        let shell = Self.loginShell()
        let found = ([shell.codex].compactMap { $0 } + Self.knownPaths)
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { Location(executable: URL(fileURLWithPath: $0), shellPath: shell.path) }
        condition.lock()
        cached = found
        lookingUp = false
        condition.broadcast()
        condition.unlock()
        return found
    }

    static var knownPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex", home + "/.npm-global/bin/codex",
                home + "/.bun/bin/codex", home + "/.volta/bin/codex",
                home + "/.local/share/fnm/aliases/default/bin/codex",
                home + "/Library/Application Support/fnm/aliases/default/bin/codex"]
            + nvmPaths(home: home)
            + ["/Applications/Codex.app/Contents/Resources/codex", home + "/Applications/Codex.app/Contents/Resources/codex"]
    }

    /// `~/.nvm/versions/node/<version>/bin/codex`, newest version first.
    private static func nvmPaths(home: String) -> [String] {
        let root = home + "/.nvm/versions/node"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return versions.filter { $0.hasPrefix("v") }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { root + "/" + $0 + "/bin/codex" }
    }

    /// The user's `$SHELL` when /etc/shells lists it and it is zsh, bash or fish; zsh otherwise.
    static func userShell() -> String {
        let fallback = "/bin/zsh"
        guard let shell = ProcessInfo.processInfo.environment["SHELL"], shell.hasPrefix("/"),
              ["zsh", "bash", "fish"].contains((shell as NSString).lastPathComponent),
              let listed = try? String(contentsOfFile: "/etc/shells", encoding: .utf8),
              listed.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == shell }),
              FileManager.default.isExecutableFile(atPath: shell) else { return fallback }
        return shell
    }

    /// Arguments for an interactive login shell printing `command -v codex` and `$PATH` on marked lines.
    static func shellArguments(_ shell: String) -> [String] {
        if (shell as NSString).lastPathComponent == "fish" {
            return [shell, "-l", "-i", "-c",
                    "set -l c (command -v codex); printf '\\n@@NOVA@@%s\\n@@NOVA@@%s\\n' \"$c\" (string join : $PATH)"]
        }
        return [shell, "-ilc", "printf '\\n@@NOVA@@%s\\n@@NOVA@@%s\\n' \"$(command -v codex)\" \"$PATH\""]
    }

    /// `command -v codex` and `$PATH` from the user's shell; nothing when it takes longer than three seconds.
    /// The shell runs in its own process group so a child it leaves behind holding the pipe is ended with it.
    private static func loginShell() -> (codex: String?, path: String?) {
        guard let data = runShell(shellArguments(userShell()), timeout: 3, until: CodexShellReply.isComplete) else { return (nil, nil) }
        // Startup files may print their own lines; only the marked ones count.
        return CodexShellReply.parse(data)
    }

    /// Standard output of `arguments` (at most 64 KB), or nil on failure, a non-zero exit or the deadline.
    /// Reading stops at end of file or once `until` holds for the output so far (a child the startup files left
    /// running may keep the pipe open); the shell itself must still exit cleanly before the deadline.
    static func runShell(_ arguments: [String], timeout: TimeInterval, until: ((Data) -> Bool)? = nil) -> Data? {
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else { return nil }
        let readEnd = fds[0], writeEnd = fds[1]
        defer { close(readEnd) }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writeEnd, 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Own process group (pgid = pid); every other descriptor of Nova is closed in the child.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)
        let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, arguments[0], &actions, &attributes, argv, environ)
        close(writeEnd)
        guard spawned == 0 else { return nil }

        let deadline = Date().addingTimeInterval(timeout)
        _ = fcntl(readEnd, F_SETFL, fcntl(readEnd, F_GETFL) | O_NONBLOCK)
        var output = Data()
        var timedOut = false
        var buffer = [UInt8](repeating: 0, count: 4096)
        reading: while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { timedOut = true; break }
            var poller = pollfd(fd: readEnd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(max(1, min(remaining * 1000, 1000))))
            if ready < 0 { if errno == EINTR { continue }; timedOut = true; break }
            if ready == 0 { continue }
            while true {
                let count = read(readEnd, &buffer, buffer.count)
                if count > 0 {
                    if output.count < 65_536 { output.append(contentsOf: buffer[0..<count]) }
                    if let until, until(output) { break reading }
                } else if count == 0 {
                    break reading
                } else if errno == EAGAIN || errno == EINTR {
                    break
                } else {
                    break reading
                }
            }
        }

        var status: Int32 = 0
        var exited = false
        while !timedOut {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid { exited = true; break }
            if result < 0 && errno != EINTR { break }
            if Date() >= deadline { timedOut = true; break }
            usleep(10_000)
        }
        if exited {
            // A clean exit leaves whatever the startup files launched (agents and the like) running.
            guard status & 0x7f == 0, (status >> 8) & 0xff == 0 else { return nil }
            return output
        }
        // Deadline: the shell is not reaped yet, so its group still exists; ending the group ends any child
        // holding the pipe as well.
        kill(-pid, SIGKILL)
        kill(pid, SIGKILL)
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        return nil
    }
}
