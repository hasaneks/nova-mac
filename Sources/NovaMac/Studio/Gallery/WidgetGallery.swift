import SwiftUI
import UniformTypeIdentifiers

/// Drag payload for a gallery style dropped on a canvas: "nova.widget/<kind>/<style>".
enum WidgetDragPayload {
    static let prefix = "nova.widget/"
    static func encode(_ kind: WidgetKind, style: String) -> String { prefix + kind.rawValue + "/" + style }
    static func decode(_ value: String) -> (kind: WidgetKind, style: String)? {
        guard value.hasPrefix(prefix) else { return nil }
        let parts = value.dropFirst(prefix.count).split(separator: "/")
        guard parts.count == 2, let kind = WidgetKind(rawValue: String(parts[0])),
              WidgetStyleCatalog.isValid(String(parts[1]), for: kind) else { return nil }
        return (kind, String(parts[1]))
    }
}

/// A widget rendered at a natural size and scaled down, so previews stay crisp and true to the real card.
struct WidgetStylePreview: View {
    let store: AppStore
    let kind: WidgetKind
    let style: String
    var natural = CGSize(width: 340, height: 200)
    var scale: CGFloat = 0.5

    var body: some View {
        var widget = WidgetInstance(kind: kind, text: kind == .note ? L("widget.note") : "")
        widget.style = style
        if kind == .clock { widget.presentation = .card }
        return WidgetCard(widget: widget, store: store, displayID: store.selectedDisplayID)
            .frame(width: natural.width, height: natural.height)
            .environment(\.ambientAnimation, false)
            .environment(\.widgetLivePreview, false)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: natural.width * scale, height: natural.height * scale, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension WidgetKind {
    @MainActor func styleName(_ style: String) -> String { L("style.\(rawValue).\(style)") }
}

/// Family picker plus live style cards; a card drags onto the canvas or adds with one click.
struct WidgetGalleryPanel: View {
    @Bindable var store: AppStore
    @Binding var kind: WidgetKind
    var onAdded: () -> Void
    @State private var hoveredFamily: WidgetKind?
    @State private var hoveredStyle: String?
    @State private var addedStyle: String?
    @Namespace private var familySelection
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var accent: Color { store.sceneAppearance.accent.color }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("studio.gallery")).font(.system(size: 17, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .novaRiseIn(0)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(WidgetKind.allCases) { item in familyTile(item) }
            }
            .padding(6)
            .background { NovaCardSurface(theme: store.mode.theme, cornerRadius: 18) }
            .novaRiseIn(1)
            HStack(spacing: 8) {
                Text(kind.localizedName).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                Spacer()
                if !kind.isAvailable(in: store.document.preferences) {
                    Label(L("widget.disabled"), systemImage: "pause.circle.fill").labelStyle(.titleAndIcon)
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Color.primary.opacity(0.06), in: Capsule())
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.leading, 8)
            VStack(spacing: 12) {
                ForEach(Array(WidgetStyleCatalog.styles(for: kind).enumerated()), id: \.element) { index, style in
                    styleCard(style).novaRiseIn(index)
                }
            }
            .id(kind)
            .transition(.opacity)
        }
        .animation(spring, value: kind)
    }

    private func familyTile(_ item: WidgetKind) -> some View {
        let selected = item == kind
        return Button { withAnimation(spring) { kind = item } } label: {
            VStack(spacing: 5) {
                NovaIconTile(symbol: item.symbol, color: item.catalogColor, size: 32)
                    .scaleEffect(selected ? 1.06 : hoveredFamily == item ? 1.04 : 1)
                Text(item.localizedName).font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1))
                        .matchedGeometryEffect(id: "family", in: familySelection)
                } else if hoveredFamily == item {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { hoveredFamily = hovering ? item : (hoveredFamily == item ? nil : hoveredFamily) }
        }
        .accessibilityLabel(item.localizedName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The style drawn live on a small piece of the scene's backdrop, with its name and an add button.
    private func styleCard(_ style: String) -> some View {
        let hovered = hoveredStyle == style
        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance, wallpaper: store.wallpaperImage)
                WidgetStylePreview(store: store, kind: kind, style: style, natural: CGSize(width: 400, height: 220), scale: 0.56)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(hovered ? 0.25 : 0.12), radius: hovered ? 12 : 6, y: hovered ? 6 : 3)
                    .scaleEffect(hovered ? 1.03 : 1)
            }
            .frame(height: 150)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 17, topTrailingRadius: 17, style: .continuous))
            .draggable(WidgetDragPayload.encode(kind, style: style)) {
                WidgetStylePreview(store: store, kind: kind, style: style, natural: CGSize(width: 340, height: 200), scale: 0.6)
            }
            HStack(spacing: 8) {
                Text(kind.styleName(style)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer()
                Button {
                    store.addWidgetEnablingIfNeeded(kind, style: style)
                    withAnimation(spring) { addedStyle = style }
                    onAdded()
                } label: {
                    Image(systemName: addedStyle == style ? "checkmark" : "plus").font(.system(size: 11, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(accent).shadow(color: accent.opacity(0.35), radius: 5, y: 2))
                }
                .buttonStyle(StudioPressStyle())
                .disabled(!store.canAddWidget)
                .opacity(store.canAddWidget ? 1 : 0.45)
                .help(store.canAddWidget ? L("widget.add") : store.widgetAddStatus)
                .accessibilityLabel(L("widget.add") + ", " + kind.localizedName + ", " + kind.styleName(style))
            }
            .padding(.horizontal, 12).frame(height: 44)
        }
        .background { NovaCardSurface(theme: store.mode.theme, cornerRadius: 18) }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(accent.opacity(hovered ? 0.55 : 0), lineWidth: 1.5)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onHover { hovering in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                hoveredStyle = hovering ? style : (hoveredStyle == style ? nil : hoveredStyle)
            }
        }
        .task(id: addedStyle) {
            guard addedStyle == style else { return }
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(spring) { addedStyle = nil }
        }
    }
}

