import SwiftUI

/// Studio's right panel: the widget gallery, the selected widget's settings, or the scene's.
/// Settings sit in the Notch page's grouped cards.
struct StudioInspector: View {
    @Bindable var store: AppStore
    @Binding var catalogPreviewKind: WidgetKind?
    @State private var customSizeExpanded = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    private var accent: Color { store.sceneAppearance.accent.color }
    private var theme: Theme { store.mode.theme }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84) }

    /// Which page shows; pages cross-fade as the selection changes.
    private enum Page: Hashable { case gallery, widget(UUID), scene }
    private var page: Page {
        if catalogPreviewKind != nil { return .gallery }
        if let widget = store.selectedWidget { return .widget(widget.id) }
        return .scene
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let kind = catalogPreviewKind {
                        catalogPreview(kind)
                    } else if let widget = store.selectedWidget {
                        widgetInspector(widget)
                    } else {
                        sceneInspector
                    }
                }
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(page)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(x: 14)), removal: .opacity))
            }
            .scrollIndicators(.automatic)
            .controlSize(.small)
            .lineLimit(1)
            .animation(spring, value: page)
            if catalogPreviewKind == nil, store.selectedWidget != nil {
                widgetActions.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(spring, value: catalogPreviewKind == nil && store.selectedWidget != nil)
        .labelStyle(NotchRowLabelStyle())
    }

    // MARK: Widget

    @ViewBuilder private func widgetInspector(_ widget: WidgetInstance) -> some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: widget.kind.symbol, color: widget.kind.catalogColor, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(widget.kind.localizedName).font(.system(size: 17, weight: .bold)).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(store.displays.first { $0.id == store.selectedDisplayID }?.name ?? "")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .novaRiseIn(0)
        if WidgetStyleCatalog.styles(for: widget.kind).count > 1 {
            NotchCardSection(title: L("widget.style"), theme: theme) {
                WidgetStyleStrip(store: store, widget: widget)
            }
            .novaRiseIn(1)
        }
        NotchCardSection(title: L("widget.size"), theme: theme) {
            StudioSizePresetPicker(selection: presetBinding, accent: accent)
                .padding(.vertical, 4)
                .accessibilityLabel(L("widget.size"))
            disclosureRow(L("widget.customSize"), symbol: "slider.horizontal.below.rectangle", color: .gray, expanded: $customSizeExpanded)
            if customSizeExpanded {
                percentageRow("widget.width", symbol: "arrow.left.and.right", color: .blue, keyPath: \.width, range: 0.12...1)
                percentageRow("widget.height", symbol: "arrow.up.and.down", color: .blue, keyPath: \.height, range: 0.12...1)
            }
        }
        .novaRiseIn(2)
        NotchCardSection(title: L("scene.appearance"), theme: theme) {
            StudioStackedRow(title: L("widget.presentation"), symbol: "rectangle.on.rectangle", color: .indigo) {
                NotchSegmentedControl(selection: widgetBinding(\.presentation, fallback: .card), items: [
                    .init(value: WidgetPresentation.card, title: L("widget.presentation.card"), symbol: "rectangle.fill"),
                    .init(value: WidgetPresentation.floating, title: L("widget.presentation.floating"), symbol: "rectangle.dashed"),
                ])
                .accessibilityLabel(L("widget.presentation"))
            }
            NotchRow(title: L("widget.transparency"), symbol: "circle.lefthalf.filled", color: .gray) {
                HStack(spacing: 8) {
                    Slider(value: widgetBinding(\.opacity, fallback: 1), in: 0.2...1)
                        .frame(width: 72)
                        .accessibilityLabel(L("widget.transparency"))
                    Text(percent(store.selectedWidget?.opacity ?? 1)).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                        .accessibilityHidden(true)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Label(L("appearance.theme"), systemImage: "circle.righthalf.filled").environment(\.notchRowTint, .purple)
                StudioThemeChips(selection: widgetBinding(\.theme, fallback: nil),
                                 choices: [nil, .light, .dark, .matte], accent: accent)
                    .accessibilityLabel(L("appearance.theme"))
            }
            .padding(.vertical, 2)
        }
        .novaRiseIn(3)
        if widget.kind == .clock {
            NotchCardSection(title: widget.kind.localizedName, theme: theme) {
                ClockInspector(store: store, widget: widget)
            }
            .novaRiseIn(4)
        }
        if widget.kind == .note {
            NotchCardSection(title: widget.kind.localizedName, theme: theme) {
                if store.hidesPrivateContent(on: store.selectedDisplayID) {
                    Label(L("privacy.hidden"), systemImage: "shield.fill").foregroundStyle(.secondary).environment(\.notchRowTint, .gray)
                } else {
                    AppleNoteInspector(store: store, widget: widget)
                }
            }
            .novaRiseIn(4)
        }
        NotchCardSection(title: L("widget.position"), theme: theme) {
            percentageRow("widget.horizontal", symbol: "arrow.left.and.right.square", color: .teal, keyPath: \.x, range: 0...max(0, 1 - widget.width))
            percentageRow("widget.vertical", symbol: "arrow.up.and.down.square", color: .teal, keyPath: \.y, range: 0...max(0, 1 - widget.height))
            NotchRow(title: L("widget.align"), symbol: "align.horizontal.center", color: .mint) {
                HStack(spacing: 6) {
                    Button { alignWidget(horizontal: true) } label: { Label(L("widget.centerHorizontal"), systemImage: "align.horizontal.center") }
                        .accessibilityLabel(L("widget.centerHorizontal")).help(L("widget.centerHorizontal"))
                    Button { alignWidget(horizontal: false) } label: { Label(L("widget.centerVertical"), systemImage: "align.vertical.center") }
                        .accessibilityLabel(L("widget.centerVertical")).help(L("widget.centerVertical"))
                }
                .buttonStyle(NovaCircleButtonStyle(size: 28))
            }
        }
        .novaRiseIn(5)
    }

    private var widgetActions: some View {
        HStack(spacing: 8) {
            Button { withAnimation(spring) { store.duplicateSelectedWidget() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.square.on.square").font(.system(size: 11, weight: .semibold))
                    Text(L("widget.duplicate"))
                }.frame(maxWidth: .infinity)
            }
            .disabled(!store.canAddWidget).help(store.widgetAddStatus)
            .accessibilityLabel(L("widget.duplicate"))
            Button(role: .destructive) { withAnimation(spring) { store.removeSelectedWidget() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash").font(.system(size: 11, weight: .semibold))
                    Text(L("widget.removeShort"))
                }
                .foregroundStyle(Color.red)
                .frame(maxWidth: .infinity)
            }
            .accessibilityLabel(L("widget.remove"))
        }
        .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5) }
    }

    private var presetBinding: Binding<WidgetGrid.Preset?> {
        Binding(get: {
            guard let widget = store.selectedWidget else { return nil }
            return WidgetGrid.preset(matching: widget.width, widget.height)
        }, set: { preset in
            guard let preset, var updated = store.selectedWidget else { return }
            updated.width = preset.size.width; updated.height = preset.size.height
            updated.constrain()
            withAnimation(NovaMotion.snappy) { store.updateWidget(updated, coalesce: false) }
        })
    }

    /// A row that opens more rows under it; the chevron turns.
    private func disclosureRow(_ title: String, symbol: String, color: Color, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(spring) { expanded.wrappedValue.toggle() }
        } label: {
            HStack {
                Label(title, systemImage: symbol).environment(\.notchRowTint, color)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(L(expanded.wrappedValue ? "settings.status.on" : "settings.status.off"))
    }

    private func percentageRow(_ key: String, symbol: String, color: Color, keyPath: WritableKeyPath<WidgetInstance, Double>,
                               range: ClosedRange<Double>) -> some View {
        let controlRange = range.upperBound > range.lowerBound ? range : 0...0.0001
        let step = min(0.01, controlRange.upperBound - controlRange.lowerBound)
        return NotchRow(title: L(key), symbol: symbol, color: color) {
            HStack(spacing: 8) {
                Slider(value: widgetBinding(keyPath, fallback: range.lowerBound), in: controlRange, step: step)
                    .frame(width: 72)
                    .disabled(range.upperBound <= range.lowerBound)
                    .accessibilityLabel(L(key))
                Text(percent(store.selectedWidget?[keyPath: keyPath] ?? 0)).font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.locale(store.locale).precision(.fractionLength(0)))
    }

    private func widgetBinding<Value>(_ path: WritableKeyPath<WidgetInstance, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { store.selectedWidget?[keyPath: path] ?? fallback }, set: { value in
            guard var widget = store.selectedWidget else { return }
            widget[keyPath: path] = value; widget.constrain(); store.updateWidget(widget)
        })
    }

    private func alignWidget(horizontal: Bool) {
        guard var widget = store.selectedWidget else { return }
        if horizontal { widget.x = (1 - widget.width) / 2 } else { widget.y = (1 - widget.height) / 2 }
        withAnimation(spring) { store.updateWidget(widget) }
    }

    // MARK: Scene

    @ViewBuilder private var sceneInspector: some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: "square.stack.3d.up.fill", color: accent, size: 40)
            TextField(L("scene.name"), text: Binding(get: { store.mode.currentScene.nameKey.map { L($0) } ?? store.mode.currentScene.name }, set: { store.renameScene($0) }))
                .font(.system(size: 17, weight: .bold)).textFieldStyle(.plain)
                .accessibilityLabel(L("scene.name"))
        }
        .novaRiseIn(0)
        if placedWidgets.isEmpty {
            catalogPreview(.clock)
        } else {
            NotchCardSection(title: L("studio.layers"), theme: theme) {
                ForEach(placedWidgets) { widget in layerRow(widget) }
            }
            .animation(spring, value: placedWidgets.map(\.id))
            .novaRiseIn(1)
        }
        NotchCardSection(title: L("appearance.theme"), theme: theme) {
            StudioThemeChips(selection: Binding(get: { Optional(store.mode.theme) }, set: { if let value = $0 { store.setTheme(value) } }),
                             choices: Theme.allCases.map { Optional($0) }, accent: accent)
                .padding(.vertical, 4)
                .accessibilityLabel(L("appearance.theme"))
        }
        .novaRiseIn(2)
        NotchCardSection(title: L("scene.appearance"), theme: theme) {
            SceneAppearanceSettingsView(store: store)
        }
        .novaRiseIn(3)
        NotchCardSection(title: L("wallpaper.title"), theme: theme) {
            WallpaperSettingsView(store: store)
        }
        .novaRiseIn(4)
        NotchCardSection(title: L("mode.name"), theme: theme) {
            HStack(spacing: 10) {
                NovaIconTile(symbol: "rectangle.stack.fill", color: .gray, size: 26)
                TextField(L("mode.name"), text: Binding(get: { store.mode.nameKey.map { L($0) } ?? store.mode.name }, set: { store.renameMode($0) }))
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .accessibilityLabel(L("mode.name"))
                Button(role: .destructive) { store.removeMode() } label: { Label(L("mode.remove"), systemImage: "trash") }
                    .buttonStyle(NovaCircleButtonStyle(size: 28))
                    .foregroundStyle(Color.red)
                    .accessibilityLabel(L("mode.remove")).help(L("mode.remove"))
                    .disabled(store.document.modes.count <= 1)
                    .opacity(store.document.modes.count <= 1 ? 0.4 : 1)
            }
        }
        .novaRiseIn(5)
    }

    private var placedWidgets: [WidgetInstance] { store.layout(for: store.selectedDisplayID).widgets }

    private func layerRow(_ widget: WidgetInstance) -> some View {
        let number = String((placedWidgets.firstIndex(where: { $0.id == widget.id }) ?? 0) + 1)
        return HStack(spacing: 8) {
            Button {
                withAnimation(spring) { catalogPreviewKind = nil; store.selectedWidgetID = widget.id }
            } label: {
                HStack(spacing: 12) {
                    NovaIconTile(symbol: widget.kind.symbol, color: widget.kind.catalogColor, size: 26)
                    Text(widget.kind.localizedName).font(.system(size: 13)).lineLimit(1)
                    Spacer(minLength: 0)
                    if !widget.kind.isAvailable(in: store.document.preferences) {
                        Image(systemName: "pause.circle.fill").foregroundStyle(.secondary)
                    }
                    Text(number).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("action.select") + " " + widget.kind.localizedName + " " + number)
            Button(role: .destructive) { withAnimation(spring) { store.removeWidget(widget.id) } } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 15)).symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.red.opacity(0.85))
                    .frame(width: 22, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(StudioPressStyle())
            .accessibilityLabel(L("widget.remove") + " " + widget.kind.localizedName + " " + number)
            .help(L("widget.remove"))
        }
        .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    private func catalogPreview(_ kind: WidgetKind) -> some View {
        WidgetGalleryPanel(store: store, kind: Binding(get: { catalogPreviewKind ?? kind }, set: { catalogPreviewKind = $0 })) {
            if store.selectedWidgetID != nil { withAnimation(spring) { catalogPreviewKind = nil } }
        }
    }
}

