import AppKit
import UserNotifications

/// The prayer transport has nothing prayer-specific; to-do reminders use the same notification-center seam.
typealias TodoNotificationTransport = PrayerNotificationTransport

/// Owns only `nova.todo.` notifications. A reminder whose item and time are unchanged keeps its scheduled
/// request across replans (stable identifiers), so editing one item never reschedules the others.
/// The notch channel works without notification permission; this class never asks for it.
@MainActor final class TodoNotificationCoordinator {
    static let prefix = "nova.todo."

    /// In-app channel: the reminder time has come (notch notice).
    var onNotchAlert: ((TodoReminder) -> Void)?
    /// A notification button or click: `NotificationRouter.Action.complete`, `.snooze` or the default action.
    /// Answers replayed by the router during `live()` (an action that launched Nova) wait until this is set.
    var onResponse: ((String, UUID?) -> Void)? {
        didSet {
            guard let onResponse, !earlyResponses.isEmpty else { return }
            let ready = earlyResponses; earlyResponses.removeAll()
            for (action, id) in ready { onResponse(action, id) }
        }
    }
    private var earlyResponses: [(String, UUID?)] = []

    private let transport: TodoNotificationTransport
    private let clock: () -> Date
    private let wait: (TimeInterval) async throws -> Void
    private let playSound: () -> Void
    private var routed = false
    private var revision: UInt64 = 0
    private var mutationTask: Task<Void, Never>?
    private var deadlineTasks: [Task<Void, Never>] = []
    /// Native requests this coordinator believes are pending, by identifier.
    private var scheduled: [String: TodoReminder] = [:]
    /// Identifiers whose native request carries a sound; the notch channel then stays silent.
    private var nativeSounds: Set<String> = []
    private(set) var schedulingFailed = false

    /// The live coordinator, registered with the app's notification router.
    static func live() -> TodoNotificationCoordinator {
        let value = TodoNotificationCoordinator(transport: .live(center: .current()))
        value.routed = true
        NotificationRouter.shared.register(prefix: prefix, family: .init(presentation: { [weak value] notification in
            value?.foregroundPresentation(for: notification) ?? []
        }, response: { [weak value] action, notification in
            let id = notification.userInfo["todoID"].flatMap(UUID.init(uuidString:))
                ?? TodoReminder.itemID(from: notification.identifier, prefix: prefix)
            guard let value else { return }
            if let onResponse = value.onResponse { onResponse(action, id) }
            else if value.earlyResponses.count < 20 { value.earlyResponses.append((action, id)) }
        }))
        return value
    }

    init(transport: TodoNotificationTransport, now: @escaping () -> Date = { Date() },
         wait: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         playSound: @escaping () -> Void = { NSSound(named: NSSound.Name("Glass"))?.play() }) {
        self.transport = transport; clock = now; self.wait = wait; self.playSound = playSound
    }

    /// Schedules what `items` asks for and removes everything else this coordinator owns.
    /// `enabled` false (the tab is off) clears every to-do reminder.
    func replace(items: [TodoItem], preferences: TodoPreferences, enabled: Bool, now: Date = Date()) async {
        revision &+= 1
        let token = revision
        cancelDeadlines()
        schedulingFailed = false
        let reminders = enabled ? TodoReminderPlanner.plan(items: items, now: now) : []
        let openIDs = Set(items.filter { !$0.done }.map(\.id))
        let previous = mutationTask
        let task = Task { [weak self] in
            // An in-flight center.add cannot be cancelled; the next mutation waits for it.
            await previous?.value
            guard let self, token == self.revision, !Task.isCancelled else { return }
            await self.apply(reminders, openIDs: enabled ? openIDs : [], preferences: preferences, token: token)
        }
        mutationTask = task
        await task.value
    }

    /// Native alarms outlive the app; termination only stops the in-app channel.
    func shutdownKeepingNativeRequests() {
        revision &+= 1
        cancelDeadlines()
        if routed { NotificationRouter.shared.unregister(prefix: Self.prefix); routed = false }
    }

    private func cancelDeadlines() {
        deadlineTasks.forEach { $0.cancel() }
        deadlineTasks.removeAll()
    }

