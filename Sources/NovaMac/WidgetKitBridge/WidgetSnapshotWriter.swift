import Foundation
import Security
import NovaWidgetCenter
import Observation

/// Feeds Nova's native macOS widgets (the NovaWidgets extension).
///
/// Data: the app builds one `WidgetSnapshot` and writes it atomically as JSON into the App Group container
/// whenever a section changes: at once for edits it observes (document, to-dos, prayer times, weather), within
/// `pulse` for timers, and at most every 15 s for system readings (sampled only while a system widget is placed).
/// Only the kinds whose section changed are reloaded, paced by `WidgetReloadThrottle`; dated timeline entries
/// carry clocks and countdowns in between, so nothing reloads per second.
///
/// Taps: the extension's App Intents queue `WidgetCommand` files and post a distributed notification. Nova
/// applies them (also at launch and on every pulse, so a closed app catches up), writes the snapshot at once,
/// deletes the files and reloads the tapped kind immediately.
@MainActor @Observable final class WidgetSnapshotWriter {
    static let shared = WidgetSnapshotWriter()

    /// Kinds the user has placed on the desktop (nil until WidgetKit answers).
    private(set) var placedKinds: Set<NativeWidgetKind>?
    /// False when this build is not signed with the App Group (unsigned development builds): nothing is written.
    private(set) var active = false

    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var container: URL?
    @ObservationIgnored private var last: WidgetSnapshot?
    @ObservationIgnored private var throttle = WidgetReloadThrottle()
    @ObservationIgnored private var systemGate = WidgetSampleGate(interval: 15)
    @ObservationIgnored private var sampler: SystemSampler?
    @ObservationIgnored private var system: WidgetSnapshot.SystemSection?
    @ObservationIgnored private var pulseTask: Task<Void, Never>?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var commandObserver: NSObjectProtocol?
    @ObservationIgnored private var placementObserver: NSObjectProtocol?
    /// When the home tiles were last confirmed current (a healthy store).
    @ObservationIgnored private var homeConfirmedAt: Date?
    @ObservationIgnored private var lastPlacementCheck: Date = .distantPast
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private let disk = DispatchQueue(label: "nova.widgets.snapshot", qos: .utility)

    static let pulse: TimeInterval = 10
    static let idlePulse: TimeInterval = 60
    static let placementInterval: TimeInterval = 300

    // MARK: Lifecycle

