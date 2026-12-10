import AppKit
import SwiftUI

/// Note family entry: picks the style stored on the widget. The text comes from the note's own source.
struct NoteStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color
    var displayID: String?
    /// Only desktop panels provide one; elsewhere the note is read-only.
    @Environment(\.desktopKeyboard) private var keyboard
    @State private var hovering = false

    private var interactive: Bool {
        keyboard != nil && displayID != nil && !store.desktopEditing
            && !store.hidesPrivateContent(on: displayID ?? store.selectedDisplayID)
    }
    private var editable: Bool { interactive && widget.noteSource == .nova && WidgetSizeClass(size) != .tiny }
    private var editing: Bool { editable && keyboard?.active == true }
    private var opensNotes: Bool { interactive && widget.noteSource == .appleNotes }

    var body: some View {
        let text = store.noteText(for: widget, displayID: displayID)
        let editor = editing ? editorView : nil
        let toggle: ((Int) -> Void)? = editable && !editing ? { index in
            if let displayID { store.toggleNoteItem(index, widgetID: widget.id, displayID: displayID) }
        } : nil
        Group {
            switch widget.resolvedStyle {
            case "sticky": StickyNoteWidget(text: text, size: size, editor: editor)
            case "list": ChecklistNoteWidget(text: text, size: size, editor: editor, onToggle: toggle)
            default: PaperNoteWidget(text: text, size: size, editor: editor)
            }
        }
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { primaryAction() }, including: editing ? .subviews : .all)
        .overlay(alignment: .topTrailing) { cornerButton }
        .onHover { hovering = $0 }
        .onChange(of: editable) { _, canEdit in if !canEdit { keyboard?.end() } }
        .accessibilityActions {
            if editable && !editing { Button(L("note.edit")) { keyboard?.begin() } }
            if opensNotes { Button(L("note.openInNotes")) { store.openNotesApp() } }
        }
    }

    private var editorView: AnyView? {
        guard let displayID else { return nil }
        let store = store, id = widget.id
        return AnyView(NoteDraftEditor(external: widget.text, autofocus: true) { text in
            store.commitNoteText(text, widgetID: id, displayID: displayID)
        }
        .accessibilityLabel(L("note.text")))
    }

    private func primaryAction() {
        if editable && !editing { keyboard?.begin() } else if opensNotes { store.openNotesApp() }
    }

    /// Pencil on hover, a checkmark while typing, or Open in Notes for an Apple Notes widget.
    @ViewBuilder private var cornerButton: some View {
        if editing {
            NoteCornerButton(symbol: "checkmark", label: L("action.done")) { keyboard?.end() }
        } else if hovering && editable {
            NoteCornerButton(symbol: "pencil", label: L("note.edit")) { keyboard?.begin() }
        } else if hovering && opensNotes {
            NoteCornerButton(symbol: "arrow.up.forward.app", label: L("note.openInNotes")) { store.openNotesApp() }
        }
    }
}

private struct NoteCornerButton: View {
    var symbol: String
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22).background(.regularMaterial, in: Circle())
        }
        .buttonStyle(.widgetPress)
        .accessibilityLabel(label).help(label)
        .transition(.opacity)
    }
}

/// One line of a note as shown in paper and sticky styles: checklist markers become glyphs.
private struct NoteLineText: View {
    var line: NoteChecklist.Line
    var font: Font
    var body: some View {
        switch line.mark {
        case .text: Text(line.text).font(font)
        case .open: (Text(Image(systemName: "circle")) + Text("  " + line.text)).font(font)
        // Only the words are struck through, not the gap after the mark.
        case .done: (Text(Image(systemName: "checkmark.circle.fill")) + Text("  ") + Text(line.text).strikethrough()).font(font)
        }
    }
}

private struct TinyNote: View {
    var text: String
    var body: some View {
        Image(systemName: "note.text").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .help(text)
    }
}

// MARK: - Paper

