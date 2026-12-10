import SwiftUI
import UniformTypeIdentifiers

/// File shelf tab: files dropped on the notch, dragged back out anywhere.
struct NotchShelfModule: View {
    let store: AppStore
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var targeted = false
    @State private var transformTargeted = false
    /// Tiles pop in one after another the first time the tab shows.
    @State private var tilesShown = false
    @State private var airDropAnchor = ScreenAnchor()
    @Namespace private var tileSpace
    private var shelf: ShelfStore { ShelfStore.shared }
    static let tileWidth: CGFloat = 92
    static let thumbnail: CGFloat = 60

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if shelf.items.isEmpty {
                HStack(spacing: 10) {
                    NotchDropTarget(symbol: "tray.and.arrow.down.fill", title: L("shelf.drop"), targeted: targeted)
                    NotchDropTarget(symbol: "wand.and.sparkles", title: L("transform.menu"), targeted: transformTargeted)
                        .frame(width: 170)
                        .notchFileDrop(!controls.previewOnly) { files in
                            let added = Set(shelf.add(files).map(\.id))
                            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : NovaMotion.content) {
                                shelf.openActions(selecting: added)
                            }
                            return true
                        } targeted: { transformTargeted = $0 }
                }
                .frame(height: 118)
            } else {
                ZStack {
                    if shelf.actionsOpen {
                        ShelfActionSurface(namespace: tileSpace, isPrivate: isPrivate)
                            .transition(reduceMotion ? .opacity
                                        : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                      removal: .move(edge: .trailing).combined(with: .opacity)))
                    } else {
                        tiles
                            .transition(reduceMotion ? .opacity
                                        : .asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                                      removal: .move(edge: .leading).combined(with: .opacity)))
                    }
                }
                .frame(height: 118)
                .clipped()
            }
        }
        .notchCard(padding: 14, radius: 20)
        .overlay {
            if targeted && !shelf.items.isEmpty {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .accessibilityHidden(true)
            }
        }
        .notchFileDrop(!controls.previewOnly) { files in
            shelf.add(files)
            return true
        } targeted: { targeted = $0 }
        .onAppear { tilesShown = true }
        // A folded notch opens on the tiles again.
        .onDisappear { if !controls.previewOnly { shelf.actionsOpen = false } }
        .task(id: shelf.items.map(\.id)) {
            shelf.load()
            shelf.requestThumbnails(side: Self.thumbnail, scale: displayScale)
        }
    }

    private var tiles: some View {
        NotchScroll(axis: .horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(shelf.items.enumerated()), id: \.element.id) { index, item in
                    NotchShelfTile(item: item, isPrivate: isPrivate, namespace: tileSpace)
                        .modifier(NotchTilePop(shown: tilesShown || controls.stillFrame || reduceMotion, index: index))
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.vertical, 2)
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : NovaMotion.pop, value: shelf.items.map(\.id))
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(L("notch.content.shelf"), systemImage: "tray.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55))
            if !shelf.items.isEmpty {
                Text(shelf.items.count.formatted(.number.locale(store.locale)))
                    .font(.system(size: 10, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText(value: Double(shelf.items.count)))
                    .padding(.horizontal, 6).frame(height: 16)
                    .background(Color.white.opacity(0.1), in: Capsule())
                    .animation(reduceMotion ? nil : NovaMotion.snappy, value: shelf.items.count)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            if !shelf.items.isEmpty {
                ShelfTransformButton()
                NotchAirDropButton(label: L("shelf.airDropAll"), size: 26, anchor: airDropAnchor) {
                    ShelfStore.airDrop(shelf.items.map(\.url), from: airDropAnchor.screenFrame)
                }
                NotchIconButton(symbol: "trash", label: L("shelf.clear"), size: 26, iconSize: 11) { shelf.clear() }
            }
        }
        .frame(height: 26)
    }
}

