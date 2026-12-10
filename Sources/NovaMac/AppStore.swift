import AppKit
import Observation
import CryptoKit

enum NovaModeSelectionError: LocalizedError {
    case unavailableMode, paused
    var errorDescription: String? {
        switch self {
        case .unavailableMode: String(localized: "automation.missingMode")
        case .paused: String(localized: "automation.paused")
        }
    }
}

enum TemplateDisplayTarget: Equatable { case connected(String), stored }

struct PresentationProviderDemand: Equatable {
    var displayIDs: Set<String> = []
    var kinds: Set<WidgetKind> = []
    /// Only the notch's open system tab asks for 1 s system readings; every other consumer gets 3 s.
    var systemFast = false
}

struct PresentationSamplingRequest: Equatable {
    var systemActive = false
    /// The notch's open system tab samples every second; everything else every three.
    var systemFast = false
    var musicActive = false
    var fastClock = false
}

@MainActor @Observable final class AppStore {
    var document: NovaDocument { didSet { changed(previous: oldValue) } }
    var selectedModeID: UUID
    var selectedDisplayID = "primary" {
        didSet {
            if document.lastSelectedDisplayID != selectedDisplayID { document.lastSelectedDisplayID = selectedDisplayID }
        }
    }
    var selectedWidgetID: UUID?
    /// Desktop widgets can be dragged, resized and removed in place.
    var desktopEditing = false
    var displays: [DisplayInfo] = []
    var now = Date()
    var statusMessage: String?
    let modeAutomation: ModeAutomationCoordinator
    var automationOverrideUntil: Date? { modeAutomation.manualOverrideUntil }
    let routines = RoutineCoordinator()
    let routineNotifications = RoutineNotificationCoordinator()
    let healthNotifications: HealthNotificationCoordinator
    @ObservationIgnored private var healthAlertRevision = UUID()
    @ObservationIgnored private var healthAlertNames: [UUID: String] = [:]
    @ObservationIgnored private var healthAlertEndpoints: [HealthEndpoint] = []
    @ObservationIgnored private var healthAlertPreferences = HealthAlertPreferences()
    @ObservationIgnored private let prepareNotificationRouting: (() -> Void)?
    let system = SystemProvider()
    let keepAwake = KeepAwakeController()
    let health: HealthCoordinator
    let wallpapers: WallpaperStore
    var wallpaperImage: NSImage? { wallpapers.image }
    var wallpaperLoading: Bool { wallpapers.loading }
    var wallpaperStatus: String? { wallpapers.statusKey.map { L($0) } }
    @ObservationIgnored private let healthCredentials: any HealthCredentialStorage
    @ObservationIgnored private var documentRevision: UInt64 = 0
    @ObservationIgnored private var wallpaperRequest = UUID()
    @ObservationIgnored private var backdropConsumers: Set<UUID> = []
    @ObservationIgnored private var presentationConsumers: [UUID: PresentationProviderDemand] = [:]
    @ObservationIgnored private var presentationSuspended = false
    @ObservationIgnored private var savingHealthCredentials = false
    let music = MusicProvider()
    let notes = AppleNotesProvider()
    let agents = AgentProvider()
    let codexLimits = CodexLimitsProvider()
    let weather = WeatherProvider()
    var weatherLocationLoading = false
    var weatherLocationStatus: String?
    var agentSetupStatus: String?
    var pendingTemplate: LayoutTemplate?
    var templateStatus: String?
    var templateLoading = false
    private(set) var agentSetupURL: URL?
    var prayerSchedules: [PrayerSchedule] = []
    var prayerLoading = false
    var prayerStatus: String?
    /// Prayed / qada / missed marks, keyed by the prayer location's civil day.
    private(set) var prayerLog = PrayerLog()
    @ObservationIgnored private var prayerLogFile: PrayerLogFile?
    @ObservationIgnored private var prayerLogReadable = true
    /// Arrival and "not marked" moments already shown, by schedule day and prayer.
    @ObservationIgnored private var prayerMomentsShown: Set<String> = []
    @ObservationIgnored private var prayerLocationTask: Task<Void, Never>?
    /// The place `prayerSchedules` were loaded for.
    @ObservationIgnored private var prayerSchedulesPlace: PrayerPreferences?
    var notchNotice: String?
    var notchNoticeTitle: String?
    var notchNoticeSymbol = "bell"
    /// Notch moments shown one at a time; `notchNotice*` mirror the visible one.
    let moments = NotchMomentQueue()
    /// Asset-catalog image (an AI tool's mark) drawn instead of the symbol; nil for SF Symbol notices.
    var notchNoticeImage: String?
    /// Hover and open on a live notch since the welcome flow's notch step last reset it.
    var notchEngagement = NotchEngagement()
    /// A widget was added to a layout (the first one outside the welcome flow gets a label on the desktop).
    @ObservationIgnored var onWidgetAdded: ((UUID) -> Void)?
    @ObservationIgnored private let repository: DocumentRepository
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var clockFast = false
    private var undoDocuments: [NovaDocument] = []
    private var redoDocuments: [NovaDocument] = []
    @ObservationIgnored private var lastEdit = Date.distantPast
    @ObservationIgnored private var nextPrayerRetry = Date.distantPast
    @ObservationIgnored private var prayerFailures = 0
    @ObservationIgnored private var prayerPlanRevision: UInt64 = 0
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private var loadFailed = false
    @ObservationIgnored private let prayerClient = AlAdhanClient()
    @ObservationIgnored private var prayerTask: Task<Void, Never>?
    @ObservationIgnored private var prayerNotifier: PrayerNotificationCoordinator?
    /// "Prayed" answers that arrived before any prayer times were loaded.
    @ObservationIgnored private var pendingPrayedAnswers: [[String: String]] = []
    @ObservationIgnored private let weatherLocationResolver = WeatherLocationResolver()
    @ObservationIgnored private var weatherLocationTask: Task<Void, Never>?
    @ObservationIgnored private var weatherLocationRevision = UUID()
    @ObservationIgnored private var agentStates: [String: AgentActivityState] = [:]
    @ObservationIgnored private var agentObserverStarted = false
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var templateTask: Task<Void, Never>?

    init(repository: DocumentRepository? = nil, modeAutomation: ModeAutomationCoordinator? = nil, healthCredentials: any HealthCredentialStorage = HealthCredentialStore.shared, healthCoordinator: HealthCoordinator? = nil, healthNotifications: HealthNotificationCoordinator? = nil, prepareNotificationRouting: (() -> Void)? = nil) {
        self.modeAutomation = modeAutomation ?? ModeAutomationCoordinator()
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.repository = repository ?? DocumentRepository(url: base.appendingPathComponent("NovaMac/layouts.json"))
        self.healthCredentials = healthCredentials
        self.health = healthCoordinator ?? HealthCoordinator(checker: HealthChecker(credentials: { endpointID, header in
            try await healthCredentials.value(endpointID: endpointID, headerID: header.id)
        }))
        self.healthNotifications = healthNotifications ?? HealthNotificationCoordinator()
        self.prepareNotificationRouting = prepareNotificationRouting
        self.wallpapers = WallpaperStore(directory: self.repository.url.deletingLastPathComponent().appendingPathComponent("Wallpapers", isDirectory: true))
        var loadError = false
        let loaded: NovaDocument
        if FileManager.default.fileExists(atPath: self.repository.url.path) {
            do { loaded = try self.repository.load() }
            catch { loaded = NovaDocument(); loadError = true }
        } else { loaded = NovaDocument() }
        document = loaded
        selectedModeID = loaded.lastSelectedModeID ?? loaded.modes[0].id
        selectedDisplayID = loaded.lastSelectedDisplayID ?? "primary"
        loadFailed = loadError
        Localization.shared.preference = loaded.preferences.language
        if loadError { statusMessage = L("error.load") }
        loadPrayerLog()
        moments.onPresent = { [weak self] moment in
            guard let self else { return }
            if let moment {
                notchNoticeTitle = moment.title; notchNoticeSymbol = moment.symbol; notchNoticeImage = moment.assetName
                notchNotice = moment.text
            } else { notchNotice = nil; notchNoticeTitle = nil; notchNoticeImage = nil }
        }
        music.onTrackStarted = { [weak self] snapshot in self?.showMusicMoment(snapshot) }
        routines.onEvent = { [weak self] event in
            guard let self, !stopped else { return }
            if event.channels.notchEnabled {
                showNotice(L(event.kind.localizationKey), title: L("settings.routines"), symbol: Self.routineSymbol(event.kind.routine),
                           key: NotchMoment.Key.routine(event.kind.routine))
            }
            if event.channels.notificationEnabled { _ = notifier }
            Task { [weak self] in
                guard let self, !stopped else { return }
                await routineNotifications.deliver(event)
            }
        }
        routines.onCancelNotices = { [weak self] kind in
            guard let self else { return }
            routineNotifications.cancel(for: kind, sourceGeneration: routines.noticeGeneration(for: kind))
            moments.remove(key: NotchMoment.Key.routine(kind))
        }
        health.onEvent = { [weak self] event in
            guard let self, !stopped, let name = healthAlertNames[event.endpointID] else { return }
            let age = Date().timeIntervalSince(event.date)
            guard age.isFinite, (0...60).contains(age) else { return }
            let preferences = document.healthAlerts
            if preferences.notchEnabled && document.preferences.notchEnabled {
                showNotice(name + " · " + L(event.kind == .outage ? "health.state.down" : "health.state.healthy"), title: L("widget.health"), symbol: "waveform.path.ecg",
                           key: NotchMoment.Key.health(event.endpointID))
            }
            if preferences.notificationEnabled { prepareHealthRouting() }
            let token = healthAlertRevision
            Task { [weak self] in
                guard let self, !stopped, token == healthAlertRevision else { return }
                await self.healthNotifications.deliver(event)
            }
        }
        self.modeAutomation.onMode = { [weak self] id in
            guard let self, !stopped else { return }
            selectMode(id, manual: false)
        }
        self.modeAutomation.onScene = { [weak self] id in
            guard let self, !stopped else { return }
            selectScene(id, manual: false)
        }
        configureProviders()
        observeAgents()
        startClock()
    }

