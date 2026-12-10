import AppKit
import Observation
import UserNotifications

struct RoutineNotificationPermission: Sendable {
    var alertsAllowed: Bool
    var soundsAllowed: Bool
    var authorizationDetermined = true
}

struct RoutineNotificationPayload: Sendable {
    let identifier: String
    let title: String
    let body: String
    let soundEnabled: Bool
}

/// Closure transport keeps CLI fixtures out of UN/TCC; construction does not obtain a notification center.
@MainActor struct RoutineNotificationTransport {
    var settings: () async -> RoutineNotificationPermission
    var requestPermission: () async throws -> Void
    var add: (RoutineNotificationPayload) async throws -> Void
    var remove: (String) async -> Void

    static var live: Self {
        Self(settings: {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return RoutineNotificationPermission(alertsAllowed: settings.alertSetting == .enabled,
                soundsAllowed: settings.soundSetting == .enabled,
                authorizationDetermined: settings.authorizationStatus != .notDetermined)
        }, requestPermission: {
            // Only the explicit permission button calls this operation; asking for both supports later sound toggles.
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }, add: { payload in
            let content = UNMutableNotificationContent()
            content.title = payload.title; content.body = payload.body
            content.sound = payload.soundEnabled ? .default : nil
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: payload.identifier,
                content: content, trigger: nil))
        }, remove: { prefix in
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            let delivered = await center.deliveredNotifications().map { $0.request.identifier }.filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            center.removeDeliveredNotifications(withIdentifiers: delivered)
        })
    }
}

/// Native events are current transitions, never a backlog. The app's shared Prayer delegate handles foreground routing.
@MainActor @Observable final class RoutineNotificationCoordinator {
    private(set) var permissionStatus = "routine.permission.notRequested"
    private(set) var deliveryFailed = false
    private(set) var permissionRequestFailed = false
    @ObservationIgnored private let transport: RoutineNotificationTransport
    @ObservationIgnored private let playSound: () -> Void
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var preferences = RoutinePreferences()
    @ObservationIgnored private var active: Set<RoutineKind> = []
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var familyRevisions: [RoutineKind: UUID] = [:]
    @ObservationIgnored private var sourceGenerations: [RoutineKind: UUID] = [:]
    @ObservationIgnored private var mutation: Task<Void, Never>?
    @ObservationIgnored private var seen: Set<UUID> = []
    @ObservationIgnored private var seenOrder: [UUID] = []
    @ObservationIgnored private var nativeUsed = false
    @ObservationIgnored private var stopped = false

    init(transport: RoutineNotificationTransport = .live, now: @escaping () -> Date = { Date() },
         playSound: @escaping () -> Void = { NSSound(named: NSSound.Name("Glass"))?.play() }) {
        self.transport = transport; clock = now; self.playSound = playSound
    }

    func configure(preferences value: RoutinePreferences, enabled: AppearancePreferences) {
        guard (try? value.validate()) != nil else { return }
        let families = Set(RoutineKind.allCases.filter { kind in
            switch kind {
            case .pomodoro: enabled.pomodoroEnabled
            case .eye: enabled.eyeEnabled
            case .breathing: enabled.breathingEnabled
            case .water: enabled.waterEnabled
            // The notch timer has no switch; it is always available.
            case .focus: true
            }
        })
        let wasStopped = stopped; stopped = false
        let oldPreferences = preferences; let oldActive = active
        preferences = value; active = families
        for kind in RoutineKind.allCases where wasStopped || oldActive.contains(kind) != families.contains(kind)
            || oldPreferences.deliveryChannels(for: kind) != value.deliveryChannels(for: kind) || oldPreferences.quietHours != value.quietHours {
            cancel(for: kind)
        }
    }

    /// Reading permission has no prompt and reports the actual system state.
    func refreshPermission() async {
        guard !stopped else { return }
        let token = revision
        let value = await transport.settings()
        guard revision == token, !stopped, !Task.isCancelled else { return }
        updatePermission(value)
    }

    /// No permission request occurs during startup, configuration, or delivery.
    func requestPermission() async {
        let token = revision
        nativeUsed = true
        do {
            try await transport.requestPermission()
            guard revision == token, !stopped, !Task.isCancelled else { return }
            let value = await transport.settings()
            guard revision == token, !stopped, !Task.isCancelled else { return }
            updatePermission(value)
            permissionRequestFailed = false
        } catch {
            guard revision == token, !stopped, !Task.isCancelled else { return }
            permissionStatus = "routine.permission.failed"
            permissionRequestFailed = true
        }
    }

