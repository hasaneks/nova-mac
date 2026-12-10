import Foundation
import Darwin
import CoreFoundation

/// Installs the exported observer only after the user explicitly requests a connection.
/// Existing settings and unrelated hooks are retained; no hook command is executed here.
enum AgentHookInstaller {
    enum InstallError: Error {
        case unsupportedTool, unsafePath, invalidConfiguration, configurationChanged, ioFailure
    }

    private static let maximumBytes = 1_048_576
    static let tools = ["codex", "claude", "cursor", "antigravity"]
    /// Antigravity's hooks file is keyed by hook name; Nova owns this one entry.
    static let antigravityHookName = "nova-agent-observer"

    /// Each tool's own hook file under the home folder.
    static func configurationPath(_ tool: String) -> (folders: [String], file: String)? {
        switch tool.lowercased() {
        case "codex": ([".codex"], "hooks.json")
        case "claude": ([".claude"], "settings.json")
        case "cursor": ([".cursor"], "hooks.json")
        case "antigravity": ([".gemini", "config"], "hooks.json")
        default: nil
        }
    }

    @discardableResult
    static func install(tool: String, setupFolder: URL,
                        home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let tool = tool.lowercased()
        guard let path = configurationPath(tool) else { throw InstallError.unsupportedTool }
        let sourceDirectory = try directory(setupFolder)
        defer { close(sourceDirectory) }
        let observer = try readFile("nova_agent_hook.py", in: sourceDirectory, required: true)
        guard observer != nil else { throw InstallError.unsafePath }
        let fragment = try readFile("\(tool)-hooks.fragment.json", in: sourceDirectory, required: true)!
        let source = try object(fragment.data)
        let observerPath = shellQuote(setupFolder.appendingPathComponent("nova_agent_hook.py").path)
        let merge: ([String: Any]) throws -> [String: Any]
        switch tool {
        case "cursor": merge = try cursorMerge(source, observerPath: observerPath, home: home)
        case "antigravity": merge = try antigravityMerge(source, observerPath: observerPath, home: home)
        default: merge = try claudeCodexMerge(source, tool: tool, observerPath: observerPath, home: home)
        }
        return try commit(home: home, folders: path.folders, filename: path.file, merge: merge)
    }

    /// Claude Code and Codex: `hooks` maps events to matcher groups; Claude also gets Nova's status line.
    private static func claudeCodexMerge(_ source: [String: Any], tool: String, observerPath: String,
                                         home: URL) throws -> ([String: Any]) throws -> [String: Any] {
        guard source.count == 1, let additions = source["hooks"] as? [String: Any], !additions.isEmpty else {
            throw InstallError.invalidConfiguration
        }
        try validateHooks(additions)
        let expected = "python3 -I " + observerPath + " \(tool) --project-label"
        for value in additions.values {
            for group in value as! [[String: Any]] {
                guard Set(group.keys).isSubset(of: ["matcher", "hooks"]),
                      !(group["hooks"] as! [[String: Any]]).isEmpty else { throw InstallError.invalidConfiguration }
                for hook in group["hooks"] as! [[String: Any]] {
                    guard hook["type"] as? String == "command", hook["command"] as? String == expected,
                          Set(hook.keys).isSubset(of: ["type", "command", "timeout"]),
                          (hook["timeout"] as? NSNumber)?.doubleValue == 2 else {
                        throw InstallError.invalidConfiguration
                    }
                }
            }
        }
        return { original in
            var merged = original
            var hooks: [String: Any] = [:]
            if let existing = merged["hooks"] {
                guard let dictionary = existing as? [String: Any] else { throw InstallError.invalidConfiguration }
                try validateHooks(dictionary)
                hooks = dictionary
            }
            for (event, value) in hooks {
                var retained: [[String: Any]] = []
                for var group in value as! [[String: Any]] {
                    let members = group["hooks"] as! [[String: Any]]
                    let remaining = members.filter { !isOurCommand($0["command"] as? String, current: expected, tool: tool, home: home) }
                    if remaining.count == members.count { retained.append(group); continue }
                    if !remaining.isEmpty || !Set(group.keys).isSubset(of: ["hooks", "matcher"]) {
                        group["hooks"] = remaining
                        retained.append(group)
                    }
                }
                hooks[event] = retained
            }
            for (event, value) in additions {
                hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + (value as! [[String: Any]])
            }
            merged["hooks"] = hooks
            // Claude reports plan limits only to its status line. Add Nova's line only where none exists
            // or where an earlier Nova line is being replaced; a user's own status line is never touched.
            if tool == "claude" {
                let statusCommand = "python3 -I " + observerPath + " claude --statusline --project-label"
                let existing = (merged["statusLine"] as? [String: Any])?["command"] as? String
                if merged["statusLine"] == nil || isOurCommand(existing, current: statusCommand, tool: tool, home: home) {
                    merged["statusLine"] = ["type": "command", "command": statusCommand]
                }
            }
            return merged
        }
    }

