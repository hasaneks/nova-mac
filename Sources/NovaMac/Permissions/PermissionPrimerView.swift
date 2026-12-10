import AppKit
import Observation
import SwiftUI

/// What the primer view shows; mirrors `PermissionPrimerFlow.phase`.
@MainActor @Observable final class PermissionPrimerModel {
    let kind: PermissionKind
    var phase: PermissionPrimerFlow.Phase = .idle
    /// The last button step, so "waiting" knows whether System Settings is the place to go.
    var step: PermissionPrimerStep = .prime

    init(kind: PermissionKind) { self.kind = kind }

    var waitsInSettings: Bool { kind.grantedInSystemSettings || step == .openSettings }
}

extension PermissionKind {
    /// `tccutil` service of grants given only in System Settings.
    var tccService: String? {
        switch self {
        case .accessibility: "Accessibility"
        case .inputMonitoring: "ListenEvent"
        default: nil
        }
    }

    /// The feature color of the grant, for its tile.
    var tint: Color {
        switch self {
        case .notifications: Color(red: 1, green: 0.27, blue: 0.27)
        case .location: Color(red: 0.2, green: 0.55, blue: 1)
        case .calendar: Color(red: 1, green: 0.35, blue: 0.3)
        case .reminders: Color(red: 1, green: 0.6, blue: 0.1)
        case .accessibility: Color(red: 0.15, green: 0.5, blue: 1)
        case .inputMonitoring: Color(red: 0.45, green: 0.47, blue: 0.55)
        case .camera: Color(red: 0.25, green: 0.75, blue: 0.4)
        case .bluetooth: Color(red: 0.1, green: 0.45, blue: 0.95)
        case .localNetwork: Color(red: 1, green: 0.55, blue: 0.15)
        case .automation: Color(red: 0.55, green: 0.4, blue: 0.95)
        }
    }
    /// One symbol per reason line.
    var reasonSymbols: [String] {
        switch self {
        case .notifications: ["bell.badge.fill", "hand.tap.fill"]
        case .location: ["moon.stars.fill", "lock.fill"]
        case .calendar: ["calendar.badge.clock", "eye.fill"]
        case .reminders: ["iphone", "checklist"]
        case .accessibility: ["speaker.wave.2.fill", "switch.2"]
        case .inputMonitoring: ["keyboard.fill", "lock.fill"]
        case .camera: ["faceid", "lock.fill"]
        case .bluetooth: ["battery.75percent", "headphones"]
        case .localNetwork: ["magnifyingglass", "lightbulb.2.fill"]
        case .automation: ["music.note", "checkmark.shield.fill"]
        }
    }
}

/// iOS style permission sheet: the grant's tile with Nova's mark, a title, two reasons with icons and one
/// main button. Grants that only System Settings can give show where the switch is, animated.
struct PermissionPrimerView: View {
    let model: PermissionPrimerModel
    let theme: Theme
    let allow: () -> Void
    let openSettings: () -> Void
    let later: () -> Void
    var reset: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var ringPulse = false

    private var kind: PermissionKind { model.kind }
    private var granted: Bool { model.phase == .finished(true) }
    private var waiting: Bool { model.phase == .waiting }
    private var showsSettingsGuide: Bool { (waiting && model.waitsInSettings) || (!granted && model.step == .openSettings) }

