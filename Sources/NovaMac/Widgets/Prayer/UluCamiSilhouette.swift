import SwiftUI
import Synchronization

/// Original vector front elevation after Bursa Ulu Camii, seen from slightly above the north side:
/// a broad cut-stone hall with two rows of arched windows and an arched portal, the twenty-dome
/// grid read as five domes across with the three rear rows rising behind, every dome on an octagonal
/// drum with a finial, the şadırvan dome on the central axis a little higher under its lantern, and two
/// corner minarets (square stone base, polygonal shaft, corbelled şerefe, lead külah and crescent alem).
///
/// One shape per `layer` so the scene can tone them apart: the rear rows lighter (atmospheric depth),
/// the front mass darkest, stone articulation as faint lines and the windows separately so they can glow.
/// Heights scale with the rect's height; the hall stretches up to `2.35 × height` and is placed at
/// `anchor` (share of the width) without leaving the rect. Every piece winds clockwise on screen, so the
/// non-zero fill unions them. Paths are cached per size.
struct UluCamiSilhouette: Shape {
    /// `back` is all rear rows together; `rear1`…`rear3` one row each, nearest first.
    enum Layer: Int, Sendable { case full, back, front, details, windows, rear1, rear2, rear3 }

    /// Horizontal centre of the building as a share of the width.
    var anchor: CGFloat = 0.5
    var layer: Layer = .full

    func path(in rect: CGRect) -> Path {
        let key = CacheKey(layer: layer.rawValue, anchor: Int((anchor * 1000).rounded()),
                           x: Int((rect.minX * 2).rounded()), y: Int((rect.minY * 2).rounded()),
                           width: Int((rect.width * 2).rounded()), height: Int((rect.height * 2).rounded()))
        if let cached = Self.cache.withLock({ $0[key] }) { return cached }
        let path: Path
        if layer == .full {
            var union = Path()
            union.addPath(UluCamiSilhouette(anchor: anchor, layer: .back).path(in: rect))
            union.addPath(UluCamiSilhouette(anchor: anchor, layer: .front).path(in: rect))
            path = union
        } else {
            var builder = Builder(rect: rect, anchor: anchor)
            path = builder.build(layer)
        }
        Self.cache.withLock { cache in
            if cache.count > 96 { cache.removeAll() }
            cache[key] = path
        }
        return path
    }

    /// Width of the hall (between the minarets) for a silhouette of this size.
    static func hallWidth(width: CGFloat, height: CGFloat) -> CGFloat { min(width * 0.8, height * 2.35) }
    /// Share of the silhouette's height reached by the dome field and its finials; the minarets rise above it.
    static let rooflineShare: CGFloat = 0.6

    private struct CacheKey: Hashable { var layer, anchor, x, y, width, height: Int }
    private static let cache = Mutex<[CacheKey: Path]>([:])
}

// MARK: - Geometry

private struct Builder {
    let rect: CGRect
    let h: CGFloat
    let floor: CGFloat
    let wallTop: CGFloat
    let x0: CGFloat
    let x1: CGFloat
    let bay: CGFloat
    let center: CGFloat
    /// Fine detail fades out as the drawing shrinks.
    let detail: CGFloat
    private var path = Path()

    static let bays = 5
    static let rearRows = 3

    init(rect: CGRect, anchor: CGFloat) {
        self.rect = rect
        h = rect.height
        floor = rect.maxY - max(1, h * 0.022)
        wallTop = floor - h * 0.26
        let hall = UluCamiSilhouette.hallWidth(width: rect.width, height: h)
        let minaretReach = hall / 2 + h * 0.07
        let wanted = rect.minX + rect.width * anchor
        center = min(rect.maxX - minaretReach, max(rect.minX + minaretReach, wanted))
        x0 = center - hall / 2; x1 = center + hall / 2
        bay = hall / CGFloat(Self.bays)
        detail = h
    }

    mutating func build(_ layer: UluCamiSilhouette.Layer) -> Path {
        guard h > 6, rect.width > 12 else { return Path() }
        switch layer {
        case .back: rearRows()
        case .rear1: rearRows(only: 1)
        case .rear2: rearRows(only: 2)
        case .rear3: rearRows(only: 3)
        case .front: front()
        case .details: details()
        case .windows: windows()
        case .full: break
        }
        return path
    }

