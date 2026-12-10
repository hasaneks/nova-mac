import AppKit
import Observation

enum LauncherSection: Hashable {
    case result, nova, apps, files

    @MainActor var title: String {
        switch self {
        case .result: L("launcher.section.result")
        case .nova: "Nova"
        case .apps: L("launcher.section.apps")
        case .files: L("launcher.section.files")
        }
    }
}

struct LauncherItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case app(String)
        case file(URL)
        /// Calculator and conversion results; ⏎ copies the text.
        case copy(String)
        case action(LauncherNovaAction)
    }
    let id: String
    let section: LauncherSection
    let kind: Kind
    let title: String
    var subtitle: String?
    /// SF Symbol for rows without a file icon.
    var symbol: String?
    /// A short trailing tag ("Mod") or state glyph.
    var trailing: String?
    var trailingSymbol: String?

    /// What VoiceOver reads for the row, in the list and when the selection moves.
    var accessibilityLabel: String {
        [title, subtitle, trailing].compactMap { $0 }.joined(separator: ", ")
    }

    var canReveal: Bool {
        switch kind { case .app, .file: true; default: false }
    }
}

/// Launcher state: the query, the ranked rows and the selection. Typing re-ranks local sources at once;
/// files follow from Spotlight after a short pause.
@MainActor @Observable final class LauncherModel {
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            // Typing again cancels a pending copy dismissal.
            copiedID = nil
            copyDismissal?.cancel()
            copyDismissal = nil
            recompute(resetSelection: true)
            if !previewOnly { fileSearch.search(query) }
        }
    }
    private(set) var items: [LauncherItem] = []
    var selection = 0
    private(set) var copiedID: String?
    /// Bumped to move keyboard focus into the field.
    private(set) var focusRequest = 0
    @ObservationIgnored weak var store: AppStore?
    @ObservationIgnored let appIndex = LauncherAppIndex()
    @ObservationIgnored private let fileSearch = LauncherFileSearch()
    @ObservationIgnored private var fileResults: [URL] = []
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    @ObservationIgnored var onDismiss: (() -> Void)?
    @ObservationIgnored var previewOnly = false
    @ObservationIgnored private var copyDismissal: Task<Void, Never>?

    static let appLimit = 6
    static let actionLimit = 4
    static let fileLimit = 12

    init(store: AppStore?) {
        self.store = store
        fileSearch.onResults = { [weak self] text, urls in
            guard let self, text == self.query.trimmingCharacters(in: .whitespaces) else { return }
            self.fileResults = urls
            self.recompute(resetSelection: false)
        }
    }

    /// A fresh, empty launcher; the app list refreshes if it is stale.
    func prepareForOpen() {
        copiedID = nil
        copyDismissal?.cancel()
        copyDismissal = nil
        fileResults = []
        query = ""
        selection = 0
        focusRequest &+= 1
        appIndex.refreshIfNeeded { [weak self] in self?.recompute(resetSelection: false) }
    }

    /// Stops Spotlight; nothing runs while the launcher is closed.
    func didClose() {
        fileSearch.stop()
        fileResults = []
        icons.removeAll()
    }

    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        selection = (selection + delta + items.count) % items.count
        // Keyboard focus stays in the field, so VoiceOver hears the new row through an announcement.
        guard !previewOnly, let item = selectedItem else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: item.accessibilityLabel,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    var selectedItem: LauncherItem? { items.indices.contains(selection) ? items[selection] : nil }

    func activate(reveal: Bool) {
        guard let item = selectedItem else { return }
        switch item.kind {
        case .app(let path):
            let url = URL(fileURLWithPath: path)
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            else { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
            onDismiss?()
        case .file(let url):
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
            onDismiss?()
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copiedID = item.id
            // A brief check mark confirms the copy before the launcher closes.
            copyDismissal?.cancel()
            copyDismissal = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let self, self.copiedID == item.id else { return }
                self.copyDismissal = nil
                self.onDismiss?()
            }
        case .action(let action):
            onDismiss?()
            // After the panel gives up key status, so actions that focus other windows keep it.
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.perform(action) } }
        }
    }

    func icon(for item: LauncherItem) -> NSImage? {
        let path: String
        switch item.kind {
        case .app(let value): path = value
        case .file(let url): path = url.path
        default: return nil
        }
        if let cached = icons[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }

    // MARK: Ranking

    func recompute(resetSelection: Bool) {
        let previousID = selectedItem?.id
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { items = []; selection = 0; return }
        let locale = store?.locale ?? Localization.shared.locale
        var result: [LauncherItem] = []
        if let value = LauncherCalculator.evaluate(text, locale: locale) {
            let formatted = LauncherCalculator.format(value, locale: locale)
            result.append(LauncherItem(id: "result", section: .result, kind: .copy(formatted), title: formatted,
                                       subtitle: text, symbol: "equal"))
        } else if let conversion = LauncherUnits.parse(text, locale: locale) {
            let language = Localization.shared.code
            let formatted = LauncherCalculator.format(conversion.result, locale: locale, significantDigits: 6)
            let source = LauncherCalculator.format(conversion.value, locale: locale, significantDigits: 6)
            result.append(LauncherItem(id: "result", section: .result, kind: .copy(formatted),
                                       title: formatted + " " + LauncherUnits.symbol(for: conversion.to, language: language),
                                       subtitle: source + " " + LauncherUnits.symbol(for: conversion.from, language: language),
                                       symbol: "arrow.left.arrow.right"))
        }

        let rankedApps = appIndex.apps.compactMap { app in
            LauncherRanking.score(query: text, title: app.name, keywords: app.fileName == app.name ? [] : [app.fileName]).map { ($0, app) }
        }
        .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.name.count < $1.1.name.count }
        .prefix(Self.appLimit)
        let apps = rankedApps.map { LauncherItem(id: "app:" + $0.1.path, section: .apps, kind: .app($0.1.path), title: $0.1.name) }

        let candidates = actionCandidates()
        let matched = LauncherActionMatcher.scoredMatches(text, in: candidates, limit: Self.actionLimit)
        let actions = matched.map { actionItem($0.candidate) }

        // Nova commands lead when they match better than the best app ("bekleme" before "Bear").
        let bestApp = rankedApps.first?.0 ?? Int.min
        let bestAction = matched.first?.score ?? Int.min
        result += bestAction > bestApp ? actions + apps : apps + actions

        let appPaths = Set(apps.compactMap { if case .app(let path) = $0.kind { path } else { nil } })
        result += fileResults
            .filter { !appPaths.contains($0.path) && LauncherRanking.score(query: text, candidate: $0.lastPathComponent) != nil }
            .prefix(Self.fileLimit)
            .map { url in
                LauncherItem(id: "file:" + url.path, section: .files, kind: .file(url), title: url.lastPathComponent,
                             subtitle: Self.abbreviatedFolder(url))
            }

        // Rows group by section in display order.
        var order: [LauncherSection] = []
        for item in result where !order.contains(item.section) { order.append(item.section) }
        items = order.flatMap { section in result.filter { $0.section == section } }
        if !resetSelection, let previousID, let index = items.firstIndex(where: { $0.id == previousID }) {
            selection = index
        } else {
            selection = 0
        }
    }

    static func abbreviatedFolder(_ url: URL) -> String {
        let folder = url.deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder
    }

    // MARK: Nova actions

    private func actionCandidates() -> [LauncherActionCandidate] {
        guard let store else { return [] }
        var list = [LauncherActionCandidate(action: .keepAwake, title: L("keepAwake.title"))]
        if store.document.standby.enabled { list.insert(.init(action: .standby, title: L("standby.title")), at: 0) }
        let preferences = store.document.preferences
        if preferences.pomodoroEnabled { list.append(.init(action: .pomodoro, title: L("widget.pomodoro"))) }
        if preferences.eyeEnabled { list.append(.init(action: .eye, title: L("widget.eye"))) }
        if preferences.breathingEnabled { list.append(.init(action: .breathing, title: L("widget.breathing"))) }
        if preferences.waterEnabled { list.append(.init(action: .water, title: L("widget.water"))) }
        for mode in store.document.modes where mode.id != store.selectedModeID {
            list.append(.init(action: .mode(mode.id), title: mode.nameKey.map { L($0) } ?? mode.name))
        }
        list.append(.init(action: .studio, title: L("studio.title")))
        if store.canFocusNotch { list.append(.init(action: .focusNotch, title: L("notch.focus"))) }
        return list
    }

    private func actionItem(_ candidate: LauncherActionCandidate) -> LauncherItem {
        var item = LauncherItem(id: "action:" + String(describing: candidate.action), section: .nova,
                                kind: .action(candidate.action), title: candidate.title)
        let routines = store?.routines
        func running(_ value: Bool?) -> String { value == true ? "pause.fill" : "play.fill" }
        switch candidate.action {
        case .standby: item.symbol = "clock"
        case .keepAwake:
            let active = store?.keepAwake.isActive == true
            item.symbol = active ? "cup.and.saucer.fill" : "cup.and.saucer"
            item.trailing = active ? L("keepAwake.stop") : L("keepAwake.indefinite")
        case .pomodoro: item.symbol = "timer"; item.trailingSymbol = running(routines?.pomodoroRunning)
        case .eye: item.symbol = "eye"; item.trailingSymbol = running(routines?.eyeRunning)
        case .breathing: item.symbol = "wind"; item.trailingSymbol = running(routines?.breathingRunning)
        case .water: item.symbol = "drop"; item.trailingSymbol = running(routines?.waterRunning)
        case .mode: item.symbol = "square.stack"; item.trailing = L("automation.mode")
        case .studio: item.symbol = "square.grid.2x2"
        case .focusNotch: item.symbol = "capsule"
        }
        return item
    }

    private func perform(_ action: LauncherNovaAction) {
        guard let store else { return }
        switch action {
        case .standby: AppRuntime.shared.toggleStandby()
        case .keepAwake:
            if store.keepAwake.isActive { store.keepAwake.stop() } else { store.keepAwake.start(.indefinite) }
        case .pomodoro: store.routines.togglePomodoro()
        case .eye: store.routines.toggleEye()
        case .breathing: store.routines.toggleBreathing()
        case .water: store.routines.toggleWater()
        case .mode(let id): store.selectMode(id)
        case .studio: AppRuntime.shared.showStudio()
        case .focusNotch: AppRuntime.shared.focusNotch()
        }
    }

    // MARK: Layout

    static let rowHeight: CGFloat = 40
    static let headerHeight: CGFloat = 24
    static let fieldHeight: CGFloat = 50
    static let maxListHeight: CGFloat = 372
    static let listPadding: CGFloat = 8

    /// The rows' natural height, before the scroll cap.
    var listContentHeight: CGFloat {
        guard !items.isEmpty else { return 0 }
        let sections = Set(items.map(\.section)).count
        return CGFloat(items.count) * Self.rowHeight + CGFloat(sections) * Self.headerHeight
    }

    /// The drawn surface below the camera band: field, and the results when there are any.
    var bodyHeight: CGFloat {
        Self.fieldHeight + (items.isEmpty ? 0 : min(listContentHeight, Self.maxListHeight) + 2 * Self.listPadding + 1)
    }

    #if DEBUG
    func galleryFixture(query: String, files: [URL]) {
        previewOnly = true
        fileResults = files
        self.query = query
        recompute(resetSelection: true)
    }
    #endif
}
