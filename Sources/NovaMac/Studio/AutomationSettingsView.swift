import SwiftUI

struct AutomationSettingsView: View {
    @Bindable var store: AppStore

    var body: some View {
        Form {
            Section {
                Label(L("automation.title"), systemImage: "bolt.badge.clock")
                Toggle(L("automation.enabled"), isOn: preferenceBinding(\.enabled))
                numberRow("automation.manualOverride", value: preferenceBinding(\.manualOverrideMinutes), range: 1...1440, unit: "unit.minutes")
                if let until = store.automationOverrideUntil {
                    HStack {
                        Label { Text(until, format: .dateTime.hour().minute().locale(store.locale)) } icon: { Image(systemName: "hand.raised") }
                            .foregroundStyle(.secondary).accessibilityLabel(L("automation.overrideUntil"))
                            .accessibilityValue(until.formatted(.dateTime.hour().minute().locale(store.locale)))
                        Spacer()
                        Button { store.resumeModeAutomation() } label: { Label(L("automation.resume"), systemImage: "play.fill") }
                    }
                }
            }
            Section {
                if store.document.automation.rules.isEmpty {
                    Label(L("automation.empty"), systemImage: "list.bullet").foregroundStyle(.secondary)
                }
                Button { store.addAutomationRule() } label: { Label(L("automation.add"), systemImage: "plus") }
                    .disabled(store.document.automation.rules.count >= 32 || store.document.modes.isEmpty)
            } header: { Label(L("automation.rules"), systemImage: "list.number") }

            ForEach(Array(store.document.automation.rules.enumerated()), id: \.element.id) { index, rule in
                Section {
                    AutomationRuleEditor(store: store, rule: rule, index: index)
                }
            }

            Section {
                Toggle(isOn: cycleBinding(\.enabled)) { Label(L("automation.sceneCycle"), systemImage: "square.stack.3d.up") }
                HStack {
                    Label(L("automation.target"), systemImage: "square.stack")
                    Spacer()
                    Text(store.mode.nameKey.map { L($0) } ?? store.mode.name).foregroundStyle(.secondary).lineLimit(1)
                }
                numberRow("automation.sceneSeconds", value: Binding(get: { Int(store.mode.sceneCycle.intervalSeconds) }, set: { value in
                    var cycle = store.mode.sceneCycle
                    cycle.intervalSeconds = Double(value)
                    store.setSceneCyclePreferences(cycle)
                }), range: 15...3600, unit: "routine.seconds")
            }
        }.formStyle(.grouped).environment(\.locale, store.locale)
    }

    private func preferenceBinding<Value>(_ path: WritableKeyPath<ModeAutomationPreferences, Value>) -> Binding<Value> {
        Binding(get: { store.document.automation[keyPath: path] }, set: { value in
            var preferences = store.document.automation
            preferences[keyPath: path] = value
            store.setAutomationPreferences(preferences)
        })
    }
    private func cycleBinding<Value>(_ path: WritableKeyPath<SceneCyclePreferences, Value>) -> Binding<Value> {
        Binding(get: { store.mode.sceneCycle[keyPath: path] }, set: { value in
            var cycle = store.mode.sceneCycle
            cycle[keyPath: path] = value
            store.setSceneCyclePreferences(cycle)
        })
    }
    private func numberRow(_ key: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
        HStack {
            Text(L(key))
            Spacer()
            TextField("", value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }), format: .number.locale(store.locale))
                .textFieldStyle(.roundedBorder).frame(width: 62).accessibilityLabel(L(key))
            Text(L(unit)).foregroundStyle(.secondary)
            Stepper(value: value, in: range) { EmptyView() }.labelsHidden().fixedSize().accessibilityLabel(L(key))
        }
    }
}

private struct AutomationRuleEditor: View {
    @Bindable var store: AppStore
    var rule: ModeAutomationRule
    var index: Int
    @State private var draft: ModeAutomationRule

