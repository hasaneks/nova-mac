import Testing
import NovaCore

@Test func guidesSnapToCanvasCenter() {
    // Center at 0.505 on x: within tolerance of the canvas center.
    let widget = WidgetInstance(kind: .clock, x: 0.365, y: 0.27, width: 0.28, height: 0.2)
    let result = WidgetAlignmentGuides.snapped(widget, among: [])
    #expect(abs(result.widget.x + result.widget.width / 2 - 0.5) < 1e-9)
    #expect(result.guides.contains(.init(axis: .vertical, position: 0.5, source: .canvas)))
    // y = 0.27 (lines 0.27, 0.37, 0.47) is far from every target: untouched, no horizontal guide.
    #expect(result.widget.y == 0.27)
    #expect(!result.guides.contains { $0.axis == .horizontal })
}

@Test func guidesSnapToPeerEdges() {
    let peer = WidgetInstance(kind: .note, x: 0.1, y: 0.6, width: 0.3, height: 0.25)
    // Leading edge 0.006 right of the peer's, top 0.008 below the peer's.
    let widget = WidgetInstance(kind: .clock, x: 0.106, y: 0.608, width: 0.2, height: 0.2)
    let result = WidgetAlignmentGuides.snapped(widget, among: [peer])
    #expect(abs(result.widget.x - 0.1) < 1e-9)
    #expect(abs(result.widget.y - 0.6) < 1e-9)
    #expect(result.guides.contains(.init(axis: .vertical, position: 0.1, source: .widget)))
    #expect(result.guides.contains(.init(axis: .horizontal, position: 0.6, source: .widget)))
}

@Test func guidesIgnoreTheMovingWidgetAndFarTargets() {
    let widget = WidgetInstance(kind: .clock, x: 0.2, y: 0.27, width: 0.2, height: 0.2)
    // The widget itself in the list must not attract it.
    let result = WidgetAlignmentGuides.snapped(widget, among: [widget])
    #expect(result.widget == widget)
    #expect(result.guides.isEmpty)
}

@Test func guidesPreferTheClosestTargetAndStayOnCanvas() {
    // Trailing edge at 0.995: the canvas edge wins and the widget stays inside.
    let widget = WidgetInstance(kind: .clock, x: 0.795, y: 0.0, width: 0.2, height: 0.2)
    let result = WidgetAlignmentGuides.snapped(widget, among: [])
    #expect(abs(result.widget.x + result.widget.width - 1) < 1e-9)
    #expect(result.widget.x + result.widget.width <= 1.0000001)
    #expect(result.guides.contains(.init(axis: .vertical, position: 1, source: .canvas)))
    #expect(result.guides.contains(.init(axis: .horizontal, position: 0, source: .canvas)))
}
