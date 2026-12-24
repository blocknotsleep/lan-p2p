import AppKit

let folder = URL(fileURLWithPath:CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:pixels, pixelsHigh:pixels,
            bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
            colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:image)
        let transform = NSAffineTransform()
        transform.scale(by:CGFloat(pixels)/1024)
        transform.concat()
        let box = NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:186,yRadius:186)
        let top = NSColor(srgbRed:0.055,green:0.52,blue:0.415,alpha:1)
        let bottom = NSColor(srgbRed:0.012,green:0.30,blue:0.238,alpha:1)
        NSGradient(starting:top,ending:bottom)!.draw(in:box,angle:-65)
        func arrow(_ y:CGFloat,_ color:NSColor,_ x:CGFloat,_ end:CGFloat,_ back:CGFloat) {
            color.setStroke()
            let path=NSBezierPath()
            path.lineWidth=67
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            path.move(to:NSPoint(x:x,y:y));path.line(to:NSPoint(x:end,y:y))
            path.move(to:NSPoint(x:back,y:y+110));path.line(to:NSPoint(x:end,y:y))
            path.line(to:NSPoint(x:back,y:y-110));path.stroke()
        }
        arrow(640,NSColor(srgbRed:0.78,green:0.99,blue:0.56,alpha:1),303,731,618)
        arrow(384,.white,721,293,406)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try image.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