/// Theme swatches in a row; the ring slides to the chosen one. `nil` means "follow the mode".
struct StudioThemeChips: View {
    @Binding var selection: Theme?
    let choices: [Theme?]
    var accent: Color
    @Namespace private var ring
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(choices, id: \.self) { choice in
                let selected = choice == selection
                let title = L(choice.map { "theme.\($0.rawValue)" } ?? "theme.inherit")
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72)) { selection = choice }
                } label: {
                    VStack(spacing: 6) {
                        swatch(choice)
                            .frame(width: 44, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.75))
                            .padding(3)
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 10.5, style: .continuous).strokeBorder(accent, lineWidth: 2)
                                        .matchedGeometryEffect(id: "ring", in: ring)
                                }
                            }
                            .scaleEffect(selected ? 1 : 0.96)
                        Text(title).font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func swatch(_ theme: Theme?) -> some View {
        switch theme {
        case nil:
            ZStack {
                LinearGradient(colors: [accent.opacity(0.35), accent.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "link").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
            }
        case .system?:
            HStack(spacing: 0) { Color(white: 0.96); Color(white: 0.16) }
                .overlay(miniCard(dark: false).offset(x: -8)).overlay(miniCard(dark: true).offset(x: 8))
        case .light?:
            LinearGradient(colors: [Color(white: 0.98), Color(red: 0.86, green: 0.89, blue: 0.95)], startPoint: .top, endPoint: .bottom)
                .overlay(miniCard(dark: false))
        case .dark?:
            LinearGradient(colors: [Color(white: 0.22), Color(red: 0.08, green: 0.09, blue: 0.14)], startPoint: .top, endPoint: .bottom)
                .overlay(miniCard(dark: true))
        case .matte?:
            Color(red: 0.86, green: 0.85, blue: 0.82).overlay(miniCard(dark: false, matte: true))
        }
    }

    private func miniCard(dark: Bool, matte: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(matte ? Color(white: 0.95) : dark ? Color.white.opacity(0.18) : Color.white.opacity(0.95))
            .frame(width: 18, height: 12)
            .shadow(color: .black.opacity(dark ? 0 : 0.12), radius: 1, y: 0.5)
    }
}

