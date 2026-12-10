import AppKit
import Observation

/// Delivers confirmed transitions only. AppStore owns notch routing and supplies privacy-safe names.
@MainActor @Observable final class HealthNotificationCoordinator {
    private(set) var permissionStatus = "routine.permission.notRequested"
    private(set) var deliveryFailed = false
    @ObservationIgnored private let transport: RoutineNotificationTransport
    @ObservationIgnored private let playSound: () -> Void
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var preferences = HealthAlertPreferences()
    @ObservationIgnored private var endpointNames: [UUID: String] = [:]
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var mutation: Task<Void, Never>?
    @ObservationIgnored private var seen: Set<UUID> = []
    @ObservationIgnored private var seenOrder: [UUID] = []
    @ObservationIgnored private var nativeUsed = false
    @ObservationIgnored private var stopped = false
    private static let prefix = "nova.health."

    init(transport: RoutineNotificationTransport = .live, now: @escaping () -> Date = { Date() },
         playSound: @escaping () -> Void = { NSSound(named: NSSound.Name("Glass"))?.play() }) {
        self.transport = transport; clock = now; self.playSound = playSound
    }

    func configure(preferences value: HealthAlertPreferences, endpointNames names: [UUID: String]) {
        guard stopped || preferences != value || endpointNames != names else { return }
        stopped = false; preferences = value; endpointNames = names
        invalidate()
    }

    /// Reads the current system permission without prompting.
    func refreshPermission() async {
        let token = revision
        guard !stopped else { return }
        let permission = await transport.settings()
        guard isCurrent(token), !Task.isCancelled else { return }
        updatePermission(permission)
    }

    /// Called only by an explicit user action; startup/configure/deliver cannot prompt.
    func requestPermission() async {
        let token = revision
        guard !stopped, !Task.isCancelled else { return }
        nativeUsed = true
        do {
            try await transport.requestPermission()
            guard isCurrent(token), !Task.isCancelled else { return }
            let permission = await transport.settings()
            guard isCurrent(token), !Task.isCancelled else { return }
            updatePermission(permission)
        } catch {
            guard isCurrent(token), !Task.isCancelled else { return }
            permissionStatus = "routine.permission.failed"
        }
    }

    func deliver(_ event: HealthEvent) async {
        guard !stopped, !Task.isCancelled, let name = endpointNames[event.endpointID], isFresh(event), !seen.contains(event.id) else { return }
        seen.insert(event.id); seenOrder.append(event.id)
        if seenOrder.count > 256 { seen.remove(seenOrder.removeFirst()) }
        let native = preferences.notificationEnabled, sound = preferences.soundEnabled
        // This path obtains no notification center. Local sound also requires its own explicit toggle.
        guard native else { if sound { playSound() }; return }
        nativeUsed = true
        let token = revision, previous = mutation
        let task = Task { [weak self] in
            await previous?.value
            guard let self, self.isCurrent(token), !Task.isCancelled, self.isFresh(event) else { return }
            let permission = await self.transport.settings()
            guard self.isCurrent(token), !Task.isCancelled, self.isFresh(event) else { return }
            self.updatePermission(permission)
            let nativeSound = sound && permission.alertsAllowed && permission.soundsAllowed
            if sound && !nativeSound { self.playSound() }
            guard permission.alertsAllowed else { return }
            let statusKey = event.kind == .outage ? "health.state.down" : "health.state.healthy"
            let payload = RoutineNotificationPayload(identifier: Self.prefix + event.id.uuidString,
                title: L("widget.health"), body: name + " · " + L(statusKey), soundEnabled: nativeSound)
            do {
                try await self.transport.add(payload)
                if self.isCurrent(token) { self.deliveryFailed = false }
            } catch {
                guard self.isCurrent(token) else { return }
                self.deliveryFailed = true
            }
            // A reconfiguration waits for even an uncancellable add, then removes this family's requests.
        }
        mutation = task
        await task.value
    }

    func stop() {
        stopped = true
        invalidate()
    }

    private func invalidate() {
        revision = UUID()
        guard nativeUsed else { return }
        let previous = mutation, transport = transport
        mutation = Task {
            await previous?.value
            await transport.remove(Self.prefix)
        }
    }
    private func isCurrent(_ token: UUID) -> Bool { !stopped && revision == token }
    private func isFresh(_ event: HealthEvent) -> Bool {
        let date = event.date.timeIntervalSince1970, now = clock().timeIntervalSince1970
        let age = now - date
        return date.isFinite && now.isFinite && (0...253_402_300_799).contains(date)
            && age.isFinite && (0...60).contains(age)
    }
    private func updatePermission(_ value: RoutineNotificationPermission) {
        permissionStatus = !value.authorizationDetermined ? "routine.permission.notRequested"
            : (!value.alertsAllowed ? "routine.permission.denied"
            : (preferences.notificationEnabled && preferences.soundEnabled && !value.soundsAllowed
               ? "routine.permission.soundDisabled" : "routine.permission.allowed"))
    }
}
