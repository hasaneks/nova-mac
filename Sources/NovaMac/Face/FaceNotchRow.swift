import SwiftUI

/// The notch's face scan beat: corner brackets breathe around a face while the camera looks, then turn
/// into a green check or a red cross that shakes once. Static frames under Reduce Motion.
struct FaceNotchRow: View {
    let state: FaceUnlock.NotchState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false
    @State private var shake: CGFloat = 0

    static let height: CGFloat = 52
    static let width: CGFloat = 250

    var body: some View {
        HStack(spacing: 12) {
            glyph.frame(width: 34, height: 34)
            Text(L(titleKey))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
                .contentTransition(.opacity)
                .lineLimit(1)
        }
        .offset(x: shake)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7), value: state)
        .onAppear { startBreathing() }
        .onChange(of: state) { _, new in
            if new == .scanning { startBreathing() } else { breathing = false }
            if new == .failed, !reduceMotion { shakeOnce() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L(titleKey))
    }

    private var titleKey: String {
        switch state {
        case .scanning: "face.scanning"
        case .recognized: "face.test.ok"
        case .failed: "face.test.fail"
        }
    }

    @ViewBuilder private var glyph: some View {
        ZStack {
            Image(systemName: "viewfinder")
                .font(.system(size: 30, weight: .thin))
                .foregroundStyle(tint)
                .scaleEffect(state == .scanning && breathing ? 1.08 : 0.94)
                .opacity(state == .scanning ? 1 : 0)
            Image(systemName: symbol)
                .font(.system(size: state == .scanning ? 15 : 24, weight: .medium))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, options: .repeating, isActive: state == .scanning && !reduceMotion)
        }
    }

    private var symbol: String {
        switch state {
        case .scanning: "face.smiling"
        case .recognized: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        }
    }

    private var tint: Color {
        switch state {
        case .scanning: .white
        case .recognized: Color(red: 0.2, green: 0.85, blue: 0.4)
        case .failed: Color(red: 1, green: 0.32, blue: 0.3)
        }
    }

    private func startBreathing() {
        guard state == .scanning, !reduceMotion else { return }
        breathing = false
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { breathing = true }
    }

    private func shakeOnce() {
        let steps: [CGFloat] = [-7, 6, -4, 3, 0]
        for (index, value) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 * Double(index)) {
                withAnimation(.linear(duration: 0.06)) { shake = value }
            }
        }
    }
}
