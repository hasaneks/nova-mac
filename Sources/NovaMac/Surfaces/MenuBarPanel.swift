import SwiftUI

/// The menu bar item's panel, in the spirit of Control Center: quick actions, running routines,
/// per-app volume and external display brightness, each on the same card surface.
struct NovaMenuPanel: View {
    @Bindable var store: AppStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    private let dimmer = DisplayDimmer.shared
    private var theme: Theme { store.mode.theme }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            actions
            if !routines.isEmpty { routineGrid }
            PanelCard(theme: theme) {
                AppVolumeView(compact: true, header: AnyView(OutputDeviceRow()), card: false)
            }
            if !dimmer.targets.isEmpty { brightness }
            footer
        }
        .padding(12)
        .frame(width: 340)
        .background {
            // Matte and Reduce Transparency: an opaque sheet under the cards instead of the window's material.
            if theme == .matte || reduceTransparency {
                (colorScheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color(white: 0.925)).ignoresSafeArea()
            }
        }
        .environment(\.locale, store.locale)
        .tint(store.sceneAppearance.accent.color)
        .preferredColorScheme(theme == .dark ? .dark : theme == .light || theme == .matte ? .light : nil)
    }

    private var routines: [WidgetKind] {
        [WidgetKind.pomodoro, .water, .eye, .breathing].filter { $0.isAvailable(in: store.document.preferences) }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            NovaLogo(size: 22).accessibilityHidden(true)
            Menu {
                ForEach(store.document.modes) { mode in
                    Button { store.selectMode(mode.id) } label: {
                        Label(mode.nameKey.map { L($0) } ?? mode.name, systemImage: mode.id == store.selectedModeID ? "checkmark" : "square.grid.2x2")
                    }
                }
            } label: {
                Text(store.mode.nameKey.map { L($0) } ?? store.mode.name).font(.system(size: 14, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel(L("studio.modes"))
            Spacer(minLength: 8)
            Button { AppRuntime.shared.focusNotch() } label: {
                Image(systemName: "rectangle.topthird.inset.filled")
            }
            .buttonStyle(PanelHeaderButtonStyle())
            .disabled(!store.canFocusNotch)
            .help(L("notch.focus")).accessibilityLabel(L("notch.focus"))
            SettingsLink { Image(systemName: "gearshape") }
                .buttonStyle(PanelHeaderButtonStyle())
                .help(L("settings.title")).accessibilityLabel(L("settings.title"))
                .contextMenu { Button(L("action.quit")) { NSApp.terminate(nil) } }
        }
        .padding(.leading, 2)
    }

    // MARK: Quick actions

    private var actions: some View {
        let editing = store.desktopEditing
        let reclaimable = StorageScanner.shared.lastReclaimable.map { String(format: L("storage.chip"), StorageText.bytes($0)) }
        return HStack(spacing: 8) {
            PanelActionTile(symbol: "moon.zzz.fill", title: L("standby.title"), help: L("standby.open"), color: .indigo, theme: theme) {
                AppRuntime.shared.openStandby()
            }
            PanelActionTile(symbol: editing ? "checkmark" : "rectangle.3.group.fill",
                            title: L(editing ? "action.done" : "menuPanel.widgets"), help: L(editing ? "action.done" : "widget.edit"),
                            color: .blue, theme: theme, active: editing) {
                store.desktopEditing.toggle()
                if store.desktopEditing, !store.document.preferences.desktopEnabled { store.document.preferences.desktopEnabled = true }
            }
            .disabled(store.layout(for: store.selectedDisplayID).widgets.isEmpty && !editing)
            PanelActionTile(symbol: "square.grid.2x2.fill", title: L("menuPanel.studio"), help: L("studio.title"), color: .purple, theme: theme) {
                AppRuntime.shared.showStudio()
            }
            PanelActionTile(symbol: "internaldrive.fill", title: L("storage.title"), help: reclaimable ?? L("storage.title"),
                            color: .teal, theme: theme, value: reclaimable) {
                StorageWindow.show()
            }
        }
    }

    // MARK: Routines

    private var routineGrid: some View {
        let rows = stride(from: 0, to: routines.count, by: 2).map { Array(routines[$0..<min($0 + 2, routines.count)]) }
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(rows, id: \.first) { row in
                GridRow {
                    ForEach(row) { kind in routineCard(kind) }
                    if row.count == 1 { Color.clear.gridCellUnsizedAxes(.vertical) }
                }
            }
        }
    }

    private func routineCard(_ kind: WidgetKind) -> some View {
        let routine = RoutineDescriptor(kind: kind, store: store)
        return Button { routine.toggle() } label: {
            HStack(spacing: 10) {
                NovaRing(progress: routine.progress, color: routine.color, lineWidth: 4) {
                    Image(systemName: routine.running ? "pause.fill" : "play.fill")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(routine.color)
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.localizedName).font(.system(size: 12, weight: .semibold))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(routine.duration).font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 46)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { PanelCardSurface(theme: theme) }
            .contentShape(RoundedRectangle(cornerRadius: panelRadius, style: .continuous))
        }
        .buttonStyle(PanelPressStyle())
        .contextMenu {
            Button(L("timer.reset")) { routine.reset() }
            if kind == .water {
                Button(L("routine.waterAcknowledge")) { store.routines.acknowledgeWater() }.disabled(!routine.running)
                Button(L("routine.snooze")) { store.routines.snoozeWater() }.disabled(!routine.running)
            }
        }
        .accessibilityLabel(kind.localizedName + ", " + L(routine.actionKey))
        .accessibilityValue(routine.duration)
    }

    // MARK: Brightness

    private var brightness: some View {
        // Left to right, as the screens stand on the desk.
        let targets = dimmer.targets.sorted { $0.frame.minX < $1.frame.minX }
        let labels = DisplayDimming.labels(names: targets.map(\.name), minX: targets.map { Double($0.frame.minX) })
        return PanelCard(theme: theme) {
            VStack(alignment: .leading, spacing: 8) {
                PanelCardHeader(symbol: "sun.max.fill", color: .orange, title: L("dimming.title"))
                ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                    brightnessRow(target, name: labels[index].name, side: labels[index].side)
                }
            }
        }
    }

    private func brightnessRow(_ target: DisplayDimmer.Target, name: String, side: DisplayDimming.Side?) -> some View {
        let level = dimmer.level(for: target.id)
        let sideText = side.map { L($0 == .left ? "menuPanel.left" : "menuPanel.right") }
        return HStack(spacing: 8) {
            Image(systemName: "display").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 20).accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
                if let sideText {
                    Text(sideText).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).frame(height: 15)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .fixedSize()
                }
            }
            .frame(width: 104, alignment: .leading)
            .accessibilityHidden(true)
            Slider(value: Binding(get: { 1 - level }, set: { dimmer.setLevel(1 - $0, for: target.id) }),
                   in: (1 - DisplayDimming.maximumLevel)...1)
                .controlSize(.small)
                .accessibilityLabel(L("dimming.title") + ", " + ([name] + [sideText].compactMap { $0 }).joined(separator: ", "))
            Text(DimmingText.value(level, locale: store.locale)).font(.system(size: 11, weight: .medium))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(height: 28)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Spacer()
            Button(L("action.quit")) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .buttonStyle(PanelTextButtonStyle())
        }
    }
}

