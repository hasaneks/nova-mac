import AppKit
import SwiftUI

/// Routines tab: the focus timer (ruler, quick chips, running ring) beside the enabled routines.
struct NotchFocusModule: View {
    let store: AppStore
    static let height: CGFloat = 176

    var body: some View {
        let kinds = NotchLive.routineKinds(store)
        HStack(spacing: 10) {
            NotchFocusPanel(store: store)
            if !kinds.isEmpty {
                NotchRoutineList(store: store, kinds: kinds).frame(width: 206)
            }
        }
        .frame(height: Self.height)
    }
}

/// Set (ruler + chips) and running (ring + controls) states of the focus timer; the readout morphs between them.
struct NotchFocusPanel: View {
    let store: AppStore
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notchControls) private var controls

    private var routines: RoutineCoordinator { store.routines }
    private var timer: FocusTimer { routines.focus }
    private var descriptor: RoutineDescriptor { .focus(store) }
    private var showsRuler: Bool { timer.phase == .idle || routines.focusEditing }
    static var motion: Animation { .spring(response: 0.46, dampingFraction: 0.84) }

    var body: some View {
        ZStack {
            if showsRuler {
                setState.transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
            } else {
                runningState.transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .notchCard(padding: 14)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Self.motion, value: showsRuler)
        .animation(reduceMotion ? nil : Self.motion, value: timer.phase)
    }

    private func perform(_ action: () -> Void) {
        guard !controls.previewOnly else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : Self.motion) { action() }
    }

    // MARK: Set

    private var setState: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach([5, 10, FocusTimer.pomodoroMinutes], id: \.self) { minutes in
                    chip(text: minutes.formatted(.number.locale(store.locale)),
                         symbol: minutes == FocusTimer.pomodoroMinutes ? "leaf.fill" : nil,
                         label: String(format: L("keepAwake.minutes"), minutes),
                         selected: routines.focusDraftMinutes == minutes) {
                        routines.startFocus(minutes: minutes, purpose: minutes == FocusTimer.pomodoroMinutes ? .pomodoro : .focus)
                    }
                }
                chip(text: nil, symbol: "stopwatch", label: L("focus.stopwatch"), selected: false) { routines.startStopwatch() }
                Spacer(minLength: 0)
                if routines.focusEditing {
                    NotchIconButton(symbol: "xmark", label: L("action.cancel"), size: 24, iconSize: 9) {
                        perform { routines.focusEditing = false }
                    }
                }
            }
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(routines.focusDraftMinutes.formatted(.number.locale(store.locale)))
                        .font(.novaNumber(38, weight: .medium)).monospacedDigit()
                        .contentTransition(.numericText(value: Double(routines.focusDraftMinutes)))
                        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: routines.focusDraftMinutes)
                        .matchedGeometryEffect(id: "focus-time", in: namespace)
                    Text(L("unit.minutes")).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                startButton
            }
            Spacer(minLength: 0)
            NotchTimeRuler(minutes: Binding(get: { routines.focusDraftMinutes }, set: { routines.focusDraftMinutes = $0 }),
                           color: RoutineDescriptor.focusColor(FocusTimer(minutes: 1)))
                .frame(height: 50)
        }
    }

    private var startButton: some View {
        let editing = routines.focusEditing
        let tint = RoutineDescriptor.focusColor(editing ? timer : FocusTimer(minutes: 1))
        return Button {
            perform {
                if editing { routines.applyFocusDraft() }
                else {
                    let minutes = routines.focusDraftMinutes
                    routines.startFocus(minutes: minutes, purpose: minutes == FocusTimer.pomodoroMinutes ? .pomodoro : .focus)
                }
            }
        } label: {
            Label(L(editing ? "action.apply" : "timer.start"), systemImage: editing ? "checkmark" : "play.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16).frame(height: 32)
                .background(tint, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .focusable(controls.keyboardActive)
        .accessibilityLabel(L(editing ? "action.apply" : "timer.start") + ", " + String(format: L("keepAwake.minutes"), routines.focusDraftMinutes))
    }

    private func chip(text: String?, symbol: String?, label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { perform(action) } label: {
            HStack(spacing: 3) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
                if let text { Text(text).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit() }
            }
            .foregroundStyle(Color.white.opacity(selected ? 0.95 : 0.7))
            .padding(.horizontal, 10).frame(minWidth: 34).frame(height: 24)
            .background(Color.white.opacity(selected ? 0.18 : 0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .focusable(controls.keyboardActive)
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: Running

    private var runningState: some View {
        let color = descriptor.color
        let finished = timer.phase == .finished
        return HStack(spacing: 18) {
            Button { perform(openRuler) } label: {
                NovaRing(progress: finished ? 1 : descriptor.progress, color: color, lineWidth: 8) {
                    VStack(spacing: 1) {
                        Text(descriptor.duration)
                            .font(.novaNumber(routines.focusDisplay >= 3600 ? 20 : 25, weight: .medium))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            .contentTransition(.numericText(countsDown: !descriptor.countsUp))
                            .matchedGeometryEffect(id: "focus-time", in: namespace)
                        Text(descriptor.phase).font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(12)
                }
                .frame(width: 128, height: 128)
                .contentShape(Circle())
            }
            .buttonStyle(NotchControlStyle(shape: .circle))
            .focusable(controls.keyboardActive)
            .accessibilityLabel(descriptor.phase)
            .accessibilityValue(descriptor.duration)
            .accessibilityHint(timer.mode == .countdown ? L("focus.changeTime") : L(descriptor.actionKey))

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: descriptor.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                    Text(descriptor.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.white.opacity(0.75))
                    if let end = timer.deadline, timer.isRunning {
                        // Ends at: a wall-clock time, so the user can plan around it.
                        HStack(spacing: 3) {
                            Image(systemName: "flag.checkered").font(.system(size: 9, weight: .bold))
                            Text(end.formatted(.dateTime.hour().minute().locale(store.locale)))
                                .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                        }
                        .foregroundStyle(Color.white.opacity(0.5))
                        .padding(.leading, 6)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(String(format: L("focus.endsAt"), end.formatted(.dateTime.hour().minute().locale(store.locale))))
                    }
                }
                HStack(spacing: 8) {
                    if finished {
                        NotchIconButton(symbol: "arrow.clockwise", label: L("timer.start"), size: 36, iconSize: 13,
                                        fill: color, foreground: .black) { perform { routines.toggleFocus() } }
                    } else {
                        NotchIconButton(symbol: timer.isRunning ? "pause.fill" : "play.fill", label: L(descriptor.actionKey),
                                        size: 36, iconSize: 13, fill: color, foreground: .black) { perform { routines.toggleFocus() } }
                    }
                    if timer.mode == .countdown {
                        plusFive
                    }
                    NotchIconButton(symbol: "stop.fill", label: L("timer.reset"), size: 36, iconSize: 12) {
                        perform { routines.resetFocus() }
                    }
                }
                if finished && timer.purpose == .pomodoro {
                    Button { perform { routines.startFocusBreak() } } label: {
                        Label(L("focus.break"), systemImage: "cup.and.saucer.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.mint)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(Color.mint.opacity(0.16), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(NotchControlStyle(shape: .capsule))
                    .focusable(controls.keyboardActive)
                    .accessibilityLabel(L("focus.break"))
                    .help(L("focus.break"))
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var plusFive: some View {
        Button { perform { routines.extendFocus(minutes: 5) } } label: {
            Text(L("focus.plusFive")).font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 36)
                .background(Color.white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .focusable(controls.keyboardActive)
        .accessibilityLabel(L("focus.plusFive"))
        .help(L("focus.plusFive"))
    }

    /// Tapping the running countdown opens the ruler at the time still left; a stopwatch pauses or resumes.
    private func openRuler() {
        guard timer.mode == .countdown else { routines.toggleFocus(); return }
        let left = Int((routines.focusDisplay / 60).rounded(.up))
        routines.focusDraftMinutes = FocusTimer.clampedMinutes(max(1, left))
        routines.focusEditing = true
    }
}

/// Horizontal minute ruler under a fixed needle: ticks every minute, labels every five.
/// Drag, scroll wheel or two-finger scroll moves it; fast drags snap to five minutes.
struct NotchTimeRuler: View {
    @Binding var minutes: Int
    var color: Color
    var ruler = TimeRuler()
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Unsnapped value while the pointer moves; nil at rest.
    @State private var live: Double?
    @State private var dragStart: Int?
    /// Snap step of the current drag; five-minute snapping holds until the drag clearly slows.
    @State private var dragStep = 1
    @State private var settle: Task<Void, Never>?

    var body: some View {
        NotchRulerTicks(value: live ?? Double(minutes), ruler: ruler)
            .overlay(alignment: .top) {
                Capsule().fill(color).frame(width: 3, height: 26).shadow(color: color.opacity(0.6), radius: 4)
            }
            .contentShape(Rectangle())
            .gesture(drag)
            .background {
                if !controls.previewOnly && !controls.stillFrame {
                    NotchScrollCatcher { event in scroll(event) }
                }
            }
            .focusable(controls.keyboardActive)
            .onKeyPress(.leftArrow) { adjust(-1); return .handled }
            .onKeyPress(.rightArrow) { adjust(1); return .handled }
            .onKeyPress(.downArrow) { adjust(-TimeRuler.majorStep); return .handled }
            .onKeyPress(.upArrow) { adjust(TimeRuler.majorStep); return .handled }
            .onDisappear { settle?.cancel(); live = nil; dragStart = nil; dragStep = 1 }
            .accessibilityElement()
            .accessibilityLabel(L("focus.ruler"))
            .accessibilityValue(String(format: L("keepAwake.minutes"), minutes))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(1)
                case .decrement: adjust(-1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: L("focus.plusFive")) { adjust(TimeRuler.majorStep) }
            .accessibilityAction(named: L("focus.minusFive")) { adjust(-TimeRuler.majorStep) }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard !controls.previewOnly else { return }
                settle?.cancel()
                if dragStart == nil { dragStep = 1 }
                let start = dragStart ?? minutes
                dragStart = start
                live = ruler.liveValue(start: start, translation: value.translation.width)
                dragStep = ruler.step(forVelocity: value.velocity.width, previous: dragStep)
                commit(ruler.snapped(live ?? Double(start), step: dragStep))
            }
            .onEnded { value in
                guard !controls.previewOnly, let start = dragStart else { return }
                dragStart = nil
                // A flick carries on to where it would coast, at five-minute steps when fast.
                commit(ruler.value(start: start, translation: value.predictedEndTranslation.width, velocity: value.velocity.width,
                                   previousStep: dragStep))
                dragStep = 1
                withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)) { live = nil }
            }
    }

    private func scroll(_ event: NSEvent) {
        guard dragStart == nil else { return }
        settle?.cancel()
        let current = live ?? Double(minutes)
        if event.hasPreciseScrollingDeltas {
            let horizontal = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
            let delta = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY
            // Physical finger travel, independent of the natural-scrolling setting; the ruler follows the fingers.
            let finger = event.isDirectionInvertedFromDevice ? delta : -delta
            let next = ruler.liveValue(current: current, scroll: horizontal ? finger : -finger)
            live = next
            commit(ruler.snapped(next, step: 1))
        } else {
            // A mouse wheel notch is one minute.
            let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : -event.scrollingDeltaX
            guard delta != 0 else { return }
            live = nil
            commit(ruler.clamped(minutes + (delta > 0 ? 1 : -1)))
        }
        settle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) { live = nil }
        }
    }

    private func adjust(_ delta: Int) {
        guard !controls.previewOnly else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
            commit(ruler.adjusted(minutes, by: delta))
        }
    }

    private func commit(_ value: Int) {
        guard value != minutes else { return }
        if TimeRuler.crossesMajorTick(from: minutes, to: value) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        minutes = value
    }
}

/// The tick strip; animatable so the ruler glides to a snapped value.
private struct NotchRulerTicks: View, Animatable {
    var value: Double
    var ruler: TimeRuler
    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let middle = size.width / 2
            for minute in ruler.visibleMinutes(value: value, width: size.width) {
                let x = middle + ruler.position(of: Double(minute), value: value)
                let distance = min(1, abs(x - middle) / max(1, middle))
                let fade = max(0, 1 - distance * distance)
                guard fade > 0.01 else { continue }
                let major = minute % TimeRuler.majorStep == 0
                let height: CGFloat = major ? 18 : 9
                let rect = CGRect(x: x - (major ? 1 : 0.6), y: 3, width: major ? 2 : 1.2, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1),
                             with: .color(Color.white.opacity((major ? 0.7 : 0.3) * fade)))
                if major {
                    context.draw(Text("\(minute)").font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.55 * fade)),
                                 at: CGPoint(x: x, y: height + 15))
                }
            }
        }
    }
}

