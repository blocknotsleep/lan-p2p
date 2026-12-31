import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 1024)
        transform.concat()
        let box = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 196, yRadius: 196)
        let top = NSColor(srgbRed: 0.17, green: 0.57, blue: 1.0, alpha: 1)
        let bottom = NSColor(srgbRed: 0.0, green: 0.38, blue: 0.87, alpha: 1)
        NSGradient(starting: top, ending: bottom)!.draw(in: box, angle: -65)
        func arrow(_ y: CGFloat, _ color: NSColor, _ x: CGFloat, _ end: CGFloat, _ back: CGFloat) {
            color.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 64
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            path.move(to: NSPoint(x: x, y: y)); path.line(to: NSPoint(x: end, y: y))
            path.move(to: NSPoint(x: back, y: y + 108)); path.line(to: NSPoint(x: end, y: y))
            path.move(to: NSPoint(x: back, y: y - 108)); path.line(to: NSPoint(x: end, y: y)); path.stroke()
        }
        arrow(636, NSColor.white.withAlphaComponent(0.95), 305, 728, 616)
        arrow(388, NSColor.white, 719, 296, 408)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