/// Ruled notebook paper: blue rules, a red margin and New York serif sitting on the lines.
private struct PaperNoteWidget: View {
    var text: String
    var size: CGSize
    var editor: AnyView? = nil
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        let lines = NoteChecklist.parse(text)
        if WidgetSizeClass(size) == .tiny {
            TinyNote(text: text)
        } else {
            let rule = min(26, max(18, size.height / 7))
            let rows = max(1, Int(size.height / rule))
            let margin: CGFloat = size.width >= 150 ? 16 : 8
            ZStack(alignment: .topLeading) {
                Canvas { context, canvas in
                    for index in 1...rows {
                        let y = CGFloat(index) * rule - 0.5
                        context.fill(Path(CGRect(x: -20, y: y, width: canvas.width + 40, height: 0.75)),
                                     with: .color(palette.dark ? Color.white.opacity(0.1) : Color(red: 0.35, green: 0.55, blue: 0.85).opacity(0.28)))
                    }
                    context.fill(Path(CGRect(x: margin - 7, y: -20, width: 0.75, height: canvas.height + 40)),
                                 with: .color(Color(red: 0.92, green: 0.35, blue: 0.35).opacity(palette.dark ? 0.45 : 0.5)))
                }
                .accessibilityHidden(true)
                if let editor {
                    // Serif on the paper; the ruled lines stay underneath.
                    editor.font(.system(size: rule * 0.6, design: .serif)).foregroundStyle(.primary)
                        .padding(.leading, margin - 5)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        if lines.isEmpty {
                            Text(L("notes.empty")).font(.system(size: rule * 0.62, design: .serif).italic()).foregroundStyle(.secondary)
                                .frame(height: rule - 4, alignment: .bottom)
                        }
                        ForEach(Array(lines.prefix(rows).enumerated()), id: \.offset) { index, line in
                            NoteLineText(line: line, font: .system(size: rule * (index == 0 ? 0.7 : 0.6), weight: index == 0 ? .semibold : .regular, design: .serif))
                                .foregroundStyle(index == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.78)))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: rule - 4, maxHeight: rule - 4, alignment: .bottomLeading)
                                .padding(.bottom, 4)
                        }
                    }
                    .padding(.leading, margin)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
    }
}

// MARK: - Sticky

/// A yellow sticky note pinned with tape, slightly tilted, in a handwritten face.
private struct StickyNoteWidget: View {
    var text: String
    var size: CGSize
    var editor: AnyView? = nil
    @Environment(\.widgetPalette) private var palette

    private static let ink = Color(red: 0.25, green: 0.2, blue: 0.08)

    private static func hand(_ size: CGFloat, bold: Bool) -> Font {
        let name = bold ? "Noteworthy-Bold" : "Noteworthy-Light"
        return NSFont(name: name, size: size) != nil ? .custom(name, size: size) : .system(size: size, weight: bold ? .bold : .medium, design: .rounded)
    }