/// One shelf file: thumbnail and name; drag out, double-click opens, context menu for the rest.
struct NotchShelfTile: View {
    let item: ShelfItem
    let isPrivate: Bool
    /// Shared with the Convert grid, whose file stack grows out of the tiles.
    let namespace: Namespace.ID
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var airDropAnchor = ScreenAnchor()
    @State private var hovered = false
    private var shelf: ShelfStore { ShelfStore.shared }
    private var selected: Bool { shelf.selection.contains(item.id) }
    private var transformer: ShelfTransformer { ShelfTransformer.shared }
    private var phase: ShelfTransformer.Phase? { transformer.phases[item.id] }
    private var failure: TransformError? {
        if case .failed(let error)? = phase { error } else { nil }
    }
    private var running: Bool {
        if case .running? = phase { true } else { false }
    }
    /// What VoiceOver reads after the name: progress while working, then the result.
    private var statusValue: String {
        switch phase {
        case .running(let value?)?: value.formatted(.percent.precision(.fractionLength(0)).locale(Localization.shared.locale))
        case .running(nil)?: L("transform.running")
        case .done(let folder?)?: String(format: L("transform.savedIn"), FileManager.default.displayName(atPath: folder.path))
        case .done?: L("transform.done")
        case .failed(let error)?: error.title
        case nil: ""
        }
    }
    /// The folder a result went to when the source's folder refused it.
    private var relocatedFolder: URL? {
        if case .done(let folder?)? = phase { folder } else { nil }
    }

    var body: some View {
        VStack(spacing: 6) {
            thumbnail
            caption
        }
        .padding(.top, 8)
        .frame(width: NotchShelfModule.tileWidth)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.white.opacity(hovered ? 0.07 : 0),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering in withAnimation(.snappy(duration: 0.15)) { hovered = hovering } }
        // One tap gesture so the first click selects at once; the second click of a double-click opens.
        .onTapGesture {
            guard !controls.previewOnly else { return }
            switch NSApp.currentEvent?.clickCount ?? 1 {
            case 1:
                transformer.dismiss(item)
                withAnimation(.snappy(duration: 0.15)) { shelf.toggleSelection(item) }
            case 2:
                shelf.open(item)
            default:
                break
            }
        }
        .background { if !controls.previewOnly { ScreenAnchorView(anchor: airDropAnchor) } }
        .modifier(ShelfTileInteractions(item: item, active: !controls.previewOnly, anchor: airDropAnchor) {
            preview.frame(width: 64, height: 64)
        })
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.name)
        .accessibilityValue(statusValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text(L("action.select"))) { shelf.toggleSelection(item) }
        .accessibilityAction(named: Text(L("action.open"))) { shelf.open(item) }
        .accessibilityAction(named: Text(L("shelf.reveal"))) { shelf.reveal(item) }
        .accessibilityAction(named: Text(L("transform.menu"))) { openActions(for: item) }
        .accessibilityAction(named: Text("AirDrop")) { ShelfStore.airDrop([item.url], from: airDropAnchor.screenFrame) }
        .accessibilityAction(named: Text(L("shelf.remove"))) { shelf.remove(item) }
        .accessibilityActions {
            if running {
                Button(L("action.cancel")) { transformer.cancel(item) }
            }
        }
    }

    private var thumbnail: some View {
        preview
            .frame(width: NotchShelfModule.thumbnail, height: NotchShelfModule.thumbnail)
            .matchedGeometryEffect(id: item.id, in: namespace)
            .overlay { ShelfTransformStatus(item: item, hovered: hovered) }
            .overlay(alignment: .topLeading) {
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 18, height: 18).background(Color.accentColor, in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .offset(x: -6, y: -6)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if hovered && !controls.previewOnly {
                    Button { shelf.remove(item) } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.black)
                            .frame(width: 18, height: 18).background(Color.white, in: Circle())
                            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    }
                    .buttonStyle(NotchControlStyle(shape: .circle))
                    .offset(x: 6, y: -6)
                    .accessibilityLabel(L("shelf.remove"))
                    .transition(.scale.combined(with: .opacity))
                }
            }
    }

    private var caption: some View {
        Group {
            if let failure {
                Text(failure.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.orange)
                    .minimumScaleFactor(0.75).truncationMode(.tail)
            } else if let relocatedFolder {
                // Saved elsewhere because the source's folder refused it: the folder it went to.
                HStack(spacing: 3) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 8, weight: .bold))
                    // Nova's own fallback folder is hidden in Library; name it after the app rather than "Converted".
                    Text(relocatedFolder.path.hasSuffix("/NovaMac/Converted") ? "Nova"
                         : FileManager.default.displayName(atPath: relocatedFolder.path))
                }
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.green)
            } else {
                Text(isPrivate ? item.url.pathExtension.uppercased() : item.name)
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
            }
        }
        // One line; middle truncation keeps the extension ("Product…plan.md").
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(width: NotchShelfModule.tileWidth - 8, height: 16)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: phase)
    }

    @ViewBuilder private var preview: some View {
        if !isPrivate, let image = shelf.thumbnails[item.id] {
            Image(nsImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        } else {
            Image(nsImage: ShelfStore.icon(for: item)).resizable().scaledToFit()
        }
    }
}