    /// Cursor: `{"version": 1, "hooks": {event: [{command, timeout, …}]}}`. Earlier Nova entries are replaced,
    /// every other entry and field is kept.
    private static func cursorMerge(_ source: [String: Any], observerPath: String,
                                    home: URL) throws -> ([String: Any]) throws -> [String: Any] {
        guard Set(source.keys) == ["version", "hooks"], (source["version"] as? NSNumber)?.intValue == 1,
              let additions = source["hooks"] as? [String: [[String: Any]]],
              Set(additions.keys) == Set(AgentHookEvents.cursorInstalled) else { throw InstallError.invalidConfiguration }
        let expected = "python3 -I " + observerPath + " cursor --project-label"
        for entries in additions.values {
            guard entries.count == 1, let entry = entries.first, entry["command"] as? String == expected,
                  Set(entry.keys).isSubset(of: ["command", "timeout"]),
                  (entry["timeout"] as? NSNumber)?.doubleValue == 2 else { throw InstallError.invalidConfiguration }
        }
        return { original in
            var merged = original
            if let version = merged["version"] {
                guard let number = version as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.intValue == 1 else {
                    throw InstallError.invalidConfiguration
                }
            }
            merged["version"] = 1
            var hooks: [String: Any] = [:]
            if let existing = merged["hooks"] {
                guard let dictionary = existing as? [String: Any] else { throw InstallError.invalidConfiguration }
                hooks = dictionary
            }
            for (event, value) in hooks {
                guard let entries = value as? [[String: Any]],
                      entries.allSatisfy({ ($0["command"] as? String).map { !$0.isEmpty } ?? ($0["type"] as? String == "prompt") }) else {
                    throw InstallError.invalidConfiguration
                }
                hooks[event] = entries.filter { !isOurCommand($0["command"] as? String, current: expected, tool: "cursor", home: home) }
            }
            for (event, entries) in additions {
                hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + entries
            }
            merged["hooks"] = hooks
            return merged
        }
    }

    /// Antigravity: top-level hook names mapping to event arrays. Nova's own name is replaced as a whole;
    /// other hooks are kept untouched.
    private static func antigravityMerge(_ source: [String: Any], observerPath: String,
                                         home: URL) throws -> ([String: Any]) throws -> [String: Any] {
        guard source.count == 1, let ours = source[antigravityHookName] as? [String: Any],
              Set(ours.keys) == Set(AgentHookEvents.antigravityInstalled) else { throw InstallError.invalidConfiguration }
        for (event, value) in ours {
            let expected = "python3 -I " + observerPath + " antigravity --event \(event) --project-label"
            guard let entries = value as? [[String: Any]], entries.count == 1, let entry = entries.first else {
                throw InstallError.invalidConfiguration
            }
            let handler: [String: Any]
            if event == "PreToolUse" || event == "PostToolUse" {
                guard Set(entry.keys) == ["matcher", "hooks"], entry["matcher"] is String,
                      let handlers = entry["hooks"] as? [[String: Any]], handlers.count == 1 else { throw InstallError.invalidConfiguration }
                handler = handlers[0]
            } else {
                handler = entry
            }
            guard handler["type"] as? String == "command", handler["command"] as? String == expected,
                  Set(handler.keys).isSubset(of: ["type", "command", "timeout"]),
                  (handler["timeout"] as? NSNumber)?.doubleValue == 2 else { throw InstallError.invalidConfiguration }
        }
        return { original in
            var merged = original
            if let existing = merged[antigravityHookName] {
                // Only an entry Nova wrote is replaced; a user's own hook under this name stops the install.
                guard let entry = existing as? [String: Any], commands(in: entry).allSatisfy({ command in
                    AgentHookEvents.antigravityInstalled.contains { event in
                        isOurCommand(command, current: "python3 -I " + observerPath + " antigravity --event \(event) --project-label",
                                     tool: "antigravity", home: home)
                    }
                }) else { throw InstallError.invalidConfiguration }
            }
            merged[antigravityHookName] = ours
            return merged
        }
    }

