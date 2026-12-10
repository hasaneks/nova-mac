import SwiftUI

/// Settings › To-do: the list's options and the notification permission its reminders use.
struct TodoSettingsView: View {
    @Bindable var store: AppStore

    var body: some View {
        Form {
            TodoSettingsSection(store: store)
            Section {
                NotificationPermissionRow(store: store)
            } header: { Text(L("settings.notifications")) }
        }.formStyle(.grouped)
    }
}
