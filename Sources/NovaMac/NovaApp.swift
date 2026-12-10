import SwiftUI
import AppKit
import Observation

@main struct NovaMacApp: App {
    @State private var store: AppStore
    @NSApplicationDelegateAdaptor(NovaAppDelegate.self) private var delegate
    init() {
        let initialStore = DevelopmentPreview.makeStore()
        _store = State(initialValue: initialStore)
        NovaModeAutomation.install(store: initialStore)
        AppRuntime.shared.prepare(store: initialStore)
    }
    var body: some SwiftUI.Scene {
        WindowGroup("Nova", id: "studio") {
            NovaLockGate { StudioView(store: store) }
                .onAppear { AppRuntime.shared.start() }
        }
        .defaultSize(width: 1200, height: 760)
        // Nova lives in the menu bar; Studio opens on request only. First launch shows the welcome window instead.
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands { NovaCommands(store: store) }
        Settings { NovaSettingsView(store: store).novaWindowOnScreen().novaQuietKeys() }
        MenuBarExtra {
            NovaMenuPanel(store: store)
        } label: {
            NovaMenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar item is the one view that always exists, so it also lends its `openWindow`
/// action to AppKit callers such as reopening the app from Finder.
private struct NovaMenuBarLabel: View {
    @Bindable var store: AppStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Group {
            if store.document.preferences.pomodoroEnabled && store.routines.pomodoro.timer.state != .idle {
                Label(NotchContextAvailability.durationText(store.routines.pomodoroRemaining), systemImage: "timer")
                    .accessibilityLabel(L("widget.pomodoro"))
                    .accessibilityValue(NotchContextAvailability.durationText(store.routines.pomodoroRemaining))
            } else {
                Image(systemName: store.hasHealthOutage ? "exclamationmark.circle.fill" : "sparkle")
                    .accessibilityLabel(store.hasHealthOutage ? L("health.state.down") : "Nova")
            }
        }
        .onAppear {
            AppRuntime.shared.openStudioWindow = { openWindow(id: "studio") }
            SettingsRouter.shared.openSettings = { openSettings() }
        }
    }
}

private struct NovaCommands: Commands {
    @Bindable var store: AppStore
    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button(L("notch.focus")) { AppRuntime.shared.focusNotch() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(!store.canFocusNotch)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(L("action.undo")) { store.undo() }.keyboardShortcut("z").disabled(!store.canUndo)
            Button(L("action.redo")) { store.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!store.canRedo)
        }
    }
}

@MainActor final class NovaAppDelegate: NSObject, NSApplicationDelegate {
    private var windowObservers: [NSObjectProtocol] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let folder = DevelopmentGallery.requestedFolder { DevelopmentGallery.run(into: folder); return }
        if WeatherKitProbe.requested { WeatherKitProbe.run(); return }
        if ArtworkProbe.requested { ArtworkProbe.run(); return }
        if KeepAwakeProbe.requested { KeepAwakeProbe.run(); return }
        if HoverProbe.requested { HoverProbe.run(); return }
        if IdleProbe.requested { IdleProbe.run(); return }
        if PrimerProbe.requested { PrimerProbe.run(); return }
        if KeySoundProbe.requested { KeySoundProbe.run(); return }
        if KeyBeepProbe.requested { KeyBeepProbe.run(); return }
        if AdaptyProbe.requested { AdaptyProbe.run(); return }
        if DevServersProbe.requested { DevServersProbe.run(); return }
        if AudioTapProbe.requested { AudioTapProbe.run(); return }
        if let archive = FaceModelProbe.archive { FaceModelProbe.run(archive); return }
        if FaceScanProbe.requested { FaceScanProbe.run(); return }   // Faz B: face scan timings (camera)
        if DownloadProbe.requested { DownloadProbe.run(); return }
        #endif
        // One Nova at a time (see `SingleInstance`): a copy that loses hands over to the running one and quits.
        guard SingleInstance.claim() else { exit(0) }
        // Before launch finishes, so a notification button that launched Nova still reaches its feature.
        NotificationRouter.shared.install()
        AppRuntime.shared.start()
        AppAudioController.shared.start()
        #if DEBUG
        if CommandLine.arguments.contains("--open-standby") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { AppRuntime.shared.openStandby() } }
        }
        #endif
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            windowObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                // Close notifications arrive before the window is ordered out.
                DispatchQueue.main.async { MainActor.assumeIsolated { Self.updateActivationPolicy() } }
            })
        }
        if AppRuntime.isFirstLaunch { UserDefaults.standard.set(true, forKey: AppRuntime.launchedKey) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SingleInstance.release()
        AppAudioController.shared.stopAll()
        AppRuntime.shared.stop()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening Nova again (Finder, Spotlight, Dock) brings up Studio; SwiftUI creates the
    /// default window when this returns true and none is visible.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppRuntime.shared.showStudio()
        return false
    }

    /// The Dock icon is shown only while a regular titled window (Studio, Settings) is open.
    static func updateActivationPolicy() {
        let hasDocumentWindow = NSApp.windows.contains { window in
            window.isVisible && window.styleMask.contains(.titled) && !(window is NSPanel)
        }
        let policy: NSApplication.ActivationPolicy = hasDocumentWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }
}

