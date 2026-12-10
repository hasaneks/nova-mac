import Testing
import NovaCore

@Test func gridPresetsUseCellsAndGaps() {
    #expect(abs(WidgetGrid.Preset.medium.size.width - (2 * WidgetGrid.cellWidth + WidgetGrid.gap)) < 1e-9)
    #expect(WidgetGrid.Preset.wide.size.width <= 1 && WidgetGrid.Preset.large.size.height <= 1)
    let large = WidgetGrid.Preset.large.size
    #expect(WidgetGrid.preset(matching: large.width, large.height) == .large)
    #expect(WidgetGrid.preset(matching: 0.5, 0.5) == nil)
}

@Test func gridSnapsPositionAndSize() {
    var widget = WidgetInstance(kind: .clock, x: 0.1031, y: 0.2081, width: 0.29, height: 0.21)
    widget = WidgetGrid.snappedPosition(widget)
    #expect(abs(widget.x - 0.1) < 1e-9 && abs(widget.y - 0.2125) < 1e-9)
    widget = WidgetGrid.snappedSize(widget)
    #expect(WidgetGrid.preset(matching: widget.width, widget.height) == .medium)
    var free = WidgetInstance(kind: .clock, x: 0, y: 0, width: 0.47, height: 0.33)
    free = WidgetGrid.snappedSize(free)
    #expect(abs(free.width - 0.475) < 1e-9 && abs(free.height - 0.325) < 1e-9)
}

@Test func dropOriginStaysOnCanvas() {
    let origin = WidgetGrid.origin(centeredAt: (0.98, 0.02), size: WidgetGrid.Preset.medium.size)
    #expect(origin.x + WidgetGrid.Preset.medium.size.width <= 1.0001)
    #expect(origin.y >= 0)
}
