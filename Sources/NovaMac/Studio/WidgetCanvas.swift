import SwiftUI

struct WidgetCanvas: View {
    @Bindable var store: AppStore
    var displayID: String
    var interactive: Bool
    var showsBackdrop: Bool = true
    @State private var dragWidget: WidgetInstance?
    @State private var gestureOrigin: WidgetInstance?
    @State private var dropTargeted = false
    /// Smart guides the dragged widget currently lines up with.
    @State private var guides: [WidgetAlignmentGuides.Guide] = []
    @Namespace private var canvasCoordinates
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    @Environment(\.widgetLivePreview) private var livePreview
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    private var natural: CGSize { store.widgetAreaSize(for: displayID) }

    var body: some View {
        GeometryReader { geometry in
            // Cards share one glass pass; the wallpaper stays outside the group so the glass samples it.
            NovaGlassGroup { ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { if interactive { store.selectedWidgetID = nil; focused = true } }
                ForEach(store.layout(for: displayID).widgets.filter { $0.kind.isAvailable(in: store.document.preferences) }) { original in
                    let widget = dragWidget?.id == original.id ? dragWidget! : original
                    let selected = interactive && store.selectedWidgetID == widget.id
                    // The editor draws its own, softer selection chrome around the card.
                    WidgetCard(widget: widget, store: store, displayID: displayID, selected: false)
                        // Studio is a layout editor. Runtime buttons belong to the desktop / ambient.
                        // A separate hit plane makes every card selectable, including empty states.
                        .allowsHitTesting(!interactive)
                        // While editing, cards are layout previews and start no polling of their own.
                        .environment(\.widgetLivePreview, livePreview && !interactive)
                        // Drawn at its desktop point size and scaled down, so size classes and type match the desktop.
                        .frame(width: max(1, widget.width * natural.width), height: max(1, widget.height * natural.height))
                        .scaleEffect(geometry.size.width / natural.width, anchor: .topLeading)
                        .frame(width: max(1, widget.width * geometry.size.width), height: max(1, widget.height * geometry.size.height),
                               alignment: .topLeading)
                        .overlay {
                            if interactive {
                                Color.clear.contentShape(Rectangle())
                                    .onTapGesture { store.selectedWidgetID = widget.id; focused = true }
                                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(canvasCoordinates))
                                        .onChanged { value in
                                            if gestureOrigin == nil { gestureOrigin = original }
                                            guard let origin = gestureOrigin, origin.id == original.id else { return }
                                            store.selectedWidgetID = origin.id; focused = true
                                            dragWidget = snapMove(WidgetEditGeometry.moved(origin, translation: value.translation, canvas: geometry.size))
                                        }
                                        .onEnded { value in
                                            guard let origin = gestureOrigin, origin.id == original.id else { return }
                                            commit(snapMove(WidgetEditGeometry.moved(origin, translation: value.translation, canvas: geometry.size)))
                                        })
                            }
                        }
                        .overlay {
                            if selected {
                                WidgetSelectionChrome(cornerRadius: store.sceneAppearance.cornerRadius, accent: store.sceneAppearance.accent.color,
                                                      contrast: contrast, lifted: dragWidget?.id == widget.id)
                                    .transition(.opacity.combined(with: .scale(scale: 1.03)))
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if selected {
                                WidgetResizeHandle(accent: store.sceneAppearance.accent.color, contrast: contrast)
                                    .padding(4).contentShape(Rectangle())
                                    .offset(x: 7, y: 7)
                                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                                    .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(canvasCoordinates))
                                        .onChanged { value in
                                            if gestureOrigin == nil { gestureOrigin = original }
                                            guard let origin = gestureOrigin, origin.id == original.id else { return }
                                            focused = true
                                            dragWidget = snapResize(WidgetEditGeometry.resized(origin, translation: value.translation, canvas: geometry.size,
                                                preserveAspectRatio: NSEvent.modifierFlags.contains(.shift)))
                                        }
                                        .onEnded { value in
                                            guard let origin = gestureOrigin, origin.id == original.id else { return }
                                            commit(snapResize(WidgetEditGeometry.resized(origin, translation: value.translation, canvas: geometry.size,
                                                preserveAspectRatio: NSEvent.modifierFlags.contains(.shift))))
                                        })
                                    .accessibilityLabel(L("widget.size")).help(L("widget.resizeHint"))
                            }
                        }
                        .overlay(alignment: widget.y * geometry.size.height > 44 ? .top : .bottom) {
                            if selected && dragWidget == nil {
                                WidgetFloatingToolbar(store: store, widget: widget)
                                    .fixedSize()
                                    .offset(y: widget.y * geometry.size.height > 44 ? -40 : 40)
                                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                            }
                        }
                        .position(x: (widget.x + widget.width / 2) * geometry.size.width, y: (widget.y + widget.height / 2) * geometry.size.height)
                        .zIndex(selected ? 1 : 0)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.86).combined(with: .opacity))
                        .modifier(WidgetSelectionAccessibility(store: store, widget: widget, displayID: displayID, interactive: interactive, selected: selected, label: widget.kind.localizedName,
                            identifier: "nova.widget.\(widget.id.uuidString)") {
                                store.selectedWidgetID = widget.id; focused = true
                            })
                }
                if interactive && (dragWidget != nil || dropTargeted) {
                    WidgetGridOverlay().allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
                }
                if interactive && !guides.isEmpty {
                    WidgetGuideOverlay(guides: guides, accent: store.sceneAppearance.accent.color)
                        .allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
                }
            }.coordinateSpace(name: canvasCoordinates) }
            .background {
                if showsBackdrop { NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance, wallpaper: store.wallpaperImage) }
            }
            .dropDestination(for: String.self) { items, location in
                guard interactive, let payload = items.lazy.compactMap(WidgetDragPayload.decode).first else { return false }
                store.selectedDisplayID = displayID
                store.addWidgetEnablingIfNeeded(payload.kind, style: payload.style,
                    center: (Double(location.x / max(1, geometry.size.width)), Double(location.y / max(1, geometry.size.height))))
                focused = true
                return true
            } isTargeted: { dropTargeted = $0 }
            .animation(NovaMotion.snappy, value: dragWidget != nil || dropTargeted)
            .animation(.easeOut(duration: 0.12), value: guides)
            // Cards spring in and out as they are added or removed, and the selection chrome follows the selection.
            .animation(editAnimation, value: store.layout(for: displayID).widgets.map(\.id))
            .animation(editAnimation, value: store.selectedWidgetID)
            .animation(sceneTransitionAnimation, value: store.mode.selectedSceneID)
            .clipped()
        }
        .overlay {
            if interactive, focused, store.selectedWidgetID == nil {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(contrast == .increased ? Color.primary : store.sceneAppearance.accent.color.opacity(0.65), lineWidth: contrast == .increased ? 2.5 : 1.5)
                    .padding(1).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .tint(store.sceneAppearance.accent.color)
        .focusable(interactive).focused($focused)
        .focusEffectDisabled()
        .help(interactive ? L("action.select") + " ⏎ / ␣ · ⇧ ⏎ / ⇧ ␣" : "")
        .onKeyPress(keys: [.return, .space], phases: .down) { press in
            guard press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
            return selectNextWidget(backward: press.modifiers.contains(.shift))
        }
        .onKeyPress(.escape) {
            guard interactive, focused else { return .ignored }
            store.selectedWidgetID = nil
            dragWidget = nil; gestureOrigin = nil; guides = []
            return .handled
        }
        .onChange(of: store.mode.selectedSceneID) { _, _ in dragWidget = nil; gestureOrigin = nil; guides = [] }
        .onChange(of: displayID) { _, _ in dragWidget = nil; gestureOrigin = nil; guides = [] }
        .onChange(of: store.selectedModeID) { _, _ in dragWidget = nil; gestureOrigin = nil; guides = [] }
        .onChange(of: focused) { _, isFocused in if !isFocused { dragWidget = nil; gestureOrigin = nil; guides = [] } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { dragWidget = nil; gestureOrigin = nil; guides = [] } }
        .onDisappear { dragWidget = nil; gestureOrigin = nil; guides = [] }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]) { press in
            handleArrow(press)
        }
        .onKeyPress(keys: [.delete, .deleteForward, KeyEquivalent("\u{7F}")], phases: .down) { press in
            guard interactive, focused, displayID == store.selectedDisplayID, store.selectedWidgetID != nil,
                  press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
            store.removeSelectedWidget(); return .handled
        }
    }

    /// Option disables snapping for fine placement.
    private var snapping: Bool { !NSEvent.modifierFlags.contains(.option) }
    /// Smart guides (canvas center and edges, other widgets) win when close; otherwise the grid step.
    private func snapMove(_ widget: WidgetInstance) -> WidgetInstance {
        guard snapping else { guides = []; return widget }
        let peers = store.layout(for: displayID).widgets.filter { $0.kind.isAvailable(in: store.document.preferences) }
        let aligned = WidgetAlignmentGuides.snapped(widget, among: peers)
        if !aligned.guides.isEmpty { guides = aligned.guides; return aligned.widget }
        // A grid position can still land exactly on a guide; show it then.
        let gridded = WidgetAlignmentGuides.snapped(WidgetGrid.snappedPosition(widget), among: peers, tolerance: 1e-6)
        guides = gridded.guides
        return gridded.widget
    }
    private func snapResize(_ widget: WidgetInstance) -> WidgetInstance { snapping ? WidgetGrid.snappedSize(widget) : widget }

    private func commit(_ widget: WidgetInstance) {
        // The final geometry is committed once, so one gesture produces one undo step.
        if let current = store.layout(for: displayID).widgets.first(where: { $0.id == widget.id }), current != widget {
            store.updateWidget(widget, displayID: displayID, coalesce: false)
        }
        dragWidget = nil; gestureOrigin = nil; guides = []; focused = true
    }

    /// Springy edits; a privacy-enabled document or Reduce Motion changes without motion.
    private var editAnimation: Animation? {
        sceneTransitionAnimation == nil ? nil : .spring(response: 0.38, dampingFraction: 0.78)
    }

    private var sceneTransitionAnimation: Animation? {
        // A privacy transition must remove the outgoing content immediately.
        let hasPrivacy = store.document.modes.contains { mode in
            mode.scenes.contains { $0.layouts.values.contains(where: \.privacyEnabled) }
        }
        return reduceMotion || hasPrivacy ? nil : .easeInOut(duration: 0.4)
    }

    private func selectNextWidget(backward: Bool) -> KeyPress.Result {
        // Only the canvas focus target handles these keys. Child controls and Tab retain native behavior.
        guard interactive, focused, displayID == store.selectedDisplayID else { return .ignored }
        let widgets = store.layout(for: displayID).widgets.filter { $0.kind.isAvailable(in: store.document.preferences) }
        guard !widgets.isEmpty else { return .ignored }
        let index: Int
        if let current = widgets.firstIndex(where: { $0.id == store.selectedWidgetID }) {
            index = (current + (backward ? widgets.count - 1 : 1)) % widgets.count
        } else { index = backward ? widgets.count - 1 : 0 }
        store.selectedWidgetID = widgets[index].id
        return .handled
    }

    private func handleArrow(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
        switch press.key {
        // One grid step, so keyboard moves land on the same lines as drags.
        case .leftArrow: return nudge(x: -WidgetGrid.step, y: 0)
        case .rightArrow: return nudge(x: WidgetGrid.step, y: 0)
        case .upArrow: return nudge(x: 0, y: -WidgetGrid.step)
        case .downArrow: return nudge(x: 0, y: WidgetGrid.step)
        default: return .ignored
        }
    }

    private func nudge(x: Double, y: Double) -> KeyPress.Result {
        guard interactive, focused, displayID == store.selectedDisplayID, var widget = store.selectedWidget else { return .ignored }
        widget.x += x; widget.y += y; widget.constrain()
        widget = WidgetGrid.snappedPosition(widget)
        store.updateWidget(widget, displayID: displayID)
        return .handled
    }
}

