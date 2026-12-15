import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        let transform = AffineTransform(scale: CGFloat(pixels) / 1024)
        (transform as NSAffineTransform).concat()
        let shape = NSBezierPath(
            roundedRect: NSRect(x: 80, y: 80, width: 864, height: 864),
            xRadius: 202, yRadius: 202)
        NSGradient(starting: NSColor(white: 0.22, alpha: 1), ending: .black)!.draw(in: shape, angle: -90)
        NSColor.white.setFill()
        for (i, h) in [120, 310, 505, 240, 390, 160].enumerated() {
            let rect = NSRect(x: 217 + i * 106, y: 512 - h / 2, width: 60, height: h)
            NSBezierPath(roundedRect: rect, xRadius: 30, yRadius: 30).fill()
        }
        NSGraphicsContext.current = nil
        let suffix = scale == 2 ? "@2x" : ""
        try image.representation(using: .png, properties: [:])!.write(
            to: folder.appending(path: "icon_\(size)x\(size)\(suffix).png"))
    }
}
