import AppKit
import SwiftUI

/// Typed note text held on screen and written to the document once typing pauses (`NoteDraft.commitDelay`)
/// or editing ends, so a burst is one document write and one undo step.
@MainActor @Observable final class NoteDraftModel {
    private(set) var draft: NoteDraft
    @ObservationIgnored private let commit: (String) -> Void
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Live drafts, flushed before undo, redo and mode switches so those act on what is on screen.
    @ObservationIgnored private static let live = NSHashTable<NoteDraftModel>.weakObjects()

    init(text: String, commit: @escaping (String) -> Void) {
        draft = NoteDraft(text)
        self.commit = commit
        Self.live.add(self)
    }

    var text: String {
        get { draft.text }
        set {
            draft.edit(newValue, at: .now)
            schedule()
        }
    }

    func flush() {
        pending?.cancel(); pending = nil
        if let text = draft.takeCommit() { commit(text) }
    }

    /// Document text changed elsewhere (undo, redo, another editor).
    func receive(_ external: String, focused: Bool) {
        draft.receiveExternal(external, focused: focused)
    }

    static func flushAll() {
        for model in live.allObjects { model.flush() }
    }

    private func schedule() {
        pending?.cancel()
        guard draft.isDirty else { pending = nil; return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(NoteDraft.commitDelay))
            guard !Task.isCancelled, let self else { return }
            if draft.commitDue(at: .now) { flush() } else { schedule() }
        }
    }
}

/// A plain text editor over a `NoteDraftModel`; font and color come from the caller's environment.
struct NoteDraftEditor: View {
    var external: String
    var autofocus = false
    var commit: (String) -> Void
    @State private var model: NoteDraftModel?
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let model {
                @Bindable var model = model
                TextEditor(text: $model.text)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused($focused)
            } else {
                Color.clear
            }
        }
        .onAppear {
            if model == nil { model = NoteDraftModel(text: external, commit: commit) }
            // The hosting panel becomes key in the same turn; focus once it has.
            if autofocus { DispatchQueue.main.async { focused = true } }
        }
        .onChange(of: external) { _, text in model?.receive(text, focused: focused) }
        .onChange(of: focused) { _, isFocused in if !isFocused { model?.flush() } }
        .onDisappear { model?.flush() }
    }
}

/// Lets one desktop widget panel take typing. The panel stays non-key until a widget begins editing,
/// and ends the session when it loses key status or Esc is pressed.
@MainActor @Observable final class DesktopKeyboardSession {
    private(set) var active = false
    /// Set by the panel: true asks it to become key, false to hand key status back.
    @ObservationIgnored var onRequest: ((Bool) -> Bool)?

    func begin() {
        guard !active else { return }
        active = onRequest?(true) ?? false
    }

    func end() {
        guard active else { return }
        active = false
        _ = onRequest?(false)
    }

    /// The panel lost key status on its own (a click elsewhere, another app).
    func panelResigned() { active = false }
}

private struct DesktopKeyboardSessionKey: EnvironmentKey {
    static let defaultValue: DesktopKeyboardSession? = nil
}

extension EnvironmentValues {
    /// Present only inside a desktop widget panel; Studio, ambient and standby cards stay read-only.
    var desktopKeyboard: DesktopKeyboardSession? {
        get { self[DesktopKeyboardSessionKey.self] }
        set { self[DesktopKeyboardSessionKey.self] = newValue }
    }
}

extension AppStore {
    /// Writes typed note text to a Nova-sourced note in the current mode.
    func commitNoteText(_ text: String, widgetID: UUID, displayID: String) {
        guard var widget = layout(for: displayID).widgets.first(where: { $0.id == widgetID }),
              widget.kind == .note, widget.noteSource == .nova, widget.text != text else { return }
        widget.text = text
        updateWidget(widget, displayID: displayID)
    }

    /// Checks or unchecks item `index` of the parsed note; one undo step per tap.
    func toggleNoteItem(_ index: Int, widgetID: UUID, displayID: String) {
        guard !hidesPrivateContent(on: displayID) else { return }
        // Typing still on screen lands first, so the tap edits the text the user sees.
        NoteDraftModel.flushAll()
        guard var widget = layout(for: displayID).widgets.first(where: { $0.id == widgetID }),
              widget.kind == .note, widget.noteSource == .nova,
              let text = NoteChecklist.toggling(line: index, in: widget.text) else { return }
        widget.text = text
        updateWidget(widget, displayID: displayID, coalesce: false)
    }

    /// Opens Notes for an Apple Notes widget; Nova reads notes but never writes them.
    func openNotesApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Notes") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
