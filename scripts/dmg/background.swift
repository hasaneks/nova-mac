// Draws the DMG window background: a mid-tone Nova gradient with a glow behind each icon slot and a curved
// arrow from the app to Applications. Finder shows backgrounds as still images, so nothing animates. The tone
// keeps Finder's icon labels readable in both appearances (black in light mode, white in dark).
// Usage: swift scripts/dmg/background.swift <out.png> <scale>
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let scale = Double(arguments[2]) else {
    FileHandle.standardError.write("usage: background.swift <out.png> <scale>\n".data(using: .utf8)!); exit(1)
}
// Keep in step with make_dmg.sh: window 640×400, icons centered at x 170 and 470, y 190 (from the top).
let size = CGSize(width: 640, height: 400)
let appSlot = CGPoint(x: 170, y: 210), applicationsSlot = CGPoint(x: 470, y: 210)  // y from the bottom

let width = Int(size.width * scale), height = Int(size.height * scale)
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.scaleBy(x: scale, y: scale)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }

let backdrop = CGGradient(colorsSpace: space, colors: [color(0.47, 0.44, 0.74), color(0.33, 0.31, 0.60)] as CFArray, locations: [0, 1])!
context.drawLinearGradient(backdrop, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])

for (slot, tint) in [(appSlot, color(0.78, 0.74, 1, 0.45)), (applicationsSlot, color(0.62, 0.78, 1, 0.32))] {
    let glow = CGGradient(colorsSpace: space, colors: [tint, color(0.55, 0.5, 1, 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(glow, startCenter: slot, startRadius: 0, endCenter: slot, endRadius: 120, options: [])
}

// A dashed arc between the slots, with a rounded head.
let start = CGPoint(x: appSlot.x + 82, y: appSlot.y + 6), end = CGPoint(x: applicationsSlot.x - 88, y: applicationsSlot.y + 6)
let control = CGPoint(x: (start.x + end.x) / 2, y: start.y + 26)
context.setStrokeColor(color(1, 1, 1, 0.85))
context.setLineWidth(5)
context.setLineCap(.round)
context.setLineDash(phase: 0, lengths: [0.1, 12])
context.move(to: start)
context.addQuadCurve(to: end, control: control)
context.strokePath()
context.setLineDash(phase: 0, lengths: [])
let angle = atan2(end.y - control.y, end.x - control.x)
context.setLineWidth(5)
context.setLineJoin(.round)
for side in [-1.0, 1.0] {
    context.move(to: end)
    context.addLine(to: CGPoint(x: end.x - 18 * cos(angle + side * 0.6), y: end.y - 18 * sin(angle + side * 0.6)))
}
context.strokePath()

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
