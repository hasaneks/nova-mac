import Foundation

/// A listening TCP socket of one of the user's processes, as libproc reports it.
public struct DevServerSocket: Equatable, Sendable {
    public var pid: Int32
    /// The process's short name (`proc_name`), never its path or arguments.
    public var process: String
    public var port: UInt16
    /// Bound to 127.0.0.1 / ::1 only rather than every interface.
    public var loopbackOnly: Bool
    /// Takes IPv4 connections (an IPv4 socket, or a dual-stack IPv6 one); false for an IPv6-only listener such as `::1`.
    public var acceptsIPv4: Bool
    public init(pid: Int32, process: String, port: UInt16, loopbackOnly: Bool, acceptsIPv4: Bool = true) {
        self.pid = pid; self.process = process; self.port = port; self.loopbackOnly = loopbackOnly; self.acceptsIPv4 = acceptsIPv4
    }
}

/// A local server Nova lists: port, process and a best-known kind.
public struct DevServer: Equatable, Identifiable, Sendable {
    public var port: UInt16
    public var process: String
    public var pid: Int32
    public var loopbackOnly: Bool
    /// Some listener on this port takes IPv4; otherwise it is reached on `::1`.
    public var acceptsIPv4: Bool
    public var id: UInt16 { port }
    /// Short product name for well-known dev ports or processes; nil when unknown.
    public var kind: String? { DevServerList.kind(port: port, process: process) }
    /// Databases and caches speak their own protocol; only the rest get an HTTP check.
    public var speaksHTTP: Bool { !DevServerList.nonHTTPPorts.contains(port) && !DevServerList.nonHTTPProcesses.contains(process.lowercased()) }
    public init(port: UInt16, process: String, pid: Int32, loopbackOnly: Bool, acceptsIPv4: Bool = true) {
        self.port = port; self.process = process; self.pid = pid; self.loopbackOnly = loopbackOnly; self.acceptsIPv4 = acceptsIPv4
    }
    /// The loopback address the HTTP check uses: 127.0.0.1 when an IPv4 listener exists, else [::1].
    public var probeURL: URL? { URL(string: acceptsIPv4 ? "http://127.0.0.1:\(port)/" : "http://[::1]:\(port)/") }
}

/// The result of one quick HTTP request to a listed server.
public struct DevServerProbe: Equatable, Sendable {
    public enum Health: Equatable, Sendable { case ok, redirect, clientError, serverError, noResponse }
    public var status: Int?
    /// Seconds until the response headers arrived.
    public var latency: TimeInterval?
    public init(status: Int?, latency: TimeInterval?) { self.status = status; self.latency = latency }
    public var health: Health {
        guard let status else { return .noResponse }
        switch status {
        case 200..<300: return .ok
        case 300..<400: return .redirect
        case 400..<500: return .clientError
        default: return .serverError
        }
    }
}

public enum DevServerList {
    /// Ephemeral ports (macOS default 49152…) are apps' private helpers, not servers a developer starts.
    public static let ephemeralStart: UInt16 = 49152
    public static let maximumCount = 12
    /// System and desktop-app helpers that listen on fixed ports but are not dev servers.
    public static let ignoredProcesses: Set<String> = [
        "controlce", "controlcenter", "rapportd", "sharingd", "airplayxpchelper", "identityservicesd", "remoted",
        "spotify", "dropbox", "figma_agent", "figma", "adobe desktop service", "adobe_licensing_helper", "node_helper",
        "zoom.us", "slack", "discord", "steam", "steam_osx", "raycast", "logioptionsplus_agent", "logi_ai_agent",
        "1password", "onedrive", "google drive", "googledrivefs", "synergy", "teamviewer", "anydesk", "nova",
        "code helper", "cursor helper", "launchd", "cupsd", "postgres.app", "parsec", "docker desktop", "adb",
        "google chrome", "google chrome helper", "safari", "firefox", "arc", "brave browser", "microsoft edge", "opera"
    ]
    /// JavaScript runtimes: only their well-known ports name a framework.
    public static let scriptRuntimes: Set<String> = ["node", "bun", "deno"]
    public static let nonHTTPPorts: Set<UInt16> = [5432, 3306, 6379, 27017, 11211, 9092, 2181, 5672, 1433, 1521, 9042]
    public static let nonHTTPProcesses: Set<String> = ["postgres", "mysqld", "redis-server", "mongod", "memcached", "rabbitmq"]

