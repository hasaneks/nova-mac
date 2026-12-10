import SwiftUI

/// One table describing Pomodoro, eye, breathing and water so every surface reads the same state.
@MainActor struct RoutineDescriptor {
    let kind: WidgetKind
    let store: AppStore
    /// The notch focus timer (countdown or stopwatch) instead of `kind`'s routine.
    var focus = false

    static func focus(_ store: AppStore) -> RoutineDescriptor { RoutineDescriptor(kind: .pomodoro, store: store, focus: true) }

    private var timer: FocusTimer { store.routines.focus }
    var symbol: String {
        guard focus else { return kind.symbol }
        if timer.mode == .stopwatch { return "stopwatch" }
        return timer.purpose == .rest ? "cup.and.saucer.fill" : "timer"
    }
    var countsUp: Bool { focus && timer.mode == .stopwatch }
    /// What surfaces call this timer: the routine's name, or the focus timer's mode and purpose.
    var name: String {
        guard focus else { return kind.localizedName }
        if timer.mode == .stopwatch { return L("focus.stopwatch") }
        switch timer.purpose {
        case .focus: return L("focus.title")
        case .pomodoro: return WidgetKind.pomodoro.localizedName
        case .rest: return L("routine.phase.shortBreak")
        }
    }

    var routine: RoutineKind {
        if focus { return .focus }
        return switch kind {
        case .pomodoro: .pomodoro
        case .eye: .eye
        case .water: .water
        default: .breathing
        }
    }
    var color: Color {
        if focus { return Self.focusColor(timer) }
        return switch kind {
        case .pomodoro: Color(red: 1, green: 0.54, blue: 0.24)
        case .eye: .teal
        case .water: Color(red: 0.30, green: 0.61, blue: 1)
        default: .mint
        }
    }
    var running: Bool {
        if focus { return timer.isRunning }
        return switch kind {
        case .pomodoro: store.routines.pomodoroRunning
        case .eye: store.routines.eyeRunning
        case .water: store.routines.waterRunning
        default: store.routines.breathingRunning
        }
    }
    var remaining: TimeInterval {
        if focus { return store.routines.focusDisplay }
        return switch kind {
        case .pomodoro: store.routines.pomodoroRemaining
        case .eye: store.routines.eyeRemaining
        case .water: store.routines.waterRemaining
        default: store.routines.breathingRemaining
        }
    }
    var total: TimeInterval {
        if focus { return timer.duration }
        let preferences = store.document.routines
        switch kind {
        case .pomodoro:
            switch store.routines.pomodoroPhase {
            case .work: return preferences.pomodoro.work
            case .shortBreak: return preferences.pomodoro.shortBreak
            case .longBreak: return preferences.pomodoro.longBreak
            }
        case .eye: return store.routines.eyeResting ? Double(preferences.eyeRestSeconds) : Double(preferences.eyeIntervalMinutes * 60)
        case .water: return Double(preferences.waterIntervalMinutes * 60)
        default: return Double(preferences.breathingDurationMinutes * 60)
        }
    }
    /// Fraction of the current interval already elapsed; idle timers read as empty.
    var progress: Double {
        if focus {
            let shown = store.routines.focusDisplay
            if countsUp { return shown.truncatingRemainder(dividingBy: 60) / 60 }
            return timer.duration > 0 ? min(1, max(0, 1 - shown / timer.duration)) : 0
        }
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / total))
    }
    var duration: String {
        // A stopwatch counts up from zero; counting down rounds up so 0:00 means done.
        let seconds = max(0, Int(countsUp ? remaining.rounded(.down) : remaining.rounded(.up)))
        if focus { return Self.clockText(seconds) }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    var phase: String {
        guard focus else { return L(store.routineStatusKey(for: routine)) }
        switch timer.phase {
        case .paused: return L("routine.paused")
        case .finished: return L("focus.finished")
        case .idle, .running:
            if timer.mode == .stopwatch { return L("focus.stopwatch") }
            return L(timer.purpose == .rest ? "routine.phase.shortBreak" : "focus.title")
        }
    }
    var actionKey: String {
        if focus { return running ? "timer.pause" : (timer.phase == .paused ? "timer.resume" : "timer.start") }
        return kind == .pomodoro ? store.pomodoroActionKey : (running ? "timer.pause" : "timer.start")
    }
    /// The collapsed notch's narrow wing: H:MM without seconds from an hour, so the text never grows toward the camera.
    var compactDuration: String {
        guard focus else { return duration }
        let seconds = max(0, Int(countsUp ? remaining.rounded(.down) : remaining.rounded(.up)))
        return FocusTimer.compactClockText(seconds, countsUp: countsUp)
    }
    /// M:SS, or H:MM:SS from an hour.
    static func clockText(_ seconds: Int) -> String {
        let value = max(0, seconds)
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
    static func focusColor(_ timer: FocusTimer) -> Color {
        if timer.mode == .stopwatch { return Color(red: 0.52, green: 0.78, blue: 1) }
        switch timer.purpose {
        case .focus: return Color(red: 1, green: 0.71, blue: 0.28)
        case .pomodoro: return Color(red: 1, green: 0.54, blue: 0.24)
        case .rest: return .mint
        }
    }
    var pomodoroCycle: String? {
        guard kind == .pomodoro, !focus else { return nil }
        let count = store.document.routines.pomodoro.workSessionsBeforeLongBreak
        let done = store.routines.pomodoro.completedWorkSessions % max(1, count)
        return "\(min(count, done + 1)) / \(count)"
    }

    func toggle() {
        if focus { store.routines.toggleFocus(); return }
        switch kind {
        case .pomodoro: store.routines.togglePomodoro()
        case .eye: store.routines.toggleEye()
        case .water: store.routines.toggleWater()
        default: store.routines.toggleBreathing()
        }
    }
    func reset() {
        if focus { store.routines.resetFocus(); return }
        switch kind {
        case .pomodoro: store.routines.resetPomodoro()
        case .eye: store.routines.resetEye()
        case .water: store.routines.resetWater()
        default: store.routines.resetBreathing()
        }
    }
}

struct RoutineWidget: View {
    var kind: WidgetKind
    @Bindable var store: AppStore
    var size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var routine: RoutineDescriptor { RoutineDescriptor(kind: kind, store: store) }

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        Group {
            switch sizeClass {
            case .tiny: menuOnly
            case .small: smallLayout
            case .medium, .large:
                // Wide cards put the time beside the ring instead of shrinking the ring under the caption.
                if size.width > size.height * 1.35 { wideRingLayout } else { ringLayout(large: sizeClass == .large) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kind.localizedName)
        .accessibilityValue(routine.duration + ", " + routine.phase)
    }

    private func ringLayout(large: Bool) -> some View {
        let ring = max(60, min(size.height - 84, size.width - 24, large ? 340 : 140))
        return VStack(spacing: 10) {
            WidgetCaption(title: kind.localizedName, symbol: kind.symbol, tint: routine.color, trailing: routine.pomodoroCycle)
            Spacer(minLength: 0)
            NovaRing(progress: routine.progress, color: routine.color, lineWidth: max(6, ring * 0.08)) {
                ZStack {
                    if kind == .breathing && routine.running { breathingPulse(diameter: ring * 0.78) }
                    VStack(spacing: 2) {
                    Text(routine.duration).font(.novaNumber(ring * 0.22)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(routine.phase).font(.system(size: max(10, ring * 0.085), weight: .medium))
                        .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }.padding(ring * 0.12)
                }
            }
            .frame(width: ring, height: ring)
            Spacer(minLength: 0)
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var wideRingLayout: some View {
        let ring = max(60, min(size.height - 40, size.width * 0.4))
        // Every action fits beside the ring, or play stays and the rest move into a menu.
        let roomy = size.width - ring - 22 >= CGFloat(actionCount) * 48
        return VStack(alignment: .leading, spacing: 8) {
            WidgetCaption(title: kind.localizedName, symbol: kind.symbol, tint: routine.color, trailing: routine.pomodoroCycle)
            HStack(spacing: 22) {
                NovaRing(progress: routine.progress, color: routine.color, lineWidth: max(6, ring * 0.08)) {
                    ZStack {
                        if kind == .breathing && routine.running { breathingPulse(diameter: ring * 0.78) }
                        Image(systemName: kind.symbol).font(.system(size: ring * 0.24, weight: .semibold))
                            .foregroundStyle(routine.color)
                    }
                }
                .frame(width: ring, height: ring)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Spacer(minLength: 0)
                    Text(routine.duration).font(.novaNumber(min(48, size.height * 0.3))).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(routine.phase).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if roomy { actions } else { compactActions }
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                NovaRing(progress: routine.progress, color: routine.color, lineWidth: 4)
                    .frame(width: 22, height: 22).accessibilityHidden(true)
                Text(kind.localizedName).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(routine.duration).font(.novaNumber(min(28, max(14, size.width * 0.24))))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            if size.height >= 100 { actions } else {
                Menu { menuActions } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("action.more") + ", " + kind.localizedName)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var menuOnly: some View {
        Menu { Text(routine.duration + " · " + routine.phase); menuActions } label: {
            NovaRing(progress: routine.progress, color: routine.color, lineWidth: 3) {
                Image(systemName: kind.symbol).font(.system(size: 9, weight: .semibold))
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(routine.duration + " · " + routine.phase)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            WidgetIconButton(symbol: routine.running ? "pause.fill" : "play.fill", label: L(routine.actionKey), prominent: routine.color) { routine.toggle() }
            if kind == .water {
                WidgetIconButton(symbol: "drop.fill", label: L("routine.waterAcknowledge")) { store.routines.acknowledgeWater() }
                    .disabled(!routine.running)
            }
            if kind == .eye || kind == .water {
                WidgetIconButton(symbol: "clock.arrow.circlepath", label: L("routine.snooze")) {
                    if kind == .eye { store.routines.snoozeEye() } else { store.routines.snoozeWater() }
                }.disabled(!routine.running)
            }
            WidgetIconButton(symbol: "arrow.counterclockwise", label: L("timer.reset")) { routine.reset() }
        }
    }

    private var actionCount: Int { kind == .water ? 4 : kind == .eye ? 3 : 2 }

    private var compactActions: some View {
        HStack(spacing: 8) {
            WidgetIconButton(symbol: routine.running ? "pause.fill" : "play.fill", label: L(routine.actionKey), prominent: routine.color) { routine.toggle() }
            Menu { menuActions } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 40, height: 30)
            }
            .menuStyle(.button).buttonStyle(.widgetPress).menuIndicator(.hidden).fixedSize()
            .background(Color.primary.opacity(0.08), in: Capsule())
            .accessibilityLabel(L("action.more") + ", " + kind.localizedName)
        }
    }

    @ViewBuilder private var menuActions: some View {
        Button { routine.toggle() } label: { Label(L(routine.actionKey), systemImage: routine.running ? "pause.fill" : "play.fill") }
        Button { routine.reset() } label: { Label(L("timer.reset"), systemImage: "arrow.counterclockwise") }
        if kind == .eye {
            Button { store.routines.snoozeEye() } label: { Label(L("routine.snooze"), systemImage: "clock.arrow.circlepath") }.disabled(!routine.running)
        }
        if kind == .water {
            Button { store.routines.acknowledgeWater() } label: { Label(L("routine.waterAcknowledge"), systemImage: "drop.fill") }.disabled(!routine.running)
            Button { store.routines.snoozeWater() } label: { Label(L("routine.snooze"), systemImage: "clock.arrow.circlepath") }.disabled(!routine.running)
        }
    }

    private func breathingPulse(diameter: CGFloat) -> some View {
        Circle().fill(routine.color.opacity(0.18))
            .frame(width: diameter, height: diameter)
            .scaleEffect(reduceMotion ? 0.8 : 0.55 + 0.45 * store.routines.breathingProgress)
            .animation(reduceMotion ? nil : .linear(duration: 0.9), value: store.routines.breathingProgress)
            .accessibilityHidden(true)
    }
}
