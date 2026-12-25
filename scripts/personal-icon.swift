import AppKit

// Use explicit physical sizes so iconset output is independent of the build machine's display.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let mark = NSImage(contentsOfFile: CommandLine.arguments[2])!
let dark = CommandLine.arguments.contains("--dark")
let tile = dark ? NSColor(srgbRed: 21/255, green: 33/255, blue: 44/255, alpha: 1) : NSColor.white
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let pixels = points * factor
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let scale = CGFloat(pixels) / 1024
        let transform = NSAffineTransform()
        transform.scale(by: scale)
        transform.concat()
        let face = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 186, yRadius: 186)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.20)
        shadow.shadowBlurRadius = 22 * scale
        shadow.shadowOffset = NSSize(width: 0, height: -12 * scale)
        shadow.set()
        tile.setFill()
        face.fill()
        NSGraphicsContext.restoreGraphicsState()
        let size: CGFloat = pixels <= 32 ? 772 : 718
        let inset = (1024-size)/2
        mark.draw(in: NSRect(x:inset, y:inset, width:size, height:size))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)" + (factor == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