    // MARK: Rear rows: the roof plane and three rows of domes rising behind the front row.

    private func rowGeometry(_ row: Int) -> (lift: CGFloat, scale: CGFloat, converge: CGFloat) {
        let k = CGFloat(row)
        return (h * 0.05 * k, 1 - 0.09 * k, 1 - 0.035 * k)
    }

    /// Rows drawn at this size: one when tiny, all three otherwise.
    var visibleRearRows: Int { detail < 34 ? 1 : Self.rearRows }

    /// `only` limits the drawing to one row (1 = just behind the front row) with the roof up to it,
    /// so the scene can tone each row on its own.
    mutating func rearRows(only: Int? = nil) {
        let rows = visibleRearRows
        for row in stride(from: rows, through: 1, by: -1) where only == nil || only == row {
            let geometry = rowGeometry(row)
            // Roof plane up to this row, narrowing toward the back.
            let inset = (x1 - x0) * (1 - geometry.converge) / 2
            polygon([CGPoint(x: x0 + h * 0.01, y: wallTop), CGPoint(x: x0 + inset + bay * 0.12, y: wallTop - geometry.lift),
                     CGPoint(x: x1 - inset - bay * 0.12, y: wallTop - geometry.lift), CGPoint(x: x1 - h * 0.01, y: wallTop)])
            for column in 0..<Self.bays {
                let x = center + (columnX(column) - center) * geometry.converge
                let central = column == Self.bays / 2 && row == 1
                domeUnit(x: x, base: wallTop - geometry.lift, scale: geometry.scale, central: central)
            }
        }
    }

    // MARK: Front: hall, cornice, front row of domes, portal block and the minarets.

    private mutating func front() {
        // Ground line across the whole rect.
        box(rect.minX, rect.maxX, top: floor, bottom: rect.maxY)
        // Hall with a slight batter at the base and a projecting cornice.
        box(x0, x1, top: wallTop, bottom: floor)
        box(x0 - h * 0.006, x1 + h * 0.006, top: floor - h * 0.022, bottom: floor)
        let cornice = max(0.8, h * 0.014)
        box(x0 - h * 0.008, x1 + h * 0.008, top: wallTop - cornice, bottom: wallTop + cornice * 0.4)
        // Raised portal block (pishtaq) on the axis, a little above the wall line.
        let portalHalf = bay * 0.27
        box(center - portalHalf, center + portalHalf, top: wallTop - h * 0.03, bottom: floor)
        box(center - portalHalf - h * 0.006, center + portalHalf + h * 0.006, top: wallTop - h * 0.03 - cornice, bottom: wallTop - h * 0.03 + cornice * 0.3)
        for column in 0..<Self.bays {
            domeUnit(x: columnX(column), base: wallTop - cornice, scale: 1, central: column == Self.bays / 2)
        }
        minaret(x: x0 - h * 0.012, balconies: 2)
        minaret(x: x1 + h * 0.012, balconies: 1)
        cypresses()
    }

    private func columnX(_ column: Int) -> CGFloat { x0 + bay * (CGFloat(column) + 0.5) }

