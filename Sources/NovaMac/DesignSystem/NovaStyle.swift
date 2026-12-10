import SwiftUI

@MainActor private enum NovaBundledWallpapers {
    static let landscape: NSImage? = Bundle.main.url(forResource: "NovaLandscape-v1", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
}

struct NovaBackdrop: View {
    var theme: Theme
    var appearance: SceneAppearance = .init()
    var wallpaper: NSImage? = nil
    @Environment(\.colorScheme) private var colorScheme
    private var dark: Bool { theme == .dark || (theme == .system && colorScheme == .dark) }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let wallpaper {
                    (dark ? Color(white: 0.1) : Color(white: 0.92))
                    Image(nsImage: wallpaper).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                        .overlay(Color.black.opacity(min(0.8, max(0, appearance.wallpaperDim))))
                } else if appearance.background == .landscape, let landscape = NovaBundledWallpapers.landscape {
                    Image(nsImage: landscape).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                        .overlay(Color.black.opacity(dark ? 0.36 : 0.06))
                } else if appearance.background == .solid {
                    (dark ? Color(white: 0.1) : Color(white: 0.92)).overlay(appearance.accent.color.opacity(dark ? 0.07 : 0.03))
                } else {
                    LinearGradient(colors: dark ? [Color(red: 0.045, green: 0.075, blue: 0.13), Color(red: 0.12, green: 0.20, blue: 0.29), Color(red: 0.08, green: 0.15, blue: 0.21)] : [Color(red: 0.75, green: 0.84, blue: 0.94), Color(red: 0.87, green: 0.90, blue: 0.93), Color(red: 0.54, green: 0.70, blue: 0.81)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [appearance.accent.color.opacity(dark ? 0.22 : 0.15), .clear], center: .topTrailing, startRadius: 0, endRadius: max(geometry.size.width, geometry.size.height) * 0.85)
                    RadialGradient(colors: [.white.opacity(dark ? 0.05 : 0.35), .clear], center: UnitPoint(x: 0.32, y: 0.12), startRadius: 0, endRadius: geometry.size.width * 0.65)
                    LandscapeShape().fill(LinearGradient(colors: dark ? [Color(red: 0.17, green: 0.28, blue: 0.37).opacity(0.5), Color(red: 0.08, green: 0.16, blue: 0.22).opacity(0.3)] : [Color(red: 0.41, green: 0.59, blue: 0.72).opacity(0.25), Color(red: 0.42, green: 0.64, blue: 0.76).opacity(0.12)], startPoint: .top, endPoint: .bottom))
                    LandscapeShape().fill(appearance.accent.color.opacity(dark ? 0.10 : 0.055)).offset(y: geometry.size.height * 0.15)
                }
            }
        }.clipped().accessibilityHidden(true)
    }
}

private struct LandscapeShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.height * 0.68))
            path.addCurve(to: CGPoint(x: rect.width, y: rect.height * 0.62), control1: CGPoint(x: rect.width * 0.33, y: rect.height * 0.27), control2: CGPoint(x: rect.width * 0.56, y: rect.height * 0.95))
            path.addLine(to: CGPoint(x: rect.width, y: rect.height))
            path.addLine(to: CGPoint(x: 0, y: rect.height))
            path.closeSubpath()
        }
    }
}

extension View {
    func novaPanelSurface(theme: Theme) -> some View { modifier(NovaPanelSurface(theme: theme)) }
    func novaControlSurface(theme: Theme = .system) -> some View { modifier(NovaControlSurface(theme: theme)) }
}

/// Shared custom-surface treatment; native controls retain their system styling.
enum NovaContrastStyle {
    static func resolved(system: ColorSchemeContrast, preview: ColorSchemeContrast?) -> ColorSchemeContrast {
        #if DEBUG
        return preview ?? system
        #else
        return system
        #endif
    }

    static func borderColor(for contrast: ColorSchemeContrast) -> Color {
        Color.primary.opacity(contrast == .increased ? 0.65 : 0.06)
    }

    static func borderWidth(for contrast: ColorSchemeContrast) -> CGFloat {
        contrast == .increased ? 1.5 : 1
    }

}

// A documented custom environment input for isolated Debug visual acceptance.
// Release always follows the real macOS preference, even if this key is set.
private struct NovaContrastPreviewKey: EnvironmentKey {
    static let defaultValue: ColorSchemeContrast? = nil
}

extension EnvironmentValues {
    var novaContrastPreview: ColorSchemeContrast? {
        get { self[NovaContrastPreviewKey.self] }
        set { self[NovaContrastPreviewKey.self] = newValue }
    }
}

