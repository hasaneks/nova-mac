import AppKit
import SwiftUI

/// Colors of a lit light and a running fan, shared by the notch tiles, the detail strip and the widget.
@MainActor enum HomeLook {
    /// Warm white for a light that reports no color.
    static let warmDefault = SmartLightColor.RGB(red: 1, green: 0.76, blue: 0.42)
    static let fanTint = Color(red: 0.38, green: 0.82, blue: 0.98)

    /// What the light gives off, nudged toward white so a dimmed fill still reads as light; nil while off.
    static func lightRGB(_ device: SmartDevice) -> SmartLightColor.RGB? {
        guard device.kind == .light, device.isActive else { return nil }
        let rgb = SmartLightColor.rgb(of: device) ?? warmDefault
        func lift(_ value: Double) -> Double { value + (1 - value) * 0.12 }
        return .init(red: lift(rgb.red), green: lift(rgb.green), blue: lift(rgb.blue))
    }

    static func color(_ rgb: SmartLightColor.RGB) -> Color { Color(red: rgb.red, green: rgb.green, blue: rgb.blue) }

    /// Light fills take dark text; deep colors (blue, purple, red) keep white.
    static func isBright(_ rgb: SmartLightColor.RGB) -> Bool {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue) > 0.4
    }

    static let ink = Color.black.opacity(0.8)

    /// Six colors and white for the detail strip, as `hs_color`.
    static let swatches: [(key: String, hue: Int, saturation: Int)] = [
        ("red", 2, 88), ("orange", 28, 92), ("green", 135, 72), ("blue", 214, 86), ("purple", 272, 78), ("pink", 326, 68)]

    static func swatchColor(hue: Int, saturation: Int) -> Color {
        color(SmartLightColor.rgb(SmartHS(hue: Double(hue), saturation: Double(saturation))))
    }

    /// The kelvin range as gradient stops, warm on the left.
    static func kelvinGradient(_ range: ClosedRange<Int>) -> LinearGradient {
        let stops = (0...6).map { index -> Color in
            let kelvin = range.lowerBound + (range.upperBound - range.lowerBound) * index / 6
            return color(SmartLightColor.rgb(kelvin: kelvin))
        }
        return LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
    }
}

/// Slider moves send at most one call per pause; the store keeps only the newest behind a running call.
@MainActor enum HomeAdjust {
    private static var scheduled: [String: Task<Void, Never>] = [:]

    /// `immediate` on release; otherwise after a short pause in the drag.
    static func send(_ action: SmartAction, to id: SmartDeviceID, immediate: Bool) {
        let key = id.stringValue + "|" + (action.slot ?? "")
        scheduled[key]?.cancel()
        scheduled[key] = nil
        guard !immediate else { SmartHomeStore.shared.perform(action, on: id); return }
        scheduled[key] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            scheduled[key] = nil
            SmartHomeStore.shared.perform(action, on: id)
        }
    }
}

/// Trackpad ticks while dragging a level: one at every tenth and a firmer one at either end.
@MainActor enum HomeHaptics {
    static func level(from old: Int, to new: Int, range: ClosedRange<Int>, enabled: Bool) {
        guard enabled, old != new else { return }
        let performer = NSHapticFeedbackManager.defaultPerformer
        if new == range.lowerBound || new == range.upperBound {
            performer.perform(.levelChange, performanceTime: .now)
        } else if old / 10 != new / 10 {
            performer.perform(.alignment, performanceTime: .now)
        }
    }

    static func step(enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// A surface filled from the left to `fraction`. The content is drawn twice, once for the empty part and once,
/// clipped to the fill, for the filled part, so text and icons stay legible across the edge.
struct HomeLevelSurface<Content: View>: View {
    let fraction: Double
    let fill: Color
    let base: Color
    let cornerRadius: CGFloat
    @ViewBuilder let content: (_ onFill: Bool) -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let clamped = min(1, max(0, fraction))
        ZStack {
            content(false)
            content(true)
                .mask { LevelFillShape(fraction: clamped) }
                .accessibilityHidden(true)
        }
        .background {
            ZStack {
                base
                LevelFillShape(fraction: clamped)
                    .fill(LinearGradient(colors: [fill.mix(with: .white, by: 0.08), fill], startPoint: .top, endPoint: .bottom))
            }
        }
        .clipShape(shape)
    }
}

/// The filled part of a level, from the left edge; animates its width.
struct LevelFillShape: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width * min(1, max(0, fraction)), height: rect.height))
    }
}

