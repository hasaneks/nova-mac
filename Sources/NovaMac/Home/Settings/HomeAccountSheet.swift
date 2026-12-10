import SwiftUI

/// Manage one connection: its address, Test, and Remove (which deletes its Keychain item and favorites).
/// Home Assistant keeps its own address and token rows here.
struct HomeAccountSheet: View {
    @Bindable var store: AppStore
    let key: SmartHomeAccountKey
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                if key.provider == .homeAssistant {
                    HomeAssistantSetupRows(store: store)
                } else if let account = home.account(key) {
                    Section {
                        LabeledContent {
                            Text(verbatim: account.baseURL.map(SmartHomeNetwork.logDescription(of:)) ?? account.host)
                                .monospacedDigit().foregroundStyle(.secondary).textSelection(.enabled)
                        } label: {
                            Label(L("home.manual.address"), systemImage: "network")
                        }
                        testRow
                    }
                }
                Section {
                    Button(L("home.account.remove"), systemImage: "trash", role: .destructive) { confirmRemove = true }
                        .foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 520, height: key.provider == .homeAssistant ? 600 : 360)
        .background { NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance).opacity(0.3) }
        .toggleStyle(.nova)
        .tint(store.sceneAppearance.accent.color)
        .environment(\.locale, store.locale)
        .task { await home.loadSecretStateIfNeeded(key) }
        .confirmationDialog(String(format: L("home.account.removeConfirm"), name), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(L("revenue.key.remove"), role: .destructive) {
                home.removeAccount(key, forget: true)
                dismiss()
            }
            Button(L("action.cancel"), role: .cancel) {}
        }
    }

    private var name: String {
        let account = home.account(key)
        return account.map { $0.displayName.isEmpty ? HomeText.provider($0.provider) : $0.displayName } ?? HomeText.provider(key.provider)
    }

    private var header: some View {
        HStack(spacing: 14) {
            NovaIconTile(symbol: key.provider.symbol, color: key.provider.tint, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.system(size: 19, weight: .bold, design: .rounded)).lineLimit(1)
                Text(HomeText.provider(key.provider)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Button { dismiss() } label: { Label(L("action.close"), systemImage: "xmark") }
                .buttonStyle(NovaCircleButtonStyle(size: 30))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L("action.close"))
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 4)
    }

    private var testRow: some View {
        LabeledContent {
            Button(L("revenue.test")) { Task { await home.test(key) } }
                .disabled(home.status(key).testResult == .running)
        } label: {
            switch home.status(key).testResult {
            case .running?: ProgressView().controlSize(.small)
            case .connected?: Label(L("provider.ready"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .locked?: Label(L("revenue.keychainLocked"), systemImage: "lock.fill").foregroundStyle(.orange)
            case .failed(let failure)?:
                Label(HomeText.failure(failure, provider: key.provider), systemImage: HomeText.failureSymbol(failure)).foregroundStyle(.orange)
            case nil:
                Label(L("revenue.connection"), systemImage: "antenna.radiowaves.left.and.right")
            }
        }
    }
}