private struct WidgetSelectionAccessibility: ViewModifier {
    @Bindable var store: AppStore
    var widget: WidgetInstance
    var displayID: String
    var interactive: Bool
    var selected: Bool
    var label: String
    var identifier: String
    var select: () -> Void

    private var value: String {
        if store.hidesPrivateContent(on: displayID), widget.kind.containsPrivateContent { return L("privacy.hidden") }
        return switch widget.kind {
        case .clock: widget.clock.time(date: store.now, locale: store.locale, deviceTimeZone: .current, defaultShowSeconds: store.document.preferences.showSeconds) + (widget.clock.showDate ? ", " + widget.clock.date(date: store.now, locale: store.locale, deviceTimeZone: .current) : "")
        case .note: store.noteText(for: widget, displayID: displayID)
        case .health: HealthCardSnapshot(store: store).summary
        default: store.summary(for: widget.kind)
        }
    }

    @ViewBuilder func body(content: Content) -> some View {
        if interactive {
            // Define the editor wrapper before its metadata; ignoring descendants creates
            // a new accessibility element and would otherwise discard earlier metadata.
            content.accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityValue(value)
                .accessibilityIdentifier(identifier)
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityAction { select() }
                .accessibilityAction(named: Text(L("action.select")), select)
        } else {
            content.accessibilityLabel(label)
                .accessibilityValue(value)
                .accessibilityIdentifier(identifier)
        }
    }
}