@MainActor final class AppRuntime {
    static let shared = AppRuntime()
    static let launchedKey = "NovaHasLaunched"
    static let isFirstLaunch = !UserDefaults.standard.bool(forKey: launchedKey)
    private var pendingStore: AppStore?
    private var store: AppStore?
    private var screens: ScreenManager?
    private var surfaces: SurfaceCoordinator?

    func prepare(store: AppStore) {
        pendingStore = store
        NovaLock.shared.attach(store)
    }

    var openStudioWindow: (() -> Void)?

    /// Brings the existing Studio window forward, or opens one.
    func showStudio() {
        NSApp.setActivationPolicy(.regular)
        if let studio = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("studio") == true && $0.isVisible }) {
            studio.makeKeyAndOrderFront(nil)
        } else {
            openStudioWindow?()
        }
        NSApp.activate()
    }

    /// Starts surfaces and providers once, independent of whether Studio is open.
    func start() {
        guard store == nil, let store = pendingStore else { return }
        self.store = store
        let screens = ScreenManager(store: store)
        self.screens = screens
        let surfaces = SurfaceCoordinator(store: store, screens: screens)
        self.surfaces = surfaces
        screens.onChange = { [weak self] in
            DisplayDimmer.shared.refreshTargets()
            self?.updateSurfaces()
        }
        screens.start()
        store.refreshProviders()
        notchWasEnabled = store.document.preferences.notchEnabled
        store.onWidgetAdded = { [weak self] id in self?.firstWidgetHint(id) }
        updateSurfaces()
        observe()
        // Permission primers: notification requests go through the store; reads nothing and asks nothing at launch.
        PermissionCenter.shared.store = store
        NotchDeviceHub.shared.start(store: store)
        KeySoundController.shared.start(store: store)
        ClipboardCoordinator.shared.start(store: store)
        LauncherController.shared.start(store: store)
        MetricsStore.shared.start(store: store)
        SmartHomeStore.shared.start(store: store)
        // To-do list: loads its file, archives on the minute and plans reminders.
        TodoStore.shared.start(store: store)
        // Native macOS widgets: snapshot into the App Group container and widget taps back.
        WidgetSnapshotWriter.shared.start(store: store)
        AppCurtain.shared.start()
        MenuBarSeparator.shared.start()
        // The welcome window waits for the surfaces so its last step can point at the live notch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            MainActor.assumeIsolated { OnboardingController.shared.showIfNeeded(store: store) }
        }
        // Installed AI hooks run Nova's copy of the observer; keep that copy current with this build.
        Task.detached(priority: .utility) { AgentHookInstaller.refreshInstalledObserver() }
    }
    private func observe() {
        guard let store else { return }
        withObservationTracking {
            _ = store.document.preferences
            _ = store.document.standby.enabled
            _ = store.selectedModeID
            _ = store.desktopEditing
        } onChange: {
            Task { @MainActor [weak self] in
                self?.updateSurfaces()
                self?.observe()
            }
        }
    }
    private func updateSurfaces() {
        guard let store, let surfaces else { return }
        surfaces.update(desktopEnabled: store.document.preferences.desktopEnabled)
        syncStandbyHotKey(store.document.standby.enabled)
        greetNotchOnce()
    }
    private var standbyHotKeyInstalled = false
    /// ⌃⌥⌘S is only claimed while standby is switched on, so it never shadows another app's shortcut otherwise.
    private func syncStandbyHotKey(_ enabled: Bool) {
        guard enabled != standbyHotKeyInstalled else { return }
        standbyHotKeyInstalled = enabled
        if enabled { StandbyHotKey.shared.install { AppRuntime.shared.toggleStandby() } } else { StandbyHotKey.shared.uninstall() }
    }
    private var notchWasEnabled = false
    /// The notch turned on outside the welcome flow greets once through itself, like the welcome flow's notch step.
    private func greetNotchOnce() {
        guard let store else { return }
        let enabled = store.document.preferences.notchEnabled
        defer { notchWasEnabled = enabled }
        guard enabled, !notchWasEnabled, !OnboardingController.shared.isOpen, !store.document.onboarding.needsWelcome,
              !store.document.onboarding.hasSeen(OnboardingState.Hint.notch), store.canFocusNotch else { return }
        store.document.onboarding.markSeen(OnboardingState.Hint.notch)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            MainActor.assumeIsolated {
                store.showNotice(L("onboarding.notch.demo"), title: "Nova", symbol: "hand.wave.fill", kind: .general, key: "onboarding.demo")
            }
        }
    }
    /// The first widget added outside the welcome flow shows its name on the desktop for a few seconds.
    private func firstWidgetHint(_ id: UUID) {
        guard let store, !OnboardingController.shared.isOpen, store.document.preferences.desktopEnabled,
              !store.document.onboarding.hasSeen(OnboardingState.Hint.widget) else { return }
        store.document.onboarding.markSeen(OnboardingState.Hint.widget)
        // The panel appears on the next surface update.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let item = self.tourWidgets().first(where: { $0.widget.id == id }) else { return }
                WidgetCoachMarks.shared.show([.init(widget: item.widget, frame: item.frame, area: item.area)],
                                             accent: store.sceneAppearance.accent.color, duration: 4)
            }
        }
    }
    /// `module` opens the panel on that tab (the clipboard hot key).
    func focusNotch(module: NotchContent? = nil) {
        guard let store else { return }
        surfaces?.focusNotch(displayID: store.selectedDisplayID, module: module)
    }
    /// The welcome flow's desktop tour (see `SurfaceCoordinator.holdForTour`).
    func holdWidgetsForTour() { surfaces?.holdForTour() }
    func revealWidgetsForTour() { surfaces?.revealForTour() }
    func tourWidgets() -> [(widget: WidgetInstance, frame: CGRect, area: CGRect)] { surfaces?.tourWidgets() ?? [] }
    func endWidgetTour() { surfaces?.endTour() }
    /// The display a window sits on, as the store knows it.
    func display(for screen: NSScreen?) -> DisplayInfo? {
        guard let store, let screen, let id = screens?.displayID(for: screen) else { return nil }
        return store.displays.first { $0.id == id }
    }
    /// Keeps the real notch open while a size slider moves, so the new size shows live (nil: every display).
    func holdNotchOpen(displayID: String?, _ hold: Bool) { surfaces?.holdNotchOpen(displayID: displayID, hold) }
    func openStandby() { surfaces?.resyncEnvironment(); surfaces?.standby.open() }
    func previewStandby() { surfaces?.resyncEnvironment(); surfaces?.standby.open(preview: true) }
    func toggleStandby() { surfaces?.resyncEnvironment(); surfaces?.standby.toggle() }
    func refreshStandbyStatus() { surfaces?.standby.refreshStatus() }
    func closeStandby() { surfaces?.standby.close() }
    func stop() {
        if let store { NovaModeAutomation.remove(store: store) }
        StandbyHotKey.shared.uninstall()
        ClipboardCoordinator.shared.stop()
        LauncherController.shared.stop()
        MetricsStore.shared.stop()
        SmartHomeStore.shared.stop()
        // Native widgets first: their last snapshot still sees the to-do list.
        WidgetSnapshotWriter.shared.stop()
        // To-do list: writes a pending change; native reminders stay scheduled.
        TodoStore.shared.stop()
        AppCurtain.shared.stop()
        NotchDeviceHub.shared.stop()
        KeySoundController.shared.stop()
        DisplayDimmer.shared.restoreAll()
        store?.flush(); store?.stopProviders(); surfaces?.stop(); screens?.stop()
    }
}


extension AppStore {
    var canFocusNotch: Bool {
        document.preferences.notchEnabled && displays.contains {
            $0.notchHeight > 0 || document.notch.additionalDisplayIDs.contains($0.id)
        }
    }
}
