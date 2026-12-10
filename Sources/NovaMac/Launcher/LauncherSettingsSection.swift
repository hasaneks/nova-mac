import SwiftUI

/// Launcher shortcut row for the notch settings.
struct LauncherSettingsSection: View {
    @Bindable var store: AppStore
    private var controller: LauncherController { LauncherController.shared }

    var body: some View {
        // Rows only, so the section fits a Form or a settings card.
        LabeledContent {
            Picker(L("launcher.title"), selection: Binding(get: { store.document.notch.launcherHotKey }, set: { value in
                var preferences = store.document.notch
                preferences.launcherHotKey = value
                store.setNotchPreferences(preferences)
            })) {
                ForEach(LauncherHotKey.allCases, id: \.self) { key in
                    Text(key == .off ? L("launcher.off") : key.symbol).tag(key)
                }
            }
            .labelsHidden().fixedSize()
        } label: { Label(L("launcher.title"), systemImage: "magnifyingglass") }
        if controller.hotKeyUnavailable && store.document.notch.launcherHotKey != .off {
            Label(L("launcher.hotKeyTaken"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}
