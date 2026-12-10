import AppKit
import CryptoKit
import UserNotifications

struct PrayerNotificationPermission: Equatable {
    var alertsAllowed: Bool
    var soundsAllowed: Bool
    var statusKey: String?
}

/// The injected transport keeps behavior fixtures away from the notification center and TCC.
@MainActor struct PrayerNotificationTransport {
    var settings: @MainActor () async -> PrayerNotificationPermission
    var pending: @MainActor () async -> [String]
    var delivered: @MainActor () async -> [String]
    var add: @MainActor (UNNotificationRequest) async throws -> Void
    var removePending: @MainActor ([String]) -> Void
    var removeDelivered: @MainActor ([String]) -> Void

    static func live(center: UNUserNotificationCenter) -> Self {
        .init(settings: {
            let settings = await center.notificationSettings()
            let allowed: Bool
            let status: String?
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                allowed = settings.alertSetting == .enabled
                status = allowed ? nil : "status.notificationDenied"
            case .denied:
                allowed = false; status = "status.notificationDenied"
            case .notDetermined:
                allowed = false; status = "routine.permission.notRequested"
            @unknown default:
                allowed = false; status = "routine.permission.failed"
            }
            return .init(alertsAllowed: allowed, soundsAllowed: settings.soundSetting == .enabled, statusKey: status)
        }, pending: {
            await center.pendingNotificationRequests().map(\.identifier)
        }, delivered: {
            await center.deliveredNotifications().map { $0.request.identifier }
        }, add: { try await center.add($0) },
        removePending: { center.removePendingNotificationRequests(withIdentifiers: $0) },
        removeDelivered: { center.removeDeliveredNotifications(withIdentifiers: $0) })
    }
}

/// Owns only Nova prayer notifications. All replacements form one ordered mutation queue.
@MainActor final class PrayerNotificationCoordinator: NSObject {
    var onNotchAlert: ((PrayerReminder) -> Void)?
    /// A notification action button (see `NotificationRouter.Action`) with the request's `userInfo`.
    /// Answers replayed by the router during `init` (an action that launched Nova) wait until this is set.
    var onResponse: ((String, [String: String]) -> Void)? {
        didSet {
            guard let onResponse, !earlyResponses.isEmpty else { return }
            let ready = earlyResponses; earlyResponses.removeAll()
            for (action, info) in ready { onResponse(action, info) }
        }
    }
    private var earlyResponses: [(String, [String: String])] = []
    var onPermissionStatus: ((Bool) -> Void)?
    var onPermissionState: ((String?) -> Void)?
    private var permissionStatusKey: String?
    private(set) var schedulingFailed = false

    private static let prefix = "nova.prayer."
    private let transport: PrayerNotificationTransport
    private let clock: () -> Date
    private let wait: (TimeInterval) async throws -> Void
    private let playSound: () -> Void
    private var routed = false
    private var revision: UInt64 = 0
    private var mutationTask: Task<Void, Never>?
    /// In-app deadlines by request identifier, so one follow-up can be cancelled alone.
    private var deadlineTasks: [String: Task<Void, Never>] = [:]
    private var nativeReminders: [String: PrayerReminder] = [:]
    /// Everything the current revision planned, by request identifier.
    private var plannedReminders: [String: PrayerReminder] = [:]
    /// Follow-ups pushed back from their notification; kept across replacements until they fire or the prayer is marked.
    private var snoozes: [PrayerSnooze] = []
    private var lastInput: (schedules: [PrayerSchedule], preferences: PrayerPreferences, log: PrayerLog)?
    private var nativeSoundsScheduled: Set<String> = []
    private var localSoundsPlayed: Set<String> = []