private struct NovaControlSurface: ViewModifier {
    var theme: Theme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .matte || contrast == .increased || reduceTransparency {
            content.background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if contrast == .increased {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(NovaContrastStyle.borderColor(for: contrast), lineWidth: NovaContrastStyle.borderWidth(for: contrast))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: 12))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct NovaPanelSurface: ViewModifier {
    var theme: Theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    func body(content: Content) -> some View {
        content.background {
            if theme == .matte || reduceTransparency || contrast == .increased {
                Color(nsColor: .controlBackgroundColor)
            } else {
                Rectangle().fill(.regularMaterial)
                    .overlay(colorScheme == .dark ? Color.black.opacity(0.09) : Color.white.opacity(0.48))
            }
        }
        .overlay {
            if contrast == .increased {
                Rectangle().strokeBorder(NovaContrastStyle.borderColor(for: contrast), lineWidth: NovaContrastStyle.borderWidth(for: contrast))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

struct NovaCardSurface: View {
    var theme: Theme
    var cornerRadius: Double
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    private var dark: Bool { theme == .dark || (theme == .system && colorScheme == .dark) }
    var body: some View {
        if theme == .matte || reduceTransparency || contrast == .increased {
            RoundedRectangle(cornerRadius: cornerRadius).fill(Color(nsColor: .controlBackgroundColor))
                .overlay {
                    if contrast == .increased {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(NovaContrastStyle.borderColor(for: contrast), lineWidth: NovaContrastStyle.borderWidth(for: contrast))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        } else {
            RoundedRectangle(cornerRadius: cornerRadius).fill(.regularMaterial)
                .overlay(RoundedRectangle(cornerRadius: cornerRadius).fill(dark ? Color.black.opacity(0.04) : Color.white.opacity(0.10)))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(LinearGradient(colors: [.white.opacity(dark ? 0.10 : 0.24), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.22 : 0.65), .white.opacity(dark ? 0.04 : 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
        }
    }
}

extension WidgetKind {
    var catalogColor: Color {
        switch self {
        case .clock, .water: .blue
        case .note: .yellow
        case .system: .cyan
        case .health: .green
        case .prayer: .indigo
        case .weather: .orange
        case .music: .pink
        case .ai: .purple
        case .pomodoro: .red
        case .eye: .teal
        case .breathing: .mint
        case .home: .orange
        }
    }
    func isAvailable(in preferences: AppearancePreferences) -> Bool {
        switch self {
        case .pomodoro: preferences.pomodoroEnabled
        case .eye: preferences.eyeEnabled
        case .breathing: preferences.breathingEnabled
        case .water: preferences.waterEnabled
        default: true
        }
    }
    @MainActor var localizedName: String { L("widget.\(rawValue)") }
}


extension SceneAccent {
    var color: Color {
        switch self {
        case .blue: .blue
        case .purple: .purple
        case .mint: .mint
        case .orange: .orange
        }
    }
}

/// Settings switch that draws its own track: green when on in every window state (AppKit's switch
/// turns gray when its window is not key), neutral gray when off. The Toggle keeps its native
/// accessibility through `accessibilityRepresentation`; the track is a plain button so Full
/// Keyboard Access focuses it, Space flips it and the focus ring follows the capsule.
struct NovaSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            NovaSwitchTrack(isOn: configuration.$isOn)
        } label: {
            configuration.label
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

extension ToggleStyle where Self == NovaSwitchToggleStyle {
    static var nova: NovaSwitchToggleStyle { NovaSwitchToggleStyle() }
}

private struct NovaSwitchTrack: View {
    @Binding var isOn: Bool
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }

    private var size: CGSize {
        switch controlSize {
        case .mini: CGSize(width: 26, height: 15)
        case .small: CGSize(width: 32, height: 18)
        default: CGSize(width: 38, height: 22)
        }
    }

    var body: some View {
        let dark = colorScheme == .dark
        let increased = contrast == .increased
        let green = Color(nsColor: .systemGreen)
        let on = increased && !dark ? green.mix(with: .black, by: 0.2) : green
        let off = Color.primary.opacity(increased ? (dark ? 0.38 : 0.3) : (dark ? 0.22 : 0.12))
        let inset: CGFloat = 2
        let knob = size.height - inset * 2
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                // Circular ends: a continuous capsule's stroke flattens into straight bars at this size.
                Capsule(style: .circular).fill(isOn ? on : off)
                    .overlay {
                        Capsule(style: .circular).inset(by: increased ? 0.5 : 0.25)
                            .stroke(Color.primary.opacity(increased ? 0.6 : (dark ? 0 : 0.06)), lineWidth: increased ? 1 : 0.5)
                    }
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(increased ? 0.45 : 0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
                    .frame(width: knob, height: knob)
                    .padding(inset)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .contentShape(.focusEffect, Capsule(style: .circular))
        .opacity(isEnabled ? 1 : 0.45)
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: isOn)
        .accessibilityHidden(true)
    }
}
