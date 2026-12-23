import AppKit

enum IconError: Error {
    case missingDirectory
    case invalidGradient
    case bitmapUnavailable
    case encodingFailed
}

func drawMark(scale: CGFloat) throws {
    let tile = NSBezierPath(
        roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
        xRadius: 190,
        yRadius: 190
    )
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -18 * scale)
    shadow.shadowBlurRadius = 30 * scale

    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.systemBlue.setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()

    guard
        let gradient = NSGradient(colors: [
            NSColor(srgbRed: 0.13, green: 0.86, blue: 0.86, alpha: 1),
            NSColor(srgbRed: 0.12, green: 0.47, blue: 0.98, alpha: 1),
            NSColor(srgbRed: 0.26, green: 0.15, blue: 0.78, alpha: 1),
        ])
    else { throw IconError.invalidGradient }

    gradient.draw(in: tile, angle: -55)

    NSColor.white.withAlphaComponent(0.25).setStroke()
    tile.lineWidth = 6
    tile.stroke()

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 298, y: 670))
    arrow.line(to: NSPoint(x: 298, y: 472))
    arrow.curve(
        to: NSPoint(x: 678, y: 472),
        controlPoint1: NSPoint(x: 298, y: 205),
        controlPoint2: NSPoint(x: 678, y: 205)
    )
    arrow.line(to: NSPoint(x: 678, y: 706))
    arrow.move(to: NSPoint(x: 543, y: 590))
    arrow.line(to: NSPoint(x: 678, y: 725))
    arrow.line(to: NSPoint(x: 813, y: 590))
    arrow.lineWidth = 104
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round

    shadow.shadowColor = NSColor(srgbRed: 0.04, green: 0.14, blue: 0.55, alpha: 0.38)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * scale)
    shadow.shadowBlurRadius = 15 * scale
    shadow.set()
    NSColor.white.setStroke()
    arrow.stroke()
}

guard let path = CommandLine.arguments.dropFirst().first else { throw IconError.missingDirectory }

let directory = URL(filePath: path)

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale

        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixels,
                pixelsHigh: pixels,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { throw IconError.bitmapUnavailable }

        NSGraphicsContext.current = context
        let factor = CGFloat(pixels) / 1024
        context.cgContext.scaleBy(x: factor, y: factor)
        try drawMark(scale: factor)
        NSGraphicsContext.current = nil

        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw IconError.encodingFailed }

        let filename = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try png.write(to: directory.appending(path: filename))
    }
}
