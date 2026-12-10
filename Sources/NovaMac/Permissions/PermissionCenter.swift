import AppKit
import AVFoundation
import CoreBluetooth
import CoreLocation
import EventKit
import Observation
import UserNotifications

/// One place that reads every macOS privacy grant and asks for it. Asking always goes through
/// Nova's primer first (`prime`); the system request itself reuses each provider's existing path.
/// Nothing here runs at launch: a grant is read the first time something asks for it.
@MainActor @Observable final class PermissionCenter {
    static let shared = PermissionCenter()

    private(set) var states: [PermissionKind: PermissionState] = [:]
    /// Set once at startup so notification requests go through the store (prayer plans follow the answer).
    @ObservationIgnored weak var store: AppStore?
    @ObservationIgnored private var locationManager: CLLocationManager?
    @ObservationIgnored private var presenter: PermissionPrimerPresenter?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    /// One manager for status reads; creating a `CLLocationManager` per read is costly and reads run in view bodies.
    private static let statusReader = CLLocationManager()

    private init() {
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { _ in
            // The user may have changed a grant in System Settings meanwhile. Activations come in bursts
            // (opening Settings activates the app); one re-read at a time is enough.
            MainActor.assumeIsolated { PermissionCenter.shared.refreshAfterActivation() }
        }
    }

    // MARK: State

    /// The last read state; kinds that can be read synchronously are read now when not cached yet.
    /// A grant the user refused that a page still relies on (shown as the Permissions page's badge).
    var hasDeniedPermission: Bool { states.values.contains { $0 == .denied } }

    func state(for kind: PermissionKind) -> PermissionState {
        states[kind] ?? Self.immediateState(kind) ?? .notDetermined
    }

    private func refreshAfterActivation() {
        guard refreshing == nil, !states.isEmpty else { return }
        refreshing = Task { @MainActor [weak self] in
            await self?.refresh()
            self?.refreshing = nil
        }
    }

    /// Re-reads every kind something has asked about.
    func refresh() async {
        for kind in Array(states.keys) { await refresh(kind) }
    }

    func refresh(_ kinds: [PermissionKind]) async {
        for kind in kinds { await refresh(kind) }
    }

    @discardableResult func refresh(_ kind: PermissionKind) async -> PermissionState {
        let value: PermissionState
        if kind == .localNetwork {
            value = Self.localNetworkState
        } else if let immediate = Self.immediateState(kind) {
            value = immediate
        } else {
            value = await Self.notificationState()
        }
        if states[kind] != value { states[kind] = value }
        return value
    }

    /// Every grant except notifications can be read without waiting.
    private static func immediateState(_ kind: PermissionKind) -> PermissionState? {
        switch kind {
        case .notifications: return nil
        case .location: return locationState(statusReader.authorizationStatus)
        case .calendar: return eventKitState(EKEventStore.authorizationStatus(for: .event))
        case .reminders: return eventKitState(EKEventStore.authorizationStatus(for: .reminder))
        // macOS does not tell a refused switch from an untouched one; both read as "not yet".
        case .accessibility: return VolumeKeyTap.trusted ? .granted : .notDetermined
        case .inputMonitoring: return CGPreflightListenEventAccess() ? .granted : .notDetermined
        case .camera: return cameraState(AVCaptureDevice.authorizationStatus(for: .video))
        case .bluetooth: return bluetoothState(CBManager.authorization)
        // macOS has no status API for it; the last browse that answered (or was refused) tells.
        case .localNetwork: return localNetworkState
        // Per target app; known only by asking that app (the music and notes rows show it).
        case .automation: return .notDetermined
        }
    }