    /// One entry per port (IPv4 and IPv6 listeners merge), the user's own processes only, Nova excluded, by port.
    public static func servers(from sockets: [DevServerSocket], excludingPID ownPID: Int32) -> [DevServer] {
        var byPort: [UInt16: DevServer] = [:]
        for socket in sockets where socket.pid != ownPID && socket.port >= 1024 && socket.port < ephemeralStart {
            let name = socket.process.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !ignoredProcesses.contains(name.lowercased()) else { continue }
            if var existing = byPort[socket.port] {
                // Listening on any interface anywhere means the port is not loopback-only.
                existing.loopbackOnly = existing.loopbackOnly && socket.loopbackOnly
                existing.acceptsIPv4 = existing.acceptsIPv4 || socket.acceptsIPv4
                byPort[socket.port] = existing
            } else {
                byPort[socket.port] = DevServer(port: socket.port, process: String(name.prefix(32)), pid: socket.pid,
                                                loopbackOnly: socket.loopbackOnly, acceptsIPv4: socket.acceptsIPv4)
            }
        }
        return Array(byPort.values.sorted { $0.port < $1.port }.prefix(maximumCount))
    }

    public static func kind(port: UInt16, process: String) -> String? {
        switch process.lowercased() {
        case "postgres": return "PostgreSQL"
        case "mysqld": return "MySQL"
        case "redis-server": return "Redis"
        case "mongod": return "MongoDB"
        case "com.docker.backend", "vpnkit-bridge": return "Docker"
        default: break
        }
        let name = process.lowercased()
        if name.hasPrefix("next") { return "Next.js" }
        if name.contains("vite") { return "Vite" }
        let script = scriptRuntimes.contains(name)
        switch port {
        case 5173, 5174: return script ? "Vite" : nil
        case 4200: return script ? "Angular" : nil
        case 4321: return script ? "Astro" : nil
        case 6006: return script ? "Storybook" : nil
        case 8081: return script ? "Metro" : nil
        case 5432: return "PostgreSQL"
        case 6379: return "Redis"
        case 3306: return "MySQL"
        case 27017: return "MongoDB"
        default: return nil
        }
    }
}

/// The terminal or editor app that runs an agent session, by bundle identifier only.
public enum AgentAppLink {
    /// Claude's desktop app, the only host whose own session id Nova records.
    public static let claudeDesktop = "com.anthropic.claudefordesktop"
    /// The link that opens this session's conversation in its host app; nil when only the app can be brought forward.
    /// Claude desktop handles `claude://code/continue?session=local_…` for its own Dock menu; it is not documented,
    /// so a failed open falls back to the app.
    public static func conversationURL(for session: AgentSnapshot) -> URL? {
        guard session.provider == .claude, session.app == claudeDesktop, let ref = session.openRef,
              AgentSnapshot.isValidOpenRef(ref) else { return nil }
        var components = URLComponents()
        components.scheme = "claude"; components.host = "code"; components.path = "/continue"
        components.queryItems = [URLQueryItem(name: "session", value: ref)]
        return components.url
    }
    /// Reverse-DNS, 2…8 labels, at most 100 characters.
    public static func isValidBundleID(_ value: String) -> Bool {
        guard value.count <= 100 else { return false }
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        return (2...8).contains(labels.count) && labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.unicodeScalars.allSatisfy {
                $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")
            }
        }
    }
}