/// Compact rows for the enabled routines next to the focus timer.
struct NotchRoutineList: View {
    let store: AppStore
    let kinds: [WidgetKind]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(kinds, id: \.self) { kind in row(RoutineDescriptor(kind: kind, store: store)) }
        }
    }

    private func row(_ routine: RoutineDescriptor) -> some View {
        HStack(spacing: 9) {
            NovaRing(progress: routine.progress, color: routine.color, lineWidth: 3) {
                Image(systemName: routine.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(routine.color)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(routine.name).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.65)).lineLimit(1)
                Text(routine.duration).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(routine.running ? routine.color : Color.white.opacity(0.85))
                    .contentTransition(.numericText(countsDown: !routine.countsUp))
            }
            Spacer(minLength: 0)
            NotchIconButton(symbol: routine.running ? "pause.fill" : "play.fill",
                            label: routine.name + ", " + L(routine.actionKey),
                            size: 26, iconSize: 9, fill: routine.running ? routine.color : Color.white.opacity(0.1),
                            foreground: routine.running ? .black : .white) { routine.toggle() }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(NotchCardBackground(radius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(routine.name)
        .accessibilityValue(routine.duration + ", " + routine.phase)
    }
}

// MARK: - Scroll capture

/// Views that take scroll events over their area, so the panel's two-finger tab swipe leaves them alone.
@MainActor enum NotchScrollCapture {
    fileprivate static let views = NSHashTable<NotchScrollCatcherView>.weakObjects()

    static func claims(_ event: NSEvent) -> Bool {
        views.allObjects.contains { $0.claims(event) }
    }
}

/// A transparent, click-through view that reports scroll events inside its bounds (local monitor while in a window).
private struct NotchScrollCatcher: NSViewRepresentable {
    var onScroll: (NSEvent) -> Void
    func makeNSView(context: Context) -> NotchScrollCatcherView {
        let view = NotchScrollCatcherView()
        view.onScroll = onScroll
        return view
    }
    func updateNSView(_ view: NotchScrollCatcherView, context: Context) { view.onScroll = onScroll }
}

/// Marks a horizontal scroll area whose content overflows: its own scroll view takes the events (they are not
/// consumed here), and the panel's tab swipe and Shift + wheel leave strokes over it alone.
struct NotchHorizontalScrollClaim: NSViewRepresentable {
    var active: Bool
    func makeNSView(context: Context) -> NotchScrollCatcherView {
        let view = NotchScrollCatcherView()
        view.consumes = false
        view.active = active
        return view
    }
    func updateNSView(_ view: NotchScrollCatcherView, context: Context) { view.active = active }
}

final class NotchScrollCatcherView: NSView {
    var onScroll: ((NSEvent) -> Void)?
    /// False for a passive claim: the area is only reported to the panel, events pass through.
    var consumes = true
    /// A passive claim holds only while its content overflows.
    var active = true
    /// Removes the monitor when the view goes away, even without leaving its window first.
    private let monitor = NotchEventMonitorToken()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitor.token = nil
        NotchScrollCapture.views.remove(self)
        guard window != nil else { return }
        NotchScrollCapture.views.add(self)
        guard consumes else { return }
        monitor.token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let claimed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.claims(event) else { return false }
                self.onScroll?(event)
                return true
            }
            return claimed ? nil : event
        }
    }

    func claims(_ event: NSEvent) -> Bool {
        guard active, let window, event.window === window, !isHiddenOrHasHiddenAncestor, window.isVisible else { return false }
        return bounds.contains(convert(event.locationInWindow, from: nil))
    }
}

private final class NotchEventMonitorToken {
    var token: Any? {
        didSet { if let oldValue { NSEvent.removeMonitor(oldValue) } }
    }
    deinit { if let token { NSEvent.removeMonitor(token) } }
}