    /// Every `command` string anywhere inside a JSON value.
    private static func commands(in value: Any) -> [String] {
        if let dictionary = value as? [String: Any] {
            return dictionary.flatMap { key, item -> [String] in
                if key == "command", let command = item as? String { return [command] }
                return commands(in: item)
            }
        }
        if let array = value as? [Any] { return array.flatMap { commands(in: $0) } }
        return []
    }

    /// Opens (creating when missing) the tool's folder, merges under a lock, and replaces the file atomically
    /// only when something changed. The previous file is kept as a single, latest `.nova-backup-…` copy.
    private static func commit(home: URL, folders: [String], filename: String,
                               merge: ([String: Any]) throws -> [String: Any]) throws -> URL {
        try commitData(home: home, folders: folders, filename: filename) { original in
            let merged = try merge(try original.map { try object($0) } ?? [:])
            if let original, NSDictionary(dictionary: try object(original)).isEqual(to: merged) { return nil }
            return try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        }
    }

    /// The locked, checked replacement behind `commit`; `transform` returns nil when nothing changes.
    private static func commitData(home: URL, folders: [String], filename: String,
                                   transform: (Data?) throws -> Data?) throws -> URL {
        var targetDirectory = try directory(home)
        defer { close(targetDirectory) }
        for folder in folders {
            if mkdirat(targetDirectory, folder, 0o700) != 0 && errno != EEXIST { throw InstallError.ioFailure }
            let next = openat(targetDirectory, folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw InstallError.unsafePath }
            close(targetDirectory)
            targetDirectory = next
            try validateDirectory(targetDirectory, requireOwner: true)
        }
        // Serialize Nova installers. The descriptor also anchors all subsequent relative operations.
        guard flock(targetDirectory, LOCK_EX) == 0 else { throw InstallError.ioFailure }
        defer { flock(targetDirectory, LOCK_UN) }
        let original = try readFile(filename, in: targetDirectory, required: false)
        let target = folders.reduce(home) { $0.appendingPathComponent($1, isDirectory: true) }.appendingPathComponent(filename)
        guard let output = try transform(original?.data) else { return target }
        guard output.count <= maximumBytes else { throw InstallError.invalidConfiguration }
        // Recheck before any backup or mutation, including concurrent edits made during parsing.
        try unchanged(original, filename: filename, directory: targetDirectory)
        if let original {
            let backup = filename + backupMarker + UUID().uuidString
            try createFile(backup, data: original.data, mode: 0o600, in: targetDirectory)
            removeBackups(of: filename, keeping: backup, in: targetDirectory)
        }
        let temporary = ".nova-hook-" + UUID().uuidString
        try createFile(temporary, data: output, mode: original.map { $0.info.st_mode & 0o777 } ?? 0o600, in: targetDirectory)
        defer { unlinkat(targetDirectory, temporary, 0) }
        try unchanged(original, filename: filename, directory: targetDirectory)
        let renamed = original == nil
            ? renameatx_np(targetDirectory, temporary, targetDirectory, filename, UInt32(RENAME_EXCL))
            : renameat(targetDirectory, temporary, targetDirectory, filename)
        guard renamed == 0 else { throw InstallError.configurationChanged }
        guard fsync(targetDirectory) == 0 else { throw InstallError.ioFailure }
        return target
    }

    private struct FileSnapshot { let data: Data; let info: stat }

    private static let backupMarker = ".nova-backup-"