/// A selected tile converts the whole selection; any other tile converts itself.
@MainActor private func openActions(for item: ShelfItem) {
    let shelf = ShelfStore.shared
    let ids = shelf.selection.contains(item.id) ? shelf.selection : [item.id]
    withAnimation(NovaMotion.content) { shelf.openActions(selecting: ids) }
}

/// Drag out, and the context menu: open, reveal, share, AirDrop, Convert, remove. Live notch only.
private struct ShelfTileInteractions<Preview: View>: ViewModifier {
    let item: ShelfItem
    let active: Bool
    let anchor: ScreenAnchor
    @ViewBuilder var dragPreview: Preview
    private var shelf: ShelfStore { ShelfStore.shared }

    func body(content: Content) -> some View {
        if active {
            content
                .onDrag {
                    shelf.draggingOut = true
                    return NSItemProvider(contentsOf: item.url) ?? NSItemProvider(object: item.url as NSURL)
                } preview: { dragPreview }
                .contextMenu {
                    Button { shelf.open(item) } label: { Label(L("action.open"), systemImage: "arrow.up.forward.app") }
                    Button { shelf.reveal(item) } label: { Label(L("shelf.reveal"), systemImage: "folder") }
                    ShareLink(item: item.url) { Label(L("shelf.share"), systemImage: "square.and.arrow.up") }
                    Button { ShelfStore.airDrop([item.url], from: anchor.screenFrame) } label: {
                        Label("AirDrop", systemImage: NotchAirDropGlyph.fallbackSymbol)
                    }
                    // Opens the in-panel Convert grid; the grid is the main way in, this is a shortcut.
                    Button { openActions(for: item) } label: { Label(L("transform.menu"), systemImage: "wand.and.sparkles") }
                    Divider()
                    Button(role: .destructive) { shelf.remove(item) } label: { Label(L("shelf.remove"), systemImage: "trash") }
                }
        } else {
            content
        }
    }
}

/// The system's AirDrop image from its sharing service; a radio-waves symbol if it is unavailable.
struct NotchAirDropGlyph: View {
    var size: CGFloat
    static let fallbackSymbol = "dot.radiowaves.left.and.right"
    @MainActor private static let serviceImage: NSImage? = NSSharingService(named: .sendViaAirDrop)?.image

