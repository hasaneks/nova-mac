import AppKit
import SwiftUI

/// The launcher as one black surface fused to the screen top: the camera band stays empty, the search
/// field and results sit below it.
struct LauncherView: View {
    @Bindable var model: LauncherModel
    /// The physical cutout's height; nothing is drawn in this band.
    let band: CGFloat
    let width: CGFloat
    /// Gallery stills: a plain text field stand-in and no scroll view (ImageRenderer draws neither).
    var previewOnly = false

    static let ear: CGFloat = 14
    static let shadowMargin: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: band)
            searchRow
            if !model.items.isEmpty {
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 14)
                results.padding(.vertical, LauncherModel.listPadding)
            }
        }
        .padding(.horizontal, Self.ear)
        .frame(width: width)
        .background(LauncherShape(ear: Self.ear, radius: 22).fill(.black))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .environment(\.colorScheme, .dark)
        .tint(model.store?.sceneAppearance.accent.color ?? .accentColor)
        .environment(\.locale, model.store?.locale ?? Localization.shared.locale)
        // The window adds a shadow margin around the surface; the surface stays pinned to the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .accessibilityHidden(true)
            if previewOnly {
                Text(model.query.isEmpty ? L("launcher.search") : model.query)
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(model.query.isEmpty ? 0.35 : 1))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LauncherSearchField(model: model)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: LauncherModel.fieldHeight)
    }

    @ViewBuilder private var results: some View {
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                if index == 0 || model.items[index - 1].section != item.section {
                    sectionHeader(item.section)
                }
                LauncherRow(model: model, item: item, index: index, selected: index == model.selection)
                    .id(item.id)
            }
        }
        .padding(.horizontal, 6)
        if previewOnly {
            rows
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) { rows }
                    .scrollIndicators(.never)
                    .frame(height: min(model.listContentHeight, LauncherModel.maxListHeight))
                    .onChange(of: model.selection) { _, selection in
                        guard model.items.indices.contains(selection) else { return }
                        proxy.scrollTo(model.items[selection].id)
                    }
            }
        }
    }

    private func sectionHeader(_ section: LauncherSection) -> some View {
        Text(section.title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.45))
            .padding(.leading, 10)
            .frame(maxWidth: .infinity, minHeight: LauncherModel.headerHeight, maxHeight: LauncherModel.headerHeight, alignment: .bottomLeading)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct LauncherRow: View {
    let model: LauncherModel
    let item: LauncherItem
    let index: Int
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: item.section == .result ? 16 : 14, weight: item.section == .result ? .semibold : .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let trailing = item.trailing {
                Text(trailing).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            if let symbol = item.trailingSymbol {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            }
            if selected {
                Image(systemName: model.copiedID == item.id ? "checkmark" : item.kind.isCopy ? "doc.on.doc" : "return")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(model.copiedID == item.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.55)))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: LauncherModel.rowHeight)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Color.white.opacity(0.12) : .clear))
        .contentShape(Rectangle())
        .onTapGesture {
            model.selection = index
            model.activate(reveal: false)
        }
        .onContinuousHover { phase in
            if case .active = phase, model.selection != index { model.selection = index }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(item.kind.isCopy ? L("launcher.copy") : "")
        .accessibilityAction { model.selection = index; model.activate(reveal: false) }
        .accessibilityActions {
            if item.canReveal {
                Button(L("launcher.reveal")) { model.selection = index; model.activate(reveal: true) }
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if let image = model.icon(for: item) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(item.section == .result ? AnyShapeStyle(.tint.opacity(0.9)) : AnyShapeStyle(.white.opacity(0.12)))
                .overlay {
                    Image(systemName: item.symbol ?? "sparkle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
        }
    }
}

private extension LauncherItem.Kind {
    var isCopy: Bool { if case .copy = self { true } else { false } }
}

/// Black surface fused to the screen edge: concave top ears blend into the menu bar, rounded bottom corners.
struct LauncherShape: Shape {
    var ear: CGFloat
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        let e = min(ear, rect.width / 4, rect.height / 2)
        let r = min(radius, (rect.width - 2 * e) / 2, max(0, rect.height - e))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + e, y: rect.minY + e), control: CGPoint(x: rect.minX + e, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + e, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + e + r, y: rect.maxY), control: CGPoint(x: rect.minX + e, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - e - r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - e, y: rect.maxY - r), control: CGPoint(x: rect.maxX - e, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - e, y: rect.minY + e))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - e, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The real text field: AppKit, so ↑/↓, ⏎ and Esc arrive as text commands while typing.
struct LauncherSearchField: NSViewRepresentable {
    let model: LauncherModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20)
        field.textColor = .white
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byTruncatingTail
        field.placeholderAttributedString = NSAttributedString(string: L("launcher.search"), attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.35), .font: NSFont.systemFont(ofSize: 20)])
        field.setAccessibilityLabel(L("launcher.search"))
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != model.query { field.stringValue = model.query }
        if context.coordinator.focusRequest != model.focusRequest {
            context.coordinator.focusRequest = model.focusRequest
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: LauncherModel
        var focusRequest = -1
        init(model: LauncherModel) { self.model = model }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            model.query = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): model.move(-1)
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): model.move(1)
            case #selector(NSResponder.insertBacktab(_:)): model.move(-1)
            case #selector(NSResponder.insertNewline(_:)):
                model.activate(reveal: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            case #selector(NSResponder.cancelOperation(_:)): model.onDismiss?()
            default: return false
            }
            return true
        }
    }
}
