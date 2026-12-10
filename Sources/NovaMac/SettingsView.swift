import SwiftUI
import AppKit

/// Opens Settings on a page from any surface (menu bar panel, notch). Pages are named by their raw value.
@MainActor @Observable final class SettingsRouter {
    static let shared = SettingsRouter()
    static let storage = "storage"
    static let apps = "apps"
    var requested: String?
    /// Set by a view inside the app's scenes, which owns `openSettings`.
    @ObservationIgnored var openSettings: (() -> Void)?

    func open(_ page: String) {
        requested = page
        openSettings?()
        NSApp.activate()
    }
}

/// Sidebar groups: what Nova is, where it shows, what it does, what it connects to, and who may see it.
private enum SettingsGroup: String, CaseIterable, Identifiable {
    case basics, surfaces, features, connections, privacy
    var id: String { rawValue }
    var key: String { "settings.group.\(rawValue)" }
    var sections: [SettingsSection] { SettingsSection.allCases.filter { $0.group == self } }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general, displays, templates
    case notch, widgets, standby
    case todo, prayer, routines, health, keySound, storage, apps
    case integrations, home, automation
    case permissions, security
    var id: String { rawValue }
    var group: SettingsGroup {
        switch self {
        case .general, .displays, .templates: .basics
        case .notch, .widgets, .standby: .surfaces
        case .todo, .prayer, .routines, .health, .keySound, .storage, .apps: .features
        case .integrations, .home, .automation: .connections
        case .permissions, .security: .privacy
        }
    }
    var key: String {
        switch self {
        case .general: "settings.general"
        case .standby: "standby.title"
        case .widgets: "settings.widgets"
        case .routines: "settings.routines"
        case .health: "widget.health"
        case .prayer: "widget.prayer"
        case .integrations: "settings.integrations"
        case .notch: "surface.notch"
        case .keySound: "keySound.title"
        case .displays: "settings.displays"
        case .automation: "automation.title"
        case .home: "notch.content.home"
        case .security: "lock.title"
        case .templates: "template.title"
        case .todo: "todo.title"
        case .permissions: "settings.permissions"
        case .storage: "storage.title"
        case .apps: "apps.title"
        }
    }
    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .standby: "moon.zzz"
        case .widgets: "square.grid.2x2"
        case .routines: "timer"
        case .health: "waveform.path.ecg"
        case .prayer: "moon.stars"
        case .integrations: "link"
        case .notch: "capsule"
        case .keySound: "keyboard"
        case .displays: "display.2"
        case .automation: "arrow.triangle.branch"
        case .home: "house.fill"
        case .security: "lock"
        case .templates: "square.stack"
        case .todo: "checklist"
        case .permissions: "hand.raised"
        case .storage: "internaldrive"
        case .apps: "xmark.bin"
        }
    }
    var color: Color {
        switch self {
        case .general, .displays, .templates: .gray
        case .notch: .indigo
        case .widgets: .blue
        case .standby: .purple
        case .todo: .orange
        case .prayer: .teal
        case .routines: .red
        case .health: .green
        case .keySound: .brown
        case .integrations: .pink
        case .automation: .cyan
        case .home: .orange
        case .permissions: .blue
        case .security: .gray
        case .storage: .gray
        case .apps: .red
        }
    }
    /// Labels of the page's controls, so search finds "hover" under Notch.
    var searchKeys: [String] {
        switch self {
        case .general: ["settings.language", "appearance.theme", "settings.launchAtLogin", "settings.surfaces", "settings.notifications", "menuBar.separator.title", "onboarding.restart"]
        case .displays: ["display.binding.title", "display.binding.source", "display.binding.target"]
        case .templates: ["template.import", "template.export", "template.apply"]
        case .notch: ["notch.modules", "notch.behavior", "notch.clickAction", "notch.hoverAction", "notch.hoverDelay", "notch.gestures", "notch.haptics", "notch.hideInFullScreen", "notch.hideSensitiveData", "notch.tabBar", "notch.additionalDisplays", "notch.downloadActivity", "launcher.title"]
        case .widgets: ["widget.preview", "widget.add", "surface.desktop"]
        case .standby: ["standby.trigger", "standby.idleMinutes", "standby.pages", "standby.clockFace", "standby.night", "standby.keepAwake", "standby.shortcut"]
        case .todo: ["todo.placeholder", "todo.notifications", "todo.hideCompleted", "todo.snooze"]
        case .prayer: ["prayer.location", "prayer.city", "prayer.reminders", "prayer.leadTime", "prayer.channels", "prayer.followUp", "prayer.times"]
        case .routines: ["widget.pomodoro", "widget.eye", "widget.breathing", "widget.water", "routine.alertStyle", "routine.deferTyping", "routine.quietHours", "routine.snooze"]
        case .health: ["health.endpoints", "health.add", "health.url"]
        case .keySound: ["keySound.pack", "keySound.volume", "keySound.rules", "keySound.muteCalls"]
        case .integrations: ["widget.ai", "widget.music", "widget.weather", "notes.appleNotes", "ai.setup", "music.source"]
        case .home: ["home.connections", "home.add", "home.favorites", "home.addFavorite", "home.scan.manual", "home.privateMode"] + SmartHomeProviderID.allCases.map(\.displayNameKey)
        case .automation: ["automation.rules", "automation.schedule", "automation.battery", "automation.sceneCycle"]
        case .permissions: PermissionKind.offered.map(\.titleKey)
        case .security: ["lock.lockNow", "lock.curtain", "lock.protects", "lock.relock"]
        case .storage: ["storage.reclaimable"] + CleanupCategory.allCases.map { "storage.category." + $0.rawValue }
        case .apps: ["apps.search", "apps.leftovers", "apps.moveToTrash", "apps.fullDiskAccess"]
        }
    }
}

