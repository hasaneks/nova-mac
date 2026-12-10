#if DEBUG
import AppKit
import SwiftUI

/// Debug-only latency check: `Nova --hover-probe` hosts a real `NotchPanel` (off screen, disposable store),
/// feeds it a synthetic pointer inside the notch exactly like the mouse monitor does, and prints per scenario
/// when the hover fired, when the drawn shell first grew and when it settled, plus the longest main-thread stall.
/// Nothing is shown on screen and the pointer is never moved.
@MainActor enum HoverProbe {
    static var requested: Bool { CommandLine.arguments.contains("--hover-probe") }

    /// Set by the probe; the panel reads it instead of `NSEvent.mouseLocation`.
    static var pointer: NSPoint?
    /// Times (uptime) the panel's hover intent fired.
    static var hoverFiredAt: TimeInterval?

    static func run() {
        Task { @MainActor in
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaHoverProbe-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
            store.document.preferences.notchEnabled = true
            // Fixture sessions only; the real event folder is never read.
            store.agents.galleryFixture([])
            store.document.integrations.aiEnabled = true
            var notch = store.document.notch
            notch.hoverDelayMilliseconds = 80
            notch.hoverAction = .peek
            notch.clickAction = .open
            store.setNotchPreferences(notch)
            ShelfStore.shared = ShelfStore(url: scratch.appendingPathComponent("shelf.json"))
            guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { exit(1) }
            let environment = ProcessInfo.processInfo.environment
            let rounds = Int(environment["NOVA_PROBE_ROUNDS"] ?? "") ?? 5
            let only = environment["NOVA_PROBE_ONLY"]
            for scenario in ["peek-music", "click-open", "hover-open-mode"] where only.map({ $0 == scenario }) ?? true {
                var results: [(fire: Double, grow: Double, settle: Double, stall: Double)] = []
                for _ in 0..<rounds {
                    if let result = await measure(scenario, store: store, screen: screen) { results.append(result) }
                }
                func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
                guard !results.isEmpty else { print("HOVER \(scenario): no result"); continue }
                print(String(format: "HOVER %@ fire=%.0fms grow=%.0fms settle=%.0fms maxStall=%.0fms (median of %d)",
                             scenario, median(results.map(\.fire)), median(results.map(\.grow)),
                             median(results.map(\.settle)), median(results.map(\.stall)), results.count))
            }
            store.stopProviders()
            try? FileManager.default.removeItem(at: scratch)
            exit(0)
        }
    }