    /// Octagonal drum (a faceted block with a thin cornice), the dome, and its finial.
    /// The central axis dome stands higher and carries the lantern over the şadırvan.
    private mutating func domeUnit(x: CGFloat, base: CGFloat, scale: CGFloat, central: Bool) {
        let width = bay * 0.64 * scale * (central ? 1.08 : 1)
        let drum = h * 0.034 * scale * (central ? 1.55 : 1)
        // The drum reads as an octagon: a wide central face with chamfered shoulders.
        let half = width * 0.47
        polygon([CGPoint(x: x - half, y: base), CGPoint(x: x - half, y: base - drum * 0.86),
                 CGPoint(x: x - half * 0.86, y: base - drum), CGPoint(x: x + half * 0.86, y: base - drum),
                 CGPoint(x: x + half, y: base - drum * 0.86), CGPoint(x: x + half, y: base)])
        let lip = max(0.5, h * 0.007 * scale)
        box(x - width * 0.5, x + width * 0.5, top: base - drum - lip, bottom: base - drum + 0.3)
        let springing = base - drum - lip
        let rise = width * (central ? 0.48 : 0.45)
        dome(center: x, base: springing + 0.3, width: width * 0.97, height: rise)
        var top = springing - rise
        if central {
            // Lantern: a small faceted drum with its own cap.
            let lanternWidth = width * 0.2
            let lanternHeight = h * 0.034 * scale
            box(x - lanternWidth / 2, x + lanternWidth / 2, top: top - lanternHeight, bottom: top + rise * 0.06)
            box(x - lanternWidth * 0.62, x + lanternWidth * 0.62, top: top - lanternHeight - lip, bottom: top - lanternHeight + 0.3)
            dome(center: x, base: top - lanternHeight - lip + 0.3, width: lanternWidth * 1.05, height: lanternWidth * 0.5)
            top -= lanternHeight + lip + lanternWidth * 0.5
        }
        finial(x: x, top: top, height: h * (central ? 0.05 : 0.036) * scale)
    }

    /// Rod with a bulb and, where it can be seen, a small crescent.
    private mutating func finial(x: CGFloat, top: CGFloat, height: CGFloat) {
        let rod = max(0.3, h * 0.0028)
        box(x - rod, x + rod, top: top - height, bottom: top + rod * 2)
        let bulb = max(0.6, h * 0.0075)
        if detail > 70 {
            ellipse(x: x, y: top - height * 0.42, rx: bulb, ry: bulb * 1.15)
            crescent(x: x, y: top - height - bulb * 0.4, radius: bulb * 1.15)
        } else if detail > 30 {
            ellipse(x: x, y: top - height * 0.45, rx: bulb, ry: bulb)
        }
    }

    private mutating func minaret(x: CGFloat, balconies: Int) {
        let top = rect.minY
        let span = floor - top
        // Square cut-stone base rising a little above the wall line.
        let baseHalf = h * 0.05
        let baseTop = wallTop - h * 0.06
        box(x - baseHalf, x + baseHalf, top: baseTop, bottom: floor)
        box(x - baseHalf - h * 0.005, x + baseHalf + h * 0.005, top: baseTop - h * 0.012, bottom: baseTop + 0.3)
        // Turkish-triangle transition into the polygonal shaft.
        let shaftHalf = h * 0.034
        let transition = baseTop - h * 0.012 - h * 0.035
        polygon([CGPoint(x: x - baseHalf, y: baseTop - h * 0.012 + 0.3), CGPoint(x: x - shaftHalf, y: transition),
                 CGPoint(x: x + shaftHalf, y: transition), CGPoint(x: x + baseHalf, y: baseTop - h * 0.012 + 0.3)])
        // Shaft up to the first şerefe, a slimmer shaft to the second, then the petek and the cone.
        let levels: [CGFloat] = balconies == 2 ? [0.6, 0.735] : [0.69]
        var bottom = transition
        var shaft = shaftHalf
        for (index, level) in levels.enumerated() {
            let corbelBottom = floor - span * level
            box(x - shaft, x + shaft, top: corbelBottom, bottom: bottom + 0.3)
            let balcony = shaft * (index == 0 ? 1.62 : 1.5)
            corbel(x: x, bottom: corbelBottom, from: shaft, to: balcony, height: h * 0.038)
            let parapetBottom = corbelBottom - h * 0.038
            box(x - balcony, x + balcony, top: parapetBottom - h * 0.024, bottom: parapetBottom + 0.3)
            bottom = parapetBottom - h * 0.024
            shaft *= 0.86
        }
        // Petek (upper drum) with a small eave.
        let petekTop = floor - span * (balconies == 2 ? 0.8 : 0.79)
        box(x - shaft, x + shaft, top: petekTop, bottom: bottom + 0.3)
        let eave = max(0.6, h * 0.008)
        box(x - shaft * 1.18, x + shaft * 1.18, top: petekTop - eave, bottom: petekTop + 0.3)
        // Lead külah: tall, slender, faintly concave.
        let coneBase = petekTop - eave + 0.3
        let tip = floor - span * 0.955
        let coneHalf = shaft * 1.08
        path.move(to: CGPoint(x: x - coneHalf, y: coneBase))
        path.addCurve(to: CGPoint(x: x, y: tip), control1: CGPoint(x: x - coneHalf * 0.9, y: coneBase - (coneBase - tip) * 0.45),
                      control2: CGPoint(x: x - coneHalf * 0.12, y: tip + (coneBase - tip) * 0.25))
        path.addCurve(to: CGPoint(x: x + coneHalf, y: coneBase), control1: CGPoint(x: x + coneHalf * 0.12, y: tip + (coneBase - tip) * 0.25),
                      control2: CGPoint(x: x + coneHalf * 0.9, y: coneBase - (coneBase - tip) * 0.45))
        path.closeSubpath()
        // Alem: rod, two bulbs and the crescent at the very top.
        let rod = max(0.35, h * 0.0032)
        let crescentRadius = max(0.9, h * 0.0135)
        box(x - rod, x + rod, top: top + crescentRadius * 1.6, bottom: tip + 1)
        if detail > 40 {
            let bulb = max(0.6, h * 0.0062)
            ellipse(x: x, y: tip - (tip - top) * 0.25, rx: bulb, ry: bulb)
            ellipse(x: x, y: tip - (tip - top) * 0.5, rx: bulb * 0.8, ry: bulb * 0.8)
        }
        crescent(x: x, y: top + crescentRadius * 0.9, radius: crescentRadius)
    }

