import SwiftUI

/// The Connections page: a strip with the state of each connection, then one card per connection
/// (music, Apple Notes, AI sessions, weather). A click on the strip brings that card into view.
struct IntegrationSettingsView: View {
    @Bindable var store: AppStore
    @State private var weatherCity = ""
    @State private var showsAgentSetup = false
    @State private var agentTool = "Codex"
    @State private var confirmsAgentInstall = false
    @State private var installedTools: Set<String> = []
    @State private var outdatedTools: Set<String> = []
    @State private var pendingInstallTool: String?
    /// The card the strip just jumped to; it glows briefly.
    @State private var highlighted: IntegrationSection?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var theme: Theme { store.mode.theme }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statusStrip(proxy).novaRiseIn(0)
                    musicCard.id(IntegrationSection.music).novaRiseIn(1)
                    notesCard.id(IntegrationSection.notes).novaRiseIn(2)
                    aiCard.id(IntegrationSection.ai).novaRiseIn(3)
                    weatherCard.id(IntegrationSection.weather).novaRiseIn(4)
                }
                .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
                .animation(spring, value: store.document.integrations)
                .animation(spring, value: store.document.weather.enabled)
                .animation(spring, value: store.music.rows)
            }
        }
        .toggleStyle(.nova)
        .environment(\.locale, store.locale)
        .sheet(isPresented: $showsAgentSetup) { agentSetup }
        .onAppear { weatherCity = store.document.weather.city; refreshInstalledTools(); store.music.refresh() }
        .confirmationDialog(L("ai.installConfirm"), isPresented: Binding(get: { pendingInstallTool != nil }, set: { if !$0 { pendingInstallTool = nil } }), titleVisibility: .visible) {
            Button(L("ai.installAndConnect")) {
                if let tool = pendingInstallTool { store.installAgentSetup(tool: tool) }
                pendingInstallTool = nil
                refreshInstalledTools()
            }
            Button(L("action.cancel"), role: .cancel) { pendingInstallTool = nil }
        } message: { Text(L("ai.installConfirmDetail")) }
        .onChange(of: store.document.weather.city) { _, city in weatherCity = city }
    }

    // MARK: Status strip

    private func statusStrip(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 12) {
            ForEach(IntegrationSection.allCases) { section in
                IntegrationStatusCard(section: section, health: health(section), theme: theme) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86)) {
                        proxy.scrollTo(section, anchor: .top)
                    }
                    flash(section)
                }
            }
        }
    }

    private func flash(_ section: IntegrationSection) {
        withAnimation(.easeOut(duration: 0.2)) { highlighted = section }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.1))
            guard highlighted == section else { return }
            withAnimation(.easeInOut(duration: 0.6)) { highlighted = nil }
        }
    }

    /// The card of one connection, with the strip's jump highlight around it.
    private func card(_ section: IntegrationSection, @ViewBuilder content: () -> some View) -> some View {
        NotchCardSection(title: L(section.titleKey), theme: theme) { content() }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(section.color.opacity(highlighted == section ? 0.7 : 0), lineWidth: 2)
                    .padding(.top, 24)
                    .allowsHitTesting(false)
            }
    }

    private func health(_ section: IntegrationSection) -> IntegrationHealth {
        switch section {
        case .music: musicHealth
        case .notes: notesHealth
        case .ai: aiHealth
        case .weather: weatherHealth
        }
    }

    private var musicHealth: IntegrationHealth {
        guard store.document.integrations.musicSource != .none else { return .init(level: .off, label: L("settings.status.off")) }
        let rows = store.music.rows
        if rows.contains(where: { $0.status == .ready }) { return .init(level: .connected, label: L("provider.ready")) }
        if rows.contains(where: \.isBusy) { return .init(level: .waiting, label: L("provider.connecting")) }
        if rows.isEmpty { return .init(level: .attention, label: L("provider.notInstalled")) }
        if rows.allSatisfy({ $0.status == .notRunning }) { return .init(level: .attention, label: L("provider.notRunning")) }
        return .init(level: .attention, label: L("music.player.status.permissionRequired"))
    }

    private var notesHealth: IntegrationHealth {
        let state = store.notes.status
        let label = L("provider." + state.rawValue)
        switch state {
        case .ready: return .init(level: .connected, label: label)
        case .connecting: return .init(level: .waiting, label: label)
        case .disconnected: return .init(level: .off, label: label)
        default: return .init(level: .attention, label: label)
        }
    }

    private var aiHealth: IntegrationHealth {
        guard store.document.integrations.aiEnabled else { return .init(level: .off, label: L("settings.status.off")) }
        guard !installedTools.isEmpty else { return .init(level: .attention, label: L("ai.tool.notInstalled")) }
        if !outdatedTools.isEmpty { return .init(level: .attention, label: L("integrations.status.outdated")) }
        let active = AgentProviderKind.allCases.contains { kind in
            installedTools.contains(kind.rawValue) && store.agents.snapshots.contains { $0.provider == kind }
        }
        return active ? .init(level: .connected, label: L("provider.ready")) : .init(level: .waiting, label: L("integrations.status.waiting"))
    }

    private var weatherHealth: IntegrationHealth {
        guard store.document.weather.enabled else { return .init(level: .off, label: L("settings.status.off")) }
        let state = store.weather.status
        let label = L("weather.status." + state.rawValue)
        switch state {
        case .ready: return .init(level: .connected, label: label)
        case .connecting, .disconnected, .stale: return .init(level: .waiting, label: label)
        case .requiresEntitlement, .failed: return .init(level: .attention, label: label)
        }
    }

    // MARK: Music

    private var musicSourceBinding: Binding<MusicSource> {
        Binding(get: { store.document.integrations.musicSource }, set: { store.setMusicSource($0) })
    }

    /// Automatic, each installed player (and a chosen one that is gone), then Off.
    private var musicSourceItems: [NotchSegmentedControl<MusicSource>.Item] {
        let current = store.document.integrations.musicSource
        let players = MusicPlayer.allCases.filter { MusicProvider.applicationURL($0) != nil || current.rawValue == $0.rawValue }
        return [.init(value: .automatic, title: L("music.source.automatic"), symbol: "wand.and.stars")]
            + players.compactMap { player in MusicSource(rawValue: player.rawValue).map { .init(value: $0, title: player.displayName) } }
            + [.init(value: .none, title: L("music.source.none"), symbol: "speaker.slash")]
    }

    private var musicCard: some View {
        card(.music) {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("music.source"), systemImage: "music.note.list").environment(\.notchRowTint, IntegrationSection.music.color)
                ViewThatFits(in: .horizontal) {
                    NotchSegmentedControl(selection: musicSourceBinding, items: musicSourceItems)
                    ScrollView(.horizontal, showsIndicators: false) {
                        NotchSegmentedControl(selection: musicSourceBinding, items: musicSourceItems, compact: true).fixedSize()
                    }
                }
                .accessibilityLabel(L("music.source"))
            }
            .padding(.vertical, 4)
            if store.document.integrations.musicSource != .none {
                if let snapshot = store.music.snapshot {
                    IntegrationNowPlayingCard(music: store.music, snapshot: snapshot)
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
                ForEach(store.music.rows) { row in
                    MusicPlayerConnectionRow(music: store.music, row: row, accent: store.sceneAppearance.accent.color)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    // MARK: Apple Notes

    private var notesCard: some View {
        card(.notes) {
            HStack(spacing: 12) {
                NovaIconTile(symbol: "note.text", color: IntegrationSection.notes.color, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("notes.appleNotes")).font(.system(size: 13, weight: .semibold))
                    IntegrationStatusPill(health: notesHealth).padding(.top, 2)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(store.notes.notes.count.formatted(.number.locale(store.locale)))
                        .font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(spring, value: store.notes.notes.count)
                    Text(L("widget.note")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("notes.count") + " " + store.notes.notes.count.formatted(.number.locale(store.locale)))
                Button { store.notes.refreshList() } label: { Label(L("action.refresh"), systemImage: "arrow.clockwise") }
                    .buttonStyle(NovaCircleButtonStyle(size: 30))
                    .accessibilityLabel(L("action.refresh"))
                if store.notes.status != .ready {
                    Button(L("action.connect")) { store.connectNotes() }
                        .buttonStyle(.novaProminent(store.sceneAppearance.accent.color, large: false))
                        .disabled(store.notes.status == .connecting)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.vertical, 4)
            .animation(spring, value: store.notes.status)
        }
    }

    // MARK: AI sessions

    private var aiEnabledBinding: Binding<Bool> {
        Binding(get: { store.document.integrations.aiEnabled }, set: { enabled in
            var preferences = store.document.integrations; preferences.aiEnabled = enabled
            store.updateIntegrations(preferences)
        })
    }

    private var noticeBinding: Binding<AgentNoticeLevel> {
        Binding(get: { store.document.notch.agentNotices }, set: { level in
            var preferences = store.document.notch; preferences.agentNotices = level
            store.setNotchPreferences(preferences)
        })
    }

    private var aiCard: some View {
        card(.ai) {
            NotchToggleRow(title: L("widget.ai"), symbol: "sparkles", color: IntegrationSection.ai.color, isOn: aiEnabledBinding)
            if store.document.integrations.aiEnabled {
                ForEach(AgentProviderKind.allCases, id: \.self) { kind in
                    agentRow(tool: kind.rawValue, name: AgentStyle.name(kind), kind: kind)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                NotchChoiceRow(title: L("ai.notices"), symbol: "bell.badge.fill", color: .red, selection: noticeBinding,
                               choices: AgentNoticeLevel.allCases.map { .init(value: $0, title: L("ai.notices." + $0.rawValue), symbol: noticeSymbol($0)) })
                    .transition(.opacity)
                HStack(spacing: 10) {
                    if let status = store.agentSetupStatus {
                        Label(status, systemImage: "info.circle").labelStyle(.titleAndIcon)
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                            .transition(.opacity)
                    }
                    Spacer()
                    Button { showsAgentSetup = true } label: { Label(L("ai.manualSetupShort"), systemImage: "wrench.and.screwdriver") }
                        .buttonStyle(.novaPlain(store.sceneAppearance.accent.color))
                }
                .transition(.opacity)
            }
        }
    }

    private func noticeSymbol(_ level: AgentNoticeLevel) -> String {
        switch level {
        case .all: "bell.fill"
        case .approvals: "hand.raised.fill"
        case .off: "bell.slash.fill"
        }
    }

    /// Per-tool truth: hook present in the tool's own config, and the latest event Nova received.
    private func agentRow(tool: String, name: String, kind: AgentProviderKind) -> some View {
        let installed = installedTools.contains(tool)
        let outdated = outdatedTools.contains(tool)
        let last = store.agents.snapshots.filter { $0.provider == kind }.map(\.updatedAt).max()
        let health: IntegrationHealth = !installed ? .init(level: .off, label: L("ai.tool.notInstalled"))
            : outdated ? .init(level: .attention, label: L("integrations.status.outdated"))
            : last != nil ? .init(level: .connected, label: L("provider.ready"))
            : .init(level: .waiting, label: L("integrations.status.waiting"))
        return HStack(spacing: 12) {
            AgentMarkTile(provider: kind, side: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 13, weight: .semibold))
                    // No official quota source: say so instead of showing nothing.
                    if !kind.reportsLimits {
                        Text(L("ai.activityOnly")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).frame(height: 17)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                }
                if outdated {
                    Text(L("ai.tool.outdated")).font(.system(size: 11.5)).foregroundStyle(.orange).lineLimit(1)
                } else if installed, let last {
                    Text(L("ai.tool.lastActivity") + " · " + relative(last)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            IntegrationStatusPill(health: health)
            Group {
                if outdated || !installed {
                    Button(L(outdated ? "ai.update" : "ai.install")) { pendingInstallTool = tool }
                        .buttonStyle(.novaProminent(store.sceneAppearance.accent.color, large: false))
                } else {
                    Button(L("ai.reinstall")) { pendingInstallTool = tool }
                        .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                }
            }
            .frame(minWidth: 96, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: Weather

    private var weatherCard: some View {
        card(.weather) {
            NotchToggleRow(title: L("widget.weather"), symbol: "cloud.sun.fill", color: IntegrationSection.weather.color, isOn: weatherBinding(\.enabled))
            if store.document.weather.enabled {
                IntegrationWeatherPreview(store: store)
                    .padding(.vertical, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                citySearchRow.transition(.opacity)
                NotchRow(title: L("weather.units"), symbol: "thermometer.medium", color: .orange) {
                    NotchSegmentedControl(selection: weatherBinding(\.fahrenheit),
                                          items: [.init(value: false, title: "°C"), .init(value: true, title: "°F")], compact: true)
                        .fixedSize()
                        .accessibilityLabel(L("weather.units"))
                }
                .transition(.opacity)
                NotchToggleRow(title: L("weather.animations"), symbol: "wind", color: .teal, isOn: weatherBinding(\.animationsEnabled))
                    .transition(.opacity)
                HStack(spacing: 10) {
                    IntegrationStatusPill(health: weatherHealth)
                    if let status = store.weatherLocationStatus {
                        Text(status).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button { store.weather.refresh() } label: { Label(L("action.refresh"), systemImage: "arrow.clockwise") }
                        .buttonStyle(NovaCircleButtonStyle(size: 30))
                        .accessibilityLabel(L("action.refresh"))
                }
                .transition(.opacity)
            }
        }
    }

    private var citySearchRow: some View {
        let empty = weatherCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 12) {
            Label(L("weather.city"), systemImage: "mappin.and.ellipse").environment(\.notchRowTint, .red)
                .labelStyle(NotchRowLabelStyle())
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(L("weather.city"), text: $weatherCity)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .onSubmit { resolveCity() }
                if store.weatherLocationLoading {
                    ProgressView().controlSize(.small).accessibilityLabel(L("status.loading"))
                }
            }
            .padding(.horizontal, 12).frame(width: 240, height: 30)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            Button(L("action.search")) { resolveCity() }
                .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                .accessibilityLabel(L("weather.search"))
                .disabled(store.weatherLocationLoading || empty)
        }
    }

    // MARK: Manual setup sheet

    private var agentSetup: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Label(L("ai.setup"), systemImage: "sparkles").font(.title2.weight(.semibold))
                Spacer()
                Button { showsAgentSetup = false } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel(L("action.close"))
            }
            Picker(L("ai.tool"), selection: $agentTool) {
                Text("Codex").tag("Codex"); Text("Claude Code").tag("Claude"); Text("Cursor").tag("Cursor"); Text("Antigravity").tag("Antigravity")
            }.pickerStyle(.segmented)
            Label(L("ai.automaticSetup"), systemImage: "bolt.fill").fontWeight(.medium)
            Button(L("ai.installAndConnect")) { confirmsAgentInstall = true }.buttonStyle(.borderedProminent)
            if let status = store.agentSetupStatus {
                Text(status).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(L("ai.manualSetup")) {
                VStack(alignment: .leading, spacing: 16) {
                    Button(L("ai.prepareFiles")) { store.exportAgentSetup() }
                    Text(AgentHookInstaller.configurationPath(agentTool).map { "~/" + ($0.folders + [$0.file]).joined(separator: "/") } ?? "")
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    if store.agentSetupURL != nil { Button(L("ai.openSetup")) { store.openAgentSetup() } }
                }.padding(.top, 12)
            }
        }.padding(30).frame(width: 500).environment(\.locale, store.locale)
        .confirmationDialog(L("ai.installConfirm"), isPresented: $confirmsAgentInstall, titleVisibility: .visible) {
            Button(L("ai.installAndConnect")) { store.installAgentSetup(tool: agentTool); refreshInstalledTools() }
            Button(L("action.cancel"), role: .cancel) { }
        } message: { Text(L("ai.installConfirmDetail")) }
    }

    // MARK: Helpers

    /// Reads each tool's config files off the main thread; the page shows the answer when it arrives.
    private func refreshInstalledTools() {
        Task { @MainActor in
            let (installed, outdated) = await Task.detached(priority: .userInitiated) {
                (Set(AgentHookInstaller.tools.filter { AgentHookInstaller.isInstalled(tool: $0) }),
                 Set(AgentHookInstaller.tools.filter { AgentHookInstaller.needsUpdate(tool: $0) }))
            }.value
            if installedTools != installed { installedTools = installed }
            if outdatedTools != outdated { outdatedTools = outdated }
        }
    }

    private static var relativeFormatters: [String: RelativeDateTimeFormatter] = [:]
    private func relative(_ date: Date) -> String {
        let id = store.locale.identifier
        let formatter = Self.relativeFormatters[id] ?? {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = store.locale
            formatter.unitsStyle = .full
            Self.relativeFormatters[id] = formatter
            return formatter
        }()
        return formatter.localizedString(for: date, relativeTo: store.now)
    }

    private func weatherBinding<Value>(_ path: WritableKeyPath<WeatherPreferences, Value>) -> Binding<Value> {
        Binding(get: { store.document.weather[keyPath: path] }, set: { value in
            var preferences = store.document.weather; preferences[keyPath: path] = value
            store.updateWeatherPreferences(preferences)
        })
    }

    private func resolveCity() {
        let city = weatherCity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty, !store.weatherLocationLoading else { return }
        store.resolveWeatherLocation(city: city)
    }
}
