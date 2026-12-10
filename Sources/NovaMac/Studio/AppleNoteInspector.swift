import SwiftUI

/// Note settings as rows for a `NotchCardSection`: the source, then the text or the chosen Apple note.
struct AppleNoteInspector: View {
    @Bindable var store: AppStore
    var widget: WidgetInstance
    var body: some View {
        Group {
            StudioStackedRow(title: L("note.source"), symbol: "note.text", color: .yellow) {
                NotchSegmentedControl(selection: binding(\.noteSource, fallback: .nova), items: [
                    .init(value: NoteSource.nova, title: L("note.source.nova")),
                    .init(value: NoteSource.appleNotes, title: L("notes.appleNotes")),
                ])
                .accessibilityLabel(L("note.source"))
            }
            if widget.noteSource == .nova {
                // Typing stays local and is written once it pauses, not on every keystroke.
                NoteDraftEditor(external: widget.text) { [store, id = widget.id, displayID = store.selectedDisplayID] text in
                    store.commitNoteText(text, widgetID: id, displayID: displayID)
                }
                .id(widget.id)
                .font(.body).frame(minHeight: 120)
                .padding(8).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.vertical, 4)
                .accessibilityLabel(L("note.text"))
            } else {
                NotchRow(title: L("note.select"), symbol: "list.bullet.rectangle", color: .orange) {
                    Picker(L("note.select"), selection: binding(\.appleNoteID, fallback: nil)) {
                        Text(L("note.select")).tag(Optional<String>.none)
                        ForEach(store.notes.notes) { note in Text(note.title).tag(Optional(note.id)) }
                        if let id = widget.appleNoteID, !store.notes.notes.contains(where: { $0.id == id }) {
                            Text(L("note.unavailable")).tag(Optional(id))
                        }
                    }
                    .labelsHidden().frame(maxWidth: 130)
                    .accessibilityLabel(L("note.select"))
                }
                HStack {
                    Text(L("provider." + store.notes.status.rawValue)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { store.notes.refreshList() } label: { Label(L("action.refresh"), systemImage: "arrow.clockwise") }
                        .buttonStyle(NovaCircleButtonStyle(size: 26))
                        .accessibilityLabel(L("action.refresh"))
                    if store.notes.status != .ready {
                        Button(L("action.connect")) { store.connectNotes() }
                            .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                            .disabled(store.notes.status == .connecting)
                    }
                }
                Text(store.noteText(for: widget)).font(.body).foregroundStyle(.secondary).lineLimit(6)
                    .padding(.vertical, 4)
            }
        }
    }
    private func binding<Value>(_ path: WritableKeyPath<WidgetInstance, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { store.selectedWidget?[keyPath: path] ?? fallback }, set: { value in
            guard var selected = store.selectedWidget, selected.id == widget.id else { return }
            selected[keyPath: path] = value
            store.updateWidget(selected)
        })
    }
}
