import Foundation
import Observation
import Darwin
import AppKit

/// Local servers the user's own processes are listening on (libproc, documented in `<libproc.h>`), each with a
/// quick HTTP check. Off until the user turns it on; scans only while its view is on screen.
@MainActor @Observable final class DevServerMonitor {
    static let defaultsKey = "NovaDevServersEnabled"
    static let interval: Duration = .seconds(8)

    private(set) var enabled: Bool
    private(set) var servers: [DevServer] = []
    private(set) var probes: [UInt16: DevServerProbe] = [:]
    /// True once the first scan after turning on (or showing) has finished.
    private(set) var scanned = false
    /// Servers views on screen (the notch on several displays can show one each); scanning runs while any is.
    @ObservationIgnored private var visibleCount = 0
    private var visible: Bool { visibleCount > 0 }
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var fixtureOnly = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.defaultsKey)
    }

    #if DEBUG
    /// Development gallery only: fixed servers; nothing is scanned or requested.
    func galleryFixture(enabled: Bool, servers: [DevServer] = [], probes: [UInt16: DevServerProbe] = [:]) {
        fixtureOnly = true
        loop?.cancel(); loop = nil
        self.enabled = enabled; self.servers = servers; self.probes = probes; scanned = true
    }
    #endif

    func setEnabled(_ value: Bool) {
        guard !fixtureOnly else { return }
        enabled = value
        defaults.set(value, forKey: Self.defaultsKey)
        if !value { servers = []; probes = [:]; scanned = false }
        update()
    }

    /// Called by each live servers view as it appears and disappears (previews do not call it).
    func setVisible(_ value: Bool) {
        guard !fixtureOnly else { return }
        let wasVisible = visible
        visibleCount = max(0, visibleCount + (value ? 1 : -1))
        if visible != wasVisible { update() }
    }

    /// Stops scanning when the AI module turns off; a view that appears later starts it again.
    func suspend() {
        guard !fixtureOnly else { return }
        visibleCount = 0
        update()
    }

    func refresh() {
        guard !fixtureOnly, enabled, visible else { return }
        loop?.cancel(); loop = nil
        update()
    }

    func open(_ server: DevServer) {
        guard let url = URL(string: "http://localhost:\(server.port)/") else { return }
        NSWorkspace.shared.open(url)
    }

    private func update() {
        guard enabled, visible else { loop?.cancel(); loop = nil; return }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                let own = getpid()
                let sockets = await Task.detached(priority: .utility) { DevServerScanner.listeningSockets() }.value
                guard !Task.isCancelled, let self else { return }
                let found = DevServerList.servers(from: sockets, excludingPID: own)
                if found != servers { servers = found }
                probes = probes.filter { entry in found.contains { $0.port == entry.key } }
                scanned = true
                let results = await DevServerScanner.probe(found.filter(\.speaksHTTP))
                guard !Task.isCancelled else { return }
                if results != probes { probes = results }
                try? await Task.sleep(for: Self.interval)
            }
        }
    }
}

enum DevServerScanner {
    /// Listening TCP sockets of this user's processes. Process names only; no paths or arguments.
    nonisolated static func listeningSockets() -> [DevServerSocket] {
        let uid = getuid()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        var result: [DevServerSocket] = []
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var bsd = proc_bsdinfo()
            let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) == bsdSize, bsd.pbi_uid == uid else { continue }
            let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard needed > 0 else { continue }
            let capacity = Int(needed) / MemoryLayout<proc_fdinfo>.size + 8
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
            let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(capacity * MemoryLayout<proc_fdinfo>.size))
            guard bytes > 0 else { continue }
            var name: String?
            for fd in fds.prefix(Int(bytes) / MemoryLayout<proc_fdinfo>.size) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
                var info = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.size)
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                      info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
                let tcp = info.psi.soi_proto.pri_tcp
                guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
                let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
                guard port > 0 else { continue }
                let loopback: Bool
                // A dual-stack IPv6 socket carries both flags and an unspecified address; `::1` alone is IPv6 only.
                let acceptsIPv4 = tcp.tcpsi_ini.insi_vflag & UInt8(INI_IPV4) != 0
                if acceptsIPv4 {
                    let address = UInt32(bigEndian: tcp.tcpsi_ini.insi_laddr.ina_46.i46a_addr4.s_addr)
                    loopback = address >> 24 == 127
                } else {
                    var address = tcp.tcpsi_ini.insi_laddr.ina_6
                    loopback = withUnsafeBytes(of: &address) { raw in raw.prefix(15).allSatisfy { $0 == 0 } && raw[15] == 1 }
                }
                if name == nil { name = processName(pid) }
                result.append(DevServerSocket(pid: pid, process: name ?? "", port: port, loopbackOnly: loopback, acceptsIPv4: acceptsIPv4))
            }
        }
        return result
    }

    nonisolated static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let name = String(decoding: bytes, as: UTF8.self)
        return name.isEmpty ? nil : name
    }

    /// One GET per server on loopback (IPv4, or ::1 for an IPv6-only listener): status of the first response
    /// (redirects not followed) and time to headers.
    static func probe(_ servers: [DevServer]) async -> [UInt16: DevServerProbe] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return await withTaskGroup(of: (UInt16, DevServerProbe).self) { group in
            for server in servers {
                let port = server.port, target = server.probeURL
                group.addTask {
                    guard let url = target else { return (port, DevServerProbe(status: nil, latency: nil)) }
                    var request = URLRequest(url: url)
                    request.httpMethod = "GET"
                    let start = ContinuousClock.now
                    do {
                        let (bytes, response) = try await session.bytes(for: request)
                        bytes.task.cancel()
                        let elapsed = ContinuousClock.now - start
                        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                        return (port, DevServerProbe(status: (response as? HTTPURLResponse)?.statusCode, latency: seconds))
                    } catch {
                        return (port, DevServerProbe(status: nil, latency: nil))
                    }
                }
            }
            var results: [UInt16: DevServerProbe] = [:]
            for await (port, probe) in group { results[port] = probe }
            return results
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}