    private func apply(_ reminders: [TodoReminder], openIDs: Set<UUID>, preferences: TodoPreferences, token: UInt64) async {
        let settings = await transport.settings()
        guard revision == token else { return }
        let native = preferences.notificationsEnabled && settings.alertsAllowed
        let wanted = native ? Dictionary(uniqueKeysWithValues: reminders.map { (Self.prefix + $0.id, $0) }) : [:]
        let soundsWanted = native && preferences.soundEnabled

        // Remove pending requests that are no longer wanted (or whose sound setting or renamed title changed).
        let pending = await transport.pending().filter { $0.hasPrefix(Self.prefix) }
        guard revision == token else { return }
        let stale = pending.filter { id in
            wanted[id] == nil || nativeSounds.contains(id) != soundsWanted
                || scheduled[id].map { $0.title != wanted[id]?.title } == true
        }
        if !stale.isEmpty { transport.removePending(stale) }
        for id in stale { scheduled.removeValue(forKey: id); nativeSounds.remove(id) }
        let kept = Set(pending).subtracting(stale)
        scheduled = scheduled.filter { kept.contains($0.key) }

        // Delivered banners of finished or deleted items go away; open ones stay actionable.
        let delivered = await transport.delivered().filter { $0.hasPrefix(Self.prefix) }
        guard revision == token else { return }
        let finished = delivered.filter { id in
            TodoReminder.itemID(from: id, prefix: Self.prefix).map { !openIDs.contains($0) } ?? true
        }
        if !finished.isEmpty { transport.removeDelivered(finished) }

        for reminder in reminders {
            installDeadline(for: reminder, preferences: preferences, token: token)
        }
        for (identifier, reminder) in wanted.sorted(by: { $0.value.fireDate < $1.value.fireDate }) where !kept.contains(identifier) {
            guard revision == token else { return }
            // A delayed replan never enqueues a reminder that has already passed.
            guard reminder.fireDate > clock() else { continue }
            let request = Self.request(identifier: identifier, reminder: reminder, sound: soundsWanted)
            scheduled[identifier] = reminder
            if soundsWanted { nativeSounds.insert(identifier) }
            do { try await transport.add(request) }
            catch {
                guard revision == token else { return }
                scheduled.removeValue(forKey: identifier); nativeSounds.remove(identifier)
                schedulingFailed = true
            }
        }
    }

    private static func request(identifier: String, reminder: TodoReminder, sound: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = L("todo.reminder.title")
        content.body = reminder.title
        content.sound = sound ? .default : nil
        content.categoryIdentifier = NotificationRouter.Category.todoReminder
        content.threadIdentifier = "nova.todo"
        content.userInfo = ["todoID": reminder.itemID.uuidString]
        // Absolute instant: a UTC calendar trigger fires at the same moment whatever the Mac's zone becomes.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.fireDate)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    private func installDeadline(for reminder: TodoReminder, preferences: TodoPreferences, token: UInt64) {
        let clock = self.clock, wait = self.wait
        let identifier = Self.prefix + reminder.id
        let task = Task { [weak self] in
            // Re-reads wall time after sleep and clock changes.
            while reminder.fireDate > clock() {
                let delay = min(86400, reminder.fireDate.timeIntervalSince(clock()))
                do { try await wait(max(0, delay)) } catch { return }
                guard !Task.isCancelled else { return }
            }
            guard let self, self.revision == token, !Task.isCancelled, self.isFresh(reminder) else { return }
            self.onNotchAlert?(reminder)
            // A native request with sound plays it; otherwise the notch notice carries the sound.
            if preferences.soundEnabled, !self.nativeSounds.contains(identifier) { self.playSound() }
        }
        deadlineTasks.append(task)
    }

    private func isFresh(_ reminder: TodoReminder) -> Bool {
        let age = clock().timeIntervalSince(reminder.fireDate)
        return age.isFinite && (0...60).contains(age)
    }

    /// While Nova is frontmost the banner still shows, with its own sound when it has one.
    func foregroundPresentation(for notification: RoutedNotification) -> UNNotificationPresentationOptions {
        notification.hasSound ? [.banner, .list, .sound] : [.banner, .list]
    }

    #if DEBUG
    var probeScheduledIDs: Set<String> { Set(scheduled.keys) }
    #endif
}
