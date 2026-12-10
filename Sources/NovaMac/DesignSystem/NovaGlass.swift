import SwiftUI
import AppKit

/// What a widget surface sits on: the desktop behind its own window, or other content in the same window.
enum NovaGlassBackdrop: Sendable {
    case desktop, window
}

/// How a card surface is drawn after theme and accessibility are resolved.
enum NovaSurfaceFinish: Equatable, Sendable {
    /// Liquid Glass on macOS 26, a live material with a tint on macOS 15.
    case glass
    /// Frosted paper: opaque, no refraction.
    case matte
    /// Reduce Transparency or Increase Contrast: opaque with a clear border.
    case solid
}

private struct NovaGlassBackdropKey: EnvironmentKey {
    static let defaultValue = NovaGlassBackdrop.window
}

// Debug-only: draws the macOS 15 material path on macOS 26 for visual acceptance. Release ignores it.
private struct NovaGlassLegacyPreviewKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var novaGlassBackdrop: NovaGlassBackdrop {
        get { self[NovaGlassBackdropKey.self] }
        set { self[NovaGlassBackdropKey.self] = newValue }
    }
    var novaGlassLegacyPreview: Bool {
        get { self[NovaGlassLegacyPreviewKey.self] }
        set { self[NovaGlassLegacyPreviewKey.self] = newValue }
    }
    /// Debug-only Reduce Transparency stand-in; the system value is read-only in the environment.
    var novaReduceTransparencyPreview: Bool {
        get { self[NovaReduceTransparencyPreviewKey.self] }
        set { self[NovaReduceTransparencyPreviewKey.self] = newValue }
    }
}

private struct NovaReduceTransparencyPreviewKey: EnvironmentKey {
    static let defaultValue = false
}

/// Set by a glass card on its content: the tint the text sits on (nil off glass).
enum NovaGlassText: Sendable, Equatable {
    case light, dark

    /// Worst-case luminance of the tinted glass behind text: the light scrim over a mid wallpaper, the dark
    /// scrim over a bright one.
    var backgroundLuminance: Double { self == .light ? 0.68 : 0.1 }

    /// The accent darkened (light glass) or lightened (dark glass) just enough for 4.5:1 against the tint.
    /// The hue stays; an accent that already passes is returned unchanged.
    func legible(_ color: Color) -> Color {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return color }
        let base = (Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent))
        let target: Double = self == .light ? 0.0 : 1.0
        for step in 0...20 {
            let t = Double(step) / 20
            let mixed = (base.0 + (target - base.0) * t, base.1 + (target - base.1) * t, base.2 + (target - base.2) * t)
            if Self.contrast(Self.luminance(mixed), backgroundLuminance) >= 4.5 {
                return step == 0 ? color : Color(.sRGB, red: mixed.0, green: mixed.1, blue: mixed.2, opacity: rgb.alphaComponent)
            }
        }
        return self == .light ? .black : .white
    }

    static func luminance(_ rgb: (Double, Double, Double)) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }

    static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
}

private struct NovaGlassTextKey: EnvironmentKey {
    static let defaultValue: NovaGlassText? = nil
}

extension EnvironmentValues {
    var novaGlassText: NovaGlassText? {
        get { self[NovaGlassTextKey.self] }
        set { self[NovaGlassTextKey.self] = newValue }
    }
}

/// Accent-colored labels (captions, weekday) stay readable on glass; elsewhere the accent is used as is.
private struct NovaAccentForeground: ViewModifier {
    var color: Color
    @Environment(\.novaGlassText) private var glass
    func body(content: Content) -> some View {
        content.foregroundStyle(glass.map { $0.legible(color) } ?? color)
    }
}

extension View {
    func novaAccentForeground(_ color: Color) -> some View { modifier(NovaAccentForeground(color: color)) }
}

enum NovaTransparencyStyle {
    static func reduced(system: Bool, preview: Bool) -> Bool {
        #if DEBUG
        return system || preview
        #else
        return system
        #endif
    }
}

/// Theme-tuned values for glass, matte and solid cards.
struct NovaGlassTone: Equatable, Sendable {
    var dark: Bool

    /// Legibility layer between the glass and the content. Light enough to keep refraction, dense enough
    /// for `.secondary` text over both snowy and night wallpapers.
    var scrim: [Color] {
        dark ? [Color(white: 0.06).opacity(0.36), Color(white: 0.04).opacity(0.48)]
             : [Color.white.opacity(0.48), Color.white.opacity(0.60)]
    }
    /// The macOS 15 material is thinner than Liquid Glass, so it gets a denser tint.
    var fallbackScrim: [Color] {
        dark ? [Color(white: 0.10).opacity(0.42), Color(white: 0.06).opacity(0.55)]
             : [Color.white.opacity(0.46), Color.white.opacity(0.60)]
    }
    var paper: [Color] {
        dark ? [Color(white: 0.175), Color(white: 0.150)]
             : [Color(red: 0.972, green: 0.965, blue: 0.947), Color(red: 0.952, green: 0.944, blue: 0.922)]
    }
    var solid: Color { Color(nsColor: .controlBackgroundColor) }
    /// Top-lit rim, brightest along the upper edge.
    var rim: [Color] {
        dark ? [Color.white.opacity(0.30), Color.white.opacity(0.08), Color.white.opacity(0.04)]
             : [Color.white.opacity(0.95), Color.white.opacity(0.35), Color.white.opacity(0.20)]
    }
    /// Soft sheen from the upper leading corner.
    var specular: [Color] {
        dark ? [Color.white.opacity(0.07), Color.white.opacity(0.0)]
             : [Color.white.opacity(0.22), Color.white.opacity(0.0)]
    }
    var paperRim: Color { dark ? Color.white.opacity(0.07) : Color.black.opacity(0.07) }
    var solidRim: Color { Color.primary.opacity(dark ? 0.32 : 0.26) }
    /// Tight contact shadow, then the diffuse ambient one.
    var contactShadow: Color { .black.opacity(dark ? 0.30 : 0.10) }
    var ambientShadow: Color { .black.opacity(dark ? 0.32 : 0.12) }
}