    /// Stepped corbelling (a simplified muqarnas) under a balcony.
    private mutating func corbel(x: CGFloat, bottom: CGFloat, from: CGFloat, to: CGFloat, height: CGFloat) {
        let steps = detail > 120 ? 3 : 1
        if steps == 1 {
            polygon([CGPoint(x: x - from, y: bottom + 0.3), CGPoint(x: x - to, y: bottom - height),
                     CGPoint(x: x + to, y: bottom - height), CGPoint(x: x + from, y: bottom + 0.3)])
            return
        }
        for step in 0..<steps {
            let t0 = CGFloat(step) / CGFloat(steps), t1 = CGFloat(step + 1) / CGFloat(steps)
            let w0 = from + (to - from) * t0, w1 = from + (to - from) * t1
            let y0 = bottom - height * t0, y1 = bottom - height * t1
            // Each tier flares out then rises straight.
            polygon([CGPoint(x: x - w0, y: y0 + 0.3), CGPoint(x: x - w1, y: y0 - (y0 - y1) * 0.55),
                     CGPoint(x: x - w1, y: y1), CGPoint(x: x + w1, y: y1),
                     CGPoint(x: x + w1, y: y0 - (y0 - y1) * 0.55), CGPoint(x: x + w0, y: y0 + 0.3)])
        }
    }

    private mutating func cypresses() {
        guard detail > 50 else { return }
        let left = x0 - h * 0.13, right = x1 + h * 0.13
        if left - h * 0.03 > rect.minX { cypress(x: left, height: h * 0.27) }
        if left - h * 0.1 > rect.minX { cypress(x: left - h * 0.065, height: h * 0.2) }
        if right + h * 0.03 < rect.maxX { cypress(x: right, height: h * 0.24) }
    }

    private mutating func cypress(x: CGFloat, height: CGFloat) {
        let half = height * 0.085
        path.move(to: CGPoint(x: x - half * 0.45, y: floor + 0.3))
        path.addCurve(to: CGPoint(x: x, y: floor - height),
                      control1: CGPoint(x: x - half * 1.3, y: floor - height * 0.32),
                      control2: CGPoint(x: x - half * 0.6, y: floor - height * 0.82))
        path.addCurve(to: CGPoint(x: x + half * 0.45, y: floor + 0.3),
                      control1: CGPoint(x: x + half * 0.6, y: floor - height * 0.82),
                      control2: CGPoint(x: x + half * 1.3, y: floor - height * 0.32))
        path.closeSubpath()
    }

