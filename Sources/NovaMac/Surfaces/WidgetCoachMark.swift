import AppKit
import SwiftUI

/// A glowing outline around a desktop widget with its name beside it. Click-through; the welcome flow's
/// desktop tour shows one per widget, and the first widget added later gets one for a few seconds.
@MainActor final class WidgetCoachMarks {
    static let shared = WidgetCoachMarks()
    private var panels: [NSPanel] = []
    private var hideTask: Task<Void, Never>?

    struct Item {
        let widget: WidgetInstance
        let frame: CGRect
        let area: CGRect
    }

    /// `delays` match the widgets' staggered entrance; `duration` nil keeps the marks until `hide()`.
    /// `level` nil keeps the marks just above the widgets on the desktop; the tour lifts both above other windows.
    func show(_ items: [Item], accent: Color, delays: [Double] = [], duration: Double? = nil, level: NSWindow.Level? = nil) {
        hide()
        for (index, item) in items.enumerated() {
            let title = item.widget.kind.localizedName
            let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            let textWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
            let badgeSize = CGSize(width: min(260, textWidth + 46), height: 30)
            let outline = item.frame.insetBy(dx: -6, dy: -6)
            let badge = WidgetTourPlan.badgeFrame(widget: outline, size: badgeSize, area: item.area)
            let union = outline.union(badge)
            // SwiftUI draws from the top left of the panel.
            func local(_ rect: CGRect) -> CGRect {
                CGRect(x: rect.minX - union.minX, y: union.maxY - rect.maxY, width: rect.width, height: rect.height)
            }
            let panel = NSPanel(contentRect: union, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.level = level ?? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: CoachMarkView(
                symbol: item.widget.kind.symbol, color: item.widget.kind.catalogColor, title: title, accent: accent,
                outline: local(outline), badge: local(badge), delay: index < delays.count ? delays[index] : 0))
            panel.setAccessibilityElement(false)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        if let duration {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(duration))
                guard !Task.isCancelled else { return }
                self?.hide()
            }
        }
    }

    func hide() {
        hideTask?.cancel(); hideTask = nil
        panels.forEach { $0.close() }
        panels.removeAll()
    }
}

private struct CoachMarkView: View {
    let symbol: String
    let color: Color
    let title: String
    let accent: Color
    let outline: CGRect
    let badge: CGRect
    let delay: Double
    @State private var shown = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(accent.opacity(pulse ? 0.95 : 0.5), lineWidth: pulse ? 3 : 2)
                .shadow(color: accent.opacity(0.55), radius: pulse ? 14 : 6)
                .frame(width: outline.width, height: outline.height)
                .offset(x: outline.minX, y: outline.minY)
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(color)
                Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(width: badge.width, height: badge.height)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(accent.opacity(0.6), lineWidth: 1))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
            .offset(x: badge.minX, y: badge.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown || reduceMotion ? 1 : 0.97)
        .task {
            try? await Task.sleep(for: .seconds(delay))
            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8)) { shown = true }
            guard !reduceMotion else { return }
            // Three beats, then the outline rests: no animation keeps running while the tour waits.
            for _ in 0..<3 {
                withAnimation(.easeInOut(duration: 0.6)) { pulse = true }
                try? await Task.sleep(for: .milliseconds(650))
                withAnimation(.easeInOut(duration: 0.6)) { pulse = false }
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
    }
}
