import SwiftUI

/// Size buckets shared by every widget family, measured in logical points (after text scale).
enum WidgetSizeClass: Comparable {
    case tiny, small, medium, large

    init(_ size: CGSize) {
        if size.width < 65 || size.height < 60 { self = .tiny }
        else if size.width < 150 || size.height < 120 { self = .small }
        else if size.width >= 300 && size.height >= 200 { self = .large }
        else { self = .medium }
    }
}

/// The one source for card geometry and type shared by every widget family: the card's inner padding,
/// the radius of tiles inside a card, and the caption, status and overflow type.
/// The card's own corner radius is the scene setting (`SceneAppearance.cornerRadius`).
enum WidgetMetrics {
    /// Inner padding of a card, in logical points.
    static func padding(_ sizeClass: WidgetSizeClass, width: CGFloat) -> CGFloat {
        switch sizeClass {
        case .tiny: 5
        case .small: 12
        case .medium, .large: min(24, max(14, width * 0.065))
        }
    }
    /// Tiles, chips and rows inside a card (service tiles, home tiles, "+3" overflow, forecast rows).
    static func tileRadius(compact: Bool) -> CGFloat { compact ? 10 : 13 }
    static let captionFont = Font.system(size: 13, weight: .semibold)
    static let captionSymbolFont = Font.system(size: 11, weight: .bold)
    static let captionSpacing: CGFloat = 5
    /// "+3" after the last tile or row.
    static func overflowFont(compact: Bool) -> Font { .system(size: compact ? 11 : 13, weight: .semibold) }
    /// Status line of an empty, off or permission state.
    static func statusFont(_ sizeClass: WidgetSizeClass) -> Font {
        .system(size: sizeClass == .small ? 12 : 14, weight: .medium)
    }
    static func statusSymbolSize(_ sizeClass: WidgetSizeClass) -> CGFloat { sizeClass == .small ? 18 : 26 }
}

/// "+3": the entries that did not fit, as a tile matching its neighbors or as a plain row.
struct WidgetOverflowMark: View {
    var count: Int
    var compact = false
    /// Drawn on a tile background, the same shape as the tiles beside it.
    var tile = false
    @Environment(\.widgetPalette) private var palette
    var body: some View {
        Text(verbatim: "+\(count)").font(WidgetMetrics.overflowFont(compact: compact)).monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(maxWidth: tile ? .infinity : nil, maxHeight: tile ? .infinity : nil)
            .background {
                if tile { RoundedRectangle(cornerRadius: WidgetMetrics.tileRadius(compact: compact), style: .continuous).fill(palette.chip) }
            }
            .accessibilityLabel("+\(count)")
    }
}

/// Buttons inside widgets: brighten on hover, squeeze on press, spring back. Keeps the label's own shape.
struct WidgetPressStyle: ButtonStyle {
    /// Scale while pressed; rows and wide tiles use a gentler squeeze than round buttons.
    var pressedScale: CGFloat = 0.9
    func makeBody(configuration: Configuration) -> some View {
        WidgetPressBody(configuration: configuration, pressedScale: pressedScale)
    }
}

private struct WidgetPressBody: View {
    let configuration: ButtonStyleConfiguration
    var pressedScale: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.06 : hovering && enabled ? 0.06 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .focusEffectDisabled()
    }
}

extension ButtonStyle where Self == WidgetPressStyle {
    /// Round and icon buttons in widgets.
    static var widgetPress: WidgetPressStyle { .init() }
    /// Rows and tiles in widgets.
    static var widgetRowPress: WidgetPressStyle { .init(pressedScale: 0.97) }
}

/// Theme-resolved colors for widget content. Text uses semantic `.primary` / `.secondary`
/// through the card's color scheme; these cover surfaces and graphic tracks.
/// One meaning, one hue: system readings use these on widgets, standby and the notch. The notch's black
/// surface takes the lighter `onBlack` tints of the same hues.
enum NovaMetricColor {
    static let cpu = Color(red: 0.30, green: 0.80, blue: 0.45)
    static let memory = Color(red: 0.30, green: 0.60, blue: 1)
    static let battery = Color(red: 1, green: 0.78, blue: 0.2)
    static let charging = cpu
    static let low = Color(red: 1, green: 0.27, blue: 0.23)

    static let cpuOnBlack = Color(red: 0.48, green: 0.84, blue: 0.5)
    static let memoryOnBlack = Color(red: 0.5, green: 0.72, blue: 1)
    static let batteryOnBlack = Color(red: 1, green: 0.8, blue: 0.35)
}