    private static func notificationState() async -> PermissionState {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized, .provisional, .ephemeral: .granted
        @unknown default: .denied
        }
    }

    private static func locationState(_ status: CLAuthorizationStatus) -> PermissionState {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        // Always, the macOS "authorized" alias and when-in-use all allow a one-shot fix.
        default: .granted
        }
    }

    private static func eventKitState(_ status: EKAuthorizationStatus) -> PermissionState {
        switch status {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        // Write-only access cannot read events or reminders: treated like a refusal, as CalendarProvider does.
        default: .denied
        }
    }

    private static func cameraState(_ status: AVAuthorizationStatus) -> PermissionState {
        switch status {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        default: .denied
        }
    }

    private static func bluetoothState(_ status: CBManagerAuthorization) -> PermissionState {
        switch status {
        case .allowedAlways: .granted
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        default: .denied
        }
    }

    // MARK: Local network

    private static let localNetworkKey = "NovaLocalNetworkState"

    /// Granted once a browse found something, denied once one was refused; otherwise not known.
    private static var localNetworkState: PermissionState {
        UserDefaults.standard.string(forKey: localNetworkKey).flatMap(PermissionState.init(rawValue:)) ?? .notDetermined
    }

    /// What a Bonjour browse just showed about local network access.
    func recordLocalNetwork(_ state: PermissionState) {
        guard state != Self.localNetworkState || states[.localNetwork] != state else { return }
        UserDefaults.standard.set(state.rawValue, forKey: Self.localNetworkKey)
        states[.localNetwork] = state
    }

    // MARK: Request

    /// The system request itself, through each provider's existing path. Only the primer's "Allow" calls it.
    /// Requests that return before the answer (a prompt still on screen) are watched by the primer.
    func request(_ kind: PermissionKind) async {
        switch kind {
        case .notifications:
            if let store {
                store.requestRoutineNotificationPermission()
            } else {
                try? await RoutineNotificationTransport.live.requestPermission()
            }
        case .location:
            let manager = locationManager ?? CLLocationManager()
            locationManager = manager
            manager.requestWhenInUseAuthorization()
        case .calendar:
            CalendarProvider.shared.requestAccess()
        case .reminders:
            _ = try? await EKEventStore().requestFullAccessToReminders()
        case .accessibility:
            VolumeKeyTap.requestTrust()
        case .inputMonitoring:
            KeySoundController.shared.requestAccess()
        case .camera:
            _ = await FaceScanner.cameraAccess()
        case .bluetooth:
            BluetoothController.shared.requestAccess()
        case .localNetwork:
            // A short Bonjour browse is what makes macOS show its prompt.
            if let refused = await SmartHomeDiscovery.triggerLocalNetworkPrompt(), refused { recordLocalNetwork(.denied) }
        case .automation:
            // macOS asks only when Nova first sends an event to an app: ask the running player, else Music.
            if let music = store?.music {
                let running = [MusicPlayer.appleMusic, .spotify].filter { MusicProvider.isRunning($0) }
                if running.isEmpty { music.launchAndRequestAccess(.appleMusic) } else { running.forEach(music.requestAccess) }
            } else {
                NSWorkspace.shared.open(kind.settingsURL)
            }
        }
    }

    /// After `tccutil reset`: ask again so the current copy is listed, and show the pane.
    func reRequest(_ kind: PermissionKind) {
        switch kind {
        case .accessibility: VolumeKeyTap.requestTrust()
        case .inputMonitoring: KeySoundController.shared.requestAccess(); NSWorkspace.shared.open(kind.settingsURL)
        default: break
        }
    }

    // MARK: Primer

    /// Shows Nova's primer, then (only on "Allow") the system request. Already granted calls back `true`
    /// at once without any UI. `request` replaces the default request, e.g. a music row's own app.
    func prime(_ kind: PermissionKind, then completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
        prime(kind, request: nil, then: completion)
    }

    func prime(_ kind: PermissionKind, request: (@MainActor () async -> Void)?,
               then completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
        presenter?.dismiss()
        let flow = PermissionPrimerFlow(kind: kind, actions: .init(
            state: { await PermissionCenter.shared.refresh(kind) },
            request: { if let request { await request() } else { await PermissionCenter.shared.request(kind) } },
            openSettings: { NSWorkspace.shared.open(kind.settingsURL) }))
        let presenter = PermissionPrimerPresenter(flow: flow, theme: store?.mode.theme ?? .system) { [weak self] granted, presenter in
            if self?.presenter === presenter { self?.presenter = nil }
            completion(granted)
        }
        self.presenter = presenter
        presenter.begin()
    }

    /// `prime` for async callers (face enrolment).
    func prime(_ kind: PermissionKind) async -> Bool {
        await withCheckedContinuation { continuation in
            prime(kind) { continuation.resume(returning: $0) }
        }
    }
}
