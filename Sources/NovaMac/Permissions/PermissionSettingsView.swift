import SwiftUI

/// Every grant Nova can use, in one place: state, and the one action that changes it.
struct PermissionSettingsView: View {
    @Bindable var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                NovaCard(theme: store.mode.theme, padding: 14) {
                    PermissionChecklist(kinds: PermissionKind.offered, tint: store.sceneAppearance.accent.color)
                }
                Label(L("permission.footer"), systemImage: "lock.shield")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }.padding(.horizontal, 28).padding(.vertical, 16)
        }
    }
}
