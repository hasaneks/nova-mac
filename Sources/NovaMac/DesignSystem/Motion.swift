import SwiftUI

/// Shared motion vocabulary so every surface moves the same way.
enum NovaMotion {
    /// Dynamic-Island style shell resize: quick, slightly springy, no overshoot wobble.
    static let island = Animation.interpolatingSpring(stiffness: 300, damping: 28)
    static let snappy = Animation.snappy(duration: 0.25)
    static let gentle = Animation.smooth(duration: 0.45)
    /// Content entering after its container has grown.
    static func staggered(_ index: Int, base: Double = 0.08) -> Animation {
        .smooth(duration: 0.35).delay(0.06 * Double(index) + base)
    }
    /// Notch content following its growing shell: starts as soon as the shell has visible room, settles fast.
    static func reveal(_ index: Int) -> Animation {
        .spring(response: 0.3, dampingFraction: 0.92).delay(0.02 + 0.045 * Double(index))
    }
    /// Content leaving before its container shrinks.
    static let exit = Animation.easeOut(duration: 0.12)
    /// A glyph popping into place (device symbol, charging bolt): springy, one small overshoot.
    static let pop = Animation.spring(response: 0.42, dampingFraction: 0.62)
    /// A level filling up (battery ring, charge bar).
    static func fill(_ duration: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: duration) }
    /// HUD level steps: quick and settled.
    static let level = Animation.spring(response: 0.24, dampingFraction: 0.86)
    /// Tab content and in-panel swaps.
    static let content = Animation.spring(response: 0.34, dampingFraction: 0.9)
}

/// Whether continuous ambient animation (rain, stars, flip clock) may run on this surface.
/// Surfaces turn it off when hidden; Reduce Motion and Low Power Mode always turn it off.
private struct AmbientAnimationKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var ambientAnimation: Bool {
        get { self[AmbientAnimationKey.self] }
        set { self[AmbientAnimationKey.self] = newValue }
    }
}

/// Reads the environment and system state once per render to decide if a scene animates.
struct AnimationGate {
    let allowed: Bool
    @MainActor init(environment allowed: Bool, reduceMotion: Bool) {
        self.allowed = allowed && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}

/// Card entrance used inside expanding containers: scale, blur and fade together.
struct NovaEntrance: ViewModifier {
    var visible: Bool
    var index: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible || reduceMotion ? 1 : 0.94, anchor: .top)
            .blur(radius: visible || reduceMotion ? 0 : 6)
            .animation(reduceMotion ? .linear(duration: 0.12) : NovaMotion.staggered(index), value: visible)
    }
}

extension View {
    func novaEntrance(_ visible: Bool, index: Int = 0) -> some View { modifier(NovaEntrance(visible: visible, index: index)) }
}