/// Horizontal strip of the selected widget's styles; the ring slides to the chosen one.
struct WidgetStyleStrip: View {
    @Bindable var store: AppStore
    let widget: WidgetInstance
    @Namespace private var ring
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var accent: Color { store.sceneAppearance.accent.color }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(WidgetStyleCatalog.styles(for: widget.kind), id: \.self) { style in
                    let selected = widget.resolvedStyle == style
                    Button {
                        guard var updated = store.selectedWidget else { return }
                        updated.style = style
                        withAnimation(reduceMotion ? nil : NovaMotion.gentle) { store.updateWidget(updated, coalesce: false) }
                    } label: {
                        VStack(spacing: 7) {
                            WidgetStylePreview(store: store, kind: widget.kind, style: style, natural: CGSize(width: 240, height: 180), scale: 0.4)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                                .padding(3)
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 12.5, style: .continuous).strokeBorder(accent, lineWidth: 2)
                                            .matchedGeometryEffect(id: "ring", in: ring)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill").font(.system(size: 14))
                                            .symbolRenderingMode(.palette).foregroundStyle(.white, accent)
                                            .offset(x: 3, y: -3)
                                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                                    }
                                }
                                .scaleEffect(selected ? 1 : 0.96)
                            Text(widget.kind.styleName(style)).font(.system(size: 11, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("widget.style") + ", " + widget.kind.styleName(style))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 2)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.75), value: widget.resolvedStyle)
    }
}

/// Compact controls floating over the selected widget on the canvas.
struct WidgetFloatingToolbar: View {
    @Bindable var store: AppStore
    let widget: WidgetInstance

    var body: some View {
        HStack(spacing: 2) {
            if WidgetStyleCatalog.styles(for: widget.kind).count > 1 {
                Menu {
                    ForEach(WidgetStyleCatalog.styles(for: widget.kind), id: \.self) { style in
                        Toggle(widget.kind.styleName(style), isOn: Binding(get: { widget.resolvedStyle == style }, set: { _ in update { $0.style = style } }))
                            .toggleStyle(.automatic)
                    }
                } label: { Label(widget.kind.styleName(widget.resolvedStyle), systemImage: "paintpalette") }
                    .menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("widget.style"))
                divider
            }
            Menu {
                ForEach(WidgetGrid.Preset.allCases, id: \.self) { preset in
                    Button(L("widget.size." + preset.rawValue)) {
                        update { $0.width = preset.size.width; $0.height = preset.size.height }
                    }
                }
            } label: { Image(systemName: "square.resize") }
                .menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("widget.size")).help(L("widget.size"))
            divider
            Button { store.duplicateSelectedWidget() } label: { Image(systemName: "plus.square.on.square") }
                .disabled(!store.canAddWidget)
                .accessibilityLabel(L("widget.duplicate")).help(L("widget.duplicate"))
            Button { store.removeWidget(widget.id) } label: { Image(systemName: "trash") }
                .accessibilityLabel(L("widget.remove")).help(L("widget.remove"))
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.borderless)
        .font(.system(size: 12, weight: .medium))
        .controlSize(.small)
        .padding(.horizontal, 10).frame(height: 30)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private var divider: some View { Divider().frame(height: 14).padding(.horizontal, 4) }

    private func update(_ change: (inout WidgetInstance) -> Void) {
        guard var updated = store.layout(for: store.selectedDisplayID).widgets.first(where: { $0.id == widget.id }) else { return }
        change(&updated)
        updated.constrain()
        withAnimation(NovaMotion.snappy) { store.updateWidget(updated, coalesce: false) }
    }
}