    func deliver(_ event: RoutineNotice) async {
        let kind = event.kind.routine
        guard !stopped, active.contains(kind), event.isFresh(at: clock()), !preferences.quietHours.contains(clock()),
            !preferences.quietHours.contains(event.date), !seen.contains(event.id) else { return }
        if let expected = sourceGenerations[kind], let supplied = event.sourceGeneration, expected != supplied { return }
        seen.insert(event.id); seenOrder.append(event.id)
        if seenOrder.count > 256 { seen.remove(seenOrder.removeFirst()) }
        let channels = preferences.deliveryChannels(for: kind)
        let native = channels.notificationEnabled && event.channels.notificationEnabled
        let sound = channels.soundEnabled && event.channels.soundEnabled
        // Notch routing belongs to AppStore. Neither local-only path calls UNUserNotificationCenter.
        guard native else { if sound { playSound() }; return }
        nativeUsed = true
        let token = revision
        let familyToken = familyRevisions[kind]
        let previous = mutation
        let task = Task { [weak self] in
            await previous?.value
            guard let self, self.isCurrent(token, kind: kind, familyToken: familyToken), !Task.isCancelled else { return }
            let permission = await self.transport.settings()
            guard self.isCurrent(token, kind: kind, familyToken: familyToken), !Task.isCancelled,
                  event.isFresh(at: self.clock()), !self.preferences.quietHours.contains(self.clock()) else { return }
            self.updatePermission(permission)
            // An explicitly enabled app sound remains independent when native alerts cannot play it.
            let nativeSound = sound && permission.alertsAllowed && permission.soundsAllowed
            if sound && !nativeSound { self.playSound() }
            guard permission.alertsAllowed else { return }
            let payload = RoutineNotificationPayload(identifier: Self.prefix(kind) + event.id.uuidString,
                title: L("settings.routines"), body: L(event.kind.localizationKey), soundEnabled: nativeSound)
            do {
                try await self.transport.add(payload)
                if self.isCurrent(token, kind: kind, familyToken: familyToken) { self.deliveryFailed = false }
            }
            catch {
                guard self.isCurrent(token, kind: kind, familyToken: familyToken) else { return }
                self.deliveryFailed = true
            }
            // configure/cancel/stop serializes cleanup after an uncancellable center.add completes.
        }
        mutation = task
        await task.value
    }

    /// One sample notification from the settings preview; asks for permission first when it was never requested.
    func preview(_ kind: RoutineKind) async {
        guard !stopped else { return }
        nativeUsed = true
        var permission = await transport.settings()
        if !permission.authorizationDetermined {
            await requestPermission()
            permission = await transport.settings()
        }
        guard !stopped, !Task.isCancelled else { return }
        updatePermission(permission)
        guard permission.alertsAllowed else { return }
        let key: String
        switch kind {
        case .pomodoro: key = "routine.phase.shortBreak"
        case .eye: key = "routine.eyeRest"
        case .breathing: key = "routine.breathingCompleted"
        case .water: key = "routine.waterReminder"
        case .focus: key = "focus.finished"
        }
        let payload = RoutineNotificationPayload(identifier: Self.prefix(kind) + "preview." + UUID().uuidString,
            title: L("settings.routines"), body: L(key),
            soundEnabled: preferences.channels(for: kind).soundEnabled && permission.soundsAllowed)
        do { try await transport.add(payload); deliveryFailed = false } catch { deliveryFailed = true }
    }

    func cancel(for kind: RoutineKind, sourceGeneration: UUID? = nil) {
        if let sourceGeneration { sourceGenerations[kind] = sourceGeneration }
        familyRevisions[kind] = UUID()
        guard nativeUsed else { return }
        let previous = mutation
        let transport = transport
        mutation = Task {
            await previous?.value
            await transport.remove(Self.prefix(kind))
        }
    }

    func stop() {
        stopped = true; revision = UUID()
        for kind in RoutineKind.allCases { cancel(for: kind) }
    }

    private func isCurrent(_ token: UUID, kind: RoutineKind, familyToken: UUID?) -> Bool {
        !stopped && revision == token && active.contains(kind) && familyRevisions[kind] == familyToken
    }
    private func updatePermission(_ value: RoutineNotificationPermission) {
        let needsSound = active.contains { preferences.deliveryChannels(for: $0).notificationEnabled && preferences.deliveryChannels(for: $0).soundEnabled }
        permissionStatus = !value.authorizationDetermined ? "routine.permission.notRequested"
            : (!value.alertsAllowed ? "routine.permission.denied"
            : (needsSound && !value.soundsAllowed ? "routine.permission.soundDisabled" : "routine.permission.allowed")
            )
    }
    private static func prefix(_ kind: RoutineKind) -> String { "nova.routine." + kind.rawValue + "." }
}
