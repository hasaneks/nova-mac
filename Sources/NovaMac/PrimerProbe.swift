#if DEBUG
import AppKit

/// Debug-only placement check: `Nova --primer-probe` opens the real permission primer with injected system
/// calls (nothing is asked from macOS), over an owner window parked in a screen corner, and prints how far
/// the panel's center sits from the screen's center while asking and after the System Settings guide grows it.
@MainActor enum PrimerProbe {
    static var requested: Bool { CommandLine.arguments.contains("--primer-probe") }

    static func run() {
        Task { @MainActor in
            guard let screen = NSScreen.main else { exit(1) }
            let visible = screen.visibleFrame
            let owner = NSWindow(contentRect: NSRect(x: visible.minX + 20, y: visible.minY + 20, width: 480, height: 320),
                                 styleMask: [.titled], backing: .buffered, defer: false)
            owner.isReleasedWhenClosed = false
            NSApp.activate()
            owner.makeKeyAndOrderFront(nil)
            var worst: CGFloat = 0
            for kind in [PermissionKind.calendar, .accessibility] {
                let flow = PermissionPrimerFlow(kind: kind, actions: .init(
                    state: { .notDetermined }, request: {}, openSettings: {},
                    sleep: { _ in try await Task.sleep(for: .seconds(30)) }))
                let presenter = PermissionPrimerPresenter(flow: flow, theme: .system) { _, _ in }
                presenter.begin()
                try? await Task.sleep(for: .milliseconds(900))
                worst = max(worst, report("\(kind)-asking", presenter.probeFrame, visible))
                if kind.grantedInSystemSettings {
                    Task { await flow.allow() }
                    try? await Task.sleep(for: .milliseconds(900))
                    worst = max(worst, report("\(kind)-settings-guide", presenter.probeFrame, visible))
                }
                presenter.dismiss()
            }
            print("primer-probe worst offset \(worst)")
            exit(worst <= 1 ? 0 : 2)
        }
    }

    private static func report(_ label: String, _ frame: NSRect?, _ visible: NSRect) -> CGFloat {
        guard let frame else { print("primer-probe \(label) no panel"); return .infinity }
        let offset = hypot(frame.midX - visible.midX, frame.midY - visible.midY)
        print("primer-probe \(label) frame \(frame) screen \(visible) offset \(offset)")
        return offset
    }
}
#endif