/// Icon in a circle; a running fan's speed as a ring around it.
struct HomeGlyph: View {
    let symbol: String
    let size: CGFloat
    let foreground: Color
    let disc: Color
    var ring: Double?
    var ringColor: Color = HomeLook.fanTint
    var glow: Color?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(foreground)
            .shadow(color: glow ?? .clear, radius: glow == nil ? 0 : 5)
            .frame(width: size, height: size)
            .background(disc, in: Circle())
            .overlay {
                if let ring {
                    Circle().stroke(ringColor.opacity(0.22), lineWidth: 2.5)
                    Circle().trim(from: 0, to: min(1, max(0.02, ring)))
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .accessibilityHidden(true)
    }
}

/// The large brightness or fan speed slider of the detail strip: drag or click anywhere on it.
struct HomeLevelSlider: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let fill: Color
    /// Dark text on the fill (a light color); white on deep ones.
    let darkInk: Bool
    let leading: String
    let trailing: String
    let locale: Locale
    let haptics: Bool
    /// Snaps a dragged value (fan steps); identity for brightness.
    var snap: (Double) -> Int = { Int($0.rounded()) }
    var step: Int = 10
    let onChange: (_ value: Int, _ final: Bool) -> Void
    @State private var dragValue: Int?
    @State private var startValue: Int?
    @State private var width: CGFloat = 1

    var body: some View {
        let shown = dragValue ?? value
        let span = Double(range.upperBound - range.lowerBound)
        let fraction = span > 0 ? Double(shown - range.lowerBound) / span : 0
        HomeLevelSurface(fraction: fraction, fill: fill, base: Color.white.opacity(0.1), cornerRadius: 11) { onFill in
            let ink = onFill && darkInk ? HomeLook.ink : Color.white.opacity(onFill ? 1 : 0.7)
            HStack(spacing: 8) {
                Image(systemName: leading).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text(NotchLive.percent(Double(shown), locale: locale))
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                Image(systemName: trailing).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 30)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                // A click jumps to the spot; a drag then follows the pointer.
                let raw = Double(range.lowerBound) + span * Double(drag.location.x / width)
                let next = min(range.upperBound, max(range.lowerBound, snap(raw)))
                HomeHaptics.level(from: dragValue ?? value, to: next, range: range, enabled: haptics)
                if dragValue != next { dragValue = next; onChange(next, false) }
            }
            .onEnded { _ in
                if let dragValue { onChange(dragValue, true) }
                dragValue = nil
            })
        .animation(dragValue == nil ? .smooth(duration: 0.25) : nil, value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(NotchLive.percent(Double(shown), locale: locale))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? step : direction == .decrement ? -step : 0
            onChange(min(range.upperBound, max(range.lowerBound, snap(Double(value + delta)))), true)
        }
    }
}

/// Color temperature: a warm-to-cool gradient with a knob at the light's kelvin.
struct HomeKelvinSlider: View {
    let range: ClosedRange<Int>
    let value: Int?
    let locale: Locale
    let haptics: Bool
    let onChange: (_ kelvin: Int, _ final: Bool) -> Void
    @State private var dragValue: Int?
    @State private var width: CGFloat = 1

    var body: some View {
        let span = Double(range.upperBound - range.lowerBound)
        let shown = dragValue ?? value
        GeometryReader { proxy in
            let knob: CGFloat = 22
            let travel = max(1, proxy.size.width - knob - 6)
            ZStack(alignment: .leading) {
                // Without a knob (off, or showing a color) the gradient alone invites a pick.
                Capsule().fill(HomeLook.kelvinGradient(range))
                if let shown {
                    let fraction = span > 0 ? Double(shown - range.lowerBound) / span : 0
                    Circle().fill(HomeLook.color(SmartLightColor.rgb(kelvin: shown)))
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: 3))
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .offset(x: 3 + travel * CGFloat(min(1, max(0, fraction))))
                }
            }
        }
        .frame(height: 28)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let raw = Double(range.lowerBound) + span * Double(min(1, max(0, (drag.location.x - 14) / max(1, width - 28))))
                let next = min(range.upperBound, max(range.lowerBound, Int((raw / 50).rounded()) * 50))
                if let previous = dragValue ?? value, previous / 500 != next / 500 {
                    HomeHaptics.step(enabled: haptics)
                }
                if dragValue != next { dragValue = next; onChange(next, false) }
            }
            .onEnded { _ in
                if let dragValue { onChange(dragValue, true) }
                dragValue = nil
            })
        .animation(dragValue == nil ? .smooth(duration: 0.25) : nil, value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("home.colorTemperature"))
        .accessibilityValue(shown.map { HomeText.kelvin($0, locale: locale) } ?? "")
        .accessibilityAdjustableAction { direction in
            let current = value ?? (range.lowerBound + range.upperBound) / 2
            let delta = direction == .increment ? 250 : direction == .decrement ? -250 : 0
            onChange(min(range.upperBound, max(range.lowerBound, current + delta)), true)
        }
    }
}

/// A tile whose connection's last read failed while other connections are live: its state may be old.
struct HomeStaleBadge: View {
    var color: Color = NotchLive.awaitingYellow
    var size: CGFloat = 10

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

/// The provider's own small glyph in a tile's corner, when favorites come from more than one provider.
struct HomeProviderGlyph: View {
    let provider: SmartHomeProviderID
    let color: Color
    var size: CGFloat = 9

    var body: some View {
        Image(systemName: provider.symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}
