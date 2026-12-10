import SwiftUI

struct RoutineSettingsView: View {
    @Bindable var store: AppStore
    @State private var selected: RoutineKind = .pomodoro
    @State private var durationsExpanded = false
    var body: some View {
        VStack(spacing: 4) {
            Form {
                // The routine picker sits in the form's own column so its edges line up with the cards below.
                Section {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(RoutineKind.configurable, id: \.self) { kind in routineTile(kind) }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section {
                    enabledToggle("widget.\(selected.rawValue)", symbol: symbol(selected), value: enabledBinding(selected))
                    if isEnabled(selected) {
                        timerControls(remaining: remaining(selected), running: isRunning(selected),
                            status: status(selected), toggle: { toggle(selected) }, reset: { reset(selected) })
                        selectedActions
                        alertStyleRow
                        channelRow(channelPath(selected))
                        DisclosureGroup(L("routine.durations"), isExpanded: $durationsExpanded) { durationRows }
                    }
                }
                Section {
                    Toggle(isOn: routineBool(\.deferWhileTyping)) { Label(L("routine.deferTyping"), systemImage: "keyboard") }
                        .toggleStyle(.nova).accessibilityLabel(L("routine.deferTyping"))
                    Toggle(isOn: routineBool(\.deferInFullScreen)) { Label(L("routine.fullScreenNotch"), systemImage: "arrow.up.left.and.arrow.down.right") }
                        .toggleStyle(.nova).accessibilityLabel(L("routine.fullScreenNotch"))
                    enabledToggle("routine.quietHours", symbol: "moon.zzz", value: quietEnabled)
                    if store.document.routines.quietHours.enabled {
                        HStack(spacing: 20) {
                            DatePicker(L("routine.quietStart"), selection: quietTime(start: true), displayedComponents: .hourAndMinute)
                            DatePicker(L("routine.quietEnd"), selection: quietTime(start: false), displayedComponents: .hourAndMinute)
                        }
                        if store.document.routines.quietHours.startMinute == store.document.routines.quietHours.endMinute {
                            Label(L("routine.quietAllDay"), systemImage: "moon.fill").foregroundStyle(.secondary)
                        } else if store.routines.quietHoursActive {
                            Label(L("routine.quietNow"), systemImage: "moon.fill").foregroundStyle(.secondary)
                        }
                    }
                }
                if nativeEnabled {
                    Section {
                        NotificationPermissionRow(store: store, deliveryFailed: store.routineNotifications.deliveryFailed)
                    }
                }
            }.formStyle(.grouped)
        }
        .environment(\.locale, store.locale)
        .onChange(of: selected) { _, _ in durationsExpanded = false }
    }

    private func routineTile(_ kind: RoutineKind) -> some View {
        Button { selected = kind } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol(kind)).font(.system(size: 19))
                    .foregroundStyle(isEnabled(kind) ? Color.green : Color.secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("widget.\(kind.rawValue)")).font(.body.weight(.medium)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(L(tileState(kind)))
                        if isEnabled(kind) {
                            Text(durationText(remaining(kind))).monospacedDigit()
                        }
                    }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if selected == kind { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(selected == kind ? Color.accentColor.opacity(0.11) : Color.secondary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected == kind ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.12), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
            .accessibilityLabel(L("widget.\(kind.rawValue)"))
            .accessibilityValue(L(tileState(kind)))
            .accessibilityAddTraits(selected == kind ? [.isSelected] : [])
    }
    @ViewBuilder private var selectedActions: some View {
        if selected == .eye {
            Button { store.routines.snoozeEye() } label: { Label(L("routine.snooze"), systemImage: "clock.arrow.circlepath") }
                .disabled(!store.routines.eyeRunning)
        } else if selected == .water {
            HStack {
                Button { store.routines.acknowledgeWater() } label: { Label(L("routine.waterAcknowledge"), systemImage: "checkmark") }
                Button { store.routines.snoozeWater() } label: { Label(L("routine.snooze"), systemImage: "clock.arrow.circlepath") }
            }.disabled(!store.routines.waterRunning)
        }
    }
    @ViewBuilder private var durationRows: some View {
        switch selected {
        case .pomodoro, .focus:
            numberRow("routine.work", value: pomodoroMinutes(\.work), range: 1...1440, unit: "routine.minutes")
            numberRow("routine.shortBreak", value: pomodoroMinutes(\.shortBreak), range: 1...1440, unit: "routine.minutes")
            numberRow("routine.longBreak", value: pomodoroMinutes(\.longBreak), range: 1...1440, unit: "routine.minutes")
            numberRow("routine.sessions", value: preferenceBinding(\.pomodoro.workSessionsBeforeLongBreak), range: 1...100)
        case .eye:
            numberRow("routine.interval", value: preferenceBinding(\.eyeIntervalMinutes), range: 1...180, unit: "routine.minutes")
            numberRow("routine.rest", value: preferenceBinding(\.eyeRestSeconds), range: 5...300, unit: "routine.seconds")
            numberRow("routine.snooze", value: preferenceBinding(\.eyeSnoozeMinutes), range: 1...180, unit: "routine.minutes")
        case .breathing:
            numberRow("routine.inhale", value: preferenceBinding(\.breathingInhaleSeconds), range: 2...15, unit: "routine.seconds")
            numberRow("routine.exhale", value: preferenceBinding(\.breathingExhaleSeconds), range: 2...15, unit: "routine.seconds")
            numberRow("routine.duration", value: preferenceBinding(\.breathingDurationMinutes), range: 1...30, unit: "routine.minutes")
        case .water:
            numberRow("routine.interval", value: preferenceBinding(\.waterIntervalMinutes), range: 5...360, unit: "routine.minutes")
            numberRow("routine.snooze", value: preferenceBinding(\.waterSnoozeMinutes), range: 1...180, unit: "routine.minutes")
        }
    }
    private func symbol(_ kind: RoutineKind) -> String {
        switch kind { case .pomodoro, .focus: "timer"; case .eye: "eye"; case .breathing: "wind"; case .water: "drop" }
    }
    private func enabledBinding(_ kind: RoutineKind) -> Binding<Bool> {
        switch kind {
        case .pomodoro, .focus: $store.document.preferences.pomodoroEnabled
        case .eye: $store.document.preferences.eyeEnabled
        case .breathing: $store.document.preferences.breathingEnabled
        case .water: $store.document.preferences.waterEnabled
        }
    }
    private func isEnabled(_ kind: RoutineKind) -> Bool { enabledBinding(kind).wrappedValue }
    private func tileState(_ kind: RoutineKind) -> String {
        guard isEnabled(kind) else { return "routine.disabled" }
        if isRunning(kind) { return "routine.running" }
        if kind == .pomodoro {
            if case .paused = store.routines.pomodoro.timer.state { return "routine.paused" }
            return "routine.ready"
        }
        let initial: TimeInterval
        switch kind {
        case .pomodoro, .focus: initial = store.document.routines.pomodoro.work
        case .eye: initial = Double(store.document.routines.eyeIntervalMinutes * 60)
        case .breathing: initial = Double(store.document.routines.breathingDurationMinutes * 60)
        case .water: initial = Double(store.document.routines.waterIntervalMinutes * 60)
        }
        return abs(remaining(kind) - initial) > 0.5 ? "routine.paused" : "routine.ready"
    }
    private func isRunning(_ kind: RoutineKind) -> Bool {
        switch kind { case .pomodoro, .focus: store.routines.pomodoroRunning; case .eye: store.routines.eyeRunning; case .breathing: store.routines.breathingRunning; case .water: store.routines.waterRunning }
    }
    private func remaining(_ kind: RoutineKind) -> TimeInterval {
        switch kind { case .pomodoro, .focus: store.routines.pomodoroRemaining; case .eye: store.routines.eyeRemaining; case .breathing: store.routines.breathingRemaining; case .water: store.routines.waterRemaining }
    }
    private func status(_ kind: RoutineKind) -> String { store.routineStatusKey(for: kind) }
    private func toggle(_ kind: RoutineKind) {
        switch kind { case .pomodoro, .focus: store.routines.togglePomodoro(); case .eye: store.routines.toggleEye(); case .breathing: store.routines.toggleBreathing(); case .water: store.routines.toggleWater() }
    }
    private func reset(_ kind: RoutineKind) {
        switch kind { case .pomodoro, .focus: store.routines.resetPomodoro(); case .eye: store.routines.resetEye(); case .breathing: store.routines.resetBreathing(); case .water: store.routines.resetWater() }
    }
    private func channelPath(_ kind: RoutineKind) -> WritableKeyPath<RoutinePreferences, RoutineReminderChannels> {
        switch kind { case .pomodoro, .focus: \.pomodoroChannels; case .eye: \.eyeChannels; case .breathing: \.breathingChannels; case .water: \.waterChannels }
    }
    private func enabledToggle(_ key: String, symbol: String, value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            HStack {
                Label(L(key), systemImage: symbol)
                Spacer()
                Text(L(value.wrappedValue ? "routine.enabled" : "routine.disabled"))
                    .font(.caption.weight(.semibold)).foregroundStyle(value.wrappedValue ? Color.green : Color.secondary)
            }
        }.toggleStyle(.nova).accessibilityLabel(L(key))
    }
    private func durationText(_ remaining: TimeInterval) -> String {
        let seconds = Int(ceil(max(0, remaining)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    private func timerControls(remaining: TimeInterval, running: Bool, status: String,
                               toggle: @escaping () -> Void, reset: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(durationText(remaining)).font(.title2.monospacedDigit().weight(.semibold))
                Text(L(status)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: toggle) { Label(L(selected == .pomodoro ? store.pomodoroActionKey : (running ? "timer.pause" : "timer.start")), systemImage: running ? "pause.fill" : "play.fill") }
                .buttonStyle(.borderedProminent)
            Button(action: reset) { Label(L("timer.reset"), systemImage: "arrow.counterclockwise") }
        }.padding(.vertical, 4)
    }
    private func routineBool(_ path: WritableKeyPath<RoutinePreferences, Bool>) -> Binding<Bool> {
        Binding(get: { store.document.routines[keyPath: path] }, set: { value in
            var preferences = store.document.routines; preferences[keyPath: path] = value
            store.updateRoutinePreferences(preferences)
        })
    }
    private var quietEnabled: Binding<Bool> {
        Binding(get: { store.document.routines.quietHours.enabled }, set: { value in
            var preferences = store.document.routines; preferences.quietHours.enabled = value
            store.updateRoutinePreferences(preferences)
        })
    }
    private func quietTime(start: Bool) -> Binding<Date> {
        Binding(get: {
            let minutes = start ? store.document.routines.quietHours.startMinute : store.document.routines.quietHours.endMinute
            return Calendar.autoupdatingCurrent.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
            let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            var preferences = store.document.routines
            if start { preferences.quietHours.startMinute = minutes } else { preferences.quietHours.endMinute = minutes }
            store.updateRoutinePreferences(preferences)
        })
    }
    private var nativeEnabled: Bool {
        RoutineKind.allCases.contains { ($0 == .focus || isEnabled($0)) && store.document.routines.deliveryChannels(for: $0).notificationEnabled }
    }
    /// The alert style picks the main surface; notification and sound stay as extras.
    private func channelRow(_ path: WritableKeyPath<RoutinePreferences, RoutineReminderChannels>) -> some View {
        let style = store.document.routines.alertStyle(for: selected)
        return HStack(spacing: 12) {
            if style != .notification && style != .silent {
                channelToggle("routine.notification", symbol: "bell", path: path, channel: \.notificationEnabled)
            }
            channelToggle("routine.sound", symbol: "speaker.wave.2", path: path, channel: \.soundEnabled)
            Spacer(minLength: 0)
        }
    }
    private var alertStyleRow: some View {
        let current = store.document.routines.alertStyle(for: selected)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("routine.alertStyle"))
                Spacer()
                Button { previewAlert(style: current) } label: {
                    Label(L("routine.preview"), systemImage: "play.rectangle")
                }
                .disabled(current == .silent)
            }
            HStack(spacing: 8) {
                ForEach(RoutineAlertStyle.allCases, id: \.self) { style in alertStyleTile(style, selected: style == current) }
            }
        }
        .padding(.vertical, 2)
    }
    private func alertStyleTile(_ style: RoutineAlertStyle, selected isSelected: Bool) -> some View {
        Button { setAlertStyle(style) } label: {
            VStack(spacing: 6) {
                Image(systemName: Self.alertSymbol(style)).font(.system(size: 18, weight: .regular))
                    .frame(height: 22)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(L(Self.alertKey(style))).font(.caption.weight(isSelected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.12), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("routine.alertStyle") + ", " + L(Self.alertKey(style)))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
    /// A notification preview never asked before goes through Nova's primer first.
    private func previewAlert(style: RoutineAlertStyle) {
        let kind = selected
        if style == .notification && store.routineNotifications.permissionStatus == "routine.permission.notRequested" {
            PermissionCenter.shared.prime(.notifications) { [store] granted in
                if granted { store.previewRoutineAlert(kind, style: style) }
            }
        } else {
            store.previewRoutineAlert(kind, style: style)
        }
    }
    private func setAlertStyle(_ style: RoutineAlertStyle) {
        var preferences = store.document.routines
        preferences.setAlertStyle(style, for: selected)
        store.updateRoutinePreferences(preferences)
        if style == .notification && store.routineNotifications.permissionStatus == "routine.permission.notRequested" {
            PermissionCenter.shared.prime(.notifications)
        }
    }
    static func alertSymbol(_ style: RoutineAlertStyle) -> String {
        switch style {
        case .session: "rectangle.inset.filled"
        case .card: "rectangle.inset.bottomright.filled"
        case .notch: "menubar.rectangle"
        case .notification: "bell.badge"
        case .silent: "bell.slash"
        }
    }
    static func alertKey(_ style: RoutineAlertStyle) -> String {
        switch style {
        case .session: "routine.style.session"
        case .card: "routine.style.card"
        case .notch: "routine.notch"
        case .notification: "routine.notification"
        case .silent: "routine.style.silent"
        }
    }
    private func channelToggle(_ key: String, symbol: String, path: WritableKeyPath<RoutinePreferences, RoutineReminderChannels>,
                               channel: WritableKeyPath<RoutineReminderChannels, Bool>) -> some View {
        Toggle(isOn: Binding(get: { store.document.routines[keyPath: path][keyPath: channel] }, set: { value in
            var preferences = store.document.routines
            preferences[keyPath: path][keyPath: channel] = value
            store.updateRoutinePreferences(preferences)
        })) { Label(L(key), systemImage: symbol) }
            .toggleStyle(.nova).accessibilityLabel(L(key))
    }
    private func numberRow(_ key: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String? = nil) -> some View {
        HStack {
            Text(L(key))
            Spacer()
            TextField("", value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }), format: .number.locale(store.locale))
                .textFieldStyle(.roundedBorder).frame(width: 56).accessibilityLabel(L(key))
            if let unit { Text(L(unit)).foregroundStyle(.secondary).frame(width: 32, alignment: .leading) }
            Stepper(value: value, in: range) { EmptyView() }.labelsHidden().fixedSize().accessibilityLabel(L(key))
        }
    }
    private func preferenceBinding(_ path: WritableKeyPath<RoutinePreferences, Int>) -> Binding<Int> {
        Binding(get: { store.document.routines[keyPath: path] }, set: { value in
            var preferences = store.document.routines
            preferences[keyPath: path] = value
            store.updateRoutinePreferences(preferences)
        })
    }
    private func pomodoroMinutes(_ path: WritableKeyPath<PomodoroConfiguration, TimeInterval>) -> Binding<Int> {
        Binding(get: { Int(store.document.routines.pomodoro[keyPath: path] / 60) }, set: { minutes in
            var preferences = store.document.routines
            preferences.pomodoro[keyPath: path] = Double(minutes) * 60
            store.updateRoutinePreferences(preferences)
        })
    }
}
