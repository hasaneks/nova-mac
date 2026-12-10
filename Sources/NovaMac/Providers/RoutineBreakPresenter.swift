import AppKit
import SwiftUI

/// Nova's dismissible break surfaces: a blurred session over every display or a small corner card.
/// It never changes system lock, sleep, or display settings.
@MainActor final class RoutineBreakPresenter {
    private var panels: [RoutineBreakPanel] = []
    private var currentKind: RoutineKind?
    private var previousApplication: NSRunningApplication?
    private weak var previousKeyWindow: NSWindow?
    private var dismissTask: Task<Void, Never>?
    /// Independent of `dismissTask`: closes a session that is still up 2 s after its end, whatever happened meanwhile.
    private var safetyTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?
    private var session: SessionContent?
    private var token = UUID()
    private(set) var sessionVisible = false
    private var suspended = false

    static let fadeIn: TimeInterval = 0.6
    static let fadeOut: TimeInterval = 0.45
    static let safetyMargin: TimeInterval = 2

    /// What a running session draws, kept so its panels can be rebuilt when displays change.
    private struct SessionContent {
        var model: RoutineSessionModel
        var actions: RoutineSessionActions
        var dark: Bool
        var opaque: Bool
    }

    func setSuspended(_ suspended: Bool) {
        self.suspended = suspended
        if suspended { dismiss(restoreFocus: false) }
    }