struct WidgetPalette {
    var dark: Bool
    var matte: Bool

    var track: Color { Color.primary.opacity(dark ? 0.13 : 0.08) }
    var chip: Color { Color.primary.opacity(dark ? 0.12 : 0.06) }
    var noteAccent: Color { dark ? Color(red: 0.85, green: 0.72, blue: 0.36) : Color(red: 0.63, green: 0.49, blue: 0.07) }
}

private struct WidgetPaletteKey: EnvironmentKey {
    static let defaultValue = WidgetPalette(dark: false, matte: false)
}

extension EnvironmentValues {
    var widgetPalette: WidgetPalette {
        get { self[WidgetPaletteKey.self] }
        set { self[WidgetPaletteKey.self] = newValue }
    }
}

/// Progress ring used by prayer, routine and system widgets.
struct NovaRing<Center: View>: View {
    var progress: Double
    var color: Color
    var lineWidth: CGFloat
    @ViewBuilder var center: Center
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        ZStack {
            Circle().stroke(palette.track, lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(1, max(0, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center
        }
        .padding(lineWidth / 2)
    }
}

extension NovaRing where Center == EmptyView {
    init(progress: Double, color: Color, lineWidth: CGFloat) {
        self.init(progress: progress, color: color, lineWidth: lineWidth) { EmptyView() }
    }
}

/// Header line of a widget, system-widget style: a tinted glyph and title, optional trailing detail.
struct WidgetCaption: View {
    var title: String
    var symbol: String? = nil
    var tint: Color? = nil
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: WidgetMetrics.captionSpacing) {
            if let symbol { Image(systemName: symbol).font(WidgetMetrics.captionSymbolFont).accessibilityHidden(true) }
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            if let trailing { Text(trailing).lineLimit(1).monospacedDigit().foregroundStyle(.secondary) }
        }
        .font(WidgetMetrics.captionFont)
        .modifier(WidgetCaptionTint(tint: tint))
        .accessibilityElement(children: .combine)
    }
}

/// A caption's accent, darkened or lightened on glass so it keeps 4.5:1 against the tint.
private struct WidgetCaptionTint: ViewModifier {
    var tint: Color?
    @Environment(\.novaGlassText) private var glass
    func body(content: Content) -> some View {
        if let tint, let glass {
            // The trailing count reads as secondary text, not as a faded accent.
            content.foregroundStyle(glass.legible(tint), Color.primary.opacity(0.74))
        } else if let tint {
            content.foregroundStyle(tint)
        } else {
            content.foregroundStyle(.secondary)
        }
    }
}

/// Compact icon button for widget actions; keeps a ≥28pt hit area.
struct WidgetIconButton: View {
    var symbol: String
    var label: String
    var prominent: Color? = nil
    var action: () -> Void
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(prominent == nil ? Color.primary : .white)
                .frame(width: 40, height: 30)
                .background(prominent ?? palette.chip, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.widgetPress)
        .accessibilityLabel(label)
        .help(label)
    }
}

extension Font {
    /// Display numerals in the system widget voice: solid SF figures that stay aligned while ticking.
    static func novaNumber(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
}

/// Truthful unavailable state (off, not connected, loading): family icon, name and the real status.
struct WidgetEmptyState: View {
    var kind: WidgetKind
    var status: String
    var size: CGSize

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        Group {
            if sizeClass == .tiny {
                Image(systemName: kind.symbol).font(.system(size: min(18, max(8, size.height * 0.5))))
                    .foregroundStyle(.secondary).help(status)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    // The same caption as the family's live card.
                    if sizeClass > .small { WidgetCaption(title: kind.localizedName, symbol: kind.symbol, tint: kind.catalogColor) }
                    Spacer(minLength: 0)
                    let glyph = WidgetMetrics.statusSymbolSize(sizeClass)
                    Image(systemName: kind.symbol)
                        .font(.system(size: glyph * 0.62, weight: .semibold))
                        .foregroundStyle(kind.catalogColor)
                        .frame(width: glyph * 1.5, height: glyph * 1.5)
                        .background(kind.catalogColor.opacity(0.14), in: Circle())
                    Text(status).font(WidgetMetrics.statusFont(sizeClass))
                        .foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sizeClass == .tiny ? .center : .bottomLeading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(kind.localizedName)
        .accessibilityValue(status)
    }
}