extension View {
    /// Card glass behind this view. Applied to the content itself so text on Liquid Glass gets system vibrancy.
    func novaGlassSurface(_ finish: NovaSurfaceFinish, dark: Bool, cornerRadius: CGFloat) -> some View {
        modifier(NovaGlassSurfaceModifier(finish: finish, tone: NovaGlassTone(dark: dark), cornerRadius: cornerRadius))
    }

    /// Two-layer shadow outside a (possibly translucent) card; the inside stays untouched.
    func novaCardShadow(_ tone: NovaGlassTone, cornerRadius: CGFloat, enabled: Bool = true) -> some View {
        background { if enabled { NovaCardShadow(tone: tone, cornerRadius: cornerRadius) } }
    }
}

/// Formerly a `GlassEffectContainer`. A container draws every glass shape of its subtree in one shared pass, and
/// because the cards' glass is a background (not the glass's own content), that pass landed over the card text:
/// Studio's canvas and the add sheet showed blurred widgets on macOS 26. Each card now draws its own glass
/// behind its content, exactly like the desktop panels, which never used the container.
struct NovaGlassGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content }
}

private struct NovaGlassSurfaceModifier: ViewModifier {
    var finish: NovaSurfaceFinish
    var tone: NovaGlassTone
    var cornerRadius: CGFloat
    @Environment(\.novaGlassBackdrop) private var backdrop
    @Environment(\.novaGlassLegacyPreview) private var legacyPreview
    private var liquidGlass: Bool {
        #if DEBUG
        if legacyPreview { return false }
        #endif
        if #available(macOS 26.0, *) { return true }
        return false
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

    @ViewBuilder func body(content: Content) -> some View {
        switch finish {
        case .solid:
            content.background { shape.fill(tone.solid) }
                .overlay { shape.strokeBorder(tone.solidRim, lineWidth: 1).allowsHitTesting(false).accessibilityHidden(true) }
        case .matte:
            content.background {
                shape.fill(LinearGradient(colors: tone.paper, startPoint: .top, endPoint: .bottom))
                    .overlay { shape.fill(LinearGradient(colors: [Color.white.opacity(tone.dark ? 0.03 : 0.35), .clear], startPoint: .top, endPoint: .center)) }
            }
            .overlay { shape.strokeBorder(tone.paperRim, lineWidth: 0.75).allowsHitTesting(false).accessibilityHidden(true) }
        case .glass:
            if #available(macOS 26.0, *), liquidGlass {
                // Glass sits behind the content, not around it: Liquid Glass would otherwise flip text
                // between dark and light by wallpaper luminance and ignore the chosen theme.
                onGlass(content)
                    .background {
                        Color.clear.glassEffect(.regular, in: shape)
                            .overlay { shape.fill(LinearGradient(colors: tone.scrim, startPoint: .top, endPoint: .bottom)) }
                    }
                    .overlay { highlights(rimWidth: 0.5) }
            } else {
                onGlass(content)
                    .background {
                        ZStack {
                            NovaVisualEffect(material: tone.dark ? .hudWindow : .popover,
                                             blending: backdrop == .desktop ? .behindWindow : .withinWindow,
                                             dark: tone.dark)
                            LinearGradient(colors: tone.fallbackScrim, startPoint: .top, endPoint: .bottom)
                        }
                        .clipShape(shape)
                    }
                    .overlay { highlights(rimWidth: 0.75) }
            }
        }
    }

    /// Text on the tinted glass: accents adapt through `novaGlassText`, and the secondary and tertiary
    /// levels are denser than the system's so captions and units keep 4.5:1 over bright wallpapers.
    private func onGlass(_ content: Content) -> some View {
        content
            .environment(\.novaGlassText, tone.dark ? .dark : .light)
            .foregroundStyle(.primary, Color.primary.opacity(0.74), Color.primary.opacity(0.58))
    }

    private func highlights(rimWidth: CGFloat) -> some View {
        ZStack {
            shape.fill(LinearGradient(colors: tone.specular, startPoint: .topLeading, endPoint: UnitPoint(x: 0.55, y: 0.6)))
                .blendMode(.plusLighter)
            shape.strokeBorder(LinearGradient(colors: tone.rim, startPoint: .top, endPoint: .bottom), lineWidth: rimWidth)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct NovaCardShadow: View {
    var tone: NovaGlassTone
    var cornerRadius: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(Color.black).shadow(color: tone.contactShadow, radius: 1.5, y: 1)
            shape.fill(Color.black).shadow(color: tone.ambientShadow, radius: 16, y: 8)
        }
        // Cut the card's own area out so the shadow never darkens translucent glass.
        .mask {
            Rectangle().padding(-48)
                .overlay { shape.blendMode(.destinationOut) }
                .compositingGroup()
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// macOS 15 material. Always `.active`: desktop widget panels never become key.
struct NovaVisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode
    var dark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.isEmphasized = false
        update(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { update(view) }

    private func update(_ view: NSVisualEffectView) {
        if view.material != material { view.material = material }
        if view.blendingMode != blending { view.blendingMode = blending }
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if view.appearance?.name != appearance?.name { view.appearance = appearance }
    }
}
