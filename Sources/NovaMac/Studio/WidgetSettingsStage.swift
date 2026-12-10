import SwiftUI

/// Coordinate space of the Widgets page; the add flight measures the catalog cards and the stage screen in it.
enum WidgetSettingsSpace { static let name = "nova.widgetSettings" }

/// The selected display as a small live desktop: wallpaper, menu bar, camera notch and the real widget cards,
/// drawn at the display's own point size and scaled into a bezel. Not interactive; Studio edits the layout.
struct WidgetDesktopStage: View {
    @Bindable var store: AppStore
    /// A widget still flying in from the catalog stays hidden until it lands.
    var hiddenWidgetID: UUID?
    /// A widget that has just landed gets a short accent ring.
    var highlightedWidgetID: UUID?
    /// The screen's frame in `WidgetSettingsSpace`, for the add flight.
    var onScreenFrame: (CGRect) -> Void = { _ in }
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 296

    private var display: DisplayInfo? { store.displays.first { $0.id == store.selectedDisplayID } }
    /// The display's point size; a 16:10 laptop when the display is unknown.
    private var natural: CGSize { store.widgetAreaSize(for: store.selectedDisplayID) }
    private var widgets: [WidgetInstance] {
        store.layout(for: store.selectedDisplayID).widgets.filter { $0.kind.isAvailable(in: store.document.preferences) }
    }
    private var accent: Color { store.sceneAppearance.accent.color }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8) }

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geometry in
                let screen = fitted(in: CGSize(width: geometry.size.width - 72, height: geometry.size.height - 58))
                ZStack {
                    RadialGradient(colors: [accent.opacity(0.16), .clear], center: .center, startRadius: 10, endRadius: geometry.size.width * 0.55)
                        .accessibilityHidden(true)
                    VStack(spacing: 0) {
                        screenView(screen)
                        base(width: screen.width)
                    }
                    .offset(y: 4)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .frame(height: Self.height)
            .background { NovaCardSurface(theme: store.mode.theme, cornerRadius: 22) }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if store.displays.count > 1 {
                NotchSegmentedControl(selection: Binding(get: { store.selectedDisplayID },
                                                         set: { id in withAnimation(motion) { store.selectedDisplayID = id } }),
                                      items: store.displays.map { .init(value: $0.id, title: $0.name, symbol: $0.notchHeight > 0 || $0.isBuiltIn ? "laptopcomputer" : "display") },
                                      compact: true)
                    .fixedSize()
                    .accessibilityLabel(L("studio.display"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func fitted(in box: CGSize) -> CGSize {
        let aspect = natural.width / natural.height
        let width = min(max(1, box.width), max(1, box.height) * aspect)
        return CGSize(width: width, height: width / aspect)
    }

    @ViewBuilder private func screenView(_ size: CGSize) -> some View {
        let scale = size.width / natural.width
        ZStack(alignment: .top) {
            NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance, wallpaper: store.wallpaperImage)
            NovaGlassGroup {
                ZStack(alignment: .topLeading) {
                    Color.clear
                    ForEach(widgets) { widget in card(widget) }
                }
            }
            .frame(width: natural.width, height: natural.height)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .animation(motion, value: widgets.map(\.id))
            menuBar(scale: scale)
            if widgets.isEmpty { emptyHint.frame(maxHeight: .infinity).transition(.opacity.combined(with: .scale(scale: 0.9))) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.28), radius: 16, y: 10)
        .environment(\.widgetLivePreview, false)
        .environment(\.ambientAnimation, false)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WidgetSettingsSpace.name)).insetBy(dx: 5, dy: 5) } action: { onScreenFrame($0) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((display?.name ?? L("studio.display")) + ", " + L("widget.preview"))
        .accessibilityValue(widgets.isEmpty ? L("widgets.stage.empty") : widgets.map(\.kind.localizedName).joined(separator: ", "))
    }

    private func card(_ widget: WidgetInstance) -> some View {
        let frame = CGSize(width: max(1, widget.width * natural.width), height: max(1, widget.height * natural.height))
        let highlighted = widget.id == highlightedWidgetID
        return WidgetCard(widget: widget, store: store, displayID: store.selectedDisplayID)
            .frame(width: frame.width, height: frame.height)
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: store.sceneAppearance.cornerRadius, style: .continuous)
                        .strokeBorder(accent, lineWidth: 6)
                        .shadow(color: accent.opacity(0.6), radius: pulse ? 26 : 8)
                        .scaleEffect(pulse ? 1.03 : 1)
                        .onAppear {
                            pulse = false
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.55).repeatCount(3, autoreverses: true)) { pulse = true }
                        }
                        .transition(.opacity)
                }
            }
            .opacity(widget.id == hiddenWidgetID ? 0 : 1)
            .position(x: (widget.x + widget.width / 2) * natural.width, y: (widget.y + widget.height / 2) * natural.height)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .allowsHitTesting(false)
    }

    /// A translucent menu bar with the camera housing on notched displays.
    private func menuBar(scale: CGFloat) -> some View {
        let height = max(5, 24 * scale)
        return ZStack(alignment: .top) {
            Rectangle().fill(.ultraThinMaterial).frame(height: height)
                .overlay(alignment: .leading) {
                    HStack(spacing: height * 0.6) {
                        Image(systemName: "applelogo").font(.system(size: height * 0.55))
                        ForEach(0..<3, id: \.self) { index in
                            Capsule().fill(Color.primary.opacity(0.35)).frame(width: height * (index == 0 ? 1.6 : 1.1), height: height * 0.22)
                        }
                    }
                    .padding(.leading, height * 0.7)
                }
                .overlay(alignment: .trailing) {
                    NovaLogo(size: height * 0.62).padding(.trailing, height * 0.7)
                }
            if let display, display.notchHeight > 0 {
                UnevenRoundedRectangle(bottomLeadingRadius: height * 0.45, bottomTrailingRadius: height * 0.45, style: .continuous)
                    .fill(Color.black)
                    .frame(width: max(12, display.notchWidth * scale), height: max(height, display.notchHeight * scale))
            }
        }
        .accessibilityHidden(true)
    }

    private var emptyHint: some View {
        Label(L("widgets.stage.empty"), systemImage: "square.dashed")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityHidden(true)
    }

    /// Laptop base for a notched display, a stand for an external one.
    @ViewBuilder private func base(width: CGFloat) -> some View {
        if (display?.notchHeight ?? 1) > 0 {
            UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                .frame(width: width + 46, height: 9)
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4).fill(Color.black.opacity(0.25)).frame(width: 52, height: 3.5)
                }
                .shadow(color: .black.opacity(0.2), radius: 6, y: 4)
                .accessibilityHidden(true)
        } else {
            VStack(spacing: 0) {
                Rectangle().fill(LinearGradient(colors: [Color(white: 0.5), Color(white: 0.7)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 44, height: 20)
                Capsule().fill(Color(white: 0.62)).frame(width: 110, height: 5)
            }
            .accessibilityHidden(true)
        }
    }
}