/// On, off, or waiting for something (a permission, a setup step).
private enum SettingsStatus { case on, off, attention }

struct NovaSettingsView: View {
    @Bindable var store: AppStore
    @State private var selection: SettingsSection? = .general
    @State private var searchText = ""
    @State private var menuBarSeparator = MenuBarSeparator.shared.isEnabled
    @FocusState private var searchFocused: Bool
    @Namespace private var sidebarSelection

    init(store: AppStore, initialSection: String? = nil) {
        self.store = store
        _selection = State(initialValue: initialSection.flatMap(SettingsSection.init(rawValue:)) ?? .general)
    }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    private var accent: Color { store.sceneAppearance.accent.color }
    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 236)
            Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1).ignoresSafeArea()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        // Flattened into one layer before fading, so the faint backdrop is not composited gradient by gradient.
        .background { NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance).drawingGroup().opacity(0.3).ignoresSafeArea() }
        .novaWindowChrome()
        .frame(minWidth: 880, idealWidth: 1080, minHeight: 660, idealHeight: 740)
        .environment(\.locale, store.locale).tint(accent).toggleStyle(.nova)
        .preferredColorScheme(store.mode.theme == .dark ? .dark : store.mode.theme == .system ? nil : .light)
        // Settings never draws the scene wallpaper: ask only for the presentation sampling its pages show.
        .novaBackdropDemand(store: store, presentation: settingsPresentationDemand, backdrop: false)
        .onChange(of: SettingsRouter.shared.requested, initial: true) { _, page in
            guard let page, let section = SettingsSection(rawValue: page) else { return }
            select(section)
            SettingsRouter.shared.requested = nil
        }
        .onChange(of: searchText) { _, query in
            // The first hit opens at once, so typing lands on the page.
            let results = searchIndex.search(query)
            if let first = results.first, !results.contains(selection ?? .general) { select(first) }
        }
    }

    // MARK: Sidebar

    /// Traffic lights sit on the sidebar's own surface (like System Settings); the logo follows below them.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 40)
            HStack(spacing: 10) {
                NovaLogo(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "Nova").font(.system(size: 19, weight: .bold, design: .rounded))
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 16).padding(.bottom, 14)
            searchField.padding(.horizontal, 12).padding(.bottom, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        let statuses = sidebarStatuses
                        ForEach(SettingsGroup.allCases) { group in
                            Text(L(group.key)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.top, group == .basics ? 2 : 14).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.sections) { sidebarRow($0, status: statuses[$0]) }
                        }
                    } else {
                        let results = searchIndex.search(searchText)
                        if results.isEmpty {
                            Label(L("settings.search.empty"), systemImage: "magnifyingglass")
                                .font(.system(size: 12)).foregroundStyle(.secondary).padding(10)
                        }
                        ForEach(results) { sidebarRow($0, status: status($0)) }
                    }
                }.padding(.horizontal, 10).padding(.bottom, 12)
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: searchText)
            }.scrollIndicators(.never)
            Divider().opacity(0.5)
            HStack(spacing: 7) {
                Image(systemName: "square.stack").font(.system(size: 11, weight: .semibold))
                Text(store.mode.nameKey.map { L($0) } ?? store.mode.name).lineLimit(1)
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .background {
            NovaVisualEffect(material: .sidebar, blending: .behindWindow, dark: isDark)
                .overlay(store.mode.theme == .matte ? Color(nsColor: .windowBackgroundColor) : Color.clear)
                .ignoresSafeArea()
        }
    }

    private var isDark: Bool { store.mode.theme == .dark || (store.mode.theme == .system && colorScheme == .dark) }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            TextField(L("settings.search"), text: $searchText)
                .textFieldStyle(.plain).font(.system(size: 13))
                .focused($searchFocused)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(L("action.clear"))
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(searchFocused ? 0.09 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(searchFocused ? accent.opacity(0.6) : .clear, lineWidth: 1.5))
        .animation(.easeOut(duration: 0.15), value: searchFocused)
        .animation(.spring(response: 0.25), value: searchText.isEmpty)
    }

    private func select(_ section: SettingsSection) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { selection = section }
    }

    // MARK: Detail

    private var detail: some View {
        NovaLockGate {
            VStack(spacing: 0) {
                pageHeader(selection ?? .general)
                page(selection ?? .general)
                    .labelStyle(NovaSettingsLabelStyle(color: (selection ?? .general).color))
                    // Unstyled buttons become small glass capsules with their own (untiled) icon.
                    .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .id(selection ?? .general)
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity))
        }
    }

    @ViewBuilder private func page(_ section: SettingsSection) -> some View {
                switch section {
                case .general: general
                case .standby: StandbySettingsView(store: store)
                case .widgets: WidgetSettingsView(store: store)
                case .routines: RoutineSettingsView(store: store)
                case .health: HealthSettingsView(store: store)
                case .prayer: PrayerSettingsView(store: store)
                case .integrations: IntegrationSettingsView(store: store)
                case .notch: NotchSettingsView(store: store)
                case .keySound: KeySoundSettingsView(store: store)
                case .displays: DisplayLayoutSettingsView(store: store)
                case .automation: AutomationSettingsView(store: store)
                case .home: HomeSettingsPage(store: store)
                case .security: SecuritySettingsView(store: store)
                case .templates: TemplateSettingsView(store: store)
                case .todo: TodoSettingsView(store: store)
                case .permissions: PermissionSettingsView(store: store)
                case .storage: StorageSettingsView(scanner: .shared, appStore: store)
                case .apps: AppUninstallSettingsView(scanner: .shared, theme: store.mode.theme, accent: accent)
                }
    }

    /// Built once per language: the index localizes every page's terms, and search runs on each keystroke.
    @MainActor private static var searchIndexCache: (code: String, index: SettingsIndex<SettingsSection>)?
    private var searchIndex: SettingsIndex<SettingsSection> {
        let code = Localization.shared.code
        if let cached = Self.searchIndexCache, cached.code == code { return cached.index }
        let index = SettingsIndex(SettingsSection.allCases.map { section in
            .init(id: section, terms: [L(section.key)] + section.searchKeys.map { L($0) } + [L(section.group.key)])
        })
        Self.searchIndexCache = (code, index)
        return index
    }

    private var sidebarStatuses: [SettingsSection: SettingsStatus] {
        var result: [SettingsSection: SettingsStatus] = [:]
        for section in SettingsSection.allCases { result[section] = status(section) }
        return result
    }

    private func sidebarRow(_ section: SettingsSection, status: SettingsStatus?) -> some View {
        SettingsSidebarRow(section: section, selected: selection == section, status: status, accent: accent,
                           namespace: sidebarSelection) { select(section) }
    }

    fileprivate static func statusDot(_ status: SettingsStatus, onAccent: Bool = false) -> some View {
        Circle().fill(status == .on ? Color.green : status == .attention ? Color.orange : Color.secondary.opacity(0.35))
            .overlay(Circle().strokeBorder(.white.opacity(onAccent ? 0.8 : 0), lineWidth: 1))
            .frame(width: 7, height: 7).accessibilityHidden(true)
    }

    fileprivate static func statusLabel(_ status: SettingsStatus) -> String {
        switch status {
        case .on: L("settings.status.on")
        case .off: L("settings.status.off")
        case .attention: L("settings.status.attention")
        }
    }

    /// Features with a clear on/off state; pages of plain options have none.
    private func status(_ section: SettingsSection) -> SettingsStatus? {
        let document = store.document
        switch section {
        case .notch: return document.preferences.notchEnabled ? .on : .off
        case .widgets: return document.preferences.desktopEnabled ? .on : .off
        case .todo: return document.preferences.notchEnabled && document.notch.enabledContents.contains(.todo) ? .on : .off
        case .prayer:
            guard document.prayer.enabled else { return .off }
            return store.prayerStatus == nil ? .on : .attention
        case .routines:
            let preferences = document.preferences
            return preferences.pomodoroEnabled || preferences.eyeEnabled || preferences.breathingEnabled || preferences.waterEnabled ? .on : .off
        case .health:
            guard document.healthEndpoints.contains(where: \.enabled) else { return .off }
            return store.hasHealthOutage ? .attention : .on
        case .keySound: return document.keySound.enabled ? .on : .off
        case .automation: return document.automation.enabled ? .on : .off
        case .home:
            let home = SmartHomeStore.shared
            guard !home.settings.accounts.isEmpty else { return nil }
            let attention = home.latestFailure != nil || home.keychainLocked
                || home.settings.accounts.contains { $0.awaitingVerification || !home.isConfigured($0) }
            return attention ? .attention : .on
        case .security: return document.security.lockEnabled ? .on : .off
        case .permissions:
            return PermissionCenter.shared.hasDeniedPermission ? .attention : nil
        case .standby: return document.standby.enabled ? .on : .off
        case .general, .displays, .templates, .integrations, .storage, .apps: return nil
        }
    }

    /// Icon, name and, for features that can be switched off as a whole, the master switch.
    private func pageHeader(_ section: SettingsSection) -> some View {
        HStack(spacing: 14) {
            NovaIconTile(symbol: section.symbol, color: section.color, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(L(section.key)).font(.system(size: 22, weight: .bold, design: .rounded))
                Text(L(section.group.key)).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            Spacer()
            if let binding = masterSwitch(section) {
                HStack(spacing: 10) {
                    Text(L(binding.wrappedValue ? "settings.status.on" : "settings.status.off"))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                    Toggle(L(section.key), isOn: binding.animation(.spring(response: 0.3))).labelsHidden().toggleStyle(.nova)
                        .accessibilityLabel(L(section.key))
                }
            } else if let status = status(section) {
                HStack(spacing: 6) {
                    Self.statusDot(status)
                    Text(Self.statusLabel(status)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }.padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
        }.padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 6)
    }

    private func masterSwitch(_ section: SettingsSection) -> Binding<Bool>? {
        switch section {
        case .notch: return $store.document.preferences.notchEnabled
        case .widgets: return $store.document.preferences.desktopEnabled
        case .standby: return $store.document.standby.enabled
        case .todo:
            return Binding(get: { store.document.notch.enabledContents.contains(.todo) }, set: { on in
                var preferences = store.document.notch
                preferences.enabledContents.removeAll { $0 == .todo }
                if on { preferences.enabledContents.insert(.todo, at: 0) }
                if preferences.content == .todo && !on { preferences.content = .automatic }
                store.setNotchPreferences(preferences)
                if on && !store.document.preferences.notchEnabled { store.document.preferences.notchEnabled = true }
            })
        default: return nil
        }
    }

    private var settingsPresentationDemand: PresentationProviderDemand {
        var kinds: Set<WidgetKind> = []
        if selection == .integrations { kinds.insert(.music) }
        return .init(kinds: kinds)
    }

    private var general: some View {
        Form {
            Section {
                Picker(L("settings.language"), selection: Binding(get: { store.document.preferences.language }, set: { store.setLanguage($0) })) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in Text(L("language.\(language.rawValue)")).tag(language) }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label(L("appearance.theme"), systemImage: "paintpalette").fontWeight(.medium)
                    HStack(spacing: 10) {
                        ForEach(Theme.allCases, id: \.self) { theme in
                            themeTile(theme)
                        }
                    }
                }.padding(.vertical, 4)
                Toggle(isOn: Binding(get: { LaunchAtLogin.shared.isEnabled }, set: { LaunchAtLogin.shared.set($0) })) {
                    Label(L("settings.launchAtLogin"), systemImage: "power")
                }.toggleStyle(.nova)
                    .disabled(!LaunchAtLogin.shared.known)
                    .task { LaunchAtLogin.shared.refresh() }
                if LaunchAtLogin.shared.requiresApproval || LaunchAtLogin.shared.failed {
                    Button(L("settings.loginItems")) { LaunchAtLogin.shared.openSystemSettings() }
                }
            }
            Section(L("settings.surfaces")) {
                Toggle(isOn: $store.document.preferences.desktopEnabled) { Label(L("surface.desktop"), systemImage: "macwindow") }
                    .toggleStyle(.nova)
                Toggle(isOn: $store.document.preferences.notchEnabled) { Label(L("surface.notch"), systemImage: "capsule") }
                    .toggleStyle(.nova)
                Picker(L("studio.display"), selection: $store.selectedDisplayID) {
                    ForEach(store.displays) { display in Text(display.name).tag(display.id) }
                }
            }
            Section {
                NotificationPermissionRow(store: store)
            } header: { Text(L("settings.notifications")) }
            Section(L("menuBar.separator.title")) {
                Toggle(isOn: Binding(get: { menuBarSeparator }, set: { menuBarSeparator = $0; MenuBarSeparator.shared.isEnabled = $0 })) {
                    Label(L("menuBar.separator.enable"), systemImage: "chevron.left.2")
                }.toggleStyle(.nova)
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") { NSWorkspace.shared.open(url) }
                } label: {
                    Label(L("menuBar.separator.systemSettings"), systemImage: "menubar.rectangle")
                }
            }
            Section {
                Button { OnboardingController.shared.show(store: store) } label: {
                    Label(L("onboarding.restart"), systemImage: "sparkles")
                }.buttonStyle(.novaGlass)
            }
        }.formStyle(.grouped)
    }
    private func themeTile(_ theme: Theme) -> some View {
        let selected = theme == store.mode.theme
        let dark = theme == .dark || (theme == .system && colorScheme == .dark)
        return Button { store.setTheme(theme) } label: {
            VStack(spacing: 9) {
                ZStack(alignment: .bottomLeading) {
                    NovaBackdrop(theme: theme).drawingGroup()
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(dark ? Color.white.opacity(0.13) : Color.white.opacity(0.64))
                            .frame(width: 15)
                        VStack(spacing: 5) {
                            HStack(spacing: 4) {
                                Circle().fill(accent).frame(width: 5, height: 5)
                                RoundedRectangle(cornerRadius: 2).fill(dark ? Color.white.opacity(0.42) : Color.black.opacity(0.18))
                                    .frame(height: 3)
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 5)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(dark ? Color.white.opacity(0.16) : Color.white.opacity(0.85))
                            RoundedRectangle(cornerRadius: 5)
                                .fill(dark ? Color.white.opacity(0.10) : Color.white.opacity(0.56))
                        }
                    }.padding(9)
                    if theme == .system {
                        Image(systemName: "circle.lefthalf.filled")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
                            .padding(5).background(Color(nsColor: .controlBackgroundColor), in: Circle()).padding(5)
                    }
                }.frame(height: 68).clipShape(RoundedRectangle(cornerRadius: 9))
                HStack(spacing: 5) {
                    Text(L("theme.\(theme.rawValue)")).font(.system(size: 11, weight: selected ? .semibold : .medium))
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? accent : Color.secondary.opacity(0.5))
                        .font(.system(size: 12, weight: .medium))
                }.lineLimit(1)
            }.padding(8).frame(maxWidth: .infinity)
                .background(selected ? accent.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(contrast == .increased ? NovaContrastStyle.borderColor(for: contrast) : selected ? accent : NovaContrastStyle.borderColor(for: contrast), lineWidth: selected ? 1.5 : NovaContrastStyle.borderWidth(for: contrast)))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
            .accessibilityLabel(L("theme.\(theme.rawValue)"))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One sidebar row. Hover lives here, so moving the pointer down the list redraws a row, not the window.
private struct SettingsSidebarRow: View {
    let section: SettingsSection
    let selected: Bool
    let status: SettingsStatus?
    let accent: Color
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                NovaIconTile(symbol: section.symbol, color: section.color, size: 24)
                Text(L(section.key)).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let status { NovaSettingsView.statusDot(status, onAccent: selected) }
            }
            .padding(.horizontal, 8).frame(height: 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent)
                        .shadow(color: accent.opacity(0.3), radius: 6, y: 2)
                        .matchedGeometryEffect(id: "selection", in: namespace)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
            .onHover { hovered = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityValue(status.map(NovaSettingsView.statusLabel) ?? "")
    }
}
