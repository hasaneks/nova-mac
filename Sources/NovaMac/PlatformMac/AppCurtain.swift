import AppKit
import SwiftUI

/// Nova's app curtain: a shielded app that comes forward is hidden and the screens that showed its
/// windows get an unlock curtain (other screens stay untouched), whether or not Nova itself is unlocked. Each app has its own unlock, kept until the app quits
/// or Nova relocks (sleep, screen lock, session switch, idle). It guards against casual access only; it
/// never blocks launches, notifications or background work.
@MainActor final class AppCurtain {
    static let shared = AppCurtain()

    private var panels: [CurtainPanel] = []
    private var covered: NSRunningApplication?
    /// Screens that showed the covered app's windows when it was curtained.
    private var coveredDisplays: [CGDirectDisplayID] = []
    /// Processes unlocked through the curtain; a relaunch is a new process and asks again.
    private var unlockedApps: Set<pid_t> = []
    private var observers: [NSObjectProtocol] = []
    private var started = false

    private init() {}

    var isShowing: Bool { !panels.isEmpty }
    var hasUnlockedApps: Bool { !unlockedApps.isEmpty }

    func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { AppCurtain.shared.evaluate(app) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { if let pid { AppCurtain.shared.unlockedApps.remove(pid) } }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppCurtain.shared.layoutPanels() }
        })
        // A shielded app already in front when Nova starts is curtained too, not only on its next activation.
        evaluate(NSWorkspace.shared.frontmostApplication)
    }

    func stop() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        started = false
        closePanels()
        covered = nil
        unlockedApps.removeAll()
    }

    /// Called by `NovaLock` after its settings change or it locks: a relock forgets every app unlock.
    func lockStateChanged(relocked: Bool = false) {
        guard started else { return }
        if relocked { unlockedApps.removeAll() }
        if !NovaLock.shared.isEnabled {
            unlockedApps.removeAll()
            reveal()
        } else if covered == nil {
            evaluate(NSWorkspace.shared.frontmostApplication)
        }
    }

    private func evaluate(_ app: NSRunningApplication?) {
        guard let app, NovaLockPolicy.curtains(app.bundleIdentifier, preferences: NovaLock.shared.preferences,
                                               unlocked: unlockedApps.contains(app.processIdentifier))
        else { return }
        cover(app)
    }

    private func cover(_ app: NSRunningApplication) {
        let changed = covered?.processIdentifier != app.processIdentifier || panels.isEmpty
        // Read where the app's windows are before hiding it, then hide so its content is gone before the curtain draws.
        if changed { coveredDisplays = Self.displays(showing: app) }
        app.hide()
        covered = app
        if changed { layoutPanels() }
        panels.first?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if changed, FaceUnlock.shared.isReady { scanFace(for: app) }
    }

    /// With face unlock set up, the curtain looks for the face right away; the button stays for Touch ID.
    private func scanFace(for app: NSRunningApplication) {
        Task {
            guard await FaceUnlock.shared.verify(), covered?.processIdentifier == app.processIdentifier else { return }
            unlockedApps.insert(app.processIdentifier)
            reveal()
        }
    }

    /// Always asks again, even while Nova itself is unlocked: opening the app is the moment to prove it.
    func unlock() {
        guard let app = covered else { return }
        FaceUnlock.shared.cancel()
        Task {
            guard await NovaLock.shared.authenticate(forApp: app.localizedName ?? app.bundleIdentifier ?? "", allowFace: false) else { return }
            unlockedApps.insert(app.processIdentifier)
            reveal()
        }
    }

    /// Closes the curtain and leaves the app hidden.
    func dismiss() {
        FaceUnlock.shared.cancel()
        closePanels()
        covered = nil
    }

    private func reveal() {
        FaceUnlock.shared.cancel()
        closePanels()
        guard let app = covered else { return }
        covered = nil
        if !app.isTerminated { app.unhide(); app.activate() }
    }

    private func layoutPanels() {
        guard covered != nil else { return }
        closePanels()
        var screens = NSScreen.screens.filter { coveredDisplays.contains($0.displayID) }
        if screens.isEmpty, let fallback = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            screens = [fallback]
        }
        for screen in screens {
            let panel = CurtainPanel(screen: screen)
            panel.contentView = NSHostingView(rootView: CurtainView(appName: covered?.localizedName ?? "",
                                                                     icon: covered?.icon))
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }

    /// Only the app's own on-screen windows count; bounds need no screen-recording permission.
    private static func displays(showing app: NSRunningApplication) -> [CGDirectDisplayID] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { info -> CGRect? in
            guard (info[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == app.processIdentifier,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
        let screens = NSScreen.screens.map { CurtainPlacement.Screen(id: $0.displayID, frame: $0.frame) }
        return CurtainPlacement.screens(for: windows, screens: screens, pointer: NSEvent.mouseLocation)
    }

    private func closePanels() {
        panels.forEach { $0.orderOut(nil); $0.close() }
        panels.removeAll()
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

private final class CurtainPanel: NSPanel {
    /// Below the menu bar, so the notch above it stays visible and can show the face scan.
    static func frame(on screen: NSScreen) -> NSRect {
        var frame = screen.frame
        let menuBar = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        frame.size.height -= menuBar
        return frame
    }

    init(screen: NSScreen) {
        super.init(contentRect: Self.frame(on: screen), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        canBecomeVisibleWithoutLogin = false
        setFrame(Self.frame(on: screen), display: false)
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { AppCurtain.shared.dismiss() }
}

struct CurtainView: View {
    let appName: String
    let icon: NSImage?
    private var lock: NovaLock { .shared }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).overlay(Color.black.opacity(0.45))
                .accessibilityHidden(true)
            VStack(spacing: 18) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 76, height: 76).accessibilityHidden(true)
                }
                Text(appName).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                HStack(spacing: 10) {
                    Button { AppCurtain.shared.dismiss() } label: {
                        Label(L("action.close"), systemImage: "xmark").padding(.horizontal, 4)
                    }
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                    Button { AppCurtain.shared.unlock() } label: {
                        Label(L("lock.unlock"), systemImage: lock.method.symbol).padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(lock.isAuthenticating)
                }
                FaceStatusLine()
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("lock.curtain") + ", " + appName)
        }
        .ignoresSafeArea()
        // The curtain is always dark, whatever the theme, so it reads as a cover rather than a window.
        .environment(\.colorScheme, .dark)
    }
}