/// A card row whose control sits under its title, for controls too wide to share the line in the inspector.
struct StudioStackedRow<Control: View>: View {
    let title: String
    let symbol: String
    let color: Color
    @ViewBuilder var control: Control
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).environment(\.notchRowTint, color)
            control.padding(.leading, 38)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

/// Widget size presets drawn as their grid shapes; the highlight slides between them.
struct StudioSizePresetPicker: View {
    @Binding var selection: WidgetGrid.Preset?
    var accent: Color
    @Namespace private var highlight
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(WidgetGrid.Preset.allCases, id: \.self) { preset in
                let selected = preset == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78)) { selection = preset }
                } label: {
                    VStack(spacing: 7) {
                        shape(preset, selected: selected).frame(height: 22)
                        Text(L("widget.size." + preset.rawValue))
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white)
                                .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.12), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "highlight", in: highlight)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("widget.size") + ", " + L("widget.size." + preset.rawValue))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)))
        .accessibilityElement(children: .contain)
    }

    private func shape(_ preset: WidgetGrid.Preset, selected: Bool) -> some View {
        let cells = preset.cells
        let size = CGSize(width: CGFloat(cells.columns) * 8 + CGFloat(cells.columns - 1) * 2,
                          height: CGFloat(cells.rows) * 9 + CGFloat(cells.rows - 1) * 2)
        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(selected ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.primary.opacity(0.22)))
            .frame(width: size.width, height: size.height)
            .scaleEffect(selected ? 1.08 : 1)
    }
}