    var body: some View {
        VStack(spacing: 0) {
            hero.padding(.top, 30).padding(.bottom, 18)
            Text(L(kind.titleKey)).font(.system(size: 21, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
            Text(L(granted ? "permission.granted" : showsSettingsGuide ? "permission.guide.subtitle" : "permission.subtitle"))
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.top, 5).padding(.horizontal, 24)
                .contentTransition(.opacity)
            Group {
                if showsSettingsGuide && !granted {
                    SettingsSwitchGuide(kind: kind)
                        .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
                } else if !granted {
                    reasons.transition(.opacity)
                }
            }.frame(height: showsSettingsGuide ? 128 : (granted ? 0 : 84), alignment: .top).padding(.top, granted ? 0 : 20).padding(.horizontal, 22)
            buttons.padding(.top, 22).padding(.horizontal, 22).padding(.bottom, 20)
        }
        .frame(width: 380)
        .background { NovaCardSurface(theme: theme, cornerRadius: 26) }
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(nsColor: .windowBackgroundColor).opacity(0.75)))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .scaleEffect(appeared || reduceMotion ? 1 : 0.9)
        .opacity(appeared ? 1 : 0)
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: appeared)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.phase)
        .onAppear { appeared = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L(kind.titleKey))
    }

    private var hero: some View {
        ZStack {
            if waiting && !reduceMotion {
                Circle().stroke(kind.tint.opacity(0.35), lineWidth: 2)
                    .frame(width: 96, height: 96)
                    .scaleEffect(ringPulse ? 1.35 : 0.9).opacity(ringPulse ? 0 : 1)
                    .onAppear { withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { ringPulse = true } }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: granted ? [Color.green.mix(with: .white, by: 0.15), .green]
                                                         : [kind.tint.mix(with: .white, by: 0.18), kind.tint.mix(with: .black, by: 0.1)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 80, height: 80)
                    .shadow(color: (granted ? Color.green : kind.tint).opacity(0.4), radius: 14, y: 6)
                Image(systemName: granted ? "checkmark" : kind.symbol)
                    .font(.system(size: 36, weight: .semibold)).foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: granted)
            }
            NovaLogo(size: 34)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .offset(x: 38, y: 34)
        }
        .rotation3DEffect(.degrees(appeared || reduceMotion ? 0 : -14), axis: (x: 1, y: 0, z: 0))
        .accessibilityHidden(true)
    }

    private var reasons: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(zip(kind.reasonKeys, kind.reasonSymbols).enumerated()), id: \.offset) { index, pair in
                HStack(spacing: 13) {
                    Image(systemName: pair.1).font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(kind.tint).frame(width: 30)
                    Text(L(pair.0)).font(.system(size: 13.5, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.novaRiseIn(index + 1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        VStack(spacing: 8) {
            if granted {
                EmptyView()
            } else if waiting && !model.waitsInSettings {
                ProgressView().controlSize(.small).frame(height: 38)
                    .accessibilityLabel(L("permission.notDetermined"))
            } else {
                Button(action: waiting ? openSettings : allow) {
                    Label(L(model.step == .openSettings || kind.grantedInSystemSettings ? "permission.openSettings" : "permission.continue"),
                          systemImage: model.step == .openSettings || kind.grantedInSystemSettings ? "arrow.up.forward.app" : "arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.novaProminent(kind.tint))
                .keyboardShortcut(.defaultAction)
            }
            if !granted {
                HStack(spacing: 4) {
                    Button(L("permission.later"), action: later)
                        .buttonStyle(.novaPlain(.secondary))
                        .keyboardShortcut(.cancelAction)
                    if waiting && kind.tccService != nil {
                        Button(action: reset) { Label(L("permission.reset"), systemImage: "arrow.counterclockwise") }
                            .buttonStyle(.novaPlain(.secondary))
                            .help(L("permission.reset.help"))
                    }
                }
            }
        }
    }
}

/// A miniature System Settings row with Nova's switch turning on, so the user knows what to look for.
private struct SettingsSwitchGuide: View {
    let kind: PermissionKind
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "gearshape.fill").foregroundStyle(.secondary)
                Text(L("permission.guide.path")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                Text(L(kind.titleKey)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                NovaLogo(size: 26)
                Text(verbatim: "Nova").font(.system(size: 13, weight: .semibold))
                Spacer()
                Capsule().fill(on ? Color.accentColor : Color.primary.opacity(0.18))
                    .frame(width: 38, height: 22)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(.white).padding(2).shadow(radius: 1, y: 1)
                    }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(alignment: .trailing) {
                Image(systemName: "cursorarrow").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.primary).shadow(color: .white, radius: 1)
                    .offset(x: on ? -16 : 30, y: on ? 10 : 34).opacity(on ? 1 : 0.6)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("permission.guide.subtitle"))
        .task {
            guard !reduceMotion else { on = true; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { on = true }
                try? await Task.sleep(for: .milliseconds(1600))
                withAnimation(.easeInOut(duration: 0.3)) { on = false }
            }
        }
    }
}

/// A borderless panel that can be key so the buttons answer Return and Esc. A content resize (the guide
/// appearing) grows it around its center instead of from the bottom edge.
private final class PermissionPrimerPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var rect = frameRect
        if rect.size != frame.size {
            rect.origin = NSPoint(x: frame.midX - rect.width / 2, y: frame.midY - rect.height / 2)
        }
        super.setFrame(rect, display: flag)
    }

    /// The middle of the screen's usable area.
    func center(on screen: NSScreen) {
        let visible = screen.visibleFrame
        setFrameOrigin(NSPoint(x: (visible.midX - frame.width / 2).rounded(), y: (visible.midY - frame.height / 2).rounded()))
    }
}

/// Shows one primer as a small floating panel centered on the screen it is asked on. Usable from
/// Settings views, the notch and AppKit code alike. Calls back exactly once.
@MainActor final class PermissionPrimerPresenter {
    private let flow: PermissionPrimerFlow
    private let model: PermissionPrimerModel
    private let theme: Theme
    private let completion: (Bool, PermissionPrimerPresenter) -> Void
    private var panel: PermissionPrimerPanel?
    private var completed = false
    private weak var parent: NSWindow?
    private var ownerObserver: NSObjectProtocol?

    /// How long the granted check stays before the panel closes.
    private static let grantedLinger: Duration = .milliseconds(800)

    init(flow: PermissionPrimerFlow, theme: Theme, completion: @escaping (Bool, PermissionPrimerPresenter) -> Void) {
        self.flow = flow
        self.model = PermissionPrimerModel(kind: flow.kind)
        self.theme = theme
        self.completion = completion
    }

    #if DEBUG
    var probeFrame: NSRect? { panel?.frame }
    #endif

    func begin() {
        flow.onChange = { [weak self] phase in self?.changed(phase) }
        Task { await flow.start() }
    }

    /// Another primer replaces this one: it ends as "later".
    func dismiss() {
        flow.later()
        close()
    }

    private func changed(_ phase: PermissionPrimerFlow.Phase) {
        if case .asking(let step) = phase { model.step = step }
        model.phase = phase
        switch phase {
        case .idle: break
        case .asking: show()
        case .waiting:
            if model.waitsInSettings {
                // System Settings comes forward; the primer stays centered above it as a guide.
                floatFree()
            } else {
                // The system prompt is on screen; it alone asks.
                panel?.orderOut(nil)
            }
        case .finished(let granted):
            guard !completed else { return }
            completed = true
            if granted, let panel, panel.isVisible {
                panel.level = .floating
                panel.orderFrontRegardless()
                // The task owns the presenter until the check has shown: the center drops its reference
                // in `completion`, and a weak capture here once left the panel on screen for good.
                Task { [self] in
                    try? await Task.sleep(for: Self.grantedLinger)
                    close()
                    completion(granted, self)
                }
            } else {
                close()
                completion(granted, self)
            }
        }
    }

    private func show() {
        if let panel {
            panel.level = .floating
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let view = PermissionPrimerView(model: model, theme: theme,
                                        allow: { [weak self] in self?.allow() },
                                        openSettings: { [weak self] in self?.openSettings() },
                                        later: { [weak self] in self?.flow.later() },
                                        reset: { [weak self] in self?.resetEntry() })
        // The controller's preferred size follows the content, so the panel grows when the guide appears.
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = .preferredContentSize
        let size = hosting.view.fittingSize
        let panel = PermissionPrimerPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                          backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = switch theme {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system, .matte: nil
        }
        panel.contentViewController = hosting
        panel.onCancel = { [weak self] in self?.flow.later() }
        // Over the window that asked (welcome, Settings), as its child, so it can never sit behind it.
        let owner = NSApp.keyWindow.flatMap { $0 is PermissionPrimerPanel || !$0.styleMask.contains(.titled) ? nil : $0 }
            ?? NSApp.orderedWindows.first { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) }
        let mouse = NSEvent.mouseLocation
        if let screen = owner?.screen ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main {
            panel.center(on: screen)
        }
        if let owner {
            owner.addChildWindow(panel, ordered: .above)
            parent = owner
            // The owner closing must not take the primer (and its pending answer) with it.
            ownerObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: owner, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.detachFromOwner() }
            }
        }
        self.panel = panel
        NSApp.activate()
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func allow() {
        Task { await flow.allow() }
    }

    /// The owner closed: the primer stays where it is, still floating.
    private func detachFromOwner() {
        if let ownerObserver { NotificationCenter.default.removeObserver(ownerObserver) }
        ownerObserver = nil
        guard let panel else { parent = nil; return }
        parent?.removeChildWindow(panel)
        parent = nil
        panel.level = .floating
        panel.orderFrontRegardless()
    }

    private func floatFree() {
        guard let panel else { return }
        // Free of the owner window, so it stays above System Settings instead of following Nova's window.
        parent?.removeChildWindow(panel)
        parent = nil
        panel.level = .floating
        panel.orderFrontRegardless()
    }

    private func openSettings() {
        NSWorkspace.shared.open(model.kind.settingsURL)
    }

    /// A rebuilt Nova can leave a stale entry whose switch is on but no longer matches this copy. Removing
    /// Nova's own entry (Apple's `tccutil`) and asking again lists the current copy.
    private func resetEntry() {
        guard let service = model.kind.tccService else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, Bundle.main.bundleIdentifier ?? "com.limoncreatif.nova"]
        process.terminationHandler = { _ in
            Task { @MainActor in
                PermissionCenter.shared.reRequest(self.model.kind)
            }
        }
        try? process.run()
    }

    private func close() {
        if let ownerObserver { NotificationCenter.default.removeObserver(ownerObserver) }
        ownerObserver = nil
        if let panel { parent?.removeChildWindow(panel) }
        parent = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}
