import SwiftUI
import UniformTypeIdentifiers

/// The Notch page: a live preview on a screen-top stage, then Modules, Behavior, Appearance and Displays.
/// Modules are managed like iOS Control Center: an ordered list of active ones and a grid to add from.
struct NotchSettingsView: View {
    @Bindable var store: AppStore
    /// Gallery renders: only the module list (its order and the dock's "more" marks).
    var modulesOnly = false
    @State private var tab: NotchSettingsTab
    @State private var previewDisplayID: String?
    /// A display's size link opened the Appearance page on that display's own size.
    @State private var sizeDisplayID: String?
    /// The module whose settings sheet is open, with the row to bring into view.
    @State private var openSettings: NotchModuleSettingsRequest?
    @State private var dragging: NotchContent?
    @Namespace private var moduleMotion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: AppStore, modulesOnly: Bool = false, initialTab: NotchSettingsTab = .modules) {
        self.store = store
        self.modulesOnly = modulesOnly
        _tab = State(initialValue: initialTab)
    }

    private var theme: Theme { store.mode.theme }
    private var notchOn: Bool { store.document.preferences.notchEnabled }
    private var enabledModules: [NotchContent] {
        store.document.notch.enabledContents.filter(NotchModuleRegistry.isImplemented)
    }
    private var disabledModules: [NotchContent] {
        NotchContent.allCases.filter { NotchModuleRegistry.isImplemented($0) && !store.document.notch.enabledContents.contains($0) }
    }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if modulesOnly {
                    modulesPage
                } else {
                    if !notchOn { offBanner.transition(.move(edge: .top).combined(with: .opacity)) }
                    Group {
                        stage.novaRiseIn(0)
                        NotchSegmentedControl(selection: $tab, items: NotchSettingsTab.allCases.map { .init(value: $0, title: L($0.titleKey), symbol: $0.symbol) })
                            .novaRiseIn(1)
                        page
                    }
                    .opacity(notchOn ? 1 : 0.5)
                    .saturation(notchOn ? 1 : 0.4)
                }
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
            .animation(spring, value: notchOn)
        }
        .environment(\.locale, store.locale)
        .sheet(item: $openSettings) { request in
            NotchModuleSettingsSheet(store: store, module: request.module, scrollTarget: request.scrollTarget)
        }
        .onAppear { openRequestedSetup() }
        .onChange(of: MetricsSetupNavigation.shared.requestID) { _, _ in openRequestedSetup() }
    }

    /// Opens the requested service's settings (Home Assistant or a metrics service) and brings its rows into view.
    private func openRequestedSetup() {
        let navigation = MetricsSetupNavigation.shared
        guard navigation.consumeScroll(), store.document.notch.enabledContents.contains(.revenue) else { return }
        let request = NotchModuleSettingsRequest(module: .revenue, scrollTarget: RevenueSettingsSection.rowID(navigation.focus))
        tab = .modules
        Task { @MainActor in openSettings = request }
    }

    // MARK: Stage and pages

    private var offBanner: some View {
        NovaCard(theme: theme, padding: 12) {
            HStack(spacing: 12) {
                NovaIconTile(symbol: "capsule", color: .gray, size: 30)
                Text(L("notch.off")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(L("notch.turnOn")) {
                    withAnimation(spring) { store.document.preferences.notchEnabled = true }
                }
                .buttonStyle(.novaProminent(store.sceneAppearance.accent.color, large: false))
            }
        }
    }

    private var stage: some View {
        VStack(spacing: 12) {
            NotchSettingsPreview(store: store, displayID: selectedPreviewDisplayID)
                .id(selectedPreviewDisplayID)
            if store.displays.count > 1 {
                NotchSegmentedControl(selection: Binding(get: { selectedPreviewDisplayID }, set: { previewDisplayID = $0 }),
                                      items: store.displays.map { .init(value: $0.id, title: $0.name, symbol: $0.notchHeight > 0 || $0.isBuiltIn ? "laptopcomputer" : "display") },
                                      compact: true)
                    .fixedSize()
                    .accessibilityLabel(L("studio.display"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var page: some View {
        ZStack(alignment: .top) {
            switch tab {
            case .modules: modulesPage.transition(pageTransition)
            case .behavior: NotchBehaviorPage(store: store).transition(pageTransition)
            case .appearance:
                NotchAppearancePage(store: store, displayID: selectedPreviewDisplayID,
                                    sizeForDisplay: sizeDisplayID == selectedPreviewDisplayID)
                    .transition(pageTransition)
            case .displays:
                NotchDisplaysPage(store: store, showSize: { id in
                    previewDisplayID = id
                    sizeDisplayID = id
                    withAnimation(spring) { tab = .appearance }
                })
                .transition(pageTransition)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var pageTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 12)).combined(with: .scale(scale: 0.98, anchor: .top)),
                                              removal: .opacity)
    }

    private var selectedPreviewDisplayID: String {
        if let previewDisplayID, store.displays.contains(where: { $0.id == previewDisplayID }) { return previewDisplayID }
        return store.selectedDisplayID
    }

    // MARK: Modules

    private var modulesPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            NotchCardSection(title: L("notch.modules.enabled"), theme: theme) {
                if enabledModules.isEmpty {
                    HStack {
                        Spacer()
                        Label(L("notch.modules.none"), systemImage: "square.dashed").labelStyle(.titleAndIcon)
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                        Spacer()
                    }.padding(.vertical, 8)
                }
                // Drag a row to reorder; the context menu and VoiceOver actions move by one.
                ForEach(enabledModules, id: \.self) { module in
                    enabledRow(module)
                        .onDrag {
                            dragging = module
                            return NSItemProvider(object: module.rawValue as NSString)
                        }
                        .onDrop(of: [.text], delegate: NotchModuleDropDelegate(target: module, dragging: $dragging) { move($0, before: module) })
                }
            }
            .novaRiseIn(modulesOnly ? 0 : 2)
            if !disabledModules.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("notch.modules.available")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.leading, 8)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 10)], spacing: 10) {
                        ForEach(disabledModules, id: \.self) { module in addCard(module) }
                    }
                }
                .novaRiseIn(modulesOnly ? 1 : 3)
            }
        }
    }

    private func enabledRow(_ module: NotchContent) -> some View {
        let name = module.localizedName
        let index = enabledModules.firstIndex(of: module) ?? 0
        let status = moduleStatus(module)
        let hasSettings = NotchModuleSettingsSheet.hasSettings(module)
        return HStack(spacing: 12) {
            Button {
                withAnimation(spring) { setEnabled(module, false) }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .red)
                    .font(.system(size: 17))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("notch.modules.remove") + ", " + name)
            NovaIconTile(symbol: NotchLive.symbol(module), color: module.tileColor, size: 30)
                .matchedGeometryEffect(id: module, in: moduleMotion)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                if let status {
                    Text(L(status.key)).font(.system(size: 11)).foregroundStyle(status.color)
                } else if behindDockMore(module) {
                    Text(L("notch.moreTabs")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if hasSettings {
                Button { showSettings(module) } label: {
                    HStack(spacing: 4) {
                        Text(L("notch.modules.settings")).font(.system(size: 12))
                        Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).frame(height: 24)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("notch.modules.settings") + ", " + name)
            }
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.tertiary)
                .help(L("notch.reorder"))
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .opacity(dragging == module ? 0.5 : 1)
        .contextMenu {
            Button(L("notch.moveUp")) { move(module, by: -1) }.disabled(index == 0)
            Button(L("notch.moveDown")) { move(module, by: 1) }.disabled(index == enabledModules.count - 1)
            if hasSettings { Button(L("notch.modules.settings")) { showSettings(module) } }
            Divider()
            Button(L("notch.modules.remove"), role: .destructive) { withAnimation(spring) { setEnabled(module, false) } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(name)
        .accessibilityValue(status.map { L($0.key) } ?? "")
        .accessibilityActions {
            if index > 0 { Button(L("notch.moveUp") + ", " + name) { move(module, by: -1) } }
            if index < enabledModules.count - 1 { Button(L("notch.moveDown") + ", " + name) { move(module, by: 1) } }
            if hasSettings { Button(L("notch.modules.settings") + ", " + name) { showSettings(module) } }
            Button(L("notch.modules.remove") + ", " + name) { setEnabled(module, false) }
        }
    }

    private func addCard(_ module: NotchContent) -> some View {
        Button {
            withAnimation(spring) { setEnabled(module, true) }
        } label: {
            HStack(spacing: 10) {
                NovaIconTile(symbol: NotchLive.symbol(module), color: module.tileColor, size: 30)
                    .matchedGeometryEffect(id: module, in: moduleMotion)
                Text(module.localizedName).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Image(systemName: "plus.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .green)
                    .font(.system(size: 17))
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background { NovaCardSurface(theme: theme, cornerRadius: 14) }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(NotchPressableStyle())
        .accessibilityLabel(L("notch.modules.add") + ", " + module.localizedName)
    }

    /// A short note under a module's name when it cannot show anything yet.
    private func moduleStatus(_ module: NotchContent) -> (key: String, color: Color)? {
        switch module {
        case .calendar where CalendarProvider.shared.access != .allowed: ("notch.status.permission", .orange)
        case .audio where BluetoothController.shared.access != .allowed: ("notch.status.permission", .orange)
        case .home where SmartHomeStore.shared.settings.accounts.isEmpty: ("notch.status.setup", .orange)
        case .revenue where MetricsStore.shared.enabledProviders.isEmpty: ("notch.status.setup", .orange)
        default: nil
        }
    }

    /// Whether the module sits behind the floating dock's "more" button, counted as the dock counts:
    /// the overview tab first, and an empty shelf left out (its tab is hidden, so it is never behind "more").
    private func behindDockMore(_ module: NotchContent) -> Bool {
        let shelfEmpty = ShelfStore.shared.items.isEmpty
        let docked = enabledModules.filter { $0 != .shelf || !shelfEmpty }
        guard store.document.notch.tabBarPlacement == .floatingDock, docked.count > 1,
              let index = docked.firstIndex(of: module) else { return false }
        return NotchDockOverflow(count: docked.count + 1).isOverflow(index + 1)
    }

    /// A module's own settings sheet; Home has its own Settings page instead.
    private func showSettings(_ module: NotchContent) {
        if module == .home { SettingsRouter.shared.open(HomeSettingsPage.page) } else { openSettings = .init(module: module, scrollTarget: nil) }
    }

    private func setEnabled(_ module: NotchContent, _ enabled: Bool) {
        store.editNotch { preferences in
            preferences.enabledContents.removeAll { $0 == module }
            if enabled { preferences.enabledContents.append(module) }
            if preferences.content == module && !enabled { preferences.content = .automatic }
        }
    }

    /// Reorders within the visible (implemented) modules; hidden ones keep their place at the end.
    private func setOrder(_ visible: [NotchContent]) {
        store.editNotch { preferences in
            let hidden = preferences.enabledContents.filter { !NotchModuleRegistry.isImplemented($0) }
            preferences.enabledContents = visible + hidden
        }
    }

    private func move(_ module: NotchContent, by offset: Int) {
        var visible = enabledModules
        guard let index = visible.firstIndex(of: module), visible.indices.contains(index + offset) else { return }
        visible.swapAt(index, index + offset)
        withAnimation(spring) { setOrder(visible) }
    }

    /// Live reorder while dragging: the dragged module takes the hovered row's place.
    private func move(_ module: NotchContent, before target: NotchContent) {
        var visible = enabledModules
        guard module != target, let from = visible.firstIndex(of: module), let to = visible.firstIndex(of: target) else { return }
        visible.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        withAnimation(spring) { setOrder(visible) }
    }
}

/// Moves the dragged module as the pointer crosses rows; the drop only ends the drag.
private struct NotchModuleDropDelegate: DropDelegate {
    let target: NotchContent
    @Binding var dragging: NotchContent?
    let move: (NotchContent) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }
    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        move(dragging)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// Cards that sink slightly while pressed.
private struct NotchPressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct NotchModuleSettingsRequest: Identifiable {
    let module: NotchContent
    let scrollTarget: String?
    var id: String { module.rawValue + (scrollTarget ?? "") }
}

/// One module's own settings in a sheet: its icon and name, then its grouped rows.
struct NotchModuleSettingsSheet: View {
    @Bindable var store: AppStore
    let module: NotchContent
    let scrollTarget: String?
    @Environment(\.dismiss) private var dismiss

    static func hasSettings(_ module: NotchContent) -> Bool {
        switch module {
        case .clipboard, .revenue, .home, .todo, .calendar, .audio: true
        default: false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                NovaIconTile(symbol: NotchLive.symbol(module), color: module.tileColor, size: 40)
                Text(module.localizedName).font(.system(size: 19, weight: .bold, design: .rounded))
                Spacer()
                Button { dismiss() } label: { Label(L("action.close"), systemImage: "xmark") }
                    .buttonStyle(NovaCircleButtonStyle(size: 30))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(L("action.close"))
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 4)
            ScrollViewReader { proxy in
                Form { content }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .onAppear {
                        guard let scrollTarget else { return }
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(250))
                            withAnimation { proxy.scrollTo(scrollTarget, anchor: .top) }
                        }
                    }
            }
        }
        .frame(width: 580, height: 620)
        .background { NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance).opacity(0.3) }
        .toggleStyle(.nova)
        .tint(store.sceneAppearance.accent.color)
        .environment(\.locale, store.locale)
    }

    @ViewBuilder private var content: some View {
        switch module {
        case .clipboard: ClipboardSettingsSection(store: store)
        case .revenue: RevenueSettingsSection(store: store)
        case .todo: TodoSettingsSection(store: store)
        case .calendar, .audio: Section { NotchModulePermissionRows(store: store, only: module) }
        default: EmptyView()
        }
    }
}
