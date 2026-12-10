import SwiftUI
import AppKit

/// A purely visual layer. It receives a verified condition, never fetches or fabricates weather.
struct WeatherAnimationView: View {
    var condition: String
    var weatherEnabled: Bool
    var animationsEnabled: Bool
    var hasCurrentData: Bool
    var freshnessDeadline: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false
    @State private var activity = WeatherWindowActivity()
    @State private var expired = false

    private var kind: WeatherAnimationKind {
        WeatherAnimationPolicy.kind(condition: condition, weatherEnabled: weatherEnabled, animationsEnabled: animationsEnabled,
            hasFreshData: hasCurrentData && !expired && freshnessDeadline > Date(), reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency, lowPower: activity.lowPower, viewVisible: appeared,
            windowVisible: activity.visible, windowOccluded: activity.occluded)
    }
    private var expiryIdentity: ExpiryIdentity { .init(deadline: freshnessDeadline, active: kind != .none) }

    var body: some View {
        Group {
            if kind != .none {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    Canvas(opaque: false, rendersAsynchronously: false) { drawing, size in
                        draw(kind: kind, date: context.date, context: &drawing, size: size)
                    }
                }
            } else { Color.clear }
        }
        .background(WeatherWindowActivityObserver { value in
            if activity != value { activity = value }
        }.frame(width: 0, height: 0))
        .allowsHitTesting(false).accessibilityHidden(true).clipped()
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
        .task(id: expiryIdentity) {
            expired = freshnessDeadline <= Date()
            guard expiryIdentity.active else { return }
            let remaining = freshnessDeadline.timeIntervalSinceNow
            guard remaining > 0 else { return }
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            guard !Task.isCancelled else { return }
            expired = true
        }
    }
    private struct ExpiryIdentity: Equatable { var deadline: Date; var active: Bool }

    private func draw(kind: WeatherAnimationKind, date: Date, context: inout GraphicsContext, size: CGSize) {
        guard kind != .none, size.width > 0, size.height > 0 else { return }
        let time = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
        var path = Path()
        let count = kind == .rain ? 36 : 28
        for index in 0..<count {
            let horizontal = seed(index, salt: 11)
            let vertical = seed(index, salt: 37)
            let speed = kind == .rain ? 52 + seed(index, salt: 61) * 25 : 12 + seed(index, salt: 61) * 10
            let drift = kind == .rain ? -time * 8 : sin(time * 0.45 + horizontal * 6) * 9
            let x = wrapped(horizontal * size.width + drift, modulus: size.width)
            let y = wrapped(vertical * size.height + time * speed, modulus: size.height)
            if kind == .rain {
                let length = 7 + seed(index, salt: 83) * 7
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x - 2.5, y: y + length))
            } else {
                let radius = 1 + seed(index, salt: 83) * 1.1
                path.addEllipse(in: CGRect(x: x, y: y, width: radius * 2, height: radius * 2))
            }
        }
        let color: Color = kind == .rain ? .blue.opacity(colorScheme == .dark ? 0.24 : 0.16) : (colorScheme == .dark ? .white.opacity(0.28) : .cyan.opacity(0.20))
        if kind == .rain { context.stroke(path, with: .color(color), lineWidth: 0.8) }
        else { context.fill(path, with: .color(color)) }
    }
    private func seed(_ index: Int, salt: Int) -> Double {
        Double(((index + 1) * 7919 + salt * 1543) % 10007) / 10007
    }
    private func wrapped(_ value: Double, modulus: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: modulus)
        return remainder < 0 ? remainder + modulus : remainder
    }
}

private struct WeatherWindowActivity: Equatable, Sendable {
    var visible = false
    var occluded = true
    var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
}

private struct WeatherWindowActivityObserver: NSViewRepresentable {
    var onChange: (WeatherWindowActivity) -> Void
    func makeNSView(context: Context) -> ActivityNSView {
        let view = ActivityNSView()
        view.onChange = onChange
        view.start()
        return view
    }
    func updateNSView(_ view: ActivityNSView, context: Context) { view.onChange = onChange; view.scheduleReport() }
    static func dismantleNSView(_ view: ActivityNSView, coordinator: ()) { view.stop() }

    @MainActor final class ActivityNSView: NSView {
        var onChange: ((WeatherWindowActivity) -> Void)?
        private weak var observedWindow: NSWindow?
        private var active = false
        private var last: WeatherWindowActivity?
        private var reportTask: Task<Void, Never>?

        func start() {
            guard !active else { return }
            active = true
            NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: .NSProcessInfoPowerStateDidChange, object: nil)
            observeWindow()
        }
        func stop() {
            active = false
            reportTask?.cancel(); reportTask = nil
            NotificationCenter.default.removeObserver(self)
            observedWindow = nil
            onChange = nil
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); observeWindow() }
        override var isHidden: Bool { didSet { scheduleReport() } }
        private func observeWindow() {
            if let observedWindow { NotificationCenter.default.removeObserver(self, name: nil, object: observedWindow) }
            observedWindow = window
            if active, let window {
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification, NSWindow.didUpdateNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: name, object: window)
                }
            }
            scheduleReport()
        }
        @objc nonisolated private func changed(_ notification: Notification) {
            Task { @MainActor [weak self] in self?.scheduleReport() }
        }
        func scheduleReport() {
            reportTask?.cancel()
            reportTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self, active else { return }
                let window = self.window
                let value = WeatherWindowActivity(visible: window?.isVisible == true && window?.isMiniaturized == false && !isHiddenOrHasHiddenAncestor,
                    occluded: window?.occlusionState.contains(.visible) != true, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
                if last != value { last = value; onChange?(value) }
            }
        }
    }
}
