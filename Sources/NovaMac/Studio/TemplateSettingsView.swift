import SwiftUI

struct TemplateSettingsView: View {
    @Bindable var store: AppStore
    @State private var bindings: [String: String] = [:]
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Button { store.chooseTemplateImport() } label: { Label(L("template.import"), systemImage: "square.and.arrow.down") }
                    Button { store.exportTemplate() } label: { Label(L("template.export"), systemImage: "square.and.arrow.up") }
                    Spacer()
                    if store.templateLoading { ProgressView().controlSize(.small) }
                }.disabled(store.templateLoading)
                if let template = store.pendingTemplate {
                    ForEach(template.displaySlots, id: \.self) { slot in
                        Picker(L("template.display") + " " + String(slot.dropFirst(8)), selection: Binding(get: { bindings[slot] ?? "" }, set: { bindings[slot] = $0 })) {
                            Text(L("display.binding.select")).tag("")
                            Text(L("template.bindLater")).tag("__stored__")
                            ForEach(store.displays) { display in Text(display.name).tag(display.id) }
                        }
                    }
                    HStack {
                        Button(L("action.cancel")) { store.cancelTemplateImport() }
                        Spacer()
                        Button(L("template.apply")) {
                            let targets = bindings.mapValues { $0 == "__stored__" ? TemplateDisplayTarget.stored : .connected($0) }
                            _ = store.importTemplate(template, displayTargets: targets)
                        }
                            .buttonStyle(.borderedProminent).disabled(!bindingsAreValid(template))
                    }
                }
                if let status = store.templateStatus { Label(status, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary) }
            } header: { Label(L("template.title"), systemImage: "square.stack") }
        }.formStyle(.grouped)
            .onChange(of: store.pendingTemplate) { _, _ in bindings = [:] }
    }
    private func bindingsAreValid(_ template: LayoutTemplate) -> Bool {
        let connected = bindings.values.filter { $0 != "__stored__" }
        return Set(bindings.keys) == Set(template.displaySlots) && Set(connected).count == connected.count &&
            connected.allSatisfy { id in store.displays.contains { $0.id == id } }
    }
}
