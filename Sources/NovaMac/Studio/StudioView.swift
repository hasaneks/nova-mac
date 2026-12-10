import AppKit
import SwiftUI

enum StudioSurface: String, CaseIterable {
    case desktop, standby, notch
    var titleKey: String {
        switch self {
        case .desktop: "surface.desktop"
        case .standby: "standby.title"
        case .notch: "surface.notch"
        }
    }
    var symbol: String {
        switch self {
        case .desktop: "display"
        case .standby: "moon.fill"
        case .notch: "rectangle.topthird.inset.filled"
        }
    }
    /// Tile colors match the same pages in Settings.
    var color: Color {
        switch self {
        case .desktop: .blue
        case .standby: .purple
        case .notch: .indigo
        }
    }
}

/// The Studio window: surfaces and modes on the left, the desktop canvas in the middle, the inspector on the right.
struct StudioView: View {
    @Bindable var store: AppStore
    @State private var surface: StudioSurface = .desktop
    @State private var catalogPreviewKind: WidgetKind?
    @State private var hoveredRow: String?
    @Namespace private var sidebarSelection
    /// Opens with the widget gallery showing this family (Debug gallery renders use it).
    var initialGallery: WidgetKind?
    var initialSurface: StudioSurface?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    private var accent: Color { store.sceneAppearance.accent.color }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 236)
            Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1).ignoresSafeArea()
            ZStack {
                switch surface {
                case .desktop:
                    HStack(spacing: 0) {
                        workspace.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                        Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1).ignoresSafeArea()
                        StudioInspector(store: store, catalogPreviewKind: $catalogPreviewKind)
                            .frame(width: 320)
                    }
                    .transition(surfaceTransition)
                case .standby:
                    surfacePage(.standby) { StandbySettingsView(store: store) }.transition(surfaceTransition)
                case .notch:
                    surfacePage(.notch) { NotchSettingsView(store: store) }.transition(surfaceTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvasFill.ignoresSafeArea())
        }
        .ignoresSafeArea(.container, edges: .top)
        .novaWindowChrome()
        .frame(minWidth: 1000, minHeight: 640)
        .novaBackdropDemand(store: store, presentation: .init(displayIDs: surface == .desktop ? [store.selectedDisplayID] : [],
            kinds: catalogPreviewKind.map { [$0] } ?? []))
        .onChange(of: store.selectedDisplayID) { _, _ in
            store.selectedWidgetID = nil; catalogPreviewKind = nil
        }
        .onAppear {
            if let initialGallery { catalogPreviewKind = initialGallery }
            if let initialSurface { surface = initialSurface }
            showMetricsSetupIfRequested()
        }
        .onChange(of: MetricsSetupNavigation.shared.requestID) { _, _ in showMetricsSetupIfRequested() }
        .onChange(of: store.selectedWidgetID) { _, id in
            if id != nil { withAnimation(spring) { catalogPreviewKind = nil } }
        }
        .tint(accent)
        .toggleStyle(.nova)
        .environment(\.locale, store.locale)
        .preferredColorScheme(store.mode.theme == .dark ? .dark : store.mode.theme == .light || store.mode.theme == .matte ? .light : nil)
        .novaWindowOnScreen()
        .novaQuietKeys()
    }

    private var surfaceTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity)
    }

    private func showMetricsSetupIfRequested() {
        let navigation = MetricsSetupNavigation.shared
        guard navigation.pendingSurface else { return }
        navigation.pendingSurface = false
        surface = .notch
    }

    private var isDark: Bool { store.mode.theme == .dark || (store.mode.theme == .system && colorScheme == .dark) }
    /// The editor's grouped background, the same gray as iOS Settings.
    private var canvasFill: Color { colorScheme == .dark ? Color(white: 0.09) : Color(red: 0.937, green: 0.937, blue: 0.949) }

    // MARK: Sidebar

    /// Traffic lights sit on the sidebar's own surface (like Settings); the logo follows below them.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 40)
            HStack(spacing: 10) {
                NovaLogo(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "Nova").font(.system(size: 19, weight: .bold, design: .rounded))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sectionHeader("studio.surfaces", first: true)
                    ForEach(StudioSurface.allCases, id: \.self) { surfaceRow($0) }
                    sectionHeader("studio.modesTitle", first: false)
                    VStack(spacing: 6) {
                        ForEach(store.document.modes) { mode in modeCard(mode) }
                        newModeButton
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 12)
                .animation(spring, value: store.document.modes.map(\.id))
            }
            .scrollIndicators(.never)
            Divider().opacity(0.5)
            settingsLink.padding(.horizontal, 10).padding(.vertical, 10)
        }
        .background {
            NovaVisualEffect(material: .sidebar, blending: .behindWindow, dark: isDark)
                .overlay(store.mode.theme == .matte || contrast == .increased ? Color(nsColor: .windowBackgroundColor) : Color.clear)
                .ignoresSafeArea()
        }
    }

    private func sectionHeader(_ key: String, first: Bool) -> some View {
        Text(L(key)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, first ? 2 : 16).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func surfaceRow(_ item: StudioSurface) -> some View {
        let selected = surface == item
        let id = "surface-" + item.rawValue
        return Button {
            withAnimation(spring) { surface = item }
        } label: {
            HStack(spacing: 10) {
                NovaIconTile(symbol: item.symbol, color: item.color, size: 24)
                Text(L(item.titleKey)).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent)
                        .shadow(color: accent.opacity(0.3), radius: 6, y: 2)
                        .matchedGeometryEffect(id: "surface", in: sidebarSelection)
                } else if hoveredRow == id {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { hover(id, $0) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L(item.titleKey))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// A mode as a small card: a thumbnail of its current scene, its name and scene, a check when active.
    private func modeCard(_ mode: Mode) -> some View {
        let active = mode.id == store.selectedModeID
        let name = mode.nameKey.map { L($0) } ?? mode.name
        let sceneName = mode.currentScene.nameKey.map { L($0) } ?? mode.currentScene.name
        let id = "mode-" + mode.id.uuidString
        let modeAccent = mode.currentScene.appearance.accent.color
        return Button {
            withAnimation(spring) { store.selectMode(mode.id) }
        } label: {
            HStack(spacing: 10) {
                StudioModeThumbnail(mode: mode, displayID: store.selectedDisplayID)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 13, weight: active ? .semibold : .medium)).lineLimit(1)
                    HStack(spacing: 4) {
                        Circle().fill(modeAccent).frame(width: 6, height: 6)
                        Text(sceneName).lineLimit(1)
                    }
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15))
                        .foregroundStyle(modeAccent)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .padding(7)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(hoveredRow == id ? 0.075 : 0.04))
                if active {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(modeAccent.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(contrast == .increased ? Color.primary : modeAccent.opacity(0.75), lineWidth: 1.5))
                        .matchedGeometryEffect(id: "mode", in: sidebarSelection)
                }
            }
            .scaleEffect(hoveredRow == id && !active ? 1.015 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hover(id, $0) }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hoveredRow == id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(sceneName)
        .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
    }

    private var newModeButton: some View {
        let id = "mode-add"
        return Button { withAnimation(spring) { store.addMode() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                Text(L("mode.new")).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity).frame(height: 34)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(hoveredRow == id ? 0.28 : 0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hover(id, $0) }
        .disabled(!store.canAddMode)
        .opacity(store.canAddMode ? 1 : 0.5)
        .help(store.modeAddHelp)
        .accessibilityLabel(L("mode.add"))
    }

    private var settingsLink: some View {
        SettingsLink {
            HStack(spacing: 10) {
                NovaIconTile(symbol: "gearshape.fill", color: .gray, size: 24)
                Text(L("settings.title")).font(.system(size: 13))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(hoveredRow == "settings" ? 0.06 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { hover("settings", $0) }
        .accessibilityLabel(L("settings.title"))
    }

    private func hover(_ id: String, _ hovering: Bool) {
        if hovering { hoveredRow = id } else if hoveredRow == id { hoveredRow = nil }
    }

    // MARK: Standby and notch

    private func surfacePage<Content: View>(_ item: StudioSurface, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                NovaIconTile(symbol: item.symbol, color: item.color, size: 28)
                Text(L(item.titleKey)).font(.system(size: 17, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if item == .notch {
                    Button { AppRuntime.shared.focusNotch() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.forward.app").font(.system(size: 11, weight: .semibold))
                            Text(L("notch.focus"))
                        }
                    }
                    .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                    .disabled(!store.document.preferences.notchEnabled)
                    .accessibilityLabel(L("notch.focus"))
                }
            }
            .padding(.horizontal, 28).padding(.top, 14).frame(height: 66)
            content().frame(maxWidth: 760).frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollContentBackground(.hidden)
        }
    }

    // MARK: Workspace

    private var workspace: some View {
        VStack(spacing: 0) {
            toolbar
            GeometryReader { geometry in
                let ratio = displayRatio
                let canvasWidth = min(max(1, geometry.size.width - 56), max(1, geometry.size.height - 40) * ratio)
                let canvasHeight = canvasWidth / ratio
                WidgetCanvas(store: store, displayID: store.selectedDisplayID, interactive: true)
                    .overlay {
                        if store.layout(for: store.selectedDisplayID).widgets.isEmpty { emptyCanvas }
                    }
                    .frame(width: canvasWidth, height: canvasHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(contrast == .increased ? NovaContrastStyle.borderColor(for: contrast) : .white.opacity(colorScheme == .dark ? 0.12 : 0.7),
                                      lineWidth: NovaContrastStyle.borderWidth(for: contrast))
                        .allowsHitTesting(false).accessibilityHidden(true))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.16), radius: 24, y: 10)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
            bottomBar
        }
    }

    private var emptyCanvas: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.grid.2x2").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                .symbolEffect(.pulse, options: .nonRepeating)
                .accessibilityHidden(true)
            if catalogPreviewKind == nil {
                Button { openGallery() } label: {
                    HStack(spacing: 6) { Image(systemName: "plus").font(.system(size: 11, weight: .bold)); Text(L("widget.add")) }
                }
                .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            displayPicker
            Spacer(minLength: 8)
            Button { store.undo() } label: { Label(L("action.undo"), systemImage: "arrow.uturn.backward") }
                .buttonStyle(NovaCircleButtonStyle(size: 30))
                .accessibilityLabel(L("action.undo")).help(L("action.undo")).disabled(!store.canUndo)
                .opacity(store.canUndo ? 1 : 0.45)
            Button { store.redo() } label: { Label(L("action.redo"), systemImage: "arrow.uturn.forward") }
                .buttonStyle(NovaCircleButtonStyle(size: 30))
                .accessibilityLabel(L("action.redo")).help(L("action.redo")).disabled(!store.canRedo)
                .opacity(store.canRedo ? 1 : 0.45)
            Menu {
                ForEach(store.displays.filter { $0.id != store.selectedDisplayID }) { display in
                    Button(display.name) { store.mirrorLayout(to: display.id) }
                }
            } label: { Label(L("display.mirror"), systemImage: "rectangle.on.rectangle") }
                .menuStyle(.button).buttonStyle(NovaCircleButtonStyle(size: 30))
                .menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("display.mirror")).help(L("display.mirror")).disabled(store.displays.count < 2)
                .opacity(store.displays.count < 2 ? 0.45 : 1)
            Toggle(isOn: Binding(get: { store.isPrivateDisplay(store.selectedDisplayID) }, set: { store.setDisplayPrivacyEnabled($0) })) {
                Label(L("privacy.presentation"), systemImage: store.isPrivateDisplay(store.selectedDisplayID) ? "shield.fill" : "shield")
            }
            .toggleStyle(StudioCircleToggleStyle(tint: accent))
            .accessibilityLabel(L("privacy.presentation")).help(L("privacy.presentation"))
            addButton.padding(.leading, 6)
        }
        .padding(.horizontal, 18).frame(height: 56)
    }

    private var addButton: some View {
        let open = catalogPreviewKind != nil
        return Button {
            if open { withAnimation(spring) { catalogPreviewKind = nil } } else { openGallery() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "checkmark" : "plus").font(.system(size: 11.5, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(L(open ? "action.done" : "widget.add"))
            }
        }
        .buttonStyle(.novaProminent(accent, large: false))
        .fixedSize()
        .help(L("widget.add"))
        .accessibilityLabel(L("widget.add"))
        .accessibilityAddTraits(open ? .isSelected : [])
    }

    private func openGallery() {
        withAnimation(spring) {
            let kind = store.selectedWidget?.kind ?? .clock
            store.selectedWidgetID = nil
            catalogPreviewKind = kind
        }
    }

    @ViewBuilder private var displayPicker: some View {
        if store.displays.count > 1 {
            ViewThatFits(in: .horizontal) {
                NotchSegmentedControl(selection: $store.selectedDisplayID,
                                      items: store.displays.map { .init(value: $0.id, title: $0.name, symbol: $0.notchHeight > 0 || $0.isBuiltIn ? "laptopcomputer" : "display") },
                                      compact: true)
                    .fixedSize()
                displayMenu
            }
            .accessibilityLabel(L("studio.display"))
        } else if let display = store.displays.first {
            HStack(spacing: 6) {
                Image(systemName: display.notchHeight > 0 || display.isBuiltIn ? "laptopcomputer" : "display").font(.system(size: 11, weight: .semibold))
                Text(display.name).lineLimit(1)
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("studio.display") + " " + display.name)
        }
    }

    private var displayMenu: some View {
        Picker(L("studio.display"), selection: $store.selectedDisplayID) {
            ForEach(store.displays) { display in Text(display.name).tag(display.id) }
        }
        .labelsHidden().fixedSize()
        .padding(.horizontal, 8).frame(height: 30)
        .background(Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)))
        .accessibilityLabel(L("studio.display"))
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            SceneControls(store: store)
            Spacer(minLength: 8)
            if let message = store.statusMessage {
                Text(message).lineLimit(1).help(message).transition(.opacity)
            }
            if store.selectedWidgetID != nil {
                Label(L("widget.resizeHint"), systemImage: "keyboard").font(.system(size: 10.5))
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .padding(.horizontal, 18).frame(height: 52)
        .animation(spring, value: store.selectedWidgetID == nil)
    }

    private var displayRatio: Double {
        // Desktop widgets live in the visible frame, so the canvas has its proportions, not the full screen's.
        let area = store.widgetAreaSize(for: store.selectedDisplayID)
        return area.width / area.height
    }
}