    var locale: Locale { Localization.shared.locale }
    var canAddMode: Bool { Capacity.canCreateMode(in: document).isAllowed }
    var canAddScene: Bool { Capacity.canCreateScene(in: mode).isAllowed }
    var canAddHealthEndpoint: Bool { Capacity.canAddEndpoint(in: document).isAllowed }
    var modeAddHelp: String { quotaAddHelp(Capacity.canCreateMode(in: document), allowedKey: "mode.add") }
    var healthEndpointAddHelp: String { quotaAddHelp(Capacity.canAddEndpoint(in: document), allowedKey: "health.add") }
    private func quotaAddHelp(_ decision: QuotaDecision, allowedKey: String) -> String {
        switch decision {
        case .allowed: return L(allowedKey)
        case .limitReached(let count):
            return L("quota.limitReached") + " · " + count.formatted(.number.locale(locale))
        case .invalidCount: return L("error.save")
        }
    }
    var canEditSelectedDisplay: Bool { canStoreLayout(for: selectedDisplayID) }
    var canAddWidget: Bool { canEditSelectedDisplay && layout(for: selectedDisplayID).widgets.count < 100 }
    var widgetAddStatus: String {
        if !canEditSelectedDisplay { return L("error.displayLimit") }
        return layout(for: selectedDisplayID).widgets.count >= 100 ? L("widget.limitReached") : ""
    }
    private func canStoreLayout(for displayID: String) -> Bool { mode.layouts[displayID] != nil || mode.layouts.count < 32 }
    var mode: Mode { document.modes.first(where: { $0.id == selectedModeID }) ?? document.modes[0] }
    var sceneAppearance: SceneAppearance { mode.currentScene.appearance }
    var storedDisplayIDs: [String] {
        let connected = Set(displays.map(\.id))
        return Set(mode.scenes.flatMap { $0.layouts.keys }).subtracting(connected).sorted()
    }
    func applyStoredDisplayLayout(from sourceID: String, allScenes: Bool) {
        guard displays.contains(where: { $0.id == selectedDisplayID }),
              let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        do {
            let copy = try DisplayLayoutBinding.copy(in: mode, from: sourceID, to: selectedDisplayID, allScenes: allScenes)
            selectedWidgetID = nil
            edit { $0.modes[index] = copy }
        } catch { statusMessage = L("error.displayBinding") }
    }
    var hasPrivateDisplay: Bool { mode.layouts.values.contains(where: \.privacyEnabled) }
    func isPrivateDisplay(_ displayID: String) -> Bool { layout(for: displayID).privacyEnabled }
    /// Private widget content is hidden by the display's presentation shield or while Nova is locked.
    func hidesPrivateContent(on displayID: String) -> Bool { isPrivateDisplay(displayID) || NovaLock.shared.hidesPrivateContent }
    var selectedWidget: WidgetInstance? { layout(for: selectedDisplayID).widgets.first { $0.id == selectedWidgetID } }
    var canUndo: Bool { !undoDocuments.isEmpty }
    var canRedo: Bool { !redoDocuments.isEmpty }
    var hasHealthOutage: Bool { health.states.values.contains { $0.state == .down } }

