import AppKit

// Finder lays out the real app and Applications icons above this artwork.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let canvas = NSRect(x: 0, y: 0, width: 580, height: 340)
let navy = NSColor(srgbRed: 0.08, green: 0.14, blue: 0.31, alpha: 1)
let blue = NSColor(srgbRed: 0.18, green: 0.39, blue: 0.90, alpha: 1)

func centered(_ text: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
    ]
    let value = NSAttributedString(string: text, attributes: attributes)
    let point = NSPoint(
        x: (canvas.width - value.size().width) / 2, y: canvas.height - top - value.size().height)
    value.draw(at: point)
}

for scale in [1, 2] {
    let image = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 580 * scale, pixelsHigh: 340 * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    image.size = canvas.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSGradient(starting: .white, ending: NSColor(srgbRed: 0.89, green: 0.93, blue: 1, alpha: 1))?
        .draw(in: canvas, angle: 90)
    for side: CGFloat in [-1, 1] {
        for level in 0..<3 {
            let x = 290 + side * 304
            let y = 340 - CGFloat(level) * 17
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x, y: y + 55))
            path.line(to: NSPoint(x: x + 131, y: y))
            path.line(to: NSPoint(x: x, y: y - 55))
            path.line(to: NSPoint(x: x - 131, y: y))
            path.close()
            blue.withAlphaComponent(0.09).setFill()
            path.fill()
        }
    }
    centered("Install Game Layers", top: 31, size: 27, weight: .bold, color: navy)
    centered("Drag Game Layers to the Applications folder.", top: 72, size: 15, weight: .regular, color: navy)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 266, y: 156))
    arrow.line(to: NSPoint(x: 314, y: 156))
    arrow.move(to: NSPoint(x: 300, y: 170))
    arrow.line(to: NSPoint(x: 314, y: 156))
    arrow.line(to: NSPoint(x: 300, y: 142))
    arrow.lineWidth = 5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    blue.setStroke()
    arrow.stroke()
    centered(
        "Apple silicon  ·  macOS 27 or later", top: 297, size: 12, weight: .medium,
        color: navy.withAlphaComponent(0.76))
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "background.png" : "background@2x.png"
    try image.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
}
