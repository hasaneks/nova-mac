import SwiftUI

/// What the add sheet hands back: the chosen style, size and theme of the new widget.
struct WidgetAddChoice: Equatable {
    var style: String
    var preset: WidgetGrid.Preset
    /// Nil follows the mode's theme.
    var theme: Theme?
}

/// One widget family before it is added: a large live preview, every style, size and theme, then Add.
struct WidgetAddSheet: View {
    @Bindable var store: AppStore
    let kind: WidgetKind
    var onAdd: (WidgetAddChoice) -> Void
    var onStudio: () -> Void
    var onClose: () -> Void
    @State private var style: String
    @State private var preset: WidgetGrid.Preset = .medium
    @State private var theme: Theme
    @Namespace private var styleSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The sizes offered here; wide is a Studio choice.
    static let presets: [WidgetGrid.Preset] = [.small, .medium, .large]

    init(store: AppStore, kind: WidgetKind, onAdd: @escaping (WidgetAddChoice) -> Void,
         onStudio: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.store = store
        self.kind = kind
        self.onAdd = onAdd
        self.onStudio = onStudio
        self.onClose = onClose
        _style = State(initialValue: WidgetStyleCatalog.defaultStyle(for: kind))
        _theme = State(initialValue: store.mode.theme)
    }

    private var accent: Color { store.sceneAppearance.accent.color }
    private var styles: [String] { WidgetStyleCatalog.styles(for: kind) }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82) }
    private var available: Bool { kind.isAvailable(in: store.document.preferences) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            preview
            if styles.count > 1 { styleStrip }
            option(L("widget.size")) {
                NotchSegmentedControl(selection: $preset, items: Self.presets.map {
                    .init(value: $0, title: L("widget.size." + $0.rawValue), symbol: Self.symbol($0))
                })
            }
            option(L("appearance.theme")) {
                NotchSegmentedControl(selection: $theme, items: Theme.allCases.map {
                    .init(value: $0, title: L("theme." + $0.rawValue), symbol: Self.symbol($0))
                })
            }
            actions
        }
        .padding(24)
        .frame(width: 620)
        .environment(\.locale, store.locale)
        .tint(accent)
        .novaPanelSurface(theme: store.mode.theme)
        .novaBackdropDemand(store: store, presentation: .init(kinds: [kind]))
    }

    private var header: some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: kind.symbol, color: kind.catalogColor, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.localizedName).font(.system(size: 19, weight: .bold, design: .rounded))
                Text(kind.styleName(style))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            Spacer()
            if !available {
                Text(L("widget.disabled")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(Color.primary.opacity(0.07), in: Capsule())
            }
            Button(action: onClose) { Label(L("action.close"), systemImage: "xmark") }
                .buttonStyle(NovaCircleButtonStyle(size: 30))
                .keyboardShortcut(.cancelAction)
                .help(L("action.close"))
        }
    }

    // MARK: Preview

    /// The widget as it will look: drawn at its real desktop size on the wallpaper, scaled to fit.
    private var preview: some View {
        let natural = naturalSize(preset)
        let box = CGSize(width: 572, height: 250)
        let scale = min(1, (box.width - 40) / natural.width, (box.height - 36) / natural.height)
        var widget = WidgetInstance(kind: kind, text: kind == .note ? L("widget.note") : "")
        widget.style = style
        widget.theme = theme == store.mode.theme ? nil : theme
        if kind == .clock { widget.presentation = .card }
        return ZStack {
            NovaBackdrop(theme: theme, appearance: store.sceneAppearance, wallpaper: store.wallpaperImage)
            NovaGlassGroup {
                WidgetCard(widget: widget, store: store, displayID: store.selectedDisplayID)
                    .frame(width: natural.width, height: natural.height)
                    .id(style)
                    .transition(.asymmetric(insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
            }
            .scaleEffect(scale)
            .frame(width: natural.width * scale, height: natural.height * scale)
        }
        .frame(width: box.width, height: box.height)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75))
        .environment(\.widgetLivePreview, false)
        .environment(\.ambientAnimation, false)
        .animation(motion, value: preset)
        .animation(motion, value: style)
        .animation(motion, value: theme)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.localizedName + ", " + L("widget.preview"))
        .accessibilityValue([kind.styleName(style), L("widget.size." + preset.rawValue), L("theme." + theme.rawValue)].joined(separator: ", "))
    }

    /// A preset's size on the selected display, in points.
    private func naturalSize(_ preset: WidgetGrid.Preset) -> CGSize {
        let display = store.displays.first { $0.id == store.selectedDisplayID }
        let screen = display.map { CGSize(width: $0.width, height: $0.height) } ?? CGSize(width: 1512, height: 982)
        return CGSize(width: preset.size.width * screen.width, height: preset.size.height * screen.height)
    }

    static func symbol(_ preset: WidgetGrid.Preset) -> String {
        switch preset {
        case .small: "square"
        case .medium: "rectangle"
        case .large: "square.grid.2x2"
        case .wide: "rectangle.split.2x1"
        }
    }

    static func symbol(_ theme: Theme) -> String {
        switch theme {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        case .matte: "square.fill.on.square"
        }
    }

    // MARK: Styles

    private var styleStrip: some View {
        option(L("widget.style")) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(styles, id: \.self) { item in styleTile(item) }
                }
                .padding(.vertical, 4).padding(.horizontal, 2)
            }
            // More styles than fit: the trailing edge fades to show the strip scrolls.
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    if styles.count > 4 {
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: 36)
                    }
                }
            }
        }
    }

    private func styleTile(_ item: String) -> some View {
        let selected = item == style
        return Button {
            withAnimation(motion) { style = item }
        } label: {
            VStack(spacing: 7) {
                WidgetStylePreview(store: store, kind: kind, style: item, natural: CGSize(width: 300, height: 190), scale: 0.4)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(4)
                    .background {
                        RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.primary.opacity(0.05))
                        if selected {
                            RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(accent, lineWidth: 2.5)
                                .matchedGeometryEffect(id: "ring", in: styleSelection)
                        }
                    }
                Text(kind.styleName(item))
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? accent : Color.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(WidgetTilePressStyle())
        .accessibilityLabel(L("widget.style") + ", " + kind.styleName(item))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func option<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 10) {
            Button(action: onStudio) { Label(L("widgets.editInStudio"), systemImage: "slider.horizontal.3") }
                .buttonStyle(.novaGlass)
            Spacer()
            Button {
                onAdd(WidgetAddChoice(style: style, preset: preset, theme: theme == store.mode.theme ? nil : theme))
            } label: {
                Label(L(available ? "widget.add" : "widget.enableAndAdd"), systemImage: "plus")
            }
            .buttonStyle(.novaProminent(accent))
            .keyboardShortcut(.defaultAction)
            .disabled(!store.canAddWidget)
            .help(store.canAddWidget ? L("widget.add") : store.widgetAddStatus)
            .accessibilityValue(store.canAddWidget ? "" : store.widgetAddStatus)
        }
        .padding(.top, 2)
    }
}

/// Thumbnails and catalog cards: a soft lift on hover, a quick squeeze on press.
struct WidgetTilePressStyle: ButtonStyle {
    var lift: CGFloat = 1.03
    func makeBody(configuration: Configuration) -> some View {
        WidgetTilePressBody(configuration: configuration, lift: lift)
    }
}

private struct WidgetTilePressBody: View {
    let configuration: ButtonStyleConfiguration
    var lift: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.96 : hovering && enabled ? lift : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hovering)
            .onHover { hovering = $0 }
            .focusEffectDisabled()
    }
}
