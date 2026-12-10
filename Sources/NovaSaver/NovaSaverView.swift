import ScreenSaver
import SwiftUI

/// Nova as a macOS screen saver. It runs inside Apple's sandboxed screen-saver host, so it
/// cannot read Nova's document or providers; it shows only what it can compute itself.
@objc(NovaSaverView)
final class NovaSaverView: ScreenSaverView {
    private var hosting: NSHostingView<SaverClock>?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1
        let hosting = NSHostingView(rootView: SaverClock(isPreview: isPreview))
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
        self.hosting = hosting
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }
    override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
    }
}

private struct SaverClock: View {
    var isPreview: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            GeometryReader { geometry in
                let scale = max(0.15, min(geometry.size.width / 1440, geometry.size.height / 900))
                let minuteOfDay = Calendar.current.component(.hour, from: context.date) * 60
                    + Calendar.current.component(.minute, from: context.date)
                let night = minuteOfDay >= 22 * 60 || minuteOfDay < 7 * 60
                let step = Double(minuteOfDay / 3)
                VStack(spacing: 24 * scale) {
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.system(size: 28 * scale, weight: .medium))
                        .foregroundStyle(night ? Self.nightTone : Self.accent)
                    Text(context.date.formatted(Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.system(size: 320 * scale, weight: .thin))
                        .tracking(-10 * scale).monospacedDigit()
                        .foregroundStyle(night ? Self.nightTone : Color(white: 0.96))
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Slow drift against burn-in; the screen saver may run for hours.
                .offset(x: sin(step) * 12 * scale, y: cos(step * 0.7) * 10 * scale)
                .animation(.easeInOut(duration: 2), value: minuteOfDay)
            }
        }
        .background(Color.black)
    }

    private static let accent = Color(red: 0.96, green: 0.67, blue: 0.35)
    private static let nightTone = Color(red: 0.62, green: 0.16, blue: 0.13)
}