// MARK: - Shared pieces

private let panelRadius: CGFloat = 14

/// One card surface for every section: the theme's card glass, opaque in matte and Reduce Transparency.
private struct PanelCard<Content: View>: View {
    var theme: Theme
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { PanelCardSurface(theme: theme) }
    }
}

private struct PanelCardSurface: View {
    var theme: Theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
        NovaCardSurface(theme: theme, cornerRadius: panelRadius)
            .clipShape(shape)
            .overlay {
                // Opaque cards on the opaque sheet get a hairline so they still read as cards.
                if theme == .matte || reduceTransparency { shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
            }
            .accessibilityHidden(true)
    }
}

/// Card title: a 20 pt colored tile and a 12 pt semibold title.
private struct PanelCardHeader: View {
    let symbol: String
    let color: Color
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            NovaIconTile(symbol: symbol, color: color, size: 20)
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Control Center style quick action: a colored tile and a short label on a card; accent filled while active.
private struct PanelActionTile: View {
    let symbol: String
    let title: String
    let help: String
    let color: Color
    let theme: Theme
    var active = false
    var value: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                if active {
                    Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    NovaIconTile(symbol: symbol, color: color, size: 30)
                }
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(active ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: panelRadius, style: .continuous).fill(.tint)
                } else {
                    PanelCardSurface(theme: theme)
                        .overlay {
                            RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
                                .fill(Color.primary.opacity(hovering ? 0.06 : 0))
                        }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: panelRadius, style: .continuous))
        }
        .buttonStyle(PanelPressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.snappy(duration: 0.2), value: active)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(value ?? "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Shrinks a little while pressed; dims when disabled.
private struct PanelPressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// 26 pt round icon button for the header: clear at rest, filled on hover and press.
private struct PanelHeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelHeaderButton(configuration: configuration)
    }

    private struct PanelHeaderButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(Color.primary.opacity(configuration.isPressed ? 0.14 : hovering && enabled ? 0.08 : 0), in: Circle())
                .contentShape(Circle())
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .opacity(enabled ? 1 : 0.35)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
        }
    }
}

/// Small secondary text button with a hover fill (quit).
private struct PanelTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelTextButton(configuration: configuration)
    }

    private struct PanelTextButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).frame(height: 22)
                .background(Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0), in: Capsule())
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}