    /// Blur and dim on every display; the content sits on the main one. Ends by itself at `model.end`.
    func showSession(_ model: RoutineSessionModel, actions: RoutineSessionActions, theme: Theme) {
        guard !suspended, model.end.timeIntervalSinceNow > 0 else { return }
        guard !NSScreen.screens.isEmpty else { return }
        let focusOwner = sessionVisible ? previousApplication : NSWorkspace.shared.frontmostApplication
        let keyWindow = sessionVisible ? previousKeyWindow : NSApp.keyWindow
        dismiss(restoreFocus: false)
        let token = UUID(); self.token = token
        currentKind = model.routine; sessionVisible = true
        previousApplication = focusOwner; previousKeyWindow = keyWindow
        // Every exit closes the surface first; a second Esc or click is ignored.
        let wrap: (@escaping () -> Void) -> () -> Void = { action in
            { [weak self] in
                guard let self, self.token == token else { return }
                self.dismiss()
                action()
            }
        }
        let wrapped = RoutineSessionActions(skip: wrap(actions.skip), snooze: actions.snooze.map(wrap),
                                            acknowledge: actions.acknowledge.map(wrap))
        let dark = theme == .dark || (theme == .system && NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        let opaque = theme == .matte || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let content = SessionContent(model: model, actions: wrapped, dark: dark, opaque: opaque)
        session = content
        guard buildSessionPanels(content, activate: true) else { dismiss(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeIn
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for panel in panels { panel.animator().alphaValue = 1 }
        }
        let delay = max(1, model.end.timeIntervalSinceNow + 0.3)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.token == token else { return }
            self.dismiss()
        }
        let safetyDelay = max(1, model.end.timeIntervalSinceNow + Self.safetyMargin)
        safetyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(safetyDelay))
            guard let self, self.token == token, self.sessionVisible else { return }
            self.dismiss()
        }
        // Plugging or unplugging a display moves `.screenSaver` panels; rebuild them for the new layout.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged(token: token) }
        }
    }

    /// Coalesces bursts of display notifications, then rebuilds the session's panels in place.
    private func screensChanged(token: UUID) {
        guard self.token == token, sessionVisible else { return }
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, self.token == token, self.sessionVisible else { return }
            self.rebuildSessionPanels()
        }
    }

    /// Same session, token and countdown on the current displays. Failure closes the session and returns focus.
    private func rebuildSessionPanels() {
        // A removed display can take key status with it, so focus ownership is judged by the app, not the panel.
        let ownedFocus = NSApp.isActive
        let application = previousApplication, window = previousKeyWindow
        let fail = { [weak self] in
            self?.dismiss()
            if ownedFocus { Self.returnFocus(to: application, window: window) }
        }
        guard let session, session.model.end.timeIntervalSinceNow > 0, !NSScreen.screens.isEmpty else { fail(); return }
        let old = panels
        panels = []
        guard buildSessionPanels(session, activate: ownedFocus) else {
            panels = old
            fail()
            return
        }
        for panel in old { panel.ignoresMouseEvents = true; panel.onEscape = nil; panel.orderOut(nil); panel.close() }
        for panel in panels { panel.alphaValue = 1 }
    }

    /// One panel per current display, starting transparent. Returns false when no display hosts the content.
    private func buildSessionPanels(_ session: SessionContent, activate: Bool) -> Bool {
        let screens = NSScreen.screens
        guard let main = NSScreen.main.flatMap({ screens.contains($0) ? $0 : nil }) ?? screens.first else { return false }
        for screen in screens {
            let isMain = screen == main
            let content: AnyView = isMain
                ? AnyView(RoutineSessionContent(model: session.model, actions: session.actions))
                : AnyView(RoutineSessionSecondary(model: session.model).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 64))
            let panel = makeSessionPanel(screen: screen, dark: session.dark, opaque: session.opaque,
                content: content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.colorScheme, session.dark ? .dark : .light)
                    .environment(\.locale, Localization.shared.locale))
            panel.onEscape = session.actions.skip
            panels.append(panel)
            panel.alphaValue = 0
            if isMain && activate {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
        }
        return !panels.isEmpty
    }

    /// A corner card that leaves the current app focused and closes after 15 s.
    func showCard(kind: RoutineKind, notice: RoutineNoticeKind?, coordinator: RoutineCoordinator) {
        guard !suspended else { return }
        // A small reminder must not replace a running session.
        guard !sessionVisible else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        dismiss(restoreFocus: false)
        let token = UUID(); self.token = token
        currentKind = kind
        let visible = screen.visibleFrame
        let frame = NSRect(x: visible.maxX - 340 - 24, y: visible.minY + 24, width: 340, height: 230)
        let panel = RoutineBreakPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true; panel.level = .floating
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        let close: () -> Void = { [weak self] in
            guard let self, self.token == token else { return }
            self.dismiss()
        }
        panel.onEscape = close
        panel.contentView = NSHostingView(rootView: RoutineCardView(kind: kind, notice: notice, coordinator: coordinator, dismiss: close))
        panels = [panel]
        panel.orderFrontRegardless()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.token == token else { return }
            self.dismiss()
        }
    }

    func dismiss(kind: RoutineKind? = nil, restoreFocus: Bool = true) {
        if let kind, currentKind != kind { return }
        guard !panels.isEmpty || sessionVisible else { return }
        // A routine may end after the user has moved to another window.
        // Restore focus only when this surface still owns it at dismissal.
        let restoresFocus = restoreFocus && panels.contains(where: \.isKeyWindow) && NSApp.isActive
        let previousApplication = self.previousApplication
        let previousKeyWindow = self.previousKeyWindow
        dismissTask?.cancel(); dismissTask = nil
        safetyTask?.cancel(); safetyTask = nil
        rebuildTask?.cancel(); rebuildTask = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver); self.screenObserver = nil }
        session = nil
        let closing = panels
        panels = []; currentKind = nil; sessionVisible = false; token = UUID()
        self.previousApplication = nil; self.previousKeyWindow = nil
        for panel in closing { panel.ignoresMouseEvents = true; panel.onEscape = nil }
        if restoreFocus {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeOut
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                for panel in closing { panel.animator().alphaValue = 0 }
            }
            Task {
                try? await Task.sleep(for: .seconds(Self.fadeOut))
                for panel in closing { panel.orderOut(nil); panel.close() }
            }
        } else {
            for panel in closing { panel.orderOut(nil); panel.close() }
        }
        if restoresFocus { Self.returnFocus(to: previousApplication, window: previousKeyWindow) }
    }

    private static func returnFocus(to application: NSRunningApplication?, window: NSWindow?) {
        if let application, !application.isTerminated,
           application.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            application.activate(options: [])
        } else if let window, window.isVisible, !window.isMiniaturized, window.canBecomeKey {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func makeSessionPanel(screen: NSScreen, dark: Bool, opaque: Bool, content: some View) -> RoutineBreakPanel {
        let panel = RoutineBreakPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.setFrame(screen.frame, display: false)
        let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        container.autoresizingMask = [.width, .height]
        if !opaque {
            let blur = NSVisualEffectView(frame: container.bounds)
            blur.material = .fullScreenUI; blur.blendingMode = .behindWindow; blur.state = .active
            blur.autoresizingMask = [.width, .height]
            container.addSubview(blur)
        }
        let dim = NSView(frame: container.bounds)
        dim.autoresizingMask = [.width, .height]
        dim.wantsLayer = true
        // Reduce Transparency and the matte look get a solid backdrop instead of a see-through blur.
        let color: NSColor = opaque
            ? (dark ? NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.09, alpha: 1) : NSColor(calibratedWhite: 0.94, alpha: 1))
            : (dark ? NSColor.black.withAlphaComponent(0.38) : NSColor.white.withAlphaComponent(0.28))
        dim.layer?.backgroundColor = color.cgColor
        container.addSubview(dim)
        let hosting = NSHostingView(rootView: content)
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        return panel
    }
}

