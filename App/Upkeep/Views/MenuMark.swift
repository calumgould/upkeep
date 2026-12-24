import AppKit

enum MenuMark {
    case idle, clear, review, issue, running

    var image: NSImage {
        let image = NSImage(size: NSSize(width: 23, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }

            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineWidth(2.7)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setFillColor(NSColor.black.cgColor)
            context.move(to: CGPoint(x: 2, y: 14))
            context.addLine(to: CGPoint(x: 2, y: 8.25))
            context.addCurve(
                to: CGPoint(x: 13, y: 8.25),
                control1: CGPoint(x: 2, y: 0.6),
                control2: CGPoint(x: 13, y: 0.6)
            )
            context.addLine(to: CGPoint(x: 13, y: 15))
            context.move(to: CGPoint(x: 9, y: 11.5))
            context.addLine(to: CGPoint(x: 13, y: 15.5))
            context.addLine(to: CGPoint(x: 17, y: 11.5))
            context.strokePath()

            let badge = CGRect(x: 13.5, y: 0.5, width: 9, height: 9)
            context.setBlendMode(.clear)
            context.fillEllipse(in: badge.insetBy(dx: -1, dy: -1))
            context.setBlendMode(.normal)
            context.fillEllipse(in: badge)
            context.setBlendMode(.clear)
            context.setLineWidth(1.35)

            switch self {
            case .issue:
                context.fillEllipse(in: CGRect(x: 17.2, y: 1.9, width: 1.6, height: 1.6))
                context.move(to: CGPoint(x: 18, y: 7.6))
                context.addLine(to: CGPoint(x: 18, y: 4.7))
            case .review:
                context.fillEllipse(in: badge.insetBy(dx: 2.6, dy: 2.6))
            case .clear:
                context.move(to: CGPoint(x: 15.7, y: 5))
                context.addLine(to: CGPoint(x: 17.3, y: 3.4))
                context.addLine(to: CGPoint(x: 20.4, y: 6.6))
            case .running:
                context.move(to: CGPoint(x: 18, y: 7.5))
                context.addLine(to: CGPoint(x: 18, y: 5))
                context.addLine(to: CGPoint(x: 20, y: 4))
            case .idle:
                context.fillEllipse(in: badge.insetBy(dx: 1.2, dy: 1.2))
            }

            context.strokePath()
            context.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        return image
    }
}
