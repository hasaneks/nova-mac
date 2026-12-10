import SwiftUI

/// Clipboard tab: copy history with search. Click or ⏎ puts an item back on the pasteboard and closes
/// the panel; Nova never pastes on its own. Typing filters the list while the panel has keyboard focus.
struct NotchClipboardModule: View {
    let store: AppStore
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var listFocused: Bool
    @State private var query = ""
    @State private var selectedID: UUID?
    @State private var screenshotsOnly = false
    private var clipboard: ClipboardStore { ClipboardStore.shared }
    static let rowHeight: CGFloat = 36
    static let thumbnail: CGFloat = 28

    private var results: [ClipboardEntry] {
        let entries = ClipboardPolicy.displayOrder(clipboard.entries)
        // Privacy mode searches only kinds and source apps, never the hidden contents.
        return ClipboardSearch.filter(showsScreenshotFilter && screenshotsOnly ? entries.filter(\.isScreenshot) : entries,
                                      query: query, isPrivate: isPrivate, kindName: NotchClipboardRow.kindName)
    }
    private var showsScreenshotFilter: Bool { clipboard.entries.contains(where: \.isScreenshot) }
    private var selection: ClipboardEntry? {
        let list = results
        return list.first { $0.id == selectedID } ?? list.first
    }
    private var denied: Bool { !controls.previewOnly && ClipboardMonitor.access == .denied }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if denied {
                NotchUnavailable(symbol: "hand.raised.fill", title: L("notch.content.clipboard"), status: L("clipboard.access.denied"))
                    .frame(height: 5 * Self.rowHeight, alignment: .top)
            } else if clipboard.entries.isEmpty {
                NotchUnavailable(symbol: "doc.on.clipboard", title: L("notch.content.clipboard"), status: L("clipboard.empty"))
                    .frame(height: 5 * Self.rowHeight, alignment: .top)
            } else if results.isEmpty {
                NotchUnavailable(symbol: "magnifyingglass", title: L("clipboard.search"), status: L("clipboard.noResults"))
                    .frame(height: 5 * Self.rowHeight, alignment: .top)
            } else {
                list
            }
        }
        .notchCard(padding: 12, radius: 20)
        .focusable(controls.keyboardActive && !controls.previewOnly)
        .focused($listFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .onAppear {
            if !controls.previewOnly { clipboard.pruneNow() }
            claimFocusIfRequested()
        }
        .onChange(of: controls.focusRequest) { _, _ in claimFocusIfRequested() }
        // While the search takes typed keys, digits and arrows stay here instead of switching tabs.
        .onChange(of: listFocused && controls.keyboardActive && !controls.previewOnly, initial: true) { _, typing in
            controls.actions?.claimTyping(typing)
        }
        .onDisappear { controls.actions?.claimTyping(false) }
        .onChange(of: query) { _, _ in selectedID = results.first?.id }
        .onChange(of: screenshotsOnly) { _, _ in selectedID = results.first?.id }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            searchField
            if showsScreenshotFilter { screenshotChip }
            if !clipboard.entries.isEmpty {
                Text(clipboard.entries.count.formatted(.number.locale(store.locale)))
                    .font(.system(size: 10, weight: .bold)).monospacedDigit()
                    .padding(.horizontal, 6).frame(height: 16)
                    .background(Color.white.opacity(0.1), in: Capsule())
                    .accessibilityHidden(true)
                NotchIconButton(symbol: "trash", label: L("clipboard.clear"), size: 26, iconSize: 11) {
                    withAnimation(reduceMotion ? nil : NovaMotion.snappy) { clipboard.clearUnpinned() }
                }
                .disabled(!clipboard.entries.contains { !$0.pinned })
            }
        }
        .frame(height: 26)
    }

    /// Narrows the list to screenshots; shown once the history holds one.
    private var screenshotChip: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { screenshotsOnly.toggle() }
        } label: {
            Label(L("clipboard.screenshot.filter"), systemImage: "camera.viewfinder")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(screenshotsOnly ? Color.black : Color.white.opacity(0.75))
                .padding(.horizontal, 9).frame(height: 26)
                .background(screenshotsOnly ? Color.white.opacity(0.9) : Color.white.opacity(0.07), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(controls.previewOnly)
        .accessibilityLabel(L("clipboard.screenshot.filter"))
        .accessibilityAddTraits(screenshotsOnly ? [.isSelected] : [])
    }

    /// Shows the typed query; a click asks for keyboard focus, which an opened-by-hover panel lacks.
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.5))
                .accessibilityHidden(true)
            if query.isEmpty {
                Text(L("clipboard.search")).foregroundStyle(Color.white.opacity(0.4))
            } else {
                Text(query).foregroundStyle(.white).lineLimit(1).truncationMode(.head)
            }
            if listFocused {
                Rectangle().fill(Color.accentColor).frame(width: 1.5, height: 13)
                    .padding(.leading, query.isEmpty ? -4 : -3)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("clipboard.search.clear"))
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Color.white.opacity(listFocused ? 0.12 : 0.07), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture {
            guard !controls.previewOnly else { return }
            if controls.keyboardActive { listFocused = true } else { controls.actions?.focusKeyboard(.clipboard) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("clipboard.search"))
        .accessibilityValue(query)
    }

    // MARK: List

    private var list: some View {
        TimelineView(.everyMinute) { context in
            ScrollViewReader { proxy in
                NotchScroll {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { entry in
                            NotchClipboardRow(store: store, entry: entry, isPrivate: isPrivate, now: context.date,
                                              selected: entry.id == selection?.id && (listFocused || controls.previewOnly),
                                              copy: { copy(entry) })
                                .id(entry.id)
                                .onAppear {
                                    clipboard.requestThumbnail(for: entry, side: Self.thumbnail, scale: displayScale)
                                }
                        }
                    }
                }
                .onChange(of: selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
        }
        .frame(height: 5 * Self.rowHeight + 8)
    }

    // MARK: Keyboard

    private func claimFocusIfRequested() {
        guard controls.keyboardActive, controls.focusedModule == .clipboard else { return }
        query = ""
        selectedID = results.first?.id
        listFocused = true
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard controls.keyboardActive, !controls.previewOnly else { return .ignored }
        switch press.key {
        case .upArrow: moveSelection(-1); return .handled
        case .downArrow: moveSelection(1); return .handled
        // Left and right have no meaning in the list; they never type a function-key character into the search.
        case .leftArrow, .rightArrow: return .handled
        case .return:
            if let selection { copy(selection) }
            return .handled
        case .delete:
            if press.modifiers.contains(.command) {
                if let selection { remove(selection) }
            } else if !query.isEmpty {
                query.removeLast()
            }
            return .handled
        default:
            break
        }
        // Plain typing filters the list.
        guard press.modifiers.isDisjoint(with: [.command, .control]),
              !press.characters.isEmpty,
              press.characters.unicodeScalars.allSatisfy({
                  // Function keys (F1, Home, Page Up…) arrive as private-use characters.
                  !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value)
              }),
              query.count < 120 else { return .ignored }
        query += press.characters
        return .handled
    }

    private func moveSelection(_ step: Int) {
        let list = results
        guard !list.isEmpty else { return }
        let index = list.firstIndex { $0.id == selection?.id } ?? 0
        selectedID = list[min(max(index + step, 0), list.count - 1)].id
    }

    private func copy(_ entry: ClipboardEntry) {
        guard !controls.previewOnly, clipboard.copy(entry) else { return }
        // Collapsing ends keyboard entry, which hands focus back to the app that was in front.
        controls.actions?.collapse()
    }

    private func remove(_ entry: ClipboardEntry) {
        let list = results
        if let index = list.firstIndex(where: { $0.id == entry.id }) {
            selectedID = list.indices.contains(index + 1) ? list[index + 1].id : (index > 0 ? list[index - 1].id : nil)
        }
        withAnimation(reduceMotion ? nil : NovaMotion.snappy) { clipboard.remove(entry) }
    }
}