private final class RoutineBreakPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
}

/// Corner card for routine reminders.
private struct RoutineCardView: View {
    var kind: RoutineKind
    var notice: RoutineNoticeKind?
    var coordinator: RoutineCoordinator
    var dismiss: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private var theme: Theme { coordinator.presentationTheme }
    private var accent: Color {
        switch coordinator.presentationAccent {
        case .blue: .blue
        case .purple: .purple
        case .mint: .mint
        case .orange: .orange
        }
    }
    private var opaque: Bool { theme == .matte || reduceTransparency || contrast == .increased }
    private var title: String {
        if let notice { return L(notice.localizationKey) }
        switch kind {
        case .eye: return L("routine.eyeRest")
        case .breathing: return L("routine.breathingCompleted")
        case .water: return L("routine.waterReminder")
        case .pomodoro: return L("routine.phase.\(coordinator.pomodoroPhase.rawValue)")
        case .focus: return L("focus.finished")
        }
    }
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: kind == .water ? "drop.fill" : kind == .eye ? "eye" : kind == .breathing ? "wind" : "timer")
                .font(.system(size: 28)).foregroundStyle(accent).accessibilityHidden(true)
            Text(title).font(.headline)
            HStack(spacing: 16) {
                if kind == .water {
                    Button { coordinator.acknowledgeWater(); dismiss() } label: {
                        Label(L("routine.waterAcknowledge"), systemImage: "checkmark")
                    }.buttonStyle(.borderedProminent)
                    Button(L("routine.snooze")) { coordinator.snoozeWater(); dismiss() }
                } else if kind == .eye {
                    Button(L("routine.snooze")) { coordinator.snoozeEye(); dismiss() }
                } else if notice == .focusFinished {
                    if coordinator.focus.purpose == .pomodoro {
                        Button { coordinator.startFocusBreak(); dismiss() } label: {
                            Label(L("focus.break"), systemImage: "cup.and.saucer.fill")
                        }.buttonStyle(.borderedProminent)
                    }
                    Button { coordinator.extendFocus(minutes: 5); dismiss() } label: { Text(L("focus.plusFive")) }
                }
                Button(L("routine.dismiss"), action: dismiss).keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .background {
            if opaque { RoundedRectangle(cornerRadius: 24).fill(Color(nsColor: .windowBackgroundColor)) }
            else { RoundedRectangle(cornerRadius: 24).fill(.regularMaterial) }
        }
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.55 : 0.12), lineWidth: contrast == .increased ? 1.5 : 0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(theme == .dark ? .dark : theme == .system ? nil : .light)
        .environment(\.locale, Localization.shared.locale)
        .tint(accent)
    }
}