    func start(store: AppStore) {
        guard self.store == nil else { return }
        // Without the App Group entitlement (an unsigned development build) touching the container would make
        // macOS ask for access to another app's data; native widgets then simply stay empty.
        guard Self.hasGroupEntitlement,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSharedContainer.groupIdentifier) else { return }
        active = true
        self.store = store
        self.container = container
        generation &+= 1
        commandObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(WidgetSharedContainer.commandNotificationName), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.processCommands() }
            }
        // A home widget without data asks Nova to look at the placements again (at most every 10 s).
        placementObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(WidgetSharedContainer.placementNotificationName), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, Date().timeIntervalSince(self.lastPlacementCheck) >= 10 else { return }
                    self.refreshPlacements()
                }
            }
        observe(generation)
        startPulse()
        refreshPlacements()
        processCommands()
        // The first snapshot waits for WidgetKit's placements: with no Nova widget on the desktop nothing is written.
    }

    func stop() {
        generation &+= 1
        pulseTask?.cancel(); writeTask?.cancel(); retryTask?.cancel()
        pulseTask = nil; writeTask = nil; retryTask = nil
        if let commandObserver { DistributedNotificationCenter.default().removeObserver(commandObserver) }
        if let placementObserver { DistributedNotificationCenter.default().removeObserver(placementObserver) }
        commandObserver = nil; placementObserver = nil
        SmartHomeStore.shared.setNativeWidgetPlaced(false)
        // A last write so the widgets keep the final state (timers keep counting on their own).
        if store != nil { write(force: true) }
        store = nil; sampler = nil
    }

    /// Reads this process's own signature (public Security API).
    static var hasGroupEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) else { return false }
        return (value as? [String])?.contains(WidgetSharedContainer.groupIdentifier) == true
    }

    /// Whether WidgetKit reports a placed widget of `kind` (true while unknown, so data is never withheld).
    func isPlaced(_ kind: NativeWidgetKind) -> Bool { placedKinds?.contains(kind) ?? true }

    // MARK: Triggers

    /// Edits to the observed state write within a short debounce; per-second timer state is left to the pulse.
    private func observe(_ token: UInt64) {
        guard let store, token == generation else { return }
        withObservationTracking {
            _ = store.document
            _ = store.prayerSchedules
            _ = store.weather.snapshot
            _ = TodoStore.shared.list
            _ = Localization.shared.preference
            _ = SmartHomeStore.shared.revision
            _ = NovaLock.shared.hidesPrivateContent
        } onChange: {
            Task { @MainActor [weak self] in
                guard let self, token == generation else { return }
                scheduleWrite()
                observe(token)
            }
        }
    }

    private func scheduleWrite() {
        writeTask?.cancel()
        writeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    private func startPulse() {
        pulseTask?.cancel()
        let token = generation
        pulseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, token == generation else { return }
                processCommands()
                if Date().timeIntervalSince(lastPlacementCheck) >= Self.placementInterval { refreshPlacements() }
                await sampleSystemIfNeeded()
                guard token == generation else { return }
                write()
                // No Nova widget placed: commands still arrive by notification, so only check placements now and then.
                try? await Task.sleep(for: .seconds(placedKinds?.isEmpty == true ? Self.idlePulse : Self.pulse))
            }
        }
    }

    private func sampleSystemIfNeeded() async {
        guard isPlaced(.system), systemGate.take(at: Date()) else {
            if placedKinds?.contains(.system) == false { system = nil; sampler = nil }
            return
        }
        let sampler = self.sampler ?? SystemSampler()
        self.sampler = sampler
        guard let value = await sampler.sample() else { return }
        system = WidgetSnapshot.SystemSection(cpuPercent: value.cpuPercent, memoryPercent: value.memoryPercent ?? 0,
                                              batteryPercent: value.batteryPercent, charging: value.isCharging,
                                              sampledAt: value.sampledAt)
    }

    /// Which kinds are on the desktop; providers only work for placed kinds (system sampling, weather, prayer).
    private func refreshPlacements() {
        lastPlacementCheck = Date()
        WidgetTimelines.currentKinds { placed in
            let kinds = placed.map { Set($0.compactMap(NativeWidgetKind.init(kind:))) }
            Task { @MainActor [weak self] in
                guard let self, let kinds, kinds != placedKinds else { return }
                let added = kinds.subtracting(placedKinds ?? [])
                placedKinds = kinds
                // Home devices are read in the background (push or 60 s) only while a home widget is placed.
                SmartHomeStore.shared.setNativeWidgetPlaced(!kinds.isDisjoint(with: NativeWidgetKind.homeKinds))
                // A newly placed widget needs a current file before its reload; home is written only while placed.
                if !added.isEmpty { write(force: true) }
                else if kinds.isDisjoint(with: NativeWidgetKind.homeKinds), !kinds.isEmpty { write() }
                // A newly placed widget gets everything at once.
                if !added.isEmpty { reload(added, immediate: true) }
                store?.nativeWidgetPlacementsChanged()
            }
        }
    }

    // MARK: Writing

    private func write(force: Bool = false, immediate: Set<NativeWidgetKind> = []) {
        guard let store, let container else { return }
        // Default off in effect: until a Nova widget is placed the snapshot is neither built nor written.
        guard placedKinds?.isEmpty != true else { return }
        let now = Date()
        let snapshot = Self.makeSnapshot(store: store, todos: TodoStore.shared, system: system,
                                         home: homeSection(store: store, now: now), now: now)
        let changed = snapshot.changedKinds(from: last)
        guard force || !changed.isEmpty || !immediate.isEmpty else { return }
        // The extension reads the file only when it reloads: fresh system readings wait for the system kind's turn.
        if !force, immediate.isEmpty, changed == [.system], !throttle.isDue(.system, at: Date()) { return }
        last = snapshot
        guard let data = try? snapshot.encoded() else { return }
        let url = container.appendingPathComponent(WidgetSharedContainer.snapshotFileName)
        disk.async {
            try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        reload(changed.union(immediate), immediate: !immediate.isEmpty)
    }

    private func reload(_ kinds: Set<NativeWidgetKind>, immediate: Bool) {
        let wanted = kinds.filter(isPlaced)
        guard !wanted.isEmpty else { return }
        apply(throttle.request(Set(wanted), at: Date(), immediate: immediate))
    }

    private func apply(_ decision: WidgetReloadThrottle.Decision) {
        for kind in decision.reload { WidgetTimelines.reloadTimelines(ofKind: kind.kind) }
        guard let retryAt = decision.retryAt else { return }
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, retryAt.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            apply(throttle.due(at: Date()))
        }
    }

    // MARK: Commands

    private var commandsDirectory: URL? {
        container?.appendingPathComponent(WidgetSharedContainer.commandsDirectoryName, isDirectory: true)
    }

    /// Applies queued widget taps in issue order; stale or unreadable files are dropped.
    func processCommands() {
        guard let store, let directory = commandsDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]),
              !files.isEmpty else { return }
        let now = Date()
        var decoded: [(URL, WidgetCommand)] = []
        for url in files.prefix(200) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
            guard url.pathExtension == "json", size <= WidgetCommand.maxFileBytes,
                  let data = try? Data(contentsOf: url), let command = WidgetCommand.decode(data) else {
                try? FileManager.default.removeItem(at: url); continue
            }
            decoded.append((url, command))
        }
        let pending = Set(WidgetCommand.pending(decoded.map(\.1), now: now).map(\.id))
        var touched = Set<NativeWidgetKind>()
        for (url, command) in decoded.sorted(by: { $0.1.issuedAt < $1.1.issuedAt }) {
            guard pending.contains(command.id) else { try? FileManager.default.removeItem(at: url); continue }
            switch command.action {
            case .toggleTodo(let id):
                // Wait for the list to load (a tap that launched Nova); the file stays until then.
                guard TodoStore.shared.loaded else { continue }
                if TodoStore.shared.list.item(id) != nil { TodoStore.shared.toggle(id) }
                touched.insert(.todo)
            case .toggleRoutine(.pomodoro):
                store.routines.togglePomodoro(); touched.insert(.routines)
            case .toggleRoutine(.water):
                store.routines.toggleWater(); touched.insert(.routines)
            case .toggleHome(let tile), .activateHomeScene(let tile):
                let scene = if case .activateHomeScene = command.action { true } else { false }
                // A tap that launched Nova waits (up to its 30 s) for the favorites' first read.
                guard Self.performHome(tile: tile, scene: scene) else { continue }
                touched.formUnion(NativeWidgetKind.homeKinds)
            }
            try? FileManager.default.removeItem(at: url)
        }
        if !touched.isEmpty { write(force: true, immediate: touched) }
    }

    // MARK: Building

    static func makeSnapshot(store: AppStore, todos: TodoStore, system: WidgetSnapshot.SystemSection?,
                             home: WidgetSnapshot.HomeSection? = nil, now: Date) -> WidgetSnapshot {
        let document = store.document
        return WidgetSnapshot(
            generatedAt: now, language: Localization.shared.code, accent: store.sceneAppearance.accent.rawValue,
            clock: clockSection(store), prayer: prayerSection(store), weather: weatherSection(store, now: now),
            system: system, todos: todoSection(todos),
            routines: routineSection(store, preferences: document.preferences), home: home)
    }

    // MARK: Home

    /// Only while a home widget is placed (or placements are not known yet): names stay out of the container otherwise.
    private func homeSection(store: AppStore, now: Date) -> WidgetSnapshot.HomeSection? {
        guard NativeWidgetKind.homeKinds.contains(where: isPlaced) else { homeConfirmedAt = nil; return nil }
        let home = SmartHomeStore.shared
        let status = Self.homeStatus(home)
        if status == .ok { homeConfirmedAt = now }
        let privateMode = store.document.notch.hideSensitiveData || NovaLock.shared.hidesPrivateContent
        let hosts = home.settings.accounts.map(\.host).filter { !$0.isEmpty }
        return HomeWidgetSnapshot.section(
            status: status, updatedAt: homeConfirmedAt ?? now, privateMode: privateMode,
            favorites: [.ok, .stale].contains(status) ? home.favoriteDevices : [], salt: Self.homeSalt,
            stateText: { HomeText.state($0, locale: store.locale) },
            pending: { home.isBusy($0.id) }, hosts: hosts)
    }

    static func homeStatus(_ home: SmartHomeStore) -> WidgetSnapshot.HomeStatus {
        switch home.availability {
        case .notConfigured, .awaitingVerification: .setup
        case .noFavorites: .empty
        case .failed: .unreachable
        case .loading(let locked): locked ? .locked : .loading
        case .ready: HomeText.staleNotice(home, shown: home.favoriteDevices) == nil ? .ok : .stale
        }
    }

    /// Applies a home tile tap through the store's own path (capability allow-list, never a lock). False while
    /// the favorites have not been read yet, so the command waits.
    private static func performHome(tile: String, scene: Bool) -> Bool {
        let home = SmartHomeStore.shared
        if case .loading = home.availability { return false }
        guard home.availability == .ready,
              let id = HomeWidgetSnapshot.resolve(tile, among: home.settings.activeFavorites, salt: homeSalt),
              let device = home.device(id), let action = HomeWidgetSnapshot.tapAction(for: device, scene: scene) else { return true }
        home.perform(action, on: id)
        return true
    }

    /// Per install, so tile IDs say nothing about the devices; not a secret (it only hides IDs from the container).
    static let homeSalt: Data = {
        let key = "NovaHomeWidgetSalt"
        if let data = UserDefaults.standard.data(forKey: key), data.count == 32 { return data }
        // The system generator is cryptographically secure on macOS.
        var generator = SystemRandomNumberGenerator()
        let data = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        UserDefaults.standard.set(data, forKey: key)
        return data
    }()

    private static func clockSection(_ store: AppStore) -> WidgetSnapshot.ClockSection {
        let clock = store.mode.layouts.values.flatMap(\.widgets).first { $0.kind == .clock }
        let use24: Bool? = switch clock?.clock.format {
        case .h12?: false
        case .h24?: true
        default: nil
        }
        let world = clock.map { $0.resolvedStyle == "world" ? $0.clock.worldZones : [] } ?? []
        return .init(showSeconds: store.document.preferences.showSeconds, use24Hour: use24, worldZones: world)
    }

    /// Only for a place the user chose; times stay in the location's zone.
    private static func prayerSection(_ store: AppStore) -> WidgetSnapshot.PrayerSection? {
        let preferences = store.document.prayer
        guard preferences.hasChosenLocation else { return nil }
        let schedules = store.prayerSchedules.filter { (try? $0.validate()) != nil }
        guard let zone = schedules.first?.timeZoneIdentifier else { return nil }
        let moments = schedules.filter { $0.timeZoneIdentifier == zone }.flatMap { schedule in
            schedule.times.map { WidgetSnapshot.PrayerMoment(name: $0.key.rawValue, date: $0.value) }
                + (schedule.sunrise.map { [WidgetSnapshot.PrayerMoment(name: WidgetSnapshot.PrayerMoment.sunrise, date: $0)] } ?? [])
        }
        guard !moments.isEmpty else { return nil }
        return .init(placeName: preferences.placeName, timeZoneIdentifier: zone, moments: moments)
    }

    private static func weatherSection(_ store: AppStore, now: Date) -> WidgetSnapshot.WeatherSection? {
        let preferences = store.document.weather
        guard preferences.enabled, let value = store.weather.snapshot else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: preferences.timeZoneIdentifier) ?? .current
        let today = value.daily?.first { calendar.isDate($0.date, inSameDayAs: now) } ?? value.daily?.first
        return .init(city: preferences.city, temperatureCelsius: value.temperatureCelsius, highCelsius: today?.highCelsius,
                     lowCelsius: today?.lowCelsius, condition: value.condition, symbolName: value.symbolName,
                     isDay: value.isDay ?? value.isDaytime(at: now), fahrenheit: preferences.fahrenheit,
                     updatedAt: value.date, expiresAt: value.expiresAt,
                     hours: value.hours.filter { $0.date > now.addingTimeInterval(-1800) }.prefix(6).map {
                         .init(date: $0.date, temperatureCelsius: $0.temperatureCelsius, symbolName: $0.symbolName)
                     },
                     timeZoneIdentifier: preferences.timeZoneIdentifier)
    }

    private static func todoSection(_ todos: TodoStore) -> WidgetSnapshot.TodoSection? {
        guard todos.loaded else { return nil }
        let open = todos.list.visible().filter { !$0.done }
        return .init(openCount: open.count, items: open.prefix(WidgetSnapshot.TodoSection.maxItems).map {
            .init(id: $0.id, title: $0.title, done: false, remindAt: $0.remindAt)
        })
    }

    private static func routineSection(_ store: AppStore, preferences: AppearancePreferences) -> WidgetSnapshot.RoutineSection? {
        let routines = store.routines
        var pomodoro: WidgetSnapshot.PomodoroStatus?
        if preferences.pomodoroEnabled {
            let timer = routines.pomodoro.timer
            let state: WidgetSnapshot.RoutineTimer = switch timer.state {
            case .idle: .init(state: .idle, endDate: nil, remaining: timer.duration, duration: timer.duration)
            case .running(let deadline): .init(state: .running, endDate: deadline, remaining: 0, duration: timer.duration)
            case .paused(let remaining): .init(state: .paused, endDate: nil, remaining: remaining, duration: timer.duration)
            case .finished: .init(state: .finished, endDate: nil, remaining: 0, duration: timer.duration)
            }
            pomodoro = .init(phase: routines.pomodoroPhase.rawValue, completedSessions: routines.pomodoro.completedWorkSessions, timer: state)
        }
        var water: WidgetSnapshot.RoutineTimer?
        if preferences.waterEnabled {
            let interval = Double(store.document.routines.waterIntervalMinutes * 60)
            if let due = routines.waterDueDate {
                water = .init(state: .running, endDate: due, remaining: 0, duration: interval)
            } else {
                water = .init(state: routines.waterRemaining < interval - 0.5 ? .paused : .idle, endDate: nil,
                              remaining: routines.waterRemaining, duration: interval)
            }
        }
        guard pomodoro != nil || water != nil else { return nil }
        return .init(pomodoro: pomodoro, water: water)
    }
}

extension AppStore {
    /// Native widget placements changed: weather fetches for a placed weather widget too (see configureProviders).
    func nativeWidgetPlacementsChanged() {
        if WidgetSnapshotWriter.shared.placedKinds?.contains(.weather) == true {
            weather.configure(document.weather, active: true)
        }
    }

    /// A placed native widget of `kind` (WidgetKit reported it).
    func nativeWidgetPlaced(_ kind: NativeWidgetKind) -> Bool { WidgetSnapshotWriter.shared.placedKinds?.contains(kind) == true }
}
