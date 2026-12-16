import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let panel = NSBezierPath(
    roundedRect: NSRect(x: 56, y: 56, width: 912, height: 912), xRadius: 220, yRadius: 220)
NSGradient(colors: [
    NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.31, alpha: 1),
    NSColor(calibratedRed: 0.16, green: 0.30, blue: 0.67, alpha: 1),
])!.draw(in: panel, angle: 53)
NSColor.white.withAlphaComponent(0.18).setStroke()
panel.lineWidth = 6
panel.stroke()
for k in 0..<3 {
    let shape = NSBezierPath()
    let y = CGFloat(315 + 143 * k)
    shape.move(to: NSPoint(x: 512, y: y + 168))
    shape.line(to: NSPoint(x: 824, y: y))
    shape.line(to: NSPoint(x: 512, y: y - 168))
    shape.line(to: NSPoint(x: 200, y: y))
    shape.close()
    shape.lineJoinStyle = .round
    shape.lineWidth = 64
    [
        NSColor(calibratedRed: 0.42, green: 0.36, blue: 1, alpha: 1),
        NSColor(calibratedRed: 0.23, green: 0.68, blue: 1, alpha: 1),
        NSColor(calibratedRed: 0.79, green: 0.98, blue: 1, alpha: 1),
    ][k].set()
    shape.fill()
    shape.stroke()
}
let ink = NSColor(calibratedRed: 0.11, green: 0.19, blue: 0.43, alpha: 1)
// Original controller silhouette, drawn at every export size.
let pad = NSBezierPath()
pad.move(to: NSPoint(x: 394, y: 621))
pad.curve(
    to: NSPoint(x: 462, y: 657), controlPoint1: NSPoint(x: 404, y: 657),
    controlPoint2: NSPoint(x: 434, y: 671))
pad.curve(
    to: NSPoint(x: 562, y: 657), controlPoint1: NSPoint(x: 489, y: 647),
    controlPoint2: NSPoint(x: 535, y: 647))
pad.curve(
    to: NSPoint(x: 630, y: 621), controlPoint1: NSPoint(x: 590, y: 671),
    controlPoint2: NSPoint(x: 620, y: 657))
pad.line(to: NSPoint(x: 649, y: 552))
pad.curve(
    to: NSPoint(x: 599, y: 529), controlPoint1: NSPoint(x: 655, y: 515),
    controlPoint2: NSPoint(x: 621, y: 503))
pad.line(to: NSPoint(x: 570, y: 559))
pad.line(to: NSPoint(x: 454, y: 559))
pad.line(to: NSPoint(x: 425, y: 529))
pad.curve(
    to: NSPoint(x: 375, y: 552), controlPoint1: NSPoint(x: 403, y: 503),
    controlPoint2: NSPoint(x: 369, y: 515))
pad.close()
ink.setFill()
pad.fill()
NSColor(calibratedRed: 0.78, green: 0.98, blue: 1, alpha: 1).setFill()
for rect in [NSRect(x: 423, y: 597, width: 54, height: 16), NSRect(x: 442, y: 578, width: 16, height: 54)] {
    NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
}
for point in [NSPoint(x: 555, y: 586), NSPoint(x: 583, y: 608)] {
    NSBezierPath(ovalIn: NSRect(origin: point, size: NSSize(width: 22, height: 22))).fill()
}
image.unlockFocus()
for px in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let n = px * scale
        let b = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
        NSGraphicsContext.current!.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(px)x\(px)" + (scale == 2 ? "@2x" : "") + ".png"
        try b.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
