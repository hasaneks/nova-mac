import SwiftUI

struct DisplayLayoutSettingsView: View {
    @Bindable var store: AppStore
    @State private var sourceID: String?
    @State private var allScenes = false

    var body: some View {
        Form {
            Section {
                Picker(L("display.binding.target"), selection: $store.selectedDisplayID) {
                    ForEach(store.displays) { display in Text(display.name).tag(display.id) }
                }
                if candidates.isEmpty {
                    Label(L("display.binding.empty"), systemImage: "display").foregroundStyle(.secondary)
                } else {
                    Picker(L("display.binding.source"), selection: $sourceID) {
                        Text(L("display.binding.select")).tag(Optional<String>.none)
                        ForEach(candidates, id: \.self) { id in
                            Text(L("display.binding.disconnected") + " · " + String(id.suffix(8)))
                                .tag(Optional(id))
                        }
                    }
                    Toggle(L("display.binding.allScenes"), isOn: $allScenes)
                    if sourceID != nil {
                        HStack(spacing: 18) {
                            Label(widgetCount.formatted(.number.locale(store.locale)) + " " + L("display.binding.widgetCount"), systemImage: "square.grid.2x2")
                            Label(matchedScenes.count.formatted(.number.locale(store.locale)) + " " + L("display.binding.sceneCount"), systemImage: "square.stack")
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(role: .destructive) { if let sourceID { store.removeStoredDisplayLayout(sourceID) } } label: { Image(systemName: "trash") }
                            .accessibilityLabel(L("display.binding.remove")).help(L("display.binding.remove")).disabled(sourceID == nil)
                        Spacer()
                        if replacesTarget {
                            Button(role: .destructive) { apply() } label: { Label(L("display.binding.replace"), systemImage: "rectangle.on.rectangle") }
                                .disabled(!canApply)
                        } else {
                            Button { apply() } label: { Label(L("display.binding.apply"), systemImage: "arrow.right.square") }
                                .buttonStyle(.borderedProminent).disabled(!canApply)
                        }
                    }
                }
            } header: { Label(L("display.binding.title"), systemImage: "display.2") }
        }
        .formStyle(.grouped).environment(\.locale, store.locale)
        .onChange(of: store.selectedModeID) { _, _ in sourceID = nil }
        .onChange(of: candidates) { _, values in
            if let sourceID, !values.contains(sourceID) { self.sourceID = nil }
        }
    }
    private var candidates: [String] {
        store.storedDisplayIDs.filter { id in
            !store.displays.contains(where: { $0.id == id }) && store.mode.scenes.contains(where: { $0.layouts[id] != nil })
        }.sorted()
    }
    private var matchedScenes: [Scene] {
        guard let sourceID else { return [] }
        return store.mode.scenes.filter { (allScenes || $0.id == store.mode.selectedSceneID) && $0.layouts[sourceID] != nil }
    }
    private var widgetCount: Int { matchedScenes.reduce(0) { $0 + ($1.layouts[sourceID ?? ""]?.widgets.count ?? 0) } }
    private var replacesTarget: Bool { matchedScenes.contains { $0.layouts[store.selectedDisplayID] != nil } }
    private var canApply: Bool {
        candidates.contains(sourceID ?? "") && sourceID != store.selectedDisplayID && !matchedScenes.isEmpty &&
        store.displays.contains(where: { $0.id == store.selectedDisplayID }) &&
        matchedScenes.allSatisfy { $0.layouts[store.selectedDisplayID] != nil || $0.layouts.count < 32 }
    }
    private func apply() {
        guard canApply, let sourceID else { return }
        store.applyStoredDisplayLayout(from: sourceID, allScenes: allScenes)
    }
}