/// Brings the terminal or editor that runs a session to the front, by the bundle identifier the observer recorded.
enum AgentAppLauncher {
    private struct Entry { var url: URL?; var icon: NSImage?; var checkedAt: Date }
    /// Views redraw every second while a turn runs; Launch Services is asked at most once a minute per app.
    @MainActor private static var cache: [String: Entry] = [:]

    @MainActor private static func entry(_ bundleID: String?) -> Entry? {
        guard let bundleID, AgentAppLink.isValidBundleID(bundleID) else { return nil }
        if let cached = cache[bundleID], Date().timeIntervalSince(cached.checkedAt) < 60 { return cached }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let value = Entry(url: url, icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) }, checkedAt: Date())
        if cache.count > 32 { cache.removeAll() }
        cache[bundleID] = value
        return value
    }
    @MainActor static func url(for bundleID: String?) -> URL? { entry(bundleID)?.url }
    @MainActor static func icon(for bundleID: String?) -> NSImage? { entry(bundleID)?.icon }
    @MainActor static func name(for bundleID: String?) -> String? {
        url(for: bundleID).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }
    @MainActor static func activate(_ bundleID: String?) {
        guard let url = url(for: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
    /// Opens the session's own conversation when its host app has a link for it; otherwise, or when the
    /// link fails, brings the app forward.
    @MainActor static func open(_ session: AgentSnapshot) {
        guard let app = url(for: session.app) else { return }
        guard let link = AgentAppLink.conversationURL(for: session) else { activate(session.app); return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: configuration) { _, error in
            guard error != nil else { return }
            Task { @MainActor in activate(session.app) }
        }
    }
}

#if DEBUG
/// Debug-only: `Nova --dev-servers-probe` scans this user's listening sockets once, checks each HTTP server,
/// prints port, process, status and time to headers, then quits.
@MainActor enum DevServersProbe {
    static var requested: Bool { CommandLine.arguments.contains("--dev-servers-probe") }
    static func run() {
        Task { @MainActor in
            let start = ContinuousClock.now
            let sockets = await Task.detached { DevServerScanner.listeningSockets() }.value
            let scanTime = ContinuousClock.now - start
            let servers = DevServerList.servers(from: sockets, excludingPID: getpid())
            let probes = await DevServerScanner.probe(servers.filter(\.speaksHTTP))
            print("DEVSERVERS sockets=\(sockets.count) servers=\(servers.count) scan=\(scanTime)")
            for socket in sockets { print("  socket :\(socket.port) \(socket.process) loopback=\(socket.loopbackOnly) ipv4=\(socket.acceptsIPv4)") }
            for server in servers {
                let probe = probes[server.port]
                let status = probe?.status.map(String.init) ?? "-"
                let latency = probe?.latency.map { String(format: "%.3f", $0) } ?? "-"
                print(" :\(server.port) \(server.process) kind=\(server.kind ?? "-") loopback=\(server.loopbackOnly) status=\(status) latency=\(latency)")
            }
            exit(0)
        }
    }
}
#endif
