import AppKit

let directory = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
let size = NSSize(width: 600, height: 360)
let ink = NSColor(srgbRed: 0.08, green: 0.28, blue: 0.22, alpha: 1)

func label(_ text: String, at y: CGFloat, font: NSFont) {
  let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
  let width = text.size(withAttributes: attributes).width
  text.draw(at: NSPoint(x: (size.width - width) / 2, y: y), withAttributes: attributes)
}

for scale in [1, 2] {
  guard
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
      pixelsHigh: Int(size.height) * scale,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0
    )
  else { exit(1) }

  bitmap.size = size
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  let mint = NSColor(srgbRed: 0.81, green: 0.95, blue: 0.89, alpha: 1)
  let lime = NSColor(srgbRed: 0.94, green: 0.99, blue: 0.87, alpha: 1)
  NSGradient(starting: mint, ending: lime)?.draw(in: NSRect(origin: .zero, size: size), angle: 30)
  label("Upkeep", at: 277, font: .systemFont(ofSize: 32, weight: .bold))
  label("Drag Upkeep to Applications", at: 37, font: .systemFont(ofSize: 17, weight: .medium))

  let arrow = NSBezierPath()
  arrow.lineWidth = 6
  arrow.lineCapStyle = .round
  arrow.lineJoinStyle = .round
  arrow.move(to: NSPoint(x: 266, y: 190))
  arrow.line(to: NSPoint(x: 334, y: 190))
  arrow.move(to: NSPoint(x: 316, y: 208))
  arrow.line(to: NSPoint(x: 334, y: 190))
  arrow.line(to: NSPoint(x: 316, y: 172))
  ink.setStroke()
  arrow.stroke()
  NSGraphicsContext.restoreGraphicsState()

  guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
  try png.write(to: directory.appending(path: scale == 1 ? "background.png" : "background@2x.png"))
}