/// One history item: source app icon, a direct preview (hidden in privacy mode), pin and age.
struct NotchClipboardRow: View {
    let store: AppStore
    let entry: ClipboardEntry
    let isPrivate: Bool
    let now: Date
    let selected: Bool
    let copy: () -> Void
    @Environment(\.notchControls) private var controls
    @State private var hovered = false
    private var clipboard: ClipboardStore { ClipboardStore.shared }

    var body: some View {
        HStack(spacing: 10) {
            sourceIcon
            preview
            Spacer(minLength: 6)
            if hovered && !controls.previewOnly {
                if entry.kind == .image && !isPrivate {
                    NotchIconButton(symbol: "eye", label: L("clipboard.screenshot.quickLook"), size: 22, iconSize: 10) { enlarge() }
                }
                NotchIconButton(symbol: entry.pinned ? "pin.slash" : "pin", label: L(entry.pinned ? "clipboard.unpin" : "clipboard.pin"),
                                size: 22, iconSize: 10) { clipboard.togglePin(entry) }
                NotchIconButton(symbol: "xmark", label: L("clipboard.remove"), size: 22, iconSize: 10) { clipboard.remove(entry) }
            } else if entry.pinned {
                Image(systemName: "pin.fill").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
            Text(age)
                .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(minWidth: 30, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: NotchClipboardModule.rowHeight - 2)
        .background(Color.white.opacity(selected ? 0.16 : hovered ? 0.07 : 0),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in withAnimation(.snappy(duration: 0.15)) { hovered = hovering } }
        .onTapGesture { copy() }
        .contextMenu {
            if !controls.previewOnly {
                Button { copy() } label: { Label(L("clipboard.copy"), systemImage: "doc.on.doc") }
                if entry.kind == .image {
                    if !isPrivate {
                        Button { enlarge() } label: { Label(L("clipboard.screenshot.quickLook"), systemImage: "eye") }
                    }
                    if let url = clipboard.sourceFileURL(for: entry) {
                        Button { reveal(url) } label: { Label(L("clipboard.screenshot.reveal"), systemImage: "folder") }
                    }
                }
                Button { clipboard.togglePin(entry) } label: {
                    Label(L(entry.pinned ? "clipboard.unpin" : "clipboard.pin"), systemImage: entry.pinned ? "pin.slash" : "pin")
                }
                Divider()
                Button(role: .destructive) { clipboard.remove(entry) } label: { Label(L("clipboard.remove"), systemImage: "trash") }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(age)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { copy() }
        .accessibilityAction(named: Text(L(entry.pinned ? "clipboard.unpin" : "clipboard.pin"))) { clipboard.togglePin(entry) }
        .accessibilityAction(named: Text(L("clipboard.remove"))) { clipboard.remove(entry) }
        .accessibilityActions {
            if entry.kind == .image && !isPrivate && !controls.previewOnly {
                Button(L("clipboard.screenshot.quickLook")) { enlarge() }
                if entry.sourcePath != nil {
                    Button(L("clipboard.screenshot.reveal")) { if let url = clipboard.sourceFileURL(for: entry) { reveal(url) } }
                }
            }
        }
    }

    private func enlarge() {
        guard !controls.previewOnly, ClipboardPreview.shared.show(entry) else { return }
        controls.actions?.collapse()
    }

    private func reveal(_ url: URL) {
        guard !controls.previewOnly else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        controls.actions?.collapse()
    }

    @ViewBuilder private var sourceIcon: some View {
        if let icon = clipboard.appIcon(bundleID: entry.sourceBundleID) {
            Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
        } else {
            Image(systemName: Self.symbol(entry.kind)).font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 20, height: 20)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var preview: some View {
        if isPrivate {
            HStack(spacing: 6) {
                Image(systemName: Self.symbol(entry.kind)).font(.system(size: 11, weight: .semibold))
                Text(Self.kindName(entry.kind))
                Text("••••••").foregroundStyle(Color.white.opacity(0.35))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.6))
        } else {
            switch entry.kind {
            case .text:
                Text(Self.singleLine(entry.text ?? ""))
                    .font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    .foregroundStyle(Color.white.opacity(0.9))
            case .link:
                HStack(spacing: 5) {
                    Image(systemName: "link").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.accentColor)
                    Text(entry.text ?? "").font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Color.white.opacity(0.9))
                }
            case .image:
                HStack(spacing: 8) {
                    Group {
                        if let image = clipboard.thumbnails[entry.id] {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5))
                        }
                    }
                    .frame(width: NotchClipboardModule.thumbnail, height: NotchClipboardModule.thumbnail)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(imageLabel).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .foregroundStyle(Color.white.opacity(0.7))
                    if entry.isScreenshot { screenshotBadge }
                }
            case .files:
                HStack(spacing: 6) {
                    if let icon = fileInfo.icon {
                        Image(nsImage: icon).resizable().scaledToFit()
                            .frame(width: 22, height: 22)
                    }
                    Text(filesLabel).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Color.white.opacity(0.9))
                }
            }
        }
    }

    private var screenshotBadge: some View {
        Label(L("clipboard.screenshot.badge"), systemImage: "camera.viewfinder")
            .font(.system(size: 9.5, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6).frame(height: 16)
            .background(Color.accentColor.opacity(0.16), in: Capsule())
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var imageLabel: String {
        guard let width = entry.imageWidth, let height = entry.imageHeight else { return Self.kindName(.image) }
        return "\(width) × \(height)"
    }

    private var fileInfo: ClipboardStore.FileInfo { clipboard.fileInfo(for: entry, fallback: Self.kindName(.files)) }
    private var filesLabel: String { fileInfo.label }

    private var age: String {
        let seconds = max(0, now.timeIntervalSince(entry.createdAt))
        guard seconds >= 60 else { return L("clipboard.now") }
        return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated,
                                                          maximumUnitCount: 1).locale(store.locale))
    }

    private var accessibilityText: String {
        var parts = [entry.isScreenshot ? L("clipboard.screenshot.badge") : Self.kindName(entry.kind)]
        if !isPrivate {
            switch entry.kind {
            case .text, .link: parts.append(String((entry.text ?? "").prefix(200)))
            case .image: parts.append(imageLabel)
            case .files: parts.append(filesLabel)
            }
        }
        if let source = entry.sourceName { parts.append(source) }
        if entry.pinned { parts.append(L("clipboard.pinned")) }
        return parts.joined(separator: ", ")
    }

    static func symbol(_ kind: ClipboardKind) -> String {
        switch kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .files: "doc"
        }
    }

    static func kindName(_ kind: ClipboardKind) -> String { L("clipboard.kind." + kind.rawValue) }

    /// The first non-empty line, trimmed, for a one-line preview.
    static func singleLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return String((line ?? "").prefix(300)).trimmingCharacters(in: .whitespaces)
    }
}