    // MARK: Openings (drawn by the windows layer so they can glow at night)

    private struct Opening { var x: CGFloat; var bottom: CGFloat; var width: CGFloat; var height: CGFloat }

    /// Two rows of pointed-arch windows per bay, the portal on the axis, slits in the front drums.
    private var openings: [Opening] {
        guard detail > 110 else { return [] }
        var result: [Opening] = []
        let window = bay * 0.085
        let lowerBottom = floor - h * 0.05, upperBottom = floor - h * 0.158
        for column in 0..<Self.bays {
            let x = columnX(column)
            let central = column == Self.bays / 2
            for side in [-1.0, 1.0] as [CGFloat] {
                let offset = bay * 0.2 * side
                if !central { result.append(.init(x: x + offset, bottom: lowerBottom, width: window, height: h * 0.066)) }
                if detail > 44 || !central {
                    result.append(.init(x: x + offset * (central ? 1.45 : 1), bottom: upperBottom, width: window * 0.9, height: h * 0.054))
                }
            }
            if central {
                // Portal: a tall pointed arch, and one window above it inside the pishtaq.
                result.append(.init(x: x, bottom: floor - h * 0.004, width: bay * 0.17, height: h * 0.13))
                if detail > 60 { result.append(.init(x: x, bottom: upperBottom + h * 0.01, width: window * 0.8, height: h * 0.044)) }
            }
            if detail > 140 {
                // Two lit slits in each front drum.
                let drumBase = wallTop - max(0.8, h * 0.014)
                let drum = h * 0.034 * (central ? 1.55 : 1)
                for side in [-1.0, 1.0] as [CGFloat] {
                    result.append(.init(x: x + bay * 0.12 * side, bottom: drumBase - drum * 0.25, width: bay * 0.022, height: drum * 0.42))
                }
            }
        }
        return result
    }

    private mutating func windows() {
        for opening in openings { arch(opening.x, bottom: opening.bottom, width: opening.width, height: opening.height) }
    }

    /// Stone articulation: arch surrounds, the string course, the pishtaq frame and minaret facets.
    private mutating func details() {
        guard detail > 40 else { return }
        let line = max(0.5, h * 0.0045)
        // String course between the window rows and a plinth line.
        box(x0, x1, top: floor - h * 0.143 - line, bottom: floor - h * 0.143)
        box(x0, x1, top: floor - h * 0.022 - line, bottom: floor - h * 0.022)
        // Recessed surrounds around every window (a ring a little larger than the opening).
        for opening in openings where opening.bottom < wallTop + h * 0.25 && opening.width < bay * 0.15 {
            var surround = Path()
            Self.archPath(&surround, opening.x, bottom: opening.bottom + line, width: opening.width * 1.9, height: opening.height + opening.width * 0.75)
            path.addPath(surround.strokedPath(StrokeStyle(lineWidth: line, lineJoin: .round)))
        }
        // Pishtaq frame: an outlined rectangle around the portal arch.
        let half = bay * 0.21, frameTop = floor - h * 0.22
        var frame = Path()
        frame.addRect(CGRect(x: center - half, y: frameTop, width: half * 2, height: floor - h * 0.022 - frameTop))
        path.addPath(frame.strokedPath(StrokeStyle(lineWidth: line)))
        var portal = Path()
        Self.archPath(&portal, center, bottom: floor - h * 0.022, width: bay * 0.27, height: h * 0.165)
        path.addPath(portal.strokedPath(StrokeStyle(lineWidth: line)))
        // Facet edges on the polygonal minaret shafts.
        guard detail > 80 else { return }
        for x in [x0 - h * 0.012, x1 + h * 0.012] {
            let shaft = h * 0.034
            for offset in [-0.36, 0.36] as [CGFloat] {
                box(x + shaft * offset - line * 0.35, x + shaft * offset + line * 0.35,
                    top: floor - (floor - rect.minY) * 0.6, bottom: wallTop - h * 0.11)
            }
        }
    }

    // MARK: Primitives (each closed subpath clockwise on screen)

