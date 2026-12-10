import SwiftUI
import UniformTypeIdentifiers

struct SecuritySettingsView: View {
    @Bindable var store: AppStore
    private var lock: NovaLock { .shared }
    private var preferences: SecurityPreferences { store.document.security }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: binding(\.lockEnabled)) { Label(L("lock.title"), systemImage: lock.method.symbol) }
                    .toggleStyle(.nova)
                    .disabled(lock.isAuthenticating)
                if preferences.lockEnabled {
                    LabeledContent {
                        Button { lock.lock() } label: { Label(L("lock.lockNow"), systemImage: "lock.fill") }
                            .disabled(!lock.isUnlocked)
                    } label: {
                        Label(L(lock.isUnlocked ? "lock.state.unlocked" : "lock.state.locked"),
                              systemImage: lock.isUnlocked ? "lock.open" : "lock.fill")
                    }
                    Picker(selection: binding(\.relock)) {
                        ForEach(NovaRelock.allCases, id: \.self) { Text(L("lock.relock." + $0.rawValue)).tag($0) }
                    } label: { Label(L("lock.relock"), systemImage: "timer") }
                }
            }
            if preferences.lockEnabled {
                Section {
                    Toggle(isOn: binding(\.protectsPrivateContent)) { Label(L("lock.protects.content"), systemImage: "eye.slash") }
                        .toggleStyle(.nova)
                    Toggle(isOn: binding(\.protectsSettings)) { Label(L("lock.protects.settings"), systemImage: "gearshape") }
                        .toggleStyle(.nova)
                } header: { Text(L("lock.protects")) }
                Section {
                    ForEach(preferences.shieldedApps, id: \.self) { curtainRow($0) }
                    Button { chooseApps() } label: { Label(L("lock.curtain.add"), systemImage: "plus") }
                } header: { Text(L("lock.curtain")) }
                FaceUnlockSection(store: store)
            }
        }
        .formStyle(.grouped)
    }

    private func curtainRow(_ bundleID: String) -> some View {
        let app = AppIdentity(bundleID: bundleID)
        return HStack(spacing: 10) {
            Image(nsImage: app.icon).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
            Text(app.name)
            Spacer()
            Button { update { $0.unshield(bundleID) } } label: { Image(systemName: "minus.circle.fill").font(.title3) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("shelf.remove"))
                .accessibilityLabel(L("shelf.remove") + ", " + app.name)
                .disabled(lock.isAuthenticating)
        }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        update { preferences in ids.forEach { preferences.shield($0) } }
    }

    private func update(_ change: (inout SecurityPreferences) -> Void) {
        var next = preferences; change(&next)
        Task { await lock.apply(next) }
    }

    private func binding<Value>(_ path: WritableKeyPath<SecurityPreferences, Value>) -> Binding<Value> {
        Binding(get: { preferences[keyPath: path] }, set: { value in
            var next = preferences; next[keyPath: path] = value
            Task { await lock.apply(next) }
        })
    }
}

/// Shows the content only while Nova's lock lets Settings and Studio through.
struct NovaLockGate<Content: View>: View {
    @ViewBuilder var content: Content
    private var lock: NovaLock { .shared }

    var body: some View {
        if lock.gatesSettings {
            VStack(spacing: 14) {
                Image(systemName: lock.method.symbol)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Button { Task { await lock.unlock() } } label: {
                    Label(L("lock.unlock"), systemImage: "lock.open").padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(lock.isAuthenticating)
                .keyboardShortcut(.defaultAction)
                FaceStatusLine()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("lock.state.locked"))
        } else {
            content
        }
    }
}