    var body: some View {
        if let image = Self.serviceImage {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: Self.fallbackSymbol)
                .font(.system(size: size * 0.8, weight: .bold))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// Round notch control showing the AirDrop image; matches `NotchIconButton`.
struct NotchAirDropButton: View {
    var label: String
    var size: CGFloat = 26
    /// Filled with the button's place on screen, where the AirDrop window grows from.
    var anchor: ScreenAnchor?
    var action: () -> Void
    @Environment(\.notchControls) private var controls

    var body: some View {
        Button { if !controls.previewOnly { action() } } label: {
            NotchAirDropGlyph(size: size * 0.62)
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.1), in: Circle())
                .contentShape(Circle())
                .background { if let anchor, !controls.previewOnly { ScreenAnchorView(anchor: anchor) } }
        }
        .buttonStyle(NotchControlStyle(shape: .circle))
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) {
            guard controls.keyboardActive, !controls.previewOnly else { return .ignored }
            action(); return .handled
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Dashed drop area with an icon and a short label; fills when a drag hovers it.
struct NotchDropTarget: View {
    /// Nil draws the AirDrop image.
    let symbol: String?
    let title: String
    let targeted: Bool
    /// A file is being dragged to the notch: the dashed border marches until the file is over this target.
    var marching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notchControls) private var controls

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 24, weight: .semibold))
                } else {
                    NotchAirDropGlyph(size: 30)
                }
            }
            .foregroundStyle(targeted ? Color.accentColor : Color.white.opacity(0.7))
            .symbolEffect(.bounce, value: targeted)
            Text(title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(targeted ? Color.white : Color.white.opacity(0.6))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(targeted ? Color.accentColor.opacity(0.16) : Color(white: 0.085))
            if marching && !targeted && !reduceMotion && !controls.stillFrame {
                // Runs only while a drag is near the notch; the timeline stops with the drop zone.
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate * 18
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.4),
                                      style: StrokeStyle(lineWidth: 1.5, dash: [5, 4], dashPhase: -phase.truncatingRemainder(dividingBy: 9)))
                }
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(targeted ? Color.accentColor : Color.white.opacity(marching ? 0.4 : 0.22),
                                  style: StrokeStyle(lineWidth: 1.5, dash: targeted ? [] : [5, 4]))
            }
        }
        .scaleEffect(targeted && !reduceMotion ? 1.02 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: targeted)
        .accessibilityElement(children: .combine)
    }
}

/// Shown while files are dragged to the notch: drop on the shelf, or straight to AirDrop.
struct NotchDropZone: View {
    let onShelf: ([URL]) -> Void
    let onAirDrop: ([URL]) -> Void
    @Environment(\.notchControls) private var controls
    @State private var shelfTargeted = false
    @State private var transformTargeted = false
    @State private var airDropTargeted = false

    var body: some View {
        HStack(spacing: 10) {
            NotchDropTarget(symbol: "tray.and.arrow.down.fill", title: L("shelf.dropHere"), targeted: shelfTargeted, marching: true)
                .notchFileDrop(!controls.previewOnly) { files in onShelf(files); return true } targeted: { shelfTargeted = $0 }
            // Lands on the shelf like the first target, with the dropped files selected for the Convert menu.
            NotchDropTarget(symbol: "wand.and.sparkles", title: L("transform.menu"), targeted: transformTargeted, marching: true)
                .frame(width: 170)
                .notchFileDrop(!controls.previewOnly) { files in
                    onShelf(files)
                    let paths = Set(files.map(\.standardizedFileURL.path))
                    // The shelf opens straight on the Convert grid for what was just dropped.
                    ShelfStore.shared.openActions(selecting: Set(ShelfStore.shared.items.filter { paths.contains($0.url.path) }.map(\.id)))
                    return true
                } targeted: { transformTargeted = $0 }
            NotchDropTarget(symbol: nil, title: "AirDrop", targeted: airDropTargeted, marching: true)
                .frame(width: 200)
                .notchFileDrop(!controls.previewOnly) { files in onAirDrop(files); return true } targeted: { airDropTargeted = $0 }
        }
        .frame(height: 132)
    }
}

/// A shelf tile popping into place, a beat after the one before it.
private struct NotchTilePop: ViewModifier {
    let shown: Bool
    let index: Int
    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
            .animation(NovaMotion.pop.delay(0.05 + 0.04 * Double(min(index, 8))), value: shown)
    }
}