    /// Earlier `<file>.nova-backup-<UUID>` copies, except `kept`. Only Nova's own name shape, as regular files
    /// owned by this user, is removed; anything else in the folder is left alone.
    private static func removeBackups(of filename: String, keeping kept: String, in directory: Int32) {
        let listing = dup(directory)
        guard listing >= 0, let stream = fdopendir(listing) else { if listing >= 0 { close(listing) }; return }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            guard name != kept, name.hasPrefix(filename + backupMarker),
                  let identifier = UUID(uuidString: String(name.dropFirst(filename.count + backupMarker.count))),
                  identifier.uuidString == String(name.dropFirst(filename.count + backupMarker.count)) else { continue }
            names.append(name)
        }
        for name in names {
            var info = stat()
            guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_uid == geteuid() else { continue }
            unlinkat(directory, name, 0)
        }
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let result = try? JSONSerialization.jsonObject(with: data), let object = result as? [String: Any] else {
            throw InstallError.invalidConfiguration
        }
        return object
    }

    private static func validateHooks(_ hooks: [String: Any]) throws {
        for (event, value) in hooks {
            guard !event.isEmpty, let groups = value as? [[String: Any]] else { throw InstallError.invalidConfiguration }
            for group in groups {
                guard let members = group["hooks"] as? [[String: Any]],
                      group["matcher"] == nil || group["matcher"] is String else { throw InstallError.invalidConfiguration }
                for member in members {
                    guard let type = member["type"] as? String, ["command", "prompt", "agent", "http"].contains(type) else {
                        throw InstallError.invalidConfiguration
                    }
                    if let timeout = member["timeout"] {
                        guard let number = timeout as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                              number.doubleValue.isFinite, number.doubleValue > 0 else { throw InstallError.invalidConfiguration }
                    }
                    if type == "prompt" || type == "agent" {
                        guard let prompt = member["prompt"] as? String, !prompt.isEmpty else { throw InstallError.invalidConfiguration }
                    }
                    if type == "http" {
                        guard let url = member["url"] as? String, !url.isEmpty else { throw InstallError.invalidConfiguration }
                    }
                    if type == "command" {
                        guard let command = member["command"] as? String, !command.isEmpty else { throw InstallError.invalidConfiguration }
                    }
                }
            }
        }
    }

    private static func shellQuote(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private static func isOurCommand(_ command: String?, current: String, tool: String, home: URL) -> Bool {
        guard let command else { return false }
        if command == current { return true }
        // Earlier default exports have UUID directory names. Replace only this app-owned shape,
        // with or without the flags later versions add.
        let base = home.appendingPathComponent("Library/Application Support/NovaMac/AgentSetup", isDirectory: true)
        let marker = "________"
        let template = "python3 -I " + shellQuote(base.appendingPathComponent("NovaAgentSetup-" + marker)
            .appendingPathComponent("nova_agent_hook.py").path) + " \(tool)"
        let pieces = template.components(separatedBy: marker)
        guard pieces.count == 2, command.hasPrefix(pieces[0]) else { return false }
        let rest = command.dropFirst(pieces[0].count)
        let identifier = rest.prefix(8)
        guard identifier.count == 8, identifier.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return false }
        let suffix = String(rest.dropFirst(8))
        let allowedFlags: Set<String> = ["--project-label", "--statusline"]
        guard suffix.hasPrefix(pieces[1]) else { return false }
        var flags = suffix.dropFirst(pieces[1].count).split(separator: " ").map(String.init)
        // Antigravity names its event: `--event PreToolUse`.
        if let index = flags.firstIndex(of: "--event") {
            guard index + 1 < flags.count, AgentHookEvents.antigravityInstalled.contains(flags[index + 1]) else { return false }
            flags.removeSubrange(index...(index + 1))
        }
        return Set(flags).isSubset(of: allowedFlags) && flags.count == Set(flags).count
    }

    private static func directory(_ url: URL) throws -> Int32 {
        guard url.isFileURL, url.path.hasPrefix("/") else { throw InstallError.unsafePath }
        var descriptor = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw InstallError.ioFailure }
        do {
            for component in url.path.split(separator: "/") {
                guard component != ".", component != ".." else { throw InstallError.unsafePath }
                let next = openat(descriptor, String(component), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw InstallError.unsafePath }
                close(descriptor)
                descriptor = next
                try validateDirectory(descriptor, requireOwner: false)
            }
            try validateDirectory(descriptor, requireOwner: true)
            return descriptor
        } catch { close(descriptor); throw error }
    }

    private static func validateDirectory(_ descriptor: Int32, requireOwner: Bool) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid() || (!requireOwner && info.st_uid == 0),
              info.st_mode & 0o022 == 0 else { throw InstallError.unsafePath }
    }

    private static func readFile(_ name: String, in directory: Int32, required: Bool) throws -> FileSnapshot? {
        let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if descriptor < 0 {
            if errno == ENOENT && !required { return nil }
            throw InstallError.unsafePath
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1, info.st_mode & 0o022 == 0,
              info.st_size >= 0, info.st_size <= maximumBytes else { throw InstallError.unsafePath }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 { if errno == EINTR { continue }; throw InstallError.ioFailure }
            if count == 0 { break }
            guard data.count + count <= maximumBytes else { throw InstallError.unsafePath }
            data.append(contentsOf: buffer.prefix(count))
        }
        var after = stat()
        guard fstat(descriptor, &after) == 0, sameIdentity(info, after), data.count == info.st_size,
              info.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              info.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw InstallError.configurationChanged }
        return FileSnapshot(data: data, info: info)
    }

    private static func sameIdentity(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && lhs.st_mode == rhs.st_mode && lhs.st_uid == rhs.st_uid
    }

    private static func unchanged(_ original: FileSnapshot?, filename: String, directory: Int32) throws {
        let current = try readFile(filename, in: directory, required: false)
        switch (original, current) {
        case (nil, nil): return
        case (.some(let original), .some(let current)):
            guard sameIdentity(original.info, current.info), original.data == current.data else { throw InstallError.configurationChanged }
        default: throw InstallError.configurationChanged
        }
    }

    private static func createFile(_ name: String, data: Data, mode: mode_t, in directory: Int32) throws {
        let descriptor = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw InstallError.ioFailure }
        var succeeded = false
        defer { close(descriptor); if !succeeded { unlinkat(directory, name, 0) } }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = write(descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 { if errno == EINTR { continue }; throw InstallError.ioFailure }
                guard count > 0 else { throw InstallError.ioFailure }
                offset += count
            }
        }
        guard fchmod(descriptor, mode) == 0, fsync(descriptor) == 0 else { throw InstallError.ioFailure }
        succeeded = true
    }
}