    override convenience init() {
        let center = UNUserNotificationCenter.current()
        self.init(transport: .live(center: center))
        routed = true
        NotificationRouter.shared.register(prefix: Self.prefix, family: .init(presentation: { [weak self] notification in
            self?.foregroundPresentation(identifier: notification.identifier, token: notification.userInfo["novaPrayerRevision"],
                                         hasSound: notification.hasSound) ?? []
        }, response: { [weak self] action, notification in
            guard let self else { return }
            if let onResponse = self.onResponse { onResponse(action, notification.userInfo) }
            else if self.earlyResponses.count < 20 { self.earlyResponses.append((action, notification.userInfo)) }
        }))
    }

    init(transport: PrayerNotificationTransport, now: @escaping () -> Date = { Date() },
         wait: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         playSound: @escaping () -> Void = { NSSound(named: NSSound.Name("Glass"))?.play() }) {
        self.transport = transport; clock = now; self.wait = wait; self.playSound = playSound
        super.init()
    }

    /// `log` decides which follow-ups remain: a marked prayer has none.
    func replace(schedules: [PrayerSchedule], preferences: PrayerPreferences, log: PrayerLog = PrayerLog(), now: Date = Date()) async {
        revision &+= 1
        let token = revision
        lastInput = (schedules, preferences, log)
        cancelDeadlines()
        removeKnownRequests()
        nativeReminders.removeAll()
        plannedReminders.removeAll()
        nativeSoundsScheduled.removeAll()
        localSoundsPlayed.removeAll()
        schedulingFailed = false
        let previous = mutationTask
        let task = Task { [weak self] in
            // An in-flight center.add cannot be cancelled. Wait for it before cleaning up.
            await previous?.value
            guard let self, token == self.revision, !Task.isCancelled else { return }
            await self.performReplace(schedules: schedules, preferences: preferences, log: log, now: now, token: token)
        }
        mutationTask = task
        await task.value
    }

    /// Removes the prayer's pending follow-ups (native and in-app) at once; the next replacement confirms it.
    func cancelFollowUp(prayer: Prayer, day: PrayerDay) {
        snoozes.removeAll { $0.prayer == prayer && $0.day == day }
        let identifiers = plannedReminders.filter { $0.value.kind == .followUp && $0.value.prayer == prayer && $0.value.day == day }.map(\.key)
        guard !identifiers.isEmpty else { return }
        for identifier in identifiers {
            deadlineTasks.removeValue(forKey: identifier)?.cancel()
            plannedReminders.removeValue(forKey: identifier)
            nativeReminders.removeValue(forKey: identifier)
        }
        transport.removePending(identifiers)
        transport.removeDelivered(identifiers)
    }

    /// Reminds again in `PrayerSnooze.defaultMinutes`, inside the prayer's window, unless it gets marked first.
    func snooze(prayer: Prayer, day: PrayerDay) async {
        let now = clock()
        snoozes.removeAll { $0.fireDate <= now || ($0.prayer == prayer && $0.day == day) }
        snoozes.append(PrayerSnooze(prayer: prayer, day: day, requestedAt: now))
        // Before the first plan (an action that launched Nova) the snooze waits for it.
        guard let lastInput else { return }
        await replace(schedules: lastInput.schedules, preferences: lastInput.preferences, log: lastInput.log, now: now)
    }

    func stop() {
        revision &+= 1
        let token = revision
        cancelDeadlines()
        // Synchronous removal also covers application termination before async cleanup runs.
        removeKnownRequests()
        nativeReminders.removeAll()
        plannedReminders.removeAll()
        snoozes.removeAll()
        nativeSoundsScheduled.removeAll()
        localSoundsPlayed.removeAll()
        let previous = mutationTask
        mutationTask = Task { [weak self] in
            await previous?.value
            guard let self, self.revision == token else { return }
            await self.removeOwnedNotifications(token: token)
        }
    }

    /// Native alarms can outlive the app; termination only stops Nova's local channels.
    func shutdownKeepingNativeRequests() {
        revision &+= 1
        cancelDeadlines()
        // Revision guards stop old permission/add completions from enqueueing further requests.
        // An already submitted add may finish; that valid native request intentionally survives.
        if routed { NotificationRouter.shared.unregister(prefix: Self.prefix); routed = false }
    }

