import AppKit
import Darwin

/// One Nova at a time: a second copy (an old build found by Spotlight, a second launch) would fight the first
/// over the notch, the document and the audio taps. An exclusive `flock` on a file in Application Support
/// decides: its holder runs, any other copy hands over to it and quits. Two copies started together cannot
/// both exit (exactly one gets the lock), and a copy that is quitting lets go of the lock as it starts to quit.
/// The copy in /Applications wins over one elsewhere (a stale build): it asks that copy to quit and takes over.
@MainActor enum SingleInstance {
    private static var lockDescriptor: Int32 = -1
    static let lockWait: TimeInterval = 3

    private static var lockURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("NovaMac", isDirectory: true).appendingPathComponent("instance.lock")
    }

    /// True when this process should keep running; false after it handed over to the running copy.
    static func claim() -> Bool {
        guard let descriptor = openLock() else { return true }
        if lock(descriptor) { lockDescriptor = descriptor; return true }
        let others = otherInstances()
        // The installed copy replaces a copy running from elsewhere.
        if isInstalled(Bundle.main.bundleURL), let stale = others.first(where: { !isInstalled($0.bundleURL) }),
           others.allSatisfy({ !isInstalled($0.bundleURL) }) {
            stale.terminate()
            let deadline = Date().addingTimeInterval(lockWait)
            while Date() < deadline {
                usleep(100_000)
                if lock(descriptor) { lockDescriptor = descriptor; return true }
            }
        }
        #if DEBUG
        // A development build may run beside the installed app only when asked to (preview, standby, make run).
        if developmentRunRequested { close(descriptor); return true }
        #endif
        close(descriptor)
        handOver(to: others.first)
        return false
    }

    /// Lets go as soon as quitting starts, so a copy launched meanwhile does not hand over to a quitting one.
    static func release() {
        guard lockDescriptor >= 0 else { return }
        flock(lockDescriptor, LOCK_UN)
        close(lockDescriptor)
        lockDescriptor = -1
    }

    #if DEBUG
    static let developmentFlags = ["--preview-document", "--open-standby", "--dev-instance"]
    private static var developmentRunRequested: Bool {
        CommandLine.arguments.contains { developmentFlags.contains($0) }
    }
    #endif

    private static func openLock() -> Int32? {
        guard let url = lockURL else { return nil }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        return descriptor >= 0 ? descriptor : nil
    }

    private static func lock(_ descriptor: Int32) -> Bool { flock(descriptor, LOCK_EX | LOCK_NB) == 0 }

    private static func isInstalled(_ url: URL?) -> Bool {
        guard let path = url?.resolvingSymlinksInPath().standardizedFileURL.path else { return false }
        return path.hasPrefix("/Applications/")
    }

    private static func otherInstances() -> [NSRunningApplication] {
        guard let id = Bundle.main.bundleIdentifier else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != me }
    }

    /// Brings the running copy forward (Studio opens through its reopen handler).
    /// The caller exits right after this, so wait (briefly) until Launch Services has delivered the reopen;
    /// otherwise the request dies with this process and the launch looks like Nova just closed.
    private static func handOver(to running: NSRunningApplication?) {
        guard let running else { return }
        guard let url = running.bundleURL else { running.activate(); return }
        let delivered = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            delivered.signal()
        }
        if delivered.wait(timeout: .now() + 2) == .timedOut { running.activate() }
    }
}