extension WidgetKind {
    var containsPrivateContent: Bool { [.note, .ai, .health, .music, .home].contains(self) }
}

/// Faint cell guides shown while a widget is moved, resized or dropped.
private struct WidgetGridOverlay: View {
    var body: some View {
        Canvas { context, size in
            let columnStep = (WidgetGrid.cellWidth + WidgetGrid.gap) * size.width
            let rowStep = (WidgetGrid.cellHeight + WidgetGrid.gap) * size.height
            var x = 0.0
            while x < size.width {
                var y = 0.0
                while y < size.height {
                    let rect = CGRect(x: x, y: y, width: WidgetGrid.cellWidth * size.width, height: WidgetGrid.cellHeight * size.height)
                    context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 10),
                                   with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    y += rowStep
                }
                x += columnStep
            }
        }
    }
}

/// The editor's selection: a soft accent ring just outside the card with small corner knobs.
private struct WidgetSelectionChrome: View {
    var cornerRadius: Double
    var accent: Color
    var contrast: ColorSchemeContrast
    /// While dragged the ring glows a little more, like a lifted card.
    var lifted: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius + 4, style: .continuous)
        ZStack {
            if contrast == .increased {
                shape.strokeBorder(Color.primary, lineWidth: 3)
            } else {
                shape.fill(accent.opacity(lifted ? 0.08 : 0.03))
                shape.strokeBorder(accent.opacity(0.9), lineWidth: 1.5)
                    .shadow(color: accent.opacity(lifted ? 0.55 : 0.35), radius: lifted ? 10 : 6)
            }
            GeometryReader { geometry in
                ForEach(Array(knobPositions(geometry.size).enumerated()), id: \.offset) { _, point in
                    Circle().fill(.white)
                        .overlay(Circle().strokeBorder(contrast == .increased ? Color.primary : accent, lineWidth: 1.5))
                        .frame(width: 7, height: 7)
                        .shadow(color: .black.opacity(0.2), radius: 1.5, y: 0.5)
                        .position(point)
                }
            }
        }
        .padding(-4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: lifted)
    }

    /// On the ring's rounded corners: top two and bottom-leading; the bottom-trailing one holds the resize handle.
    private func knobPositions(_ size: CGSize) -> [CGPoint] {
        let corner = min(cornerRadius + 4, min(size.width, size.height) / 2) * 0.29
        return [CGPoint(x: corner, y: corner), CGPoint(x: size.width - corner, y: corner), CGPoint(x: corner, y: size.height - corner)]
    }
}