extension AgentHookInstaller {
    /// Read-only check of whether a tool's hook file currently runs Nova's observer.
    /// The hook script ignores events from tools whose file does not reference it.
    static func isInstalled(tool: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard let path = configurationPath(tool) else { return false }
        let file = (path.folders + [path.file]).joined(separator: "/")
        guard let data = try? Data(contentsOf: home.appendingPathComponent(file)), data.count <= 1_048_576,
              let text = String(data: data, encoding: .utf8) else { return false }
        let tool = tool.lowercased()
        return text.contains("nova_agent_hook.py' \(tool)") || text.contains("nova_agent_hook.py \(tool)")
    }

    /// Installed by an earlier Nova without project/title reporting (or, for Claude, without the limits line).
    static func needsUpdate(tool: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let tool = tool.lowercased()
        guard isInstalled(tool: tool, home: home), let path = configurationPath(tool) else { return false }
        let file = (path.folders + [path.file]).joined(separator: "/")
        guard let data = try? Data(contentsOf: home.appendingPathComponent(file)), data.count <= 1_048_576,
              let text = String(data: data, encoding: .utf8) else { return false }
        let current = text.contains("nova_agent_hook.py' \(tool) --project-label")
            || (tool == "antigravity" && AgentHookEvents.antigravityInstalled.allSatisfy {
                text.contains("nova_agent_hook.py' antigravity --event \($0) --project-label")
            })
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let hooks = object?["hooks"] as? [String: Any]
        let ours = { (event: String) -> [[String: Any]] in
            ((hooks?[event] as? [[String: Any]]) ?? []).filter { group in
                ((group["hooks"] as? [[String: Any]]) ?? []).contains { ($0["command"] as? String)?.contains("nova_agent_hook.py' \(tool)") == true }
            }
        }
        if tool == "claude" {
            if object?["statusLine"] == nil { return true }
            // Earlier installs observed only permission prompts, not questions or an idle prompt.
            if !ours("Notification").contains(where: { ($0["matcher"] as? String)?.contains("idle_prompt") == true }) { return true }
        }
        // Earlier Codex installs had no Stop hook, so a finished turn never showed.
        if tool == "codex", ours("Stop").isEmpty { return true }
        return !current
    }
}

