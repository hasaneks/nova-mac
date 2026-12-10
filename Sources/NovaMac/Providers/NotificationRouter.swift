import Foundation
import UserNotifications

/// What a delegate callback hands to a feature, without the non-Sendable notification objects.
struct RoutedNotification: Sendable {
    let identifier: String
    let categoryIdentifier: String
    /// String values of `userInfo` only; Nova puts nothing else there.
    let userInfo: [String: String]
    let hasSound: Bool

    init(_ request: UNNotificationRequest) {
        identifier = request.identifier
        categoryIdentifier = request.content.categoryIdentifier
        var info: [String: String] = [:]
        for (key, value) in request.content.userInfo {
            if let key = key as? String, let value = value as? String { info[key] = value }
        }
        userInfo = info
        hasSound = request.content.sound != nil
    }

    init(identifier: String, categoryIdentifier: String = "", userInfo: [String: String] = [:], hasSound: Bool = false) {
        self.identifier = identifier; self.categoryIdentifier = categoryIdentifier
        self.userInfo = userInfo; self.hasSound = hasSound
    }
}

/// The app's single notification-center delegate. Each feature owns an identifier prefix
/// (`nova.prayer.`, `nova.todo.`) and registers how its notifications show in the foreground
/// and what their action buttons do. Unowned notifications show as usual.
@MainActor final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    enum Category {
        static let prayerReminder = "nova.prayer.reminder"
        static let prayerFollowUp = "nova.prayer.followUp"
        static let todoReminder = "nova.todo.reminder"
    }
    enum Action {
        static let prayed = "nova.action.prayed"
        static let snooze = "nova.action.snooze"
        static let complete = "nova.action.complete"
    }

    struct Family {
        var presentation: @MainActor (RoutedNotification) -> UNNotificationPresentationOptions
        /// `action` is one of `Action`, `UNNotificationDefaultActionIdentifier` or `UNNotificationDismissActionIdentifier`.
        var response: @MainActor (_ action: String, _ notification: RoutedNotification) -> Void
    }

    private var families: [String: Family] = [:]
    /// Answers that arrive before their feature registered (an action that launched Nova).
    private var pending: [(String, RoutedNotification)] = []
    private var installed = false

    /// Called once at launch, before `applicationDidFinishLaunching` returns, so action
    /// responses that launch the app are not lost.
    func install() {
        guard !installed else { return }
        installed = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        refreshCategories()
    }

    /// Button titles follow the app language; call again after it changes.
    func refreshCategories() {
        guard installed else { return }
        let prayed = UNNotificationAction(identifier: Action.prayed, title: L("notification.action.prayed"), options: [])
        let snooze = UNNotificationAction(identifier: Action.snooze, title: L("notification.action.snooze"), options: [])
        let complete = UNNotificationAction(identifier: Action.complete, title: L("notification.action.complete"), options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: Category.prayerReminder, actions: [prayed], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.prayerFollowUp, actions: [prayed, snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.todoReminder, actions: [complete, snooze], intentIdentifiers: []),
        ])
    }

    func register(prefix: String, family: Family) {
        families[prefix] = family
        let ready = pending.filter { $0.1.identifier.hasPrefix(prefix) }
        pending.removeAll { $0.1.identifier.hasPrefix(prefix) }
        for (action, notification) in ready { family.response(action, notification) }
    }

    func unregister(prefix: String) { families.removeValue(forKey: prefix) }

    private func family(for identifier: String) -> Family? {
        families.first { identifier.hasPrefix($0.key) }?.value
    }

    func presentation(for notification: RoutedNotification) -> UNNotificationPresentationOptions {
        if let family = family(for: notification.identifier) { return family.presentation(notification) }
        return notification.hasSound ? [.banner, .list, .sound] : [.banner, .list]
    }

    func handle(action: String, notification: RoutedNotification) {
        if let family = family(for: notification.identifier) {
            family.response(action, notification)
        } else if notification.identifier.hasPrefix("nova.") {
            // Bounded: only the latest few answers wait for their feature.
            pending.append((action, notification))
            if pending.count > 20 { pending.removeFirst(pending.count - 20) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let routed = RoutedNotification(notification.request)
        return await presentation(for: routed)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let routed = RoutedNotification(response.notification.request)
        let action = response.actionIdentifier
        await handle(action: action, notification: routed)
    }
}