    init(store: AppStore, rule: ModeAutomationRule, index: Int) {
        self.store = store; self.rule = rule; self.index = index
        _draft = State(initialValue: rule)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text((index + 1).formatted(.number.locale(store.locale))).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Toggle(L("automation.enabled"), isOn: $draft.enabled).toggleStyle(.nova).fixedSize()
                Spacer(minLength: 0)
                iconButton("automation.moveUp", symbol: "arrow.up", disabled: index == 0) { store.moveAutomationRule(rule.id, by: -1) }
                iconButton("automation.moveDown", symbol: "arrow.down", disabled: index >= store.document.automation.rules.count - 1) { store.moveAutomationRule(rule.id, by: 1) }
                Button(role: .destructive) { store.removeAutomationRule(rule.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).accessibilityLabel(L("automation.remove")).help(L("automation.remove"))
            }
            Picker(L("automation.target"), selection: $draft.targetModeID) {
                if !store.document.modes.contains(where: { $0.id == draft.targetModeID }) {
                    Text(L("automation.missingMode")).tag(draft.targetModeID)
                }
                ForEach(store.document.modes) { mode in Text(mode.nameKey.map { L($0) } ?? mode.name).tag(mode.id) }
            }
            Picker(L("automation.trigger"), selection: triggerBinding) {
                Label(L("automation.schedule"), systemImage: "clock").tag(false)
                Label(L("automation.power"), systemImage: "battery.100").tag(true)
            }.pickerStyle(.segmented).accessibilityLabel(L("automation.trigger"))
            if case .schedule(let schedule) = draft.trigger {
                scheduleControls(schedule)
            } else if case .power(let power) = draft.trigger {
                Picker(L("automation.power"), selection: Binding(get: { power }, set: { draft.trigger = .power($0) })) {
                    Label(L("automation.ac"), systemImage: "powerplug").tag(AutomationPowerState.external)
                    Label(L("automation.battery"), systemImage: "battery.100").tag(AutomationPowerState.battery)
                }
            }
            HStack {
                if !valid { Label(L("automation.invalid"), systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button { store.updateAutomationRule(draft) } label: { Label(L("automation.apply"), systemImage: "checkmark") }
                    .disabled(!valid || draft == rule)
            }
        }.onChange(of: rule) { _, value in draft = value }
    }

    private func scheduleControls(_ schedule: AutomationSchedule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 20) {
                timeFields("automation.start", path: \.startMinute)
                timeFields("automation.end", path: \.endMinute)
            }
            HStack(spacing: 5) {
                ForEach(1...7, id: \.self) { day in
                    Toggle(L("automation.weekday.\(day)"), isOn: Binding(get: { schedule.weekdays.contains(day) }, set: { enabled in
                        updateSchedule { value in
                            if enabled { value.weekdays = Array(Set(value.weekdays + [day])).sorted() }
                            else { value.weekdays.removeAll { $0 == day } }
                        }
                    })).toggleStyle(.button).frame(maxWidth: .infinity).accessibilityLabel(L("automation.weekday.\(day)"))
                }
            }.accessibilityElement(children: .contain).accessibilityLabel(L("automation.weekdays"))
            Picker(L("automation.timeZone"), selection: Binding(get: { schedule.timeZoneIdentifier ?? "" }, set: { zone in
                updateSchedule { $0.timeZoneIdentifier = zone.isEmpty ? nil : zone }
            })) {
                Text(L("automation.deviceTimeZone")).tag("")
                ForEach(timeZones, id: \.self) { zone in Text(zone).tag(zone) }
            }
        }
    }
    private var timeZones: [String] {
        var zones = ["Europe/Istanbul", "Europe/London", "Europe/Berlin", "America/New_York", "America/Los_Angeles", "Asia/Tokyo", "Asia/Dubai", "Australia/Sydney", "UTC", TimeZone.current.identifier]
        if case .schedule(let schedule) = draft.trigger, let existing = schedule.timeZoneIdentifier { zones.append(existing) }
        return Array(Set(zones)).sorted()
    }
    private var triggerBinding: Binding<Bool> {
        Binding(get: { if case .power = draft.trigger { return true }; return false }, set: { power in
            draft.trigger = power ? .power(.external) : .schedule(.init(startMinute: 540, endMinute: 1020, weekdays: [1, 2, 3, 4, 5]))
        })
    }
    private var valid: Bool {
        store.document.modes.contains(where: { $0.id == draft.targetModeID }) && (try? draft.validate()) != nil
    }
    private func timeFields(_ key: String, path: WritableKeyPath<AutomationSchedule, Int>) -> some View {
        HStack(spacing: 4) {
            Text(L(key))
            Spacer(minLength: 6)
            TextField("", value: timeComponentBinding(path, hour: true), format: .number.locale(store.locale).grouping(.never).precision(.integerLength(2...2)))
                .frame(width: 38).accessibilityLabel(L(key) + " " + L("automation.hour"))
            Text(":").foregroundStyle(.secondary)
            TextField("", value: timeComponentBinding(path, hour: false), format: .number.locale(store.locale).grouping(.never).precision(.integerLength(2...2)))
                .frame(width: 38).accessibilityLabel(L(key) + " " + L("automation.minute"))
        }.textFieldStyle(.roundedBorder).monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
    private func timeComponentBinding(_ path: WritableKeyPath<AutomationSchedule, Int>, hour: Bool) -> Binding<Int> {
        Binding(get: {
            guard case .schedule(let schedule) = draft.trigger else { return 0 }
            return hour ? schedule[keyPath: path] / 60 : schedule[keyPath: path] % 60
        }, set: { component in
            updateSchedule { schedule in
                let existing = schedule[keyPath: path]
                let bounded = min(hour ? 23 : 59, max(0, component))
                schedule[keyPath: path] = hour ? bounded * 60 + existing % 60 : (existing / 60) * 60 + bounded
            }
        })
    }
    private func updateSchedule(_ edit: (inout AutomationSchedule) -> Void) {
        guard case .schedule(var schedule) = draft.trigger else { return }
        edit(&schedule); draft.trigger = .schedule(schedule)
    }
    private func iconButton(_ key: String, symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }.buttonStyle(.borderless)
            .disabled(disabled).accessibilityLabel(L(key)).help(L(key))
    }
}
