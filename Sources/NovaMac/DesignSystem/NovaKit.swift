import AppKit
import SwiftUI

// MARK: - Logo

/// Nova's mark: the app icon itself, so every window carries the same moon and pearl as the Dock.
struct NovaLogo: View {
    var size: CGFloat = 32
    /// A slow glow behind the pearl (welcome, primers). Off under Reduce Motion.
    var glows = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage ?? NSImage())
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .background {
                if glows {
                    Circle().fill(Color(red: 0.55, green: 0.5, blue: 1).opacity(pulse ? 0.55 : 0.25))
                        .frame(width: size * 0.9, height: size * 0.9)
                        .blur(radius: size * (pulse ? 0.32 : 0.22))
                }
            }
            .onAppear {
                guard glows, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { pulse = true }
            }
            .accessibilityLabel("Nova")
    }
}

// MARK: - Icon tile

/// iOS Settings style tile: white glyph on a soft vertical gradient of the feature's color.
struct NovaIconTile: View {
    let symbol: String
    var color: Color
    var size: CGFloat = 28
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [color.mix(with: .white, by: 0.18), color.mix(with: .black, by: 0.08)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
            .shadow(color: color.opacity(0.25), radius: size * 0.12, y: size * 0.05)
            .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// Capsule buttons in the iOS idiom. `.prominent` is the one main action of a screen.
struct NovaCapsuleButtonStyle: ButtonStyle {
    enum Kind { case prominent, glass, plain }
    var kind: Kind = .prominent
    var tint: Color = .accentColor
    var large = true
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 14 : 12.5, weight: .semibold))
            .labelStyle(NovaTrailingIconLabelStyle())
            .padding(.horizontal, large ? 20 : 14).frame(minHeight: large ? 38 : 30)
            .foregroundStyle(foreground)
            .background { background(pressed: configuration.isPressed) }
            .contentShape(Capsule())
            .focusEffectDisabled()
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .prominent: .white
        case .glass: .primary
        case .plain: tint
        }
    }

    @ViewBuilder private func background(pressed: Bool) -> some View {
        switch kind {
        case .prominent:
            Capsule().fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.12), tint.mix(with: .black, by: 0.06)],
                                          startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                .shadow(color: tint.opacity(pressed ? 0.15 : 0.35), radius: pressed ? 4 : 10, y: pressed ? 1 : 4)
        case .glass:
            // A plain tint, not a material: iOS gray buttons, and no edge artifacts inside cards.
            Capsule().fill(Color.primary.opacity(pressed ? 0.14 : (colorScheme == .dark ? 0.12 : 0.07)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75))
        case .plain:
            Capsule().fill(tint.opacity(pressed ? 0.12 : 0))
        }
    }
}

/// Text first, symbol after ("Next →"), the way iOS onboarding buttons read.
private struct NovaTrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) { configuration.title; configuration.icon.font(.system(size: 12, weight: .bold)) }
    }
}

/// Round icon-only button (back, close, more).
struct NovaCircleButtonStyle: ButtonStyle {
    var size: CGFloat = 38
    @Environment(\.colorScheme) private var colorScheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: size * 0.38, weight: .semibold))
            .frame(width: size, height: size)
            .background(Circle().fill(.regularMaterial))
            .overlay(Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.03)))
            .overlay(Circle().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75))
            .contentShape(Circle())
            .focusEffectDisabled()
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == NovaCapsuleButtonStyle {
    static func novaProminent(_ tint: Color, large: Bool = true) -> NovaCapsuleButtonStyle { .init(kind: .prominent, tint: tint, large: large) }
    static var novaGlass: NovaCapsuleButtonStyle { .init(kind: .glass) }
    static func novaPlain(_ tint: Color) -> NovaCapsuleButtonStyle { .init(kind: .plain, tint: tint, large: false) }
}

extension ButtonStyle where Self == NovaCircleButtonStyle {
    static var novaCircle: NovaCircleButtonStyle { .init() }
}

// MARK: - Cards

/// A grouped card (iOS inset grouped list): rows separated by hairlines inside one rounded surface.
struct NovaCard<Content: View>: View {
    var theme: Theme = .system
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .background { NovaCardSurface(theme: theme, cornerRadius: 18) }
    }
}

// MARK: - Motion

/// Rises into place on first appearance, `index` steps later than the item before it.
struct NovaRiseIn: ViewModifier {
    var index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .scaleEffect(shown || reduceMotion ? 1 : 0.97)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.5, dampingFraction: 0.82).delay(0.05 * Double(index))) {
                    shown = true
                }
            }
    }
}

extension View {
    func novaRiseIn(_ index: Int = 0) -> some View { modifier(NovaRiseIn(index: index)) }
}

// MARK: - Settings rows

/// Settings rows the iOS way: each row's symbol sits in a small tile of the page's color.
struct NovaSettingsLabelStyle: LabelStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [color.mix(with: .white, by: 0.15), color.mix(with: .black, by: 0.05)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 22, height: 22)
                .overlay(configuration.icon.font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .symbolVariant(.fill).imageScale(.small))
                .accessibilityHidden(true)
            configuration.title
        }
    }
}
