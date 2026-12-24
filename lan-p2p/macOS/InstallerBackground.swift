import AppKit

// The image and Finder icon locations share a 580 x 324 point coordinate space.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let minimum = CommandLine.arguments[3]
let ink = NSColor(srgbRed: 0.06, green: 0.20, blue: 0.17, alpha: 1)
let muted = NSColor(srgbRed: 0.27, green: 0.39, blue: 0.37, alpha: 1)
let accent = NSColor(srgbRed: 0.015, green: 0.46, blue: 0.36, alpha: 1)
let rect = NSRect(x: 0, y: 0, width: 580, height: 324)

func centered(_ text: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
    ]
    let label = NSAttributedString(string: text, attributes: attributes)
    label.draw(at: NSPoint(x: (rect.width - label.size().width) / 2, y: rect.height - top - label.size().height))
}

for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 580 * scale,
        pixelsHigh: 324 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = rect.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGradient(starting: .white,
        ending: NSColor(srgbRed: 0.91, green: 0.967, blue: 0.941, alpha: 1))!
        .draw(in: rect, angle: -90)
    centered("安装局域互传", top: 27, size: 23, weight: .semibold, color: ink)
    centered("将左侧的应用拖到右侧「应用程序」文件夹", top: 63, size: 14, weight: .regular, color: muted)

    let path = NSBezierPath()
    path.move(to: NSPoint(x: 258, y: 157))
    path.line(to: NSPoint(x: 322, y: 157))
    path.move(to: NSPoint(x: 309, y: 170))
    path.line(to: NSPoint(x: 322, y: 157))
    path.line(to: NSPoint(x: 309, y: 144))
    path.lineWidth = 3.6
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    accent.setStroke()
    path.stroke()
    centered("版本 \(version)     ·     Apple 芯片     ·     macOS \(minimum) 或更高版本",
             top: 284, size: 12, weight: .regular, color: muted)
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.tiffRepresentation!.write(to: output.appendingPathComponent("install-\(scale).tiff"))
}