extension AgentHookInstaller {
    /// Keeps the observer script that installed hooks point at in step with this build. Only Nova's own copy
    /// under Application Support is rewritten; the user's hook configuration files are only read.
    static func refreshInstalledObserver(home: URL = FileManager.default.homeDirectoryForCurrentUser, bundle: Bundle = .main) {
        guard let bundled = bundle.url(forResource: "nova_agent_hook", withExtension: "py"),
              let fresh = try? Data(contentsOf: bundled), fresh.count <= maximumBytes,
              let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("NovaMac/AgentSetup", isDirectory: true).resolvingSymlinksInPath().path else { return }
        var paths = Set<String>()
        for file in tools.compactMap(configurationPath).map({ ($0.folders + [$0.file]).joined(separator: "/") }) {
            guard let data = try? Data(contentsOf: home.appendingPathComponent(file)), data.count <= maximumBytes,
                  let text = String(data: data, encoding: .utf8) else { continue }
            let pattern = #"(/[^'"\s]*/NovaAgentSetup-[A-Za-z0-9]{1,16}/nova_agent_hook\.py)"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) { paths.insert(String(text[range])) }
            }
        }
        for path in paths {
            let given = URL(fileURLWithPath: path).standardizedFileURL
            // Resolve every link in the path: the real file must still sit inside Nova's own setup folder,
            // be a regular file owned by this user, and the configured path must not itself be a link.
            let url = given.resolvingSymlinksInPath()
            guard url.path == given.path, url.path.hasPrefix(base + "/"), !url.path.contains("/../"),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                  let current = try? Data(contentsOf: url), current != fresh else { continue }
            do {
                try fresh.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            } catch { continue }
        }
    }
}

extension AgentHookInstaller {
    /// Whether `~/.codex/config.toml` turns Codex hooks off. Hooks are on by default; `[features] hooks = false`
    /// (or the deprecated `codex_hooks`) turns them off. Codex also runs a hook only after the user trusts it in `/hooks`.
    enum CodexHooksStatus: Equatable { case enabled, disabledInConfig, unreadable }

    private static let codexFeatureKeys: Set<String> = ["hooks", "codex_hooks"]

    /// Read-only: the user's `config.toml` is never changed here.
    static func codexHooksStatus(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> CodexHooksStatus {
        let url = home.appendingPathComponent(".codex/config.toml")
        guard FileManager.default.fileExists(atPath: url.path) else { return .enabled }
        guard let data = try? Data(contentsOf: url), data.count <= maximumBytes,
              let text = String(data: data, encoding: .utf8) else { return .unreadable }
        return codexDisablingLines(in: text).isEmpty ? .enabled : .disabledInConfig
    }

    /// Indexes of the lines that set a Codex hooks feature to `false`: `hooks = false` or `codex_hooks = false`
    /// in `[features]`, or `features.hooks = false` at the top level. Arrays of tables and multi-line strings
    /// are not interpreted; a value Nova cannot read is left to the user.
    static func codexDisablingLines(in text: String) -> [Int] {
        var table = ""
        var result: [Int] = []
        for (index, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            if line.hasPrefix("[") {
                table = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t"))
                continue
            }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[1] == "false" else { continue }
            let key = parts[0].replacingOccurrences(of: " ", with: "")
            let path = table.isEmpty ? key : table + "." + key
            if codexFeatureKeys.contains(where: { path == "features." + $0 }) { result.append(index) }
        }
        return result
    }

    /// Only when the user asks: turns the lines that disable Codex hooks to `true`, nothing else. The previous
    /// file is kept as Nova's single backup copy. A missing file, or one that does not disable hooks, is left alone.
    @discardableResult
    static func enableCodexHooks(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        try commitData(home: home, folders: [".codex"], filename: "config.toml") { original in
            guard let original else { return nil }
            guard let text = String(data: original, encoding: .utf8) else { throw InstallError.invalidConfiguration }
            let disabling = codexDisablingLines(in: text)
            guard !disabling.isEmpty else { return nil }
            var lines = text.components(separatedBy: "\n")
            for index in disabling {
                guard let range = lines[index].range(of: "false") else { throw InstallError.invalidConfiguration }
                lines[index].replaceSubrange(range, with: "true")
            }
            return Data(lines.joined(separator: "\n").utf8)
        }
    }
}
