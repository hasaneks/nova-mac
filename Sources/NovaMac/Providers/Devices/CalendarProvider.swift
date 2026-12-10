import AppKit
import EventKit
import Observation

/// One of today's remaining events, copied out of EventKit.
struct CalendarItem: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: NSColor
    let meetingURL: URL?
}

/// Today's remaining events through EventKit with full access, requested only on the user's action.
/// Refreshes on `EKEventStoreChanged` and the day change; while the tab is visible the view asks once
/// a minute. One sleeping task fires the 5-minute moment; nothing polls when hidden.
@MainActor @Observable final class CalendarProvider {
    static let shared = CalendarProvider()

    enum Access: Equatable { case notDetermined, denied, allowed }

    private(set) var access: Access = CalendarProvider.currentAccess()
    private(set) var events: [CalendarItem] = []
    /// The moment source: an event starting in five minutes.
    @ObservationIgnored var onSoon: ((CalendarItem) -> Void)?

    @ObservationIgnored private var store: EKEventStore?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var alertTask: Task<Void, Never>?
    @ObservationIgnored private var alerted: Set<String> = []
    @ObservationIgnored private var gallery = false
    static let leadTime: TimeInterval = 5 * 60

    static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!
    static let internetAccountsURL = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!

    /// The next event that has not started yet (all-day events excluded).
    var next: CalendarItem? { events.first { !$0.isAllDay && $0.start > Date() } }
    /// A timed event in progress.
    var current: CalendarItem? { events.first { !$0.isAllDay && $0.start <= Date() && $0.end > Date() } }

    // MARK: Lifecycle

    func startIfAllowed() {
        guard !gallery else { return }
        access = Self.currentAccess()
        guard access == .allowed, store == nil else { return }
        let store = EKEventStore()
        self.store = store
        let center = NotificationCenter.default
        for name in [Notification.Name.EKEventStoreChanged, .NSCalendarDayChanged] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { CalendarProvider.shared.reload() }
            })
        }
        reload()
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        alertTask?.cancel(); alertTask = nil
        store = nil
        events = []
    }

    /// The user's explicit request (module toggle or the permission button).
    func requestAccess() {
        guard !gallery else { return }
        access = Self.currentAccess()
        switch access {
        case .allowed: startIfAllowed()
        case .denied: NSWorkspace.shared.open(Self.privacySettingsURL)
        case .notDetermined:
            Task { @MainActor in
                _ = try? await EKEventStore().requestFullAccessToEvents()
                self.access = Self.currentAccess()
                self.startIfAllowed()
            }
        }
    }

    func reload() {
        guard let store else { return }
        let now = Date()
        let calendar = Calendar.current
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        let predicate = store.predicateForEvents(withStart: now, end: endOfDay, calendars: nil)
        events = store.events(matching: predicate)
            .filter { $0.endDate > now && $0.status != .canceled }
            .sorted { lhs, rhs in lhs.isAllDay != rhs.isAllDay ? lhs.isAllDay : lhs.startDate < rhs.startDate }
            .prefix(12)
            .map { event in
                CalendarItem(id: (event.calendarItemExternalIdentifier ?? event.eventIdentifier ?? UUID().uuidString)
                                + "@" + String(event.startDate.timeIntervalSince1970),
                             title: event.title ?? "",
                             start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                             color: event.calendar.map { NSColor(cgColor: $0.cgColor) ?? .systemBlue } ?? .systemBlue,
                             meetingURL: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
            }
        scheduleAlert()
    }

    /// Sleeps until five minutes before the next timed event, fires once per event, then re-plans.
    private func scheduleAlert() {
        alertTask?.cancel(); alertTask = nil
        let now = Date()
        guard let upcoming = events.first(where: { !$0.isAllDay && $0.start > now && !alerted.contains($0.id) }) else { return }
        let fireAt = upcoming.start.addingTimeInterval(-Self.leadTime)
        alertTask = Task { @MainActor [weak self] in
            let wait = fireAt.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self else { return }
            self.alerted.insert(upcoming.id)
            // Only if it still starts soon (not already under way after a long sleep).
            if upcoming.start.timeIntervalSinceNow > 0 { self.onSoon?(upcoming) }
            self.scheduleAlert()
        }
    }

    func join(_ item: CalendarItem) {
        guard let url = item.meetingURL, MeetingLink.isMeeting(url) else { return }
        NSWorkspace.shared.open(url)
    }

    #if DEBUG
    func galleryFixture(access: Access, events: [CalendarItem]) {
        gallery = true
        self.access = access
        self.events = events
    }
    #endif
}