/// The bottom-trailing resize knob: white, round, an accent glyph; grows a little under the pointer.
private struct WidgetResizeHandle: View {
    var accent: Color
    var contrast: ColorSchemeContrast
    @State private var hovering = false

    var body: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(contrast == .increased ? Color.primary : accent)
            .frame(width: 20, height: 20)
            .background(Circle().fill(.white))
            .overlay(Circle().strokeBorder(contrast == .increased ? Color.primary : accent.opacity(0.85), lineWidth: contrast == .increased ? 1.5 : 1))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .scaleEffect(hovering ? 1.18 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// Smart guide lines across the canvas: solid for the canvas center and edges, dashed for other widgets.
private struct WidgetGuideOverlay: View {
    var guides: [WidgetAlignmentGuides.Guide]
    var accent: Color

    var body: some View {
        Canvas { context, size in
            for guide in guides {
                var path = Path()
                switch guide.axis {
                case .vertical:
                    let x = min(max(0.5, guide.position * size.width), size.width - 0.5)
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
                case .horizontal:
                    let y = min(max(0.5, guide.position * size.height), size.height - 0.5)
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(path, with: .color(accent.opacity(0.3)), style: StrokeStyle(lineWidth: 4))
                context.stroke(path, with: .color(accent),
                               style: guide.source == .canvas ? StrokeStyle(lineWidth: 1) : StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        }
    }
}