    func layout(for displayID: String) -> DisplayLayout { mode.layouts[displayID] ?? .initial }
    /// The display's widget area in points; a 16:10 laptop when the display is unknown.
    func widgetAreaSize(for displayID: String) -> CGSize {
        guard let display = displays.first(where: { $0.id == displayID }),
              display.widgetAreaWidth > 100, display.widgetAreaHeight > 100 else { return CGSize(width: 1512, height: 945) }
        return CGSize(width: display.widgetAreaWidth, height: display.widgetAreaHeight)
    }
    func recordAmbiguousDisplays(_ ids: Set<String>) {
        guard !stopped else { return }
        let combined = document.ambiguousDisplayIDs.union(ids)
        guard combined != document.ambiguousDisplayIDs else { return }
        document.ambiguousDisplayIDs = combined
        // Persist the safety decision before creating any connection-specific layout.
        flush()
    }
    func setDisplays(_ values: [DisplayInfo]) {
        guard !stopped else { return }
        displays = values
        var copy = document
        for index in copy.modes.indices {
            for scene in copy.modes[index].scenes.indices {
                for value in values where copy.modes[index].scenes[scene].layouts[value.id] == nil {
                    guard copy.modes[index].scenes[scene].layouts.count < 32 else { statusMessage = L("error.displayLimit"); continue }
                    copy.modes[index].scenes[scene].layouts[value.id] = freshInitialLayout()
                }
            }
        }
        _ = copy.notch.adoptBuiltInTopPanel(for: values)
        if copy != document { document = copy }
        if !values.contains(where: { $0.id == selectedDisplayID }), let first = values.first {
            selectedDisplayID = first.id; selectedWidgetID = nil
        }
        // A disconnect can leave the saved document unchanged; provider demand must
        // still follow the current topology rather than retained offline layouts.
        configureProviders()
    }
    func selectMode(_ id: UUID, manual: Bool = true) {
        NoteDraftModel.flushAll() // Note typing still on screen is written first (Task 1D).
        guard document.modes.contains(where: { $0.id == id }) else { return }
        if manual { modeAutomation.manualModeSelection() }
        selectedModeID = id; selectedWidgetID = nil
        if document.lastSelectedModeID != id { document.lastSelectedModeID = id }
        configureProviders()
    }
    @discardableResult private func edit(_ mutation: (inout NovaDocument) -> Void, coalesce: Bool = false, persistBeforeCommit: Bool = false) -> Bool {
        if loadFailed {
            let backup = repository.url.deletingPathExtension().appendingPathExtension("recovery-\(UUID().uuidString).json")
            do { try FileManager.default.copyItem(at: repository.url, to: backup); loadFailed = false }
            catch { statusMessage = L("error.save"); return false }
        }
        var copy = document; mutation(&copy)
        if persistBeforeCommit {
            do { try repository.save(copy) }
            catch { statusMessage = L("error.save"); return false }
        }
        if !coalesce || Date().timeIntervalSince(lastEdit) > 0.45 {
            undoDocuments.append(document)
            if undoDocuments.count > 40 { undoDocuments.removeFirst() }
        }
        redoDocuments.removeAll(); lastEdit = Date()
        document = copy
        return true
    }
    func updateWidget(_ widget: WidgetInstance, displayID: String? = nil, coalesce: Bool = true) {
        let display = displayID ?? selectedDisplayID
        guard canStoreLayout(for: display) else { statusMessage = L("error.displayLimit"); return }
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        var checked = widget; checked.constrain()
        guard (try? checked.clock.validate()) != nil else { return }
        guard checked.appleNoteID.map({ $0.count <= 512 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) ?? true else { return }
        if checked.noteSource == .appleNotes, let id = checked.appleNoteID {
            let selected = Set(mode.layouts.values.flatMap(\.widgets).filter { $0.noteSource == .appleNotes && $0.id != checked.id }.compactMap(\.appleNoteID))
            guard selected.contains(id) || selected.count < 50 else { statusMessage = L("notes.selectionLimit"); return }
        }
        edit({ doc in
            var layout = doc.modes[index].layouts[display] ?? .initial
            guard let i = layout.widgets.firstIndex(where: { $0.id == widget.id }) else { return }
            layout.widgets[i] = checked; doc.modes[index].layouts[display] = layout
        }, coalesce: coalesce)
    }
    func addWidget(_ kind: WidgetKind) { addWidgetEnablingIfNeeded(kind) }
    func addWidgetEnablingIfNeeded(_ kind: WidgetKind, style: String? = nil, center: (x: Double, y: Double)? = nil) {
        guard canAddWidget else { statusMessage = widgetAddStatus; return }
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        let display = selectedDisplayID
        var layout = layout(for: display)
        // Find an open grid cell instead of stacking every newly added card over the first.
        let size = WidgetGrid.Preset.medium.size
        var positions: [(Double, Double)] = []
        for row in 0..<3 {
            for column in 0..<3 {
                positions.append((WidgetGrid.snap(0.04 + Double(column) * (size.width + WidgetGrid.gap)),
                                  WidgetGrid.snap(0.05 + Double(row) * (size.height + WidgetGrid.gap))))
            }
        }
        let position = positions.first { candidate in
            let x = candidate.0, y = candidate.1
            return x + size.width <= 1 && y + size.height <= 1 && !layout.widgets.contains { existing in
                x < existing.x + existing.width && x + size.width > existing.x &&
                y < existing.y + existing.height && y + size.height > existing.y
            }
        } ?? (WidgetGrid.snap(0.04 + Double(layout.widgets.count % 7) * 2 * WidgetGrid.step),
              WidgetGrid.snap(0.05 + Double(layout.widgets.count % 7) * 2 * WidgetGrid.step))
        let origin: (x: Double, y: Double) = center.map { WidgetGrid.origin(centeredAt: $0, size: size) } ?? (position.0, position.1)
        var widget = WidgetInstance(kind: kind, x: origin.x, y: origin.y, width: size.width, height: size.height)
        widget.style = style.flatMap { WidgetStyleCatalog.isValid($0, for: kind) ? $0 : nil }
        widget.constrain()
        layout.widgets.append(widget)
        edit { doc in
            switch kind {
            case .pomodoro: doc.preferences.pomodoroEnabled = true
            case .eye: doc.preferences.eyeEnabled = true
            case .breathing: doc.preferences.breathingEnabled = true
            case .water: doc.preferences.waterEnabled = true
            default: break
            }
            doc.modes[index].layouts[display] = layout
        }
        selectedWidgetID = widget.id
        if kind == .prayer { refreshPrayer() }
        onWidgetAdded?(widget.id)
    }
    func removeWidget(_ id: UUID, displayID: String? = nil) {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        let display = displayID ?? selectedDisplayID
        var layout = layout(for: display)
        guard layout.widgets.contains(where: { $0.id == id }) else { return }
        layout.widgets.removeAll { $0.id == id }
        edit { $0.modes[index].layouts[display] = layout }
        if selectedWidgetID == id { selectedWidgetID = nil }
    }
    /// Copies the selected widget beside the original and selects the copy.
    func duplicateSelectedWidget() {
        guard canAddWidget, let source = selectedWidget,
              let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { statusMessage = widgetAddStatus; return }
        let display = selectedDisplayID
        var copy = source
        copy.id = UUID()
        copy.x = source.x + 2 * WidgetGrid.step; copy.y = source.y + 2 * WidgetGrid.step
        copy.constrain()
        copy = WidgetGrid.snappedPosition(copy)
        var layout = layout(for: display)
        layout.widgets.append(copy)
        edit { $0.modes[index].layouts[display] = layout }
        selectedWidgetID = copy.id
    }
    func removeSelectedWidget() {
        if let selectedWidgetID { removeWidget(selectedWidgetID) }
    }
    func addMode() {
        guard acceptQuota(Capacity.canCreateMode(in: document)) else { return }
        let layouts = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, freshInitialLayout()) })
        let mode = Mode(nameKey: "mode.new", theme: self.mode.theme, layouts: layouts)
        edit { $0.modes.append(mode) }; selectMode(mode.id)
    }
    func removeMode() {
        guard document.modes.count > 1 else { return }
        let id = selectedModeID
        edit { doc in
            doc.modes.removeAll { $0.id == id }
            doc.lastSelectedModeID = doc.modes[0].id
        }
        selectMode(document.modes[0].id)
    }
    func renameMode(_ name: String) {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        let value = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined().prefix(100))
        edit({ $0.modes[index].name = value; $0.modes[index].nameKey = nil }, coalesce: true)
    }
    func setTheme(_ theme: Theme) {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        edit { $0.modes[index].theme = theme }
    }
    func setLanguage(_ language: AppLanguage) { edit { $0.preferences.language = language } }
    func mirrorLayout(to display: String) {
        guard canStoreLayout(for: display) else { statusMessage = L("error.displayLimit"); return }
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        var copy = layout(for: selectedDisplayID)
        copy.widgets = copy.widgets.map { widget in var copy = widget; copy.id = UUID(); return copy }
        edit { $0.modes[index].layouts[display] = copy }
    }
    func selectScene(_ id: UUID, manual: Bool = true) {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }),
              document.modes[index].scenes.contains(where: { $0.id == id }), document.modes[index].selectedSceneID != id else { return }
        if manual { modeAutomation.manualSceneSelection() }
        selectedWidgetID = nil
        if manual { edit { $0.modes[index].selectedSceneID = id } }
        else { document.modes[index].selectedSceneID = id }
    }
    func selectModeFromAutomation(_ id: UUID) throws {
        guard !stopped else { throw NovaModeSelectionError.paused }
        guard document.modes.contains(where: { $0.id == id }) else { throw NovaModeSelectionError.unavailableMode }
        selectMode(id)
    }
    func setAutomationPreferences(_ value: ModeAutomationPreferences) {
        guard (try? value.validate()) != nil else { statusMessage = L("automation.invalid"); return }
        guard value != document.automation else { return }
        edit { $0.automation = value }
    }
    func setSceneCyclePreferences(_ value: SceneCyclePreferences) {
        guard (try? value.validate()) != nil, let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        guard value != mode.sceneCycle else { return }
        edit { $0.modes[index].sceneCycle = value }
    }
    func addAutomationRule() {
        guard document.automation.rules.count < 32 else { return }
        var value = document.automation
        value.rules.append(.init(targetModeID: selectedModeID, trigger: .schedule(.init(startMinute: 540, endMinute: 1020, weekdays: [1, 2, 3, 4, 5]))))
        setAutomationPreferences(value)
    }
    func updateAutomationRule(_ rule: ModeAutomationRule) {
        guard let index = document.automation.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        var value = document.automation; value.rules[index] = rule
        setAutomationPreferences(value)
    }
    func removeAutomationRule(_ id: UUID) {
        var value = document.automation; value.rules.removeAll { $0.id == id }
        setAutomationPreferences(value)
    }
    func moveAutomationRule(_ id: UUID, by offset: Int) {
        guard let index = document.automation.rules.firstIndex(where: { $0.id == id }), [-1, 1].contains(offset) else { return }
        let destination = index + offset
        guard document.automation.rules.indices.contains(destination) else { return }
        var value = document.automation; value.rules.swapAt(index, destination)
        setAutomationPreferences(value)
    }
    func resumeModeAutomation() { modeAutomation.resume() }
    func addScene() {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }),
              acceptQuota(Capacity.canCreateScene(in: mode)) else { return }
        let layouts = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, freshInitialLayout()) })
        let scene = Scene(nameKey: "scene.new", layouts: layouts, appearance: sceneAppearance)
        selectedWidgetID = nil
        edit { doc in doc.modes[index].scenes.append(scene); doc.modes[index].selectedSceneID = scene.id }
    }
    func duplicateScene() {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }),
              acceptQuota(Capacity.canCreateScene(in: mode)) else { return }
        var scene = mode.currentScene
        scene.id = UUID(); scene.nameKey = nil
        scene.name = String(((mode.currentScene.nameKey.map { L($0) } ?? mode.currentScene.name) + " · " + L("scene.copy")).prefix(100))
        for display in scene.layouts.keys {
            var layout = scene.layouts[display]!
            layout.widgets = layout.widgets.map { widget in var value = widget; value.id = UUID(); return value }
            scene.layouts[display] = layout
        }
        selectedWidgetID = nil
        let copy = scene
        edit { doc in doc.modes[index].scenes.append(copy); doc.modes[index].selectedSceneID = copy.id }
    }
    func removeScene() {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }), document.modes[index].scenes.count > 1 else { return }
        let id = document.modes[index].selectedSceneID
        selectedWidgetID = nil
        edit { doc in
            doc.modes[index].scenes.removeAll { $0.id == id }
            doc.modes[index].selectedSceneID = doc.modes[index].scenes[0].id
        }
    }
    func renameScene(_ name: String) {
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }),
              let scene = document.modes[index].scenes.firstIndex(where: { $0.id == mode.selectedSceneID }) else { return }
        let value = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined().prefix(100))
        edit({ doc in doc.modes[index].scenes[scene].name = value; doc.modes[index].scenes[scene].nameKey = nil }, coalesce: true)
    }
    func updateSceneAppearance(_ appearance: SceneAppearance) {
        guard (try? appearance.validate()) != nil,
              let index = document.modes.firstIndex(where: { $0.id == selectedModeID }),
              let scene = document.modes[index].scenes.firstIndex(where: { $0.id == mode.selectedSceneID }) else { return }
        edit({ $0.modes[index].scenes[scene].appearance = appearance }, coalesce: true)
    }
    func chooseWallpaper() async {
        guard !stopped else { return }
        let request = UUID(); wallpaperRequest = request
        let targetMode = selectedModeID, targetScene = mode.selectedSceneID, revision = documentRevision
        do {
            guard let id = try await wallpapers.chooseWallpaper() else { return }
            guard !Task.isCancelled, !stopped, wallpaperRequest == request, revision == documentRevision,
                  selectedModeID == targetMode, mode.selectedSceneID == targetScene else { return }
            var appearance = sceneAppearance; appearance.wallpaperID = id
            updateSceneAppearance(appearance)
        } catch { if !Task.isCancelled, wallpaperRequest == request { statusMessage = L("wallpaper.failed") } }
    }
    func removeWallpaper() {
        wallpaperRequest = UUID()
        var appearance = sceneAppearance; appearance.wallpaperID = nil
        updateSceneAppearance(appearance)
    }
    func setBackdropConsumer(_ id: UUID, visible: Bool) {
        guard !stopped else { return }
        let previouslyEnabled = !backdropConsumers.isEmpty
        if visible { backdropConsumers.insert(id) } else { backdropConsumers.remove(id) }
        let enabled = !backdropConsumers.isEmpty
        guard enabled != previouslyEnabled else { return }
        wallpapers.configure(id: sceneAppearance.wallpaperID, enabled: enabled)
    }
    func setPresentationConsumer(_ id: UUID, demand: PresentationProviderDemand?) {
        guard !stopped, presentationConsumers[id] != demand else { return }
        presentationConsumers[id] = demand
        configurePresentationSampling()
    }

    func setPresentationSuspended(_ suspended: Bool) {
        guard !stopped, presentationSuspended != suspended else { return }
        presentationSuspended = suspended
        routines.setPresentationSuspended(suspended)
        configurePresentationSampling()
    }

    var presentationSamplingRequest: PresentationSamplingRequest {
        guard !stopped, !presentationSuspended else { return .init() }
        let connected = Set(displays.map(\.id))
        let requestedDisplays = presentationConsumers.values.reduce(into: Set<String>()) { $0.formUnion($1.displayIDs) }
        let widgets = mode.layouts.filter { connected.contains($0.key) && requestedDisplays.contains($0.key) }.values.flatMap(\.widgets)
        let extraKinds = presentationConsumers.values.reduce(into: Set<WidgetKind>()) { $0.formUnion($1.kinds) }
        return .init(
            systemActive: extraKinds.contains(.system) || widgets.contains { $0.kind == .system },
            systemFast: presentationConsumers.values.contains { $0.systemFast && $0.kinds.contains(.system) },
            musicActive: extraKinds.contains(.music) || widgets.contains { $0.kind == .music },
            fastClock: (extraKinds.contains(.clock) && document.preferences.showSeconds) || widgets.contains {
                // Only styles that draw seconds need a 1 s clock; words and world never do.
                $0.kind == .clock && ClockStyleCapabilities.of(style: $0.resolvedStyle).contains(.seconds)
                    && $0.clock.showsSeconds(defaultShowSeconds: document.preferences.showSeconds)
            })
    }

    private func configurePresentationSampling() {
        guard !stopped else { return }
        let demand = presentationSamplingRequest
        if demand.fastClock != clockFast {
            clockFast = demand.fastClock
            if clockTask != nil { startClock() }
        }
        if demand.systemActive { system.start(interval: demand.systemFast ? 1 : 3) } else { system.stop() }
        music.configure(source: document.integrations.musicSource, active: demand.musicActive)
    }

    func setDisplayPrivacyEnabled(_ enabled: Bool) {
        guard canEditSelectedDisplay else { statusMessage = L("error.displayLimit"); return }
        guard let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        let display = selectedDisplayID
        var layout = layout(for: display); layout.privacyEnabled = enabled
        edit { $0.modes[index].layouts[display] = layout }
    }
    func setNotchPreferences(_ preferences: NotchPreferences) { edit { $0.notch = preferences } }
    /// Only `NovaLock` calls this, after any authentication the change needs. The lock stays out of undo history.
    func setSecurityPreferences(_ preferences: SecurityPreferences) {
        guard !stopped, document.security != preferences else { return }
        document.security = preferences
        flush()
    }
    func removeStoredDisplayLayout(_ id: String) {
        guard storedDisplayIDs.contains(id), let index = document.modes.firstIndex(where: { $0.id == selectedModeID }) else { return }
        edit { doc in for scene in doc.modes[index].scenes.indices { doc.modes[index].scenes[scene].layouts.removeValue(forKey: id) } }
    }
    private func freshInitialLayout() -> DisplayLayout {
        var layout = DisplayLayout.initial
        layout.widgets = layout.widgets.map { widget in var copy = widget; copy.id = UUID(); return copy }
        return layout
    }
    func undo() {
        NoteDraftModel.flushAll() // Note typing still on screen is written first (Task 1D).
        guard !NovaLock.shared.gatesSettings, var previous = undoDocuments.popLast() else { return }
        previous.ambiguousDisplayIDs.formUnion(document.ambiguousDisplayIDs)
        previous.security = document.security
        let priorModeID = selectedModeID, priorSceneID = mode.selectedSceneID
        redoDocuments.append(document); restoring = true; document = previous; restoring = false
        restoreSelection(previousModeID: priorModeID, previousSceneID: priorSceneID)
        selectedWidgetID = nil
    }
    func redo() {
        NoteDraftModel.flushAll() // Note typing still on screen is written first (Task 1D).
        guard !NovaLock.shared.gatesSettings, var next = redoDocuments.popLast() else { return }
        next.ambiguousDisplayIDs.formUnion(document.ambiguousDisplayIDs)
        next.security = document.security
        let priorModeID = selectedModeID, priorSceneID = mode.selectedSceneID
        undoDocuments.append(document); restoring = true; document = next; restoring = false
        restoreSelection(previousModeID: priorModeID, previousSceneID: priorSceneID)
    }
    private func restoreSelection(previousModeID: UUID, previousSceneID: UUID) {
        selectedModeID = document.lastSelectedModeID.flatMap { id in document.modes.contains { $0.id == id } ? id : nil } ?? document.modes[0].id
        if let restoredDisplay = document.lastSelectedDisplayID,
           displays.isEmpty || displays.contains(where: { $0.id == restoredDisplay }) {
            selectedDisplayID = restoredDisplay
        } else if let first = displays.first { selectedDisplayID = first.id }
        selectedWidgetID = nil
        configureProviders()
        if previousModeID != selectedModeID { modeAutomation.manualModeSelection() }
        else if previousSceneID != mode.selectedSceneID { modeAutomation.manualSceneSelection() }
    }
    private func changed(previous: NovaDocument) {
        documentRevision &+= 1
        Localization.shared.preference = document.preferences.language
        if previous.preferences.language != document.preferences.language { NotificationRouter.shared.refreshCategories() }
        configureProviders()
        if previous.weather.enabled && !document.weather.enabled {
            weatherLocationRevision = UUID(); weatherLocationTask?.cancel(); weatherLocationLoading = false
        }
        if previous.prayer != document.prayer {
            let preferences = document.prayer
            let moved = !previous.prayer.sameLocation(as: preferences)
            if !preferences.enabled || !preferences.notchEnabled || moved {
                moments.remove(key: NotchMoment.Key.prayer)
            }
            if !preferences.trackingEnabled { moments.remove(key: Self.prayerUnmarkedKey) }
            if moved {
                // The previous place's times stay visible until the new place's times arrive.
                prayerTask?.cancel(); prayerStatus = nil; prayerFailures = 0; nextPrayerRetry = .distantPast
                prayerPlanRevision &+= 1
                prayerNotifier?.stop()
                refreshPrayer()
            } else { replanPrayer() }
        } else if previous.preferences.language != document.preferences.language, prayerNotifier != nil {
            replanPrayer()
        }
        guard !loadFailed else { return }
        saveTask?.cancel()
        // Do not overwrite a corrupt existing file before the user explicitly saves a change.
        let snapshot = document
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            do { try repository.save(snapshot) }
            catch { statusMessage = L("error.save") }
        }
    }
    func flush() {
        saveTask?.cancel()
        guard saveTask != nil, !loadFailed else { return }
        do { try repository.save(document) } catch { statusMessage = L("error.save") }
    }
    func startClock() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                now = Date()
                configureModeAutomation()
                refreshPrayerIfNeeded()
                checkPrayerMoments()
                // Wake on the next second or minute boundary so displayed time never lags.
                let current = Date().timeIntervalSince1970
                let step = clockFast ? 1.0 : 60.0
                let wait = max(0.05, (floor(current / step) + 1) * step - current + 0.01)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }
    private func configureModeAutomation() {
        modeAutomation.configure(preferences: document.automation,
            modeIDs: Set(document.modes.map(\.id)), modeID: selectedModeID,
            sceneIDs: mode.scenes.map(\.id), sceneID: mode.selectedSceneID, cycle: mode.sceneCycle)
    }
    private func configureProviders() {
        guard !stopped else { return }
        if !document.preferences.notchEnabled {
            moments.clear()
        }
        let connected = Set(displays.map(\.id))
        let widgets = mode.layouts.filter { connected.contains($0.key) }.values.flatMap(\.widgets)
        wallpapers.configure(id: sceneAppearance.wallpaperID, enabled: !backdropConsumers.isEmpty)
        let healthNames = Dictionary(uniqueKeysWithValues: document.healthEndpoints.filter(\.enabled).map { ($0.id, hasPrivateDisplay ? L("widget.health") : $0.name) })
        let activeHealthEndpoints = document.healthEndpoints.filter(\.enabled)
        let healthConfigurationChanged = activeHealthEndpoints != healthAlertEndpoints
        if healthConfigurationChanged {
            healthAlertEndpoints = activeHealthEndpoints
            healthNotifications.stop()
        }
        if healthNames != healthAlertNames || healthAlertPreferences != document.healthAlerts || healthConfigurationChanged {
            healthAlertRevision = UUID()
            healthAlertNames = healthNames; healthAlertPreferences = document.healthAlerts
            moments.removeAll { $0.key?.hasPrefix(NotchMoment.Key.healthPrefix) == true }
        }
        if !document.preferences.notchEnabled || !document.healthAlerts.notchEnabled {
            moments.removeAll { $0.key?.hasPrefix(NotchMoment.Key.healthPrefix) == true }
        }
        healthNotifications.configure(preferences: document.healthAlerts, endpointNames: healthNames)
        configureModeAutomation()
        routineNotifications.configure(preferences: document.routines, enabled: document.preferences)
        routines.configurePresentation(theme: mode.theme, accent: sceneAppearance.accent)
        routines.configure(document.routines, enabled: document.preferences)
        health.configure(document.healthEndpoints)
        configurePresentationSampling()
        notes.configure(ids: Set(widgets.filter { $0.kind == .note && $0.noteSource == .appleNotes }.compactMap(\.appleNoteID)))
        agents.configure(enabled: document.integrations.aiEnabled)
        // Native widgets (WidgetKit): a placed weather widget keeps the provider active too.
        weather.configure(document.weather, active: widgets.contains { $0.kind == .weather } || document.standby.playlist.contains { $0.layout == .weather }
                          || nativeWidgetPlaced(.weather))
    }
    func setMusicSource(_ source: MusicSource) { edit { $0.integrations.musicSource = source } }
    func connectMusic() { music.connect(source: document.integrations.musicSource) }
    func connectNotes() { notes.connect() }
    func updateIntegrations(_ preferences: IntegrationPreferences) { edit { $0.integrations = preferences } }
    func updateStandbyPreferences(_ preferences: StandbyPreferences) {
        guard (try? preferences.validate()) != nil else { return }
        edit({ $0.standby = preferences }, coalesce: true)
    }
    /// Slider drags coalesce into one undo step.
    func updateKeySoundPreferences(_ preferences: KeySoundPreferences) {
        guard (try? preferences.validate()) != nil, preferences != document.keySound else { return }
        edit({ $0.keySound = preferences }, coalesce: true)
    }
    func updateWeatherPreferences(_ preferences: WeatherPreferences) {
        guard (try? preferences.validate()) != nil else { weatherLocationStatus = L("weather.locationFailed"); return }
        edit { $0.weather = preferences }
    }
    func resolveWeatherLocation(city: String) {
        weatherLocationTask?.cancel(); weatherLocationRevision = UUID()
        let token = weatherLocationRevision, current = document.weather
        weatherLocationLoading = true; weatherLocationStatus = nil
        weatherLocationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let resolved = try await weatherLocationResolver.resolve(city: city, current: current)
                guard !Task.isCancelled, weatherLocationRevision == token else { return }
                var latest = document.weather
                latest.city = resolved.city; latest.latitude = resolved.latitude; latest.longitude = resolved.longitude
                latest.timeZoneIdentifier = resolved.timeZoneIdentifier
                updateWeatherPreferences(latest); weatherLocationLoading = false
            } catch {
                guard !Task.isCancelled, weatherLocationRevision == token else { return }
                weatherLocationLoading = false; weatherLocationStatus = L("weather.locationFailed")
            }
        }
    }
    func noteText(for widget: WidgetInstance, displayID: String? = nil) -> String {
        if hidesPrivateContent(on: displayID ?? selectedDisplayID) { return L("privacy.hidden") }
        guard widget.noteSource == .appleNotes else { return widget.text }
        guard let id = widget.appleNoteID, let snapshot = notes.snapshots[id] else {
            return L("provider.\(notes.status.rawValue)")
        }
        return snapshot.text.isEmpty ? snapshot.title : snapshot.text
    }
    private func observeAgents() {
        guard !stopped else { return }
        withObservationTracking { _ = agents.snapshots } onChange: {
            Task { @MainActor [weak self] in
                guard let self, !stopped else { return }
                let values = agents.snapshots
                if agentObserverStarted {
                    for snapshot in values {
                        guard let previous = agentStates[snapshot.id], previous != snapshot.state else { continue }
                        let key = NotchMoment.Key.ai(snapshot.id)
                        guard Date().timeIntervalSince(snapshot.activityUpdatedAt) < 60,
                              document.notch.agentNotices.notifies(from: previous, to: snapshot.state) else {
                            // Approval resolved or a new turn started: the session's notice is stale.
                            if AgentSessionGroups.needsUser(previous) || snapshot.state == .working { moments.remove(key: key) }
                            continue
                        }
                        // Mark, session and one detail line; a private notch keeps only the tool and the state.
                        // The AI moment is short (about 4 s), carries the tool's mark and replaces only this session's notice.
                        showNotice(AgentStyle.noticeDetail(snapshot, locale: locale), title: AgentStyle.headline(snapshot),
                                   symbol: "sparkles", kind: .ai, image: AgentStyle.mark(snapshot.provider),
                                   key: key, privateText: AgentStyle.privateNoticeDetail(snapshot))
                    }
                    let live = Set(values.map { NotchMoment.Key.ai($0.id) })
                    moments.removeAll { moment in
                        moment.key.map { $0.hasPrefix(NotchMoment.Key.aiPrefix) && !live.contains($0) } ?? false
                    }
                }
                agentStates = Dictionary(values.map { ($0.id, $0.state) }, uniquingKeysWith: { _, last in last })
                agentObserverStarted = !values.isEmpty
                observeAgents()
            }
        }
    }
    func exportAgentSetup() {
        // The user chooses a tool, not an unexplained directory. Keep the adapter at a stable application-owned path.
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("NovaMac/AgentSetup", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            agentSetupURL = try AgentSetupExporter.export(to: base)
            agentSetupStatus = L("ai.setupExported")
        } catch { agentSetupStatus = L("error.save") }
    }
    func installAgentSetup(tool: String) {
        if agentSetupURL == nil { exportAgentSetup() }
        guard let agentSetupURL else { return }
        do {
            _ = try AgentHookInstaller.install(tool: tool, setupFolder: agentSetupURL)
            var preferences = document.integrations; preferences.aiEnabled = true
            updateIntegrations(preferences)
            agentSetupStatus = L("ai.setupInstalled")
        } catch { agentSetupStatus = L("ai.setupFailed") }
    }
    func openAgentSetup() { if let agentSetupURL { NSWorkspace.shared.open(agentSetupURL) } }
    func updateRoutinePreferences(_ preferences: RoutinePreferences) {
        guard (try? preferences.validate()) != nil else { return }
        edit { $0.routines = preferences }
    }
    static func routineSymbol(_ kind: RoutineKind) -> String {
        switch kind { case .pomodoro, .focus: "timer"; case .eye: "eye"; case .breathing: "wind"; case .water: "drop" }
    }
    /// Settings preview: shows one alert in the chosen style without touching routine timers.
    func previewRoutineAlert(_ kind: RoutineKind, style: RoutineAlertStyle) {
        guard !stopped else { return }
        switch style {
        case .session, .card: routines.previewAlert(kind, style: style)
        case .notch:
            let key = kind == .eye ? "routine.eyeRest" : kind == .water ? "routine.waterReminder"
                : kind == .breathing ? "routine.breathingCompleted" : kind == .focus ? "focus.finished" : "routine.phase.shortBreak"
            showNotice(L(key), title: L("settings.routines"), symbol: Self.routineSymbol(kind), key: NotchMoment.Key.routine(kind))
        case .notification:
            _ = notifier
            Task { [weak self] in
                guard let self, !stopped else { return }
                await routineNotifications.preview(kind)
            }
        case .silent: break
        }
    }
    func requestRoutineNotificationPermission() {
        _ = notifier
        Task { [weak self] in
            guard let self, !stopped else { return }
            await routineNotifications.requestPermission()
            guard !stopped else { return }
            replanPrayer()
        }
    }
    @discardableResult private func acceptQuota(_ decision: QuotaDecision) -> Bool {
        switch decision {
        case .allowed: return true
        case .limitReached(let count): statusMessage = L("quota.limitReached") + " · " + count.formatted(.number.locale(locale)); return false
        case .invalidCount: statusMessage = L("error.save"); return false
        }
    }
    func chooseTemplateImport() {
        guard !templateLoading else { return }
        templateLoading = true; templateStatus = nil; pendingTemplate = nil
        templateTask = Task { [weak self] in
            guard let self else { return }
            defer { templateLoading = false }
            do {
                let template = try await LayoutTemplateIO.chooseImport()
                guard !Task.isCancelled, !stopped, let template else { return }
                guard acceptQuota(Capacity.canImport(template, into: document)) else { templateStatus = statusMessage; return }
                pendingTemplate = template
            } catch { templateStatus = L("template.invalid") }
        }
    }
    func cancelTemplateImport() { pendingTemplate = nil; templateStatus = nil }
    @discardableResult func importTemplate(_ template: LayoutTemplate, displayBindings: [String: String]) -> Bool {
        commitTemplate(template, displayBindings: displayBindings, storedIDs: [])
    }
    @discardableResult func importTemplate(_ template: LayoutTemplate, displayTargets: [String: TemplateDisplayTarget]) -> Bool {
        guard Set(displayTargets.keys) == Set(template.displaySlots) else { templateStatus = L("template.invalid"); return false }
        var bindings: [String: String] = [:], storedIDs = Set<String>()
        for (slot, target) in displayTargets {
            switch target {
            case .connected(let id): bindings[slot] = id
            case .stored:
                let id = "template-" + UUID().uuidString
                bindings[slot] = id; storedIDs.insert(id)
            }
        }
        return commitTemplate(template, displayBindings: bindings, storedIDs: storedIDs)
    }
    private func commitTemplate(_ template: LayoutTemplate, displayBindings: [String: String], storedIDs: Set<String>) -> Bool {
        guard acceptQuota(Capacity.canImport(template, into: document)) else { templateStatus = statusMessage; return false }
        guard displayBindings.values.allSatisfy({ id in displays.contains { $0.id == id } || storedIDs.contains(id) }) else { templateStatus = L("template.invalid"); return false }
        do {
            var imported = try template.instantiate(displayBindings: displayBindings)
            for index in imported.scenes.indices {
                for display in displays where imported.scenes[index].layouts[display.id] == nil {
                    imported.scenes[index].layouts[display.id] = freshInitialLayout()
                }
            }
            try imported.validate()
            var checked = document; checked.modes.append(imported); checked.lastSelectedModeID = imported.id; try checked.validate()
            // The repository byte limit must be checked before committing a large import to UI/undo.
            _ = try DocumentRepository.encodedDocument(checked)
            let candidate = checked
            guard edit({ $0 = candidate }, persistBeforeCommit: true) else { templateStatus = L("error.save"); return false }
            selectMode(imported.id)
            pendingTemplate = nil; templateStatus = L("template.imported")
            return true
        } catch { templateStatus = L("template.invalid"); return false }
    }
    func exportTemplate() {
        guard !templateLoading else { return }
        let snapshot = mode
        templateLoading = true; templateStatus = nil
        templateTask = Task { [weak self] in
            guard let self else { return }
            defer { templateLoading = false }
            do {
                let saved = try await LayoutTemplateIO.chooseExport(mode: snapshot)
                guard !Task.isCancelled, !stopped else { return }
                if saved { templateStatus = L("template.exported") }
            } catch { templateStatus = L("error.save") }
        }
    }
    @discardableResult func saveHealthEndpoint(_ endpoint: HealthEndpoint) -> Bool {
        guard (try? endpoint.validate()) != nil, !endpoint.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let index = document.healthEndpoints.firstIndex(where: { $0.id == endpoint.id }) {
            return edit { $0.healthEndpoints[index] = endpoint }
        } else {
            guard acceptQuota(Capacity.canAddEndpoint(in: document)) else { return false }
            return edit { $0.healthEndpoints.append(endpoint) }
        }
    }
    @discardableResult func saveHealthEndpointWithCredentials(_ endpoint: HealthEndpoint, replacementValues: [UUID: String]) async -> Bool {
        guard !savingHealthCredentials else { return false }
        savingHealthCredentials = true
        defer { savingHealthCredentials = false }
        let revision = documentRevision
        let original = document.healthEndpoints.first { $0.id == endpoint.id }
        let oldIDs = Set(original?.headers.map(\.id) ?? [])
        let newIDs = Set(endpoint.headers.map(\.id)).subtracting(oldIDs)
        let historyIDs = Set((undoDocuments + redoDocuments + [document]).flatMap { doc in
            doc.healthEndpoints.filter { $0.id == endpoint.id }.flatMap { $0.headers.map(\.id) }
        })
        guard !stopped, !Task.isCancelled, (try? endpoint.validate()) != nil,
              !endpoint.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Set(replacementValues.keys) == newIDs,
              newIDs.isDisjoint(with: historyIDs),
              replacementValues.values.allSatisfy({ (try? HealthHeaderValidation.validateValue($0)) != nil }) else {
            statusMessage = L("health.credentials.failed"); return false
        }
        if original == nil, !acceptQuota(Capacity.canAddEndpoint(in: document)) { return false }
        var written: [UUID] = []
        do {
            for id in newIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                try Task.checkCancellation()
                guard !stopped, revision == documentRevision else { throw CancellationError() }
                // Fresh references are never a replacement of an undo/history credential.
                written.append(id)
                try await healthCredentials.set(replacementValues[id]!, endpointID: endpoint.id, headerID: id)
            }
            try Task.checkCancellation()
            guard !stopped, revision == documentRevision,
                  original != nil || Capacity.canAddEndpoint(in: document).isAllowed else { throw CancellationError() }
            let saved = edit({ doc in
                if let index = doc.healthEndpoints.firstIndex(where: { $0.id == endpoint.id }) { doc.healthEndpoints[index] = endpoint }
                else { doc.healthEndpoints.append(endpoint) }
            }, persistBeforeCommit: true)
            guard saved else { throw DocumentError.invalid }
            statusMessage = L("health.credentials.saved"); return true
        } catch {
            let credentials = healthCredentials, ids = written, endpointID = endpoint.id
            await Task.detached { for id in ids { try? await credentials.delete(endpointID: endpointID, headerID: id) } }.value
            if !Task.isCancelled { statusMessage = L("health.credentials.failed") }
            return false
        }
    }
    func removeHealthEndpoint(_ id: UUID) { edit { $0.healthEndpoints.removeAll { $0.id == id } } }
    func updateHealthAlertPreferences(_ preferences: HealthAlertPreferences) { edit { $0.healthAlerts = preferences } }
    func requestHealthNotificationPermission() async {
        guard !stopped else { return }
        prepareHealthRouting()
        await healthNotifications.requestPermission()
    }
    private func prepareHealthRouting() {
        if let prepareNotificationRouting { prepareNotificationRouting() }
        else { _ = notifier }
    }
    func refreshHealth() { health.refresh() }
    func showNotice(_ message: String, title: String, symbol: String, kind: NotchMoment.Kind? = nil, image: String? = nil,
                    key: String? = nil, privateText: String? = nil) {
        guard !stopped, document.preferences.notchEnabled else { return }
        moments.enqueue(NotchMoment(kind: kind ?? .inferred(symbol: symbol), key: key, symbol: symbol, assetName: image,
                                    title: title, text: message, privateText: privateText))
    }
    func recordNotchEngagement(hovered: Bool = false, opened: Bool = false) {
        var next = notchEngagement
        next.record(hovered: hovered, opened: opened)
        if next != notchEngagement { notchEngagement = next }
    }
    /// Enqueues a fully described moment (HUD and device moments carry a level).
    func showMoment(_ moment: NotchMoment) {
        guard !stopped, document.preferences.notchEnabled else { return }
        moments.enqueue(moment)
    }
    func stopProviders() {
        healthAlertRevision = UUID(); healthNotifications.stop()
        wallpaperRequest = UUID(); backdropConsumers.removeAll(); wallpapers.stop()
        presentationConsumers.removeAll()
        stopped = true; clockTask?.cancel(); prayerTask?.cancel(); prayerLocationTask?.cancel(); moments.clear(); weatherLocationTask?.cancel(); templateTask?.cancel()
        weatherLocationRevision = UUID(); prayerPlanRevision &+= 1; prayerNotifier?.shutdownKeepingNativeRequests()
        modeAutomation.stop(); system.stop(); keepAwake.stop(); health.stop(); routines.stop(); routineNotifications.stop(); music.stop(); notes.stop(); agents.stop(); weather.stop()
    }
    func refreshProviders() {
        now = Date()
        if document.integrations.aiEnabled { codexLimits.refresh() }
        if document.prayer.enabled || document.modes.contains(where: { $0.layouts.values.contains(where: { $0.widgets.contains(where: { $0.kind == .prayer }) }) }) {
            refreshPrayer()
        }
    }
    var pomodoroActionKey: String {
        switch routines.pomodoro.timer.state {
        case .running: "timer.pause"
        case .paused: "timer.resume"
        default: "timer.start"
        }
    }

    func routineStatusKey(for kind: RoutineKind) -> String {
        if kind == .pomodoro { return "routine.phase." + routines.pomodoroPhase.rawValue }
        if kind == .focus {
            switch routines.focus.phase {
            case .running: return "routine.running"
            case .paused: return "routine.paused"
            case .finished: return "focus.finished"
            case .idle: return "routine.ready"
            }
        }
        let remaining: TimeInterval
        let initial: TimeInterval
        let running: Bool
        switch kind {
        case .eye:
            remaining = routines.eyeRemaining; initial = Double(document.routines.eyeIntervalMinutes * 60); running = routines.eyeRunning
        case .breathing:
            remaining = routines.breathingRemaining; initial = Double(document.routines.breathingDurationMinutes * 60); running = routines.breathingRunning
        case .water:
            remaining = routines.waterRemaining; initial = Double(document.routines.waterIntervalMinutes * 60); running = routines.waterRunning
        case .pomodoro, .focus: return "routine.phase." + routines.pomodoroPhase.rawValue
        }
        if !running { return abs(remaining - initial) > 0.5 ? "routine.paused" : "routine.ready" }
        switch kind {
        case .eye: return routines.eyeResting ? "routine.eyeRest" : "routine.nextRest"
        case .breathing: return routines.breathingInhaling ? "routine.inhale" : "routine.exhale"
        case .water: return "routine.waterReminder"
        case .pomodoro, .focus: return "routine.phase." + routines.pomodoroPhase.rawValue
        }
    }

    func summary(for kind: WidgetKind) -> String {
        switch kind {
        case .clock: return now.formatted(.dateTime.hour().minute().locale(locale))
        case .system:
            guard let snapshot = system.snapshot else { return L("status.loading") }
            let cpu = snapshot.cpuPercent.map { $0.formatted(.number.precision(.fractionLength(0)).locale(locale)) + "%" } ?? "—"
            let memory = Double(snapshot.usedMemoryBytes) / Double(max(1, snapshot.totalMemoryBytes)) * 100
            var value = "CPU " + cpu + "\nRAM " + memory.formatted(.number.precision(.fractionLength(0)).locale(locale)) + "%"
            if let battery = snapshot.batteryPercent { value += "\n" + L("system.battery") + " " + battery.formatted(.number.precision(.fractionLength(0)).locale(locale)) + "%" }
            return value
        case .health:
            let endpoints = document.healthEndpoints.filter(\.enabled)
            guard !endpoints.isEmpty else { return L("status.notConfigured") }
            return endpoints.prefix(4).map { endpoint in
                endpoint.name + " · " + L(health.states[endpoint.id]?.state.localizationKey ?? "health.state.unknown")
            }.joined(separator: "\n")
        case .pomodoro: return durationText(routines.pomodoroRemaining) + " · " + L("routine.phase.\(routines.pomodoroPhase.rawValue)")
        case .eye: return durationText(routines.eyeRemaining) + " · " + L(routineStatusKey(for: .eye))
        case .breathing: return durationText(routines.breathingRemaining) + " · " + L(routineStatusKey(for: .breathing))
        case .water: return durationText(routines.waterRemaining) + " · " + L(routineStatusKey(for: .water))
        case .note: return ""
        case .home: return HomeText.summary(SmartHomeStore.shared, locale: locale)
        case .music: return music.snapshot.map { $0.title + "\n" + $0.artist } ?? L("provider.\(music.status.rawValue)")
        case .ai:
            guard document.integrations.aiEnabled else { return L("provider.disconnected") }
            guard !agents.snapshots.isEmpty else { return L(agents.statusKey ?? "ai.status.notConnected") }
            // Visible sessions only, with their current state (closed ones are gone, stale ones read as ready).
            let visible = NotchLive.agentSessions(self)
            guard !visible.isEmpty else { return L("ai.state.idle") }
            return visible.prefix(3).map { $0.label + " · " + L("ai.state.\($0.effectiveState(at: now).rawValue)") }.joined(separator: "\n")
        case .weather:
            guard let value = weather.snapshot else { return L("weather.status.\(weather.status.rawValue)") }
            let temperature = document.weather.fahrenheit ? value.temperatureCelsius * 1.8 + 32 : value.temperatureCelsius
            return temperature.formatted(.number.precision(.fractionLength(0)).locale(locale)) + "° · " + document.weather.city
        case .prayer:
            let zone = prayerSchedules.first.flatMap { TimeZone(identifier: $0.timeZoneIdentifier) }
            guard let zone else { return prayerLoading ? L("status.loading") : (prayerStatus ?? L("status.notConfigured")) }
            let valid = prayerSchedules.filter { schedule in
                (try? schedule.validate()) != nil && (schedule.day == PrayerDay(date: now, timeZone: zone) || schedule.times.values.contains(where: { $0 > now && $0.timeIntervalSince(now) < 86_400 }))
            }
            let next = valid.flatMap { $0.times }.filter { $0.value > now }.min { $0.value < $1.value }
            guard let next else { return L("status.noData") }
            let formatter = DateFormatter(); formatter.locale = locale; formatter.timeZone = zone; formatter.dateFormat = "HH:mm"
            let minutes = max(0, Int(next.value.timeIntervalSince(now) / 60))
            return L("prayer.\(next.key.rawValue)") + "  " + formatter.string(from: next.value) + "\n" + document.prayer.placeName + " · " + String(minutes) + " " + L("unit.minutes")
        }
    }

    /// A new place is committed only after its prayer times load; until then the current place and times stay.
    func updatePrayerPreferences(_ preferences: PrayerPreferences) {
        guard (try? preferences.validate()) != nil else { prayerStatus = L("error.prayerSettings"); return }
        let current = document.prayer
        guard !preferences.sameLocation(as: current) else {
            prayerLocationTask?.cancel(); prayerLocationTask = nil
            edit { $0.prayer = preferences }; return
        }
        var target = preferences
        // Choosing a place for the first time is the intent to be reminded there.
        if !current.hasChosenLocation, !current.enabled { target.enabled = true }
        prayerLocationTask?.cancel()
        prayerLoading = true; prayerStatus = nil
        prayerLocationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let schedules = try await fetchPrayerSchedules(target)
                guard !Task.isCancelled else { return }
                prayerTask?.cancel()
                prayerSchedules = schedules; prayerSchedulesPlace = target
                prayerLoading = false; prayerFailures = 0; nextPrayerRetry = .distantPast
                savePrayerCache(schedules, preferences: target)
                prayerLocationTask = nil
                // Later toggles made while loading are kept; only the place comes from the request.
                var latest = document.prayer
                latest.city = target.city; latest.country = target.country; latest.timeZoneIdentifier = target.timeZoneIdentifier
                latest.latitude = target.latitude; latest.longitude = target.longitude; latest.displayName = target.displayName
                if target.enabled { latest.enabled = true }
                edit { $0.prayer = latest }
            } catch {
                guard !Task.isCancelled else { return }
                prayerLocationTask = nil
                prayerLoading = false; prayerStatus = L("status.noData")
            }
        }
    }

    // MARK: Prayer log

    static let prayerUnmarkedKey = "prayer.unmarked"

    /// The day whose rows the notch shows: the schedule whose fajr has passed (isha after midnight stays on its day).
    var activePrayerSchedule: PrayerSchedule? {
        let valid = prayerSchedules.filter { (try? $0.validate()) != nil }
            .sorted { ($0.times[.fajr] ?? .distantPast) < ($1.times[.fajr] ?? .distantPast) }
        return valid.last { ($0.times[.fajr] ?? .distantFuture) <= now } ?? valid.first
    }

    var prayerTrackingEnabled: Bool { document.prayer.trackingEnabled }

    func prayerMark(_ prayer: Prayer, on day: PrayerDay) -> PrayerMark? { prayerLog.mark(day: day, prayer: prayer) }

    /// Steps a past or current prayer's mark: none → prayed → qada → missed → none.
    func cyclePrayerMark(_ prayer: Prayer, in schedule: PrayerSchedule) {
        guard prayerTrackingEnabled, let time = schedule.times[prayer], time <= Date() else { return }
        prayerLog.cycle(day: schedule.day, prayer: prayer, at: Date())
        if prayerLog.mark(day: schedule.day, prayer: prayer) != nil { moments.remove(key: Self.prayerUnmarkedKey) }
        savePrayerLog(today: schedule.day)
        prayerMarkChanged(prayer, on: schedule.day) // Prayer follow-up (1C)
    }

    func setPrayerMark(_ mark: PrayerMark?, prayer: Prayer, in schedule: PrayerSchedule) {
        guard prayerTrackingEnabled, let time = schedule.times[prayer], time <= Date() else { return }
        prayerLog.set(mark, day: schedule.day, prayer: prayer, at: Date())
        if mark != nil { moments.remove(key: Self.prayerUnmarkedKey) }
        savePrayerLog(today: schedule.day)
        prayerMarkChanged(prayer, on: schedule.day) // Prayer follow-up (1C)
    }

    private func loadPrayerLog() {
        let file = PrayerLogFile(url: repository.url.deletingLastPathComponent().appendingPathComponent("prayer-log.json"))
        prayerLogFile = file
        do { prayerLog = try file.load() }
        catch {
            // Never overwrite an unreadable log; marks made this session stay in memory.
            prayerLogReadable = false
        }
    }

    private func savePrayerLog(today: PrayerDay) {
        guard let prayerLogFile, prayerLogReadable else { return }
        do { try prayerLogFile.save(prayerLog, today: today) } catch { statusMessage = L("error.save") }
    }

    /// Minute tick: "<prayer> time has begun" when a prayer arrives, and one quiet nudge when its window closes unmarked.
    private func checkPrayerMoments() {
        let preferences = document.prayer
        guard !stopped, preferences.enabled || preferences.trackingEnabled else { return }
        let events = PrayerMoments.due(schedules: prayerSchedules, log: prayerLog, now: Date(),
                                       arrivals: preferences.enabled && preferences.notchEnabled, tracking: preferences.trackingEnabled)
        for event in events where prayerMomentsShown.insert(event.id).inserted {
            switch event {
            case let .arrived(prayer, _):
                showNotice(String(format: L("prayer.arrived"), L("prayer.\(prayer.rawValue)")), title: L("widget.prayer"),
                           symbol: PrayerTimeline.symbol(prayer), key: NotchMoment.Key.prayer)
            case let .unmarked(prayer, _):
                showNotice(String(format: L("prayer.unmarked"), L("prayer.\(prayer.rawValue)")), title: L("widget.prayer"),
                           symbol: "checkmark.circle", key: Self.prayerUnmarkedKey, privateText: L("widget.prayer"))
            }
        }
        // Only the loaded days can still fire; older ids are dropped.
        let days = Set(prayerSchedules.map(\.day.logKey))
        prayerMomentsShown = prayerMomentsShown.filter { id in days.contains { id.contains("|" + $0 + "|") } }
    }

    private var notifier: PrayerNotificationCoordinator {
        if let prayerNotifier { return prayerNotifier }
        let value = PrayerNotificationCoordinator()
        value.onNotchAlert = { [weak self] reminder in
            guard let self else { return }
            // Prayer follow-up (1C): "Asr · 20 min left" while the prayer is still unmarked.
            if reminder.kind == .followUp {
                showNotice(PrayerNotificationCoordinator.followUpText(reminder), title: L("prayer.followUp.title"),
                           symbol: PrayerTimeline.symbol(reminder.prayer), key: NotchMoment.Key.prayer)
                return
            }
            let minutes = document.prayer.rules[reminder.prayer]?.minutesBefore ?? 0
            let lead = minutes == 0 ? L("prayer.onTime")
                : minutes.formatted(.number.locale(locale)) + " " + L("prayer.minutes") + " · " + L("prayer.upcoming")
            showNotice(L("prayer.\(reminder.prayer.rawValue)") + " · " + lead, title: L("widget.prayer"),
                       symbol: PrayerTimeline.symbol(reminder.prayer), key: NotchMoment.Key.prayer)
        }
        value.onPermissionStatus = { [weak self] granted in
            if !granted { self?.prayerStatus = L("status.notificationDenied") }
        }
        value.onPermissionState = { [weak self] key in
            guard let self else { return }
            if let key { prayerStatus = L(key) }
            else if prayerStatus == L("status.notificationDenied") || prayerStatus == L("routine.permission.notRequested") {
                prayerStatus = nil
            }
        }
        prayerNotifier = value
        // Set last: answers that launched Nova are replayed as soon as this is set.
        value.onResponse = { [weak self] action, info in self?.handlePrayerNotificationAction(action, info: info) }
        return value
    }
    private func replanPrayer() {
        if !pendingPrayedAnswers.isEmpty, !prayerSchedules.isEmpty {
            let answers = pendingPrayedAnswers; pendingPrayedAnswers = []
            for info in answers { handlePrayerNotificationAction(NotificationRouter.Action.prayed, info: info) }
        }
        let schedules = prayerSchedules, preferences = document.prayer, log = prayerLog
        prayerPlanRevision &+= 1
        let token = prayerPlanRevision
        Task { [weak self] in
            guard let self, prayerPlanRevision == token else { return }
            await notifier.replace(schedules: schedules, preferences: preferences, log: log)
        }
    }

    // MARK: Prayer follow-up (1C)

    /// A mark removes the prayer's follow-up at once; clearing it plans the follow-up again.
    private func prayerMarkChanged(_ prayer: Prayer, on day: PrayerDay) {
        if prayerLog.mark(day: day, prayer: prayer) != nil { prayerNotifier?.cancelFollowUp(prayer: prayer, day: day) }
        if document.prayer.enabled { replanPrayer() }
    }

    /// "Prayed" marks the prayer (only with tracking on and once its time has come); "snooze" reminds again later in the window.
    private func handlePrayerNotificationAction(_ action: String, info: [String: String]) {
        guard let prayer = info["novaPrayer"].flatMap(Prayer.init(rawValue:)),
              let day = info["novaPrayerDay"].flatMap(PrayerDay.init(logKey:)) else { return }
        switch action {
        case NotificationRouter.Action.prayed:
            // An answer that launched Nova can arrive before the times load; it is applied once they do.
            guard !prayerSchedules.isEmpty else {
                if pendingPrayedAnswers.count < 20 { pendingPrayedAnswers.append(info) }
                return
            }
            if let schedule = prayerSchedules.first(where: { $0.day == day }), prayerMark(prayer, on: day) == nil {
                setPrayerMark(.prayed, prayer: prayer, in: schedule)
            }
            // Without a mark (tracking off, or before the prayer time) the follow-up stays planned.
            if prayerMark(prayer, on: day) != nil { prayerNotifier?.cancelFollowUp(prayer: prayer, day: day) }
        case NotificationRouter.Action.snooze:
            guard prayerMark(prayer, on: day) == nil else { return }
            Task { [weak self] in await self?.notifier.snooze(prayer: prayer, day: day) }
        default: break
        }
    }
    func refreshPrayer() {
        prayerTask?.cancel()
        let preferences = document.prayer
        guard (try? preferences.validate()) != nil else { prayerStatus = L("error.prayerSettings"); return }
        prayerLoading = true; prayerStatus = nil
        prayerTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                if let cached = loadPrayerCache(preferences), cacheCoversNextDay(cached) {
                    guard !Task.isCancelled else { return }
                    prayerSchedules = cached; prayerSchedulesPlace = preferences
                    prayerLoading = false; prayerFailures = 0; replanPrayer(); return
                }
                let schedules = try await fetchPrayerSchedules(preferences)
                guard !Task.isCancelled else { return }
                prayerSchedules = schedules; prayerSchedulesPlace = preferences; prayerLoading = false; prayerStatus = nil
                prayerFailures = 0
                savePrayerCache(prayerSchedules, preferences: preferences)
                replanPrayer()
            } catch {
                guard !Task.isCancelled else { return }
                prayerLoading = false; prayerStatus = L("status.noData")
                // Times of another place are never shown under this place's name.
                if let place = prayerSchedulesPlace, !place.sameLocation(as: preferences) { prayerSchedules = []; prayerSchedulesPlace = nil }
                prayerFailures = min(6, prayerFailures + 1)
                nextPrayerRetry = Date().addingTimeInterval(min(3600, 60 * pow(2, Double(prayerFailures - 1))))
                PrayerCoordinateBackfill.run(store: self, preferences: preferences)
            }
        }
    }
    /// Today and tomorrow in the location's own time zone.
    private func fetchPrayerSchedules(_ preferences: PrayerPreferences) async throws -> [PrayerSchedule] {
        let initialZone = TimeZone(identifier: preferences.timeZoneIdentifier ?? prayerSchedules.first?.timeZoneIdentifier ?? "UTC") ?? .gmt
        var day = PrayerDay(date: Date(), timeZone: initialZone)
        var current = try await prayerClient.fetch(day: day, preferences: preferences)
        try Task.checkCancellation()
        guard let zone = TimeZone(identifier: current.timeZoneIdentifier) else { throw PrayerError.invalidTimeZone }
        let actualDay = PrayerDay(date: Date(), timeZone: zone)
        if day != actualDay { day = actualDay; current = try await prayerClient.fetch(day: day, preferences: preferences) }
        let next = try await prayerClient.fetch(day: day.adding(days: 1), preferences: preferences)
        try Task.checkCancellation()
        // Prayer follow-up (1C): after midnight yesterday's isha window stays open until today's fajr.
        let previousDay = day.adding(days: -1)
        if let place = prayerSchedulesPlace, place.sameLocation(as: preferences),
           let yesterday = prayerSchedules.first(where: { $0.day == previousDay && $0.timeZoneIdentifier == current.timeZoneIdentifier }) {
            return [yesterday, current, next]
        }
        return [current, next]
    }
    private func cacheURL(_ preferences: PrayerPreferences) -> URL {
        // v2: coordinates and the Diyanet method are part of the answer.
        var key = "v2|" + preferences.city.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() + "|" + preferences.country.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let latitude = preferences.latitude, let longitude = preferences.longitude { key += String(format: "|%.4f|%.4f", latitude, longitude) }
        key += "|" + (preferences.timeZoneIdentifier ?? "")
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return repository.url.deletingLastPathComponent().appendingPathComponent("PrayerCache/\(digest).json")
    }
    private func loadPrayerCache(_ preferences: PrayerPreferences) -> [PrayerSchedule]? {
        guard let data = try? Data(contentsOf: cacheURL(preferences)), data.count < 2_000_000,
              let schedules = try? JSONDecoder().decode([PrayerSchedule].self, from: data),
              !schedules.isEmpty, schedules.count <= 3,
              schedules.allSatisfy({ (try? $0.validate()) != nil && (preferences.timeZoneIdentifier == nil || $0.timeZoneIdentifier == preferences.timeZoneIdentifier) }) else { return nil }
        return schedules
    }
    private func savePrayerCache(_ schedules: [PrayerSchedule], preferences: PrayerPreferences) {
        let url = cacheURL(preferences)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(schedules).write(to: url, options: .atomic)
        } catch { /* Valid current data remains usable when the cache cannot be written. */ }
    }
    private func cacheCoversNextDay(_ schedules: [PrayerSchedule]) -> Bool {
        guard let first = schedules.first, let zone = TimeZone(identifier: first.timeZoneIdentifier) else { return false }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let day = PrayerDay(date: Date(), timeZone: zone)
        let next = PrayerDay(date: calendar.date(byAdding: .day, value: 1, to: Date())!, timeZone: zone)
        return schedules.contains(where: { $0.day == day }) && schedules.contains(where: { $0.day == next })
    }
    private func refreshPrayerIfNeeded() {
        let required = document.prayer.enabled || document.modes.contains { $0.layouts.values.contains { $0.widgets.contains { $0.kind == .prayer } } }
            || (nativeWidgetPlaced(.prayer) && document.prayer.hasChosenLocation) // Native widgets (WidgetKit)
        guard required, !prayerLoading, Date() >= nextPrayerRetry, !cacheCoversNextDay(prayerSchedules) else { return }
        refreshPrayer()
    }
    private func durationText(_ remaining: TimeInterval) -> String {
        let value = max(0, Int(remaining.rounded(.up)))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}

extension HealthState {
    var localizationKey: String {
        switch self {
        case .unknown: "health.state.unknown"
        case .healthy: "health.state.healthy"
        case .down: "health.state.down"
        case .paused: "health.state.paused"
        case .networkUnavailable: "health.state.networkUnavailable"
        case .credentialsUnavailable: "health.state.credentialsUnavailable"
        case .connectionBlocked: "health.state.connectionBlocked"
        }
    }
}
