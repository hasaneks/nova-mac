import Foundation
import Observation
import UserNotifications

extension NotchMoment.Key {
    /// One notice per to-do, so two reminders at the same minute both show.
    static func todo(_ id: UUID) -> String { "todo:" + id.uuidString }
}

/// The to-do list, persisted as Application Support/Nova/Todo/todos.json (directory 0700, file 0600).
/// Edits apply at once; writes are debounced and run on one serial utility queue as atomic replaces.
/// Titles are never logged.
@MainActor @Observable final class TodoStore {
    static var shared = TodoStore(directory: TodoStore.defaultDirectory)

    private(set) var list = TodoList()
    /// Gallery stores keep fixtures in memory and never touch the disk or notifications.
    @ObservationIgnored let persistent: Bool

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private(set) var loaded = false
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var minuteTask: Task<Void, Never>?
    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var notifier: TodoNotificationCoordinator?
    @ObservationIgnored private var planRevision: UInt64 = 0
    /// Notification answers that arrived before the file was read (an action that launched Nova).
    @ObservationIgnored private var pendingResponses: [(String, UUID?)] = []
    @ObservationIgnored private let disk = DispatchQueue(label: "nova.todo.disk", qos: .utility)

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Nova/Todo", isDirectory: true)
    }
    /// A file larger than this is not read (500 items are far below it).
    static let maxFileBytes = 4 * 1024 * 1024

    init(directory: URL, persistent: Bool = true) {
        self.directory = directory
        self.persistent = persistent
    }

    /// An in-memory store showing `list` (gallery fixtures).
    convenience init(fixture list: TodoList) {
        self.init(directory: FileManager.default.temporaryDirectory, persistent: false)
        self.list = list
        loaded = true
    }

    private var fileURL: URL { directory.appendingPathComponent("todos.json") }
    private var preferences: TodoPreferences { store?.document.todo ?? TodoPreferences() }
    /// Reminders run only while the notch tab is on.
    private var enabled: Bool { store?.document.notch.enabledContents.contains(.todo) == true }

    // MARK: Lifecycle

    func start(store: AppStore) {
        guard persistent, self.store == nil else { return }
        self.store = store
        let notifier = TodoNotificationCoordinator.live()
        notifier.onNotchAlert = { [weak self] reminder in self?.showNotice(reminder) }
        notifier.onResponse = { [weak self] action, id in self?.handle(action: action, id: id) }
        self.notifier = notifier
        load()
        observePreferences()
        startMinuteTick()
    }

    func stop() {
        guard store != nil else { return }
        minuteTask?.cancel(); minuteTask = nil
        planRevision &+= 1
        notifier?.shutdownKeepingNativeRequests(); notifier = nil
        flush()
        store = nil
    }

    private func load() {
        guard persistent, !loaded, !loading else { return }
        loading = true
        let url = fileURL, maxBytes = Self.maxFileBytes
        disk.async { [weak self] in
            var stored: TodoList?
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true,
               (values.fileSize ?? .max) <= maxBytes, let data = try? Data(contentsOf: url) {
                stored = try? JSONDecoder().decode(TodoList.self, from: data)
            }
            // An existing file that cannot be read (corrupt, oversized) is set aside, never overwritten by the next save.
            if stored == nil, FileManager.default.fileExists(atPath: url.path) {
                let aside = url.deletingLastPathComponent().appendingPathComponent("todos.unreadable.json")
                try? FileManager.default.removeItem(at: aside)
                try? FileManager.default.moveItem(at: url, to: aside)
            }
            Task { @MainActor [weak self] in self?.finishLoading(stored ?? TodoList()) }
        }
    }

    private func finishLoading(_ stored: TodoList) {
        loading = false
        loaded = true
        // Items added while the file was read stay (they are newer, so they sort first).
        let merged = list.items.isEmpty ? stored : TodoList(items: list.items + stored.items)
        list = merged.archived(now: Date(), afterHours: preferences.archiveAfterHours)
        let responses = pendingResponses
        pendingResponses = []
        for (action, id) in responses { handle(action: action, id: id) }
        if list != stored { scheduleSave() }
        replan()
    }

    private func observePreferences() {
        guard let store else { return }
        withObservationTracking {
            _ = store.document.todo
            _ = store.document.notch.enabledContents
        } onChange: {
            Task { @MainActor [weak self] in
                guard let self, self.store != nil else { return }
                self.archive()
                self.replan()
                self.observePreferences()
            }
        }
    }

    /// Archives once a minute, on the minute.
    private func startMinuteTick() {
        minuteTask?.cancel()
        minuteTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let seconds = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                try? await Task.sleep(for: .seconds(max(1, seconds)))
                guard !Task.isCancelled else { return }
                self?.archive()
            }
        }
    }

    private func archive() {
        guard loaded else { return }
        let archived = list.archived(now: Date(), afterHours: preferences.archiveAfterHours)
        guard archived != list else { return }
        list = archived
        scheduleSave()
        replan()
    }

    // MARK: Editing

    /// Adds a parsed quick entry on top; nil when the title is empty or the list is full of open items.
    @discardableResult
    func add(_ entry: TodoQuickEntry) -> TodoItem? {
        var copy = list
        guard let item = copy.add(title: entry.title, remindAt: entry.remindAt, now: Date()) else { return nil }
        commit(copy)
        return item
    }

    func toggle(_ id: UUID) { edit { $0.toggle(id: id, now: Date()) } }
    func rename(_ id: UUID, to title: String) { edit { $0.rename(id: id, title: title) } }
    func delete(_ id: UUID) { edit { $0.delete(id: id) } }
    func move(_ id: UUID, by step: Int) { edit { $0.move(id: id, by: step) } }
    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        edit { $0.move(fromOffsets: source, toOffset: destination) }
    }
    func setReminder(_ id: UUID, at date: Date?) { edit { $0.setReminder(id: id, at: date) } }
    func snooze(_ id: UUID) {
        let minutes = preferences.snoozeMinutes
        edit { $0.snooze(id: id, minutes: minutes, now: Date()) }
    }

    private func edit(_ change: (inout TodoList) -> Void) {
        var copy = list
        change(&copy)
        commit(copy)
    }

    private func commit(_ copy: TodoList) {
        guard copy != list else { return }
        list = copy
        scheduleSave()
        replan()
    }

    // MARK: Reminders

    private func replan() {
        guard let notifier, loaded else { return }
        planRevision &+= 1
        let token = planRevision
        let items = list.items, preferences = preferences, enabled = enabled
        Task { @MainActor [weak self] in
            guard let self, self.planRevision == token else { return }
            await notifier.replace(items: items, preferences: preferences, enabled: enabled)
        }
    }

    private func showNotice(_ reminder: TodoReminder) {
        // The item may have been finished in the same minute.
        guard let store, let item = list.item(reminder.itemID), !item.done else { return }
        store.showNotice(item.title, title: L("todo.reminder.title"), symbol: "checklist", kind: .general,
                         key: NotchMoment.Key.todo(item.id), privateText: L("notch.content.todo"))
    }

    private func handle(action: String, id: UUID?) {
        guard loaded else { pendingResponses.append((action, id)); return }
        switch action {
        case NotificationRouter.Action.complete:
            if let id, list.item(id)?.done == false { toggle(id) }
        case NotificationRouter.Action.snooze:
            if let id { snooze(id) }
        case UNNotificationDefaultActionIdentifier:
            AppRuntime.shared.focusNotch(module: .todo)
        default:
            break
        }
    }

    // MARK: Saving

    private func scheduleSave() {
        guard persistent, loaded else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        guard persistent, loaded else { return }
        saveTask?.cancel(); saveTask = nil
        guard let data = try? JSONEncoder().encode(list) else { return }
        let url = fileURL, folder = directory
        disk.async { Self.write(data, to: url, in: folder) }
    }

    /// Writes a pending change before quitting.
    func flush() {
        guard persistent, loaded, saveTask != nil else { return }
        save()
        disk.sync {}
    }

    nonisolated private static func write(_ data: Data, to url: URL, in folder: URL) {
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if Darwin.rename(temporary.path, url.path) != 0 { try? manager.removeItem(at: temporary) }
    }
}