/// A miniature of a mode's current scene: its theme, accent glow and widget frames.
private struct StudioModeThumbnail: View {
    let mode: Mode
    let displayID: String
    private let size = CGSize(width: 46, height: 30)

    var body: some View {
        let scene = mode.currentScene
        let accent = scene.appearance.accent.color
        let dark = mode.theme == .dark
        let widgets = scene.layouts[displayID]?.widgets ?? scene.layouts.values.first?.widgets ?? []
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark ? [Color(red: 0.13, green: 0.16, blue: 0.26), accent.mix(with: .black, by: 0.4)]
                                        : [Color(white: 0.97), accent.mix(with: .white, by: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            ForEach(widgets.prefix(8)) { widget in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(dark ? Color.white.opacity(0.28) : Color.white.opacity(0.92))
                    .shadow(color: .black.opacity(dark ? 0 : 0.12), radius: 0.5, y: 0.5)
                    .frame(width: max(2, widget.width * size.width), height: max(2, widget.height * size.height))
                    .offset(x: widget.x * size.width, y: widget.y * size.height)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

/// Round icon toggle for the toolbar; filled with the accent while on.
struct StudioCircleToggleStyle: ToggleStyle {
    var tint: Color
    var size: CGFloat = 30
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { configuration.isOn.toggle() } } label: {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(configuration.isOn ? Color.white : Color.primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background {
                    if configuration.isOn {
                        Circle().fill(tint).shadow(color: tint.opacity(0.35), radius: 6, y: 2)
                    } else {
                        Circle().fill(.regularMaterial)
                            .overlay(Circle().fill(Color.primary.opacity(0.03)))
                            .overlay(Circle().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(StudioPressStyle())
        .opacity(enabled ? 1 : 0.45)
        .accessibilityValue(L(configuration.isOn ? "settings.status.on" : "settings.status.off"))
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// Shrinks a little while pressed, like iOS controls.
struct StudioPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .focusEffectDisabled()
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
