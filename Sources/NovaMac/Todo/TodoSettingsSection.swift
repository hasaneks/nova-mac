import SwiftUI

/// To-do settings (the tab itself is the page's master switch): reminders, finished items, quick-entry hour and snooze length.
struct TodoSettingsSection: View {
    @Bindable var store: AppStore

    var body: some View {
        Section(L("notch.content.todo")) {
            Toggle(isOn: $store.document.todo.notificationsEnabled) { Label(L("todo.settings.notifications"), systemImage: "bell") }
                .toggleStyle(.nova)
            Toggle(isOn: $store.document.todo.soundEnabled) { Label(L("todo.settings.sound"), systemImage: "speaker.wave.2") }
                .toggleStyle(.nova)
            Toggle(isOn: $store.document.todo.hideCompleted) { Label(L("todo.settings.hideCompleted"), systemImage: "eye.slash") }
                .toggleStyle(.nova)
            Picker(selection: $store.document.todo.archiveAfterHours) {
                ForEach(TodoPreferences.archiveChoices, id: \.self) { hours in
                    Text(archiveTitle(hours)).tag(hours)
                }
            } label: {
                Label(L("todo.settings.archive"), systemImage: "archivebox")
            }
            Picker(selection: $store.document.todo.defaultReminderHour) {
                ForEach(0..<24, id: \.self) { hour in Text(hourTitle(hour)).tag(hour) }
            } label: {
                Label(L("todo.settings.defaultHour"), systemImage: "sunrise")
            }
            Stepper(value: $store.document.todo.snoozeMinutes, in: TodoPreferences.snoozeRange, step: 5) {
                LabeledContent {
                    Text(store.document.todo.snoozeMinutes.formatted(.number.locale(store.locale)) + " " + L("unit.minutes"))
                        .monospacedDigit()
                } label: {
                    Label(L("todo.settings.snooze"), systemImage: "zzz")
                }
            }
        }
    }

    private func archiveTitle(_ hours: Int) -> String {
        guard hours > 0 else { return L("todo.settings.archive.never") }
        return Duration.seconds(hours * 3600).formatted(.units(allowed: [.days, .hours], width: .wide).locale(store.locale))
    }

    private func hourTitle(_ hour: Int) -> String {
        let date = Calendar.autoupdatingCurrent.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(.dateTime.hour().minute().locale(store.locale))
    }
}