    private mutating func box(_ left: CGFloat, _ right: CGFloat, top: CGFloat, bottom: CGFloat) {
        polygon([CGPoint(x: left, y: bottom), CGPoint(x: left, y: top), CGPoint(x: right, y: top), CGPoint(x: right, y: bottom)])
    }

    private mutating func polygon(_ points: [CGPoint]) {
        guard let first = points.first else { return }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
    }

    /// A dome with a slightly raised (Ottoman) profile: steep at the springing, a soft crown.
    private mutating func dome(center x: CGFloat, base: CGFloat, width: CGFloat, height: CGFloat) {
        let half = width / 2
        path.move(to: CGPoint(x: x - half, y: base))
        path.addCurve(to: CGPoint(x: x, y: base - height),
                      control1: CGPoint(x: x - half, y: base - height * 0.62),
                      control2: CGPoint(x: x - half * 0.58, y: base - height))
        path.addCurve(to: CGPoint(x: x + half, y: base),
                      control1: CGPoint(x: x + half * 0.58, y: base - height),
                      control2: CGPoint(x: x + half, y: base - height * 0.62))
        path.closeSubpath()
    }

    private mutating func ellipse(x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat) {
        // Clockwise on screen: left, top, right, bottom.
        let k: CGFloat = 0.5523
        path.move(to: CGPoint(x: x - rx, y: y))
        path.addCurve(to: CGPoint(x: x, y: y - ry), control1: CGPoint(x: x - rx, y: y - ry * k), control2: CGPoint(x: x - rx * k, y: y - ry))
        path.addCurve(to: CGPoint(x: x + rx, y: y), control1: CGPoint(x: x + rx * k, y: y - ry), control2: CGPoint(x: x + rx, y: y - ry * k))
        path.addCurve(to: CGPoint(x: x, y: y + ry), control1: CGPoint(x: x + rx, y: y + ry * k), control2: CGPoint(x: x + rx * k, y: y + ry))
        path.addCurve(to: CGPoint(x: x - rx, y: y), control1: CGPoint(x: x - rx * k, y: y + ry), control2: CGPoint(x: x - rx, y: y + ry * k))
        path.closeSubpath()
    }

    /// A crescent opening upward, as on Ottoman alems.
    private mutating func crescent(x: CGFloat, y: CGFloat, radius r: CGFloat) {
        let left = CGPoint(x: x - r * 0.95, y: y - r * 0.45), right = CGPoint(x: x + r * 0.95, y: y - r * 0.45)
        path.move(to: right)
        path.addCurve(to: left, control1: CGPoint(x: x + r * 1.05, y: y + r * 0.95), control2: CGPoint(x: x - r * 1.05, y: y + r * 0.95))
        path.addCurve(to: right, control1: CGPoint(x: x - r * 0.55, y: y + r * 0.35), control2: CGPoint(x: x + r * 0.55, y: y + r * 0.35))
        path.closeSubpath()
    }

    private mutating func arch(_ x: CGFloat, bottom: CGFloat, width: CGFloat, height: CGFloat) {
        Self.archPath(&path, x, bottom: bottom, width: width, height: height)
    }

    /// Opening with straight jambs under a pointed (two-centred) arch.
    static func archPath(_ path: inout Path, _ x: CGFloat, bottom: CGFloat, width: CGFloat, height: CGFloat) {
        let half = width / 2
        let spring = bottom - max(0, height - width * 0.72)
        let apex = bottom - height
        path.move(to: CGPoint(x: x - half, y: bottom))
        path.addLine(to: CGPoint(x: x - half, y: spring))
        path.addCurve(to: CGPoint(x: x, y: apex), control1: CGPoint(x: x - half, y: spring - (spring - apex) * 0.55),
                      control2: CGPoint(x: x - half * 0.25, y: apex + (spring - apex) * 0.2))
        path.addCurve(to: CGPoint(x: x + half, y: spring), control1: CGPoint(x: x + half * 0.25, y: apex + (spring - apex) * 0.2),
                      control2: CGPoint(x: x + half, y: spring - (spring - apex) * 0.55))
        path.addLine(to: CGPoint(x: x + half, y: bottom))
        path.closeSubpath()
    }
}