    private static func measure(_ scenario: String, store: AppStore, screen: NSScreen)
        async -> (fire: Double, grow: Double, settle: Double, stall: Double)? {
        var notch = store.document.notch
        notch.hoverAction = scenario == "hover-open-mode" ? .open : .peek
        store.setNotchPreferences(notch)
        store.music.galleryFixture(MusicSnapshot(title: "Probe", artist: "Nova", album: "", isPlaying: true, artworkData: nil,
                                                 artworkURL: nil, position: 10, duration: 200), artwork: nil)
        pointer = nil
        hoverFiredAt = nil
        let panel = NotchPanel(store: store, screen: screen)
        // Off screen before the first display pass; hit-testing follows the panel's own frame.
        panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        panel.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(700))
        // The panel's presentation demand configures the real music source, which resets the fixture; set it again.
        store.music.galleryFixture(MusicSnapshot(title: "Probe", artist: "Nova", album: "", isPlaying: true, artworkData: nil,
                                                 artworkURL: nil, position: 10, duration: 200), artwork: nil)
        try? await Task.sleep(for: .milliseconds(800))
        guard let view = panel.contentView else { return nil }
        let capture = ProcessInfo.processInfo.environment["NOVA_PROBE_CAPTURE"] != "0"
        let baseline = shellWidth(view)
        // Optional agent-event storm: busy AI sessions rewrite their files several times a second.
        // Cost of one mouse-moved event away from the notch (the global monitor runs it for every move).
        pointer = NSPoint(x: panel.frame.midX, y: panel.frame.minY - 300)
        let moveStart = ProcessInfo.processInfo.systemUptime
        for _ in 0..<500 { panel.probePointerMoved() }
        let moveCost = (ProcessInfo.processInfo.systemUptime - moveStart) / 500
        if scenario == "click-open" { print(String(format: "HOVER mouse-moved handler %.1f µs", moveCost * 1_000_000)) }
        let stormInterval = Int(ProcessInfo.processInfo.environment["NOVA_PROBE_STORM"] ?? "")
        let storm = stormInterval.map { interval in
            Task { @MainActor in
                var tick = 0
                while !Task.isCancelled {
                    tick += 1
                    let now = Date()
                    store.agents.galleryFixture((0..<6).map { index in
                        AgentSnapshot(provider: .claude, sessionID: "probe-\(index)", label: "project-\(index)", state: .working,
                                      event: "PreToolUse", tool: "shell", updatedAt: now, title: "Task \(index)",
                                      turnStartedAt: now.addingTimeInterval(-60),
                                      steps: (0..<min(20, tick + index)).map { step in
                                          AgentStep(kind: .read, name: "File\(step).swift", startedAt: now.addingTimeInterval(Double(-step)),
                                                    duration: step == 0 ? nil : 0.4)
                                      })
                    })
                    try? await Task.sleep(for: .milliseconds(interval))
                }
            }
        }
        defer { storm?.cancel() }
        let stalls = StallMonitor()
        stalls.start()
        let begin = ProcessInfo.processInfo.systemUptime
        // The pointer lands on the camera band, as one mouse-moved event would report it.
        pointer = NSPoint(x: panel.frame.midX, y: panel.frame.maxY - 4)
        panel.probePointerMoved()
        if scenario == "click-open" { panel.probeClick() }
        var grow: Double?
        var last = baseline
        var settle: Double = 0
        while ProcessInfo.processInfo.systemUptime - begin < 1.6 {
            try? await Task.sleep(for: .milliseconds(8))
            // Without capture the loop only watches the main thread (capture itself costs ~10 ms a frame).
            let width = capture ? shellWidth(view) : baseline
            let now = ProcessInfo.processInfo.systemUptime - begin
            if grow == nil, width > baseline + 2 { grow = now }
            if abs(width - last) > 1 { settle = now }
            if ProcessInfo.processInfo.environment["NOVA_PROBE_TRACE"] != nil, abs(width - last) > 1 {
                print(String(format: "TRACE %@ %.0fms w%.0f", scenario, now * 1000, width))
            }
            last = width
        }
        let maxStall = stalls.stop()
        if let dump = ProcessInfo.processInfo.environment["NOVA_PROBE_DUMP"],
           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dump + "/" + scenario + ".png"))
        }
        pointer = NSPoint(x: panel.frame.midX, y: panel.frame.minY - 400)
        panel.probePointerMoved()
        panel.close()
        try? await Task.sleep(for: .milliseconds(400))
        let fire = hoverFiredAt.map { $0 - begin } ?? -1
        return (fire * 1000, (grow ?? -1) * 1000, settle * 1000, maxStall * 1000)
    }

    /// Drawn shell width on the row just under the panel's top edge (non-transparent pixels).
    private static func shellWidth(_ view: NSView) -> CGFloat {
        let row = 24
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var left: Int?, right = 0
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 1) {
            guard let color = bitmap.colorAt(x: x, y: row), color.alphaComponent > 0.5 else { continue }
            left = left ?? x
            right = x
        }
        guard let left else { return 0 }
        return CGFloat(right - left + 1) / max(1, CGFloat(bitmap.pixelsWide) / view.bounds.width)
    }
}

/// Pings the main queue every 2 ms from a background thread; the longest wait is the worst stall.
private final class StallMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    private var worst: TimeInterval = 0

    func start() {
        lock.withLock { running = true; worst = 0 }
        Thread.detachNewThread { [self] in
            while lock.withLock({ running }) {
                let sent = ProcessInfo.processInfo.systemUptime
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { done.signal() }
                done.wait()
                let wait = ProcessInfo.processInfo.systemUptime - sent
                lock.withLock { worst = max(worst, wait) }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
    }

    func stop() -> TimeInterval {
        lock.withLock { running = false; return worst }
    }
}
#endif