    var body: some View {
        let lines = NoteChecklist.parse(text)
        let sizeClass = WidgetSizeClass(size)
        if sizeClass == .tiny {
            RoundedRectangle(cornerRadius: 3).fill(paper).rotationEffect(.degrees(-3))
                .padding(4).shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity).help(text)
        } else {
            let base = min(17, max(11, min(size.height / 10, size.width / 12)))
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: base * 0.25) {
                    if let editor {
                        // Handwriting in ink on the paper.
                        editor.font(Self.hand(base, bold: false)).foregroundStyle(Self.ink)
                            .environment(\.colorScheme, .light)
                    } else {
                        if lines.isEmpty {
                            Text(L("notes.empty")).font(Self.hand(base, bold: false)).foregroundStyle(Self.ink.opacity(0.6))
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            NoteLineText(line: line, font: Self.hand(index == 0 ? base * 1.25 : base, bold: index == 0))
                                .foregroundStyle(Self.ink.opacity(index == 0 ? 1 : 0.85))
                                .lineLimit(index == 0 ? 2 : 1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, base * 0.9).padding(.top, base * 1.2).padding(.bottom, base * 0.6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background {
                    ZStack(alignment: .bottomTrailing) {
                        Rectangle().fill(LinearGradient(colors: [paper, paper.opacity(0.92)], startPoint: .top, endPoint: .bottom))
                        // Curled corner.
                        LinearGradient(colors: [.clear, .black.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .frame(width: 26, height: 26)
                    }
                    .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 14))
                    .shadow(color: .black.opacity(palette.dark ? 0.45 : 0.2), radius: 6, x: 1, y: 4)
                }
                .clipped()
                Rectangle().fill(Color.white.opacity(palette.dark ? 0.35 : 0.55))
                    .frame(width: min(70, size.width * 0.32), height: 16)
                    .rotationEffect(.degrees(3))
                    .offset(y: -8)
                    .accessibilityHidden(true)
            }
            .rotationEffect(.degrees(-1.6))
            .padding(.top, 6).padding(.bottom, 4).padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var paper: Color {
        if palette.matte { return palette.dark ? Color(red: 0.86, green: 0.76, blue: 0.4) : Color(red: 1, green: 0.9, blue: 0.5) }
        return palette.dark ? Color(red: 0.93, green: 0.81, blue: 0.38) : Color(red: 1, green: 0.88, blue: 0.42)
    }
}

// MARK: - Checklist

/// The note as a checklist: check circles, done items crossed out, the count in the caption.
/// On the desktop a tap on an item checks it off.
private struct ChecklistNoteWidget: View {
    var text: String
    var size: CGSize
    var editor: AnyView? = nil
    var onToggle: ((Int) -> Void)? = nil
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        let lines = NoteChecklist.parse(text)
        let items = lines.filter { $0.mark != .text }
        let done = items.filter { $0.mark == .done }.count
        let sizeClass = WidgetSizeClass(size)
        if sizeClass == .tiny {
            TinyNote(text: text)
        } else if let editor {
            editor.font(.system(size: sizeClass == .small ? 12 : 14)).foregroundStyle(.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            let title = lines.first.flatMap { $0.mark == .text ? $0.text : nil }
            let rows = Array((title == nil ? lines : Array(lines.dropFirst())))
            let rowHeight: CGFloat = sizeClass == .small ? 20 : 24
            let fitting = max(1, Int((size.height - 34) / rowHeight))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title ?? L("widget.note")).font(.system(size: sizeClass == .small ? 14 : 17, weight: .bold))
                        .foregroundStyle(palette.noteAccent).lineLimit(1)
                    Spacer(minLength: 4)
                    if !items.isEmpty {
                        Text(verbatim: "\(done)/\(items.count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if rows.isEmpty {
                    Text(L("notes.empty")).font(.system(size: 14)).foregroundStyle(.secondary)
                }
                ForEach(Array(rows.prefix(fitting).enumerated()), id: \.offset) { offset, line in
                    // Index into `NoteChecklist.parse`, which still holds the title line.
                    let index = offset + (title == nil ? 0 : 1)
                    if let onToggle, line.mark != .text {
                        Button { onToggle(index) } label: { row(line, height: rowHeight).contentShape(Rectangle()) }
                            .buttonStyle(.widgetRowPress)
                    } else {
                        row(line, height: rowHeight)
                    }
                }
                if rows.count > fitting {
                    WidgetOverflowMark(count: rows.count - fitting, compact: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func row(_ line: NoteChecklist.Line, height: CGFloat) -> some View {
        let font = height * 0.58
        return HStack(spacing: 9) {
            switch line.mark {
            case .done:
                Image(systemName: "checkmark.circle.fill").font(.system(size: font + 2)).foregroundStyle(palette.noteAccent)
            case .open:
                Image(systemName: "circle").font(.system(size: font + 2, weight: .light)).foregroundStyle(.secondary)
            case .text:
                Color.clear.frame(width: font + 2)
            }
            Text(line.text)
                .font(.system(size: font, weight: line.mark == .text ? .semibold : .regular))
                .strikethrough(line.mark == .done, color: .secondary)
                .foregroundStyle(line.mark == .done ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(1)
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
        .accessibilityValue(line.mark == .done ? L("note.done") : line.mark == .open ? L("note.open") : "")
    }
}