    private func cancelDeadlines() {
        deadlineTasks.values.forEach { $0.cancel() }
        deadlineTasks.removeAll()
    }

    private func removeKnownRequests() {
        let identifiers = Array(nativeReminders.keys)
        guard !identifiers.isEmpty else { return }
        transport.removePending(identifiers)
        transport.removeDelivered(identifiers)
    }

    private func performReplace(schedules: [PrayerSchedule], preferences: PrayerPreferences, log: PrayerLog, now: Date, token: UInt64) async {
        await removeOwnedNotifications(token: token)
        guard revision == token, preferences.enabled else { return }
        do { try preferences.validate() }
        catch { schedulingFailed = true; return }

        // Fired or stale snoozes are dropped; the planner also drops marked prayers' and out-of-window ones.
        snoozes.removeAll { $0.fireDate <= now }
        let plan: PrayerReminderPlan
        do { plan = try PrayerReminderPlanner.plan(schedules: schedules, preferences: preferences, log: log, snoozes: snoozes, now: now) }
        catch { schedulingFailed = true; return }
        // A stale day must not hide a valid current day in the same fetched batch.
        if plan.hasInvalidSchedule { schedulingFailed = true }
        let reminders = plan.reminders
        for reminder in reminders { plannedReminders[Self.identifier(for: reminder)] = reminder }
        // Local channels never depend on native notification permission or its prompt.
        for reminder in reminders where reminder.notchEnabled || reminder.soundEnabled {
            installDeadline(for: reminder, token: token)
        }
        guard preferences.notificationEnabled else { return }
        let permitted = await notificationPermission(token: token)
        guard revision == token else { return }
        onPermissionStatus?(permitted)
        onPermissionState?(permissionStatusKey)
        guard permitted else { return }

        for reminder in reminders where reminder.notificationEnabled {
            guard revision == token else { return }
            // Settings reads and prior mutation cleanup may be delayed; never enqueue a missed alarm.
            guard reminder.fireDate > clock() else { continue }
            let identifier = Self.identifier(for: reminder)
            // Cancelled (marked) while earlier adds were in flight.
            guard plannedReminders[identifier] != nil else { continue }
            let content = UNMutableNotificationContent()
            let prayerName = L("prayer.\(reminder.prayer.rawValue)")
            switch reminder.kind {
            case .before:
                content.title = L("prayer.reminder.title")
                let minutes = preferences.rules[reminder.prayer]?.minutesBefore ?? 15
                content.body = minutes == 0
                    ? prayerName + " · " + L("prayer.onTime")
                    : prayerName + " · " + minutes.formatted(.number.locale(Localization.shared.locale))
                        + " " + L("prayer.minutes") + " · " + L("prayer.upcoming")
                content.categoryIdentifier = NotificationRouter.Category.prayerReminder
            case .followUp:
                content.title = L("prayer.followUp.title")
                content.body = Self.followUpText(reminder)
                content.categoryIdentifier = NotificationRouter.Category.prayerFollowUp
            }
            content.sound = reminder.soundEnabled ? .default : nil
            var info = ["novaPrayerRevision": String(token), "novaPrayer": reminder.prayer.rawValue]
            if let day = reminder.day { info["novaPrayerDay"] = day.logKey }
            content.userInfo = info
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.fireDate)
            components.calendar = calendar
            components.timeZone = calendar.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            nativeReminders[identifier] = reminder
            do {
                try await transport.add(request)
                guard revision == token else { return }
                // A mark during the add already removed the rest; this request landed after that.
                if plannedReminders[identifier] == nil {
                    transport.removePending([identifier]); transport.removeDelivered([identifier]); continue
                }
                if content.sound != nil { nativeSoundsScheduled.insert(identifier) }
            }
            catch {
                guard revision == token else { return }
                nativeReminders.removeValue(forKey: identifier)
                schedulingFailed = true
            }
            // A newer replacement/stop waits on this task, then removes all owned requests.
            guard revision == token else { return }
        }
    }

    private func notificationPermission(token: UInt64) async -> Bool {
        let settings = await transport.settings()
        guard revision == token else { return false }
        // Only the explicit permission control elsewhere can request authorization.
        permissionStatusKey = settings.statusKey
        return settings.alertsAllowed
    }

    private func removeOwnedNotifications(token: UInt64) async {
        let pending = await transport.pending()
        guard revision == token else { return }
        let pendingIDs = pending.filter { $0.hasPrefix(Self.prefix) }
        if !pendingIDs.isEmpty { transport.removePending(pendingIDs) }
        let delivered = await transport.delivered()
        guard revision == token else { return }
        let deliveredIDs = delivered.filter { $0.hasPrefix(Self.prefix) }
        if !deliveredIDs.isEmpty { transport.removeDelivered(deliveredIDs) }
    }

    private func installDeadline(for reminder: PrayerReminder, token: UInt64) {
        let clock = self.clock, wait = self.wait
        let task = Task { [weak self] in
            // Re-read wall time after waking and after clock changes. A disabled channel has no timer.
            while reminder.fireDate > clock() {
                let delay = min(86400, reminder.fireDate.timeIntervalSince(clock()))
                do { try await wait(max(0, delay)) }
                catch { return }
                guard !Task.isCancelled else { return }
            }
            guard let self, self.revision == token, !Task.isCancelled,
                  self.isFresh(reminder), self.plannedReminders[Self.identifier(for: reminder)] != nil else { return }
            if reminder.notchEnabled { self.onNotchAlert?(reminder) }
            guard self.revision == token, !Task.isCancelled, reminder.soundEnabled else { return }
            if self.nativeSoundsScheduled.contains(Self.identifier(for: reminder)) {
                let settings = await self.transport.settings()
                guard self.revision == token, !Task.isCancelled, self.isFresh(reminder) else { return }
                if settings.alertsAllowed && settings.soundsAllowed { return }
            }
            // An explicit local channel survives denied/unrequested alerts, disabled
            // native sounds, and failed adds. Successful audible native alarms own audio.
            self.localSoundsPlayed.insert(Self.identifier(for: reminder))
            self.playSound()
        }
        deadlineTasks[Self.identifier(for: reminder)]?.cancel()
        deadlineTasks[Self.identifier(for: reminder)] = task
    }

    /// "Asr · 20 min left": the notification body and the notch notice of a follow-up.
    static func followUpText(_ reminder: PrayerReminder) -> String {
        let minutes = (reminder.minutesLeft ?? 0).formatted(.number.locale(Localization.shared.locale))
        return L("prayer.\(reminder.prayer.rawValue)") + " · " + String(format: L("prayer.followUp.left"), minutes)
    }

    private func isFresh(_ reminder: PrayerReminder) -> Bool {
        let age = clock().timeIntervalSince(reminder.fireDate)
        return age.isFinite && (0...60).contains(age)
    }

    private static func identifier(for reminder: PrayerReminder) -> String {
        let digest = SHA256.hash(data: Data(reminder.id.utf8))
        return prefix + digest.map { String(format: "%02x", $0) }.joined()
    }

    func foregroundPresentation(identifier: String, token: String?, hasSound: Bool) -> UNNotificationPresentationOptions {
        if !identifier.hasPrefix(Self.prefix) {
            // This delegate does not suppress other Nova notification families.
            return hasSound ? [.banner, .list, .sound] : [.banner, .list]
        }
        guard token == String(revision), let reminder = nativeReminders[identifier],
              isFresh(reminder) else { return [] }
        if reminder.soundEnabled && hasSound && !localSoundsPlayed.contains(identifier) {
            // Native delivery itself proves acceptance if add's completion arrives later.
            nativeSoundsScheduled.insert(identifier)
            return [.banner, .list, .sound]
        }
        return [.banner, .list]
    }
}
