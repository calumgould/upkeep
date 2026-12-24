import AppKit
import UniformTypeIdentifiers

enum Logo {
    static func load(_ url: URL) throws -> Data {
        let ext = url.pathExtension.lowercased()

        guard ["png", "jpg", "jpeg", "svg"].contains(ext),
            let data = try? LocalFile.read(url, limit: 4_000_000)
        else { throw ProjectError.logo }

        let bitmap: NSBitmapImageRep

        if ext == "svg" {
            bitmap = try SVG.render(data)
        } else {
            guard let source = source(data, type: ext == "png" ? .png : .jpeg, limit: 4096),
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source,
                    0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 128,
                    ] as CFDictionary
                ), CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
            else { throw ProjectError.logo }

            bitmap = NSBitmapImageRep(cgImage: image)
        }

        guard let png = bitmap.representation(using: .png, properties: [:]), validPNG(png) else {
            throw ProjectError.logo
        }

        return png
    }

    static func isSilhouette(_ image: NSImage) -> Bool {
        guard let bitmap = image.representations.first as? NSBitmapImageRep,
            bitmap.hasAlpha, !bitmap.isPlanar, bitmap.bitsPerSample == 8,
            bitmap.samplesPerPixel == 4, bitmap.bitsPerPixel == 32,
            bitmap.bitmapFormat == .alphaNonpremultiplied, let pixels = bitmap.bitmapData
        else { return false }

        var ink: UInt8?
        var transparent = false

        for y in 0..<bitmap.pixelsHigh {
            let row = pixels.advanced(by: y * bitmap.bytesPerRow)

            for x in stride(from: 0, to: bitmap.pixelsWide * 4, by: 4) {
                if row[x + 3] == 0 {
                    transparent = true
                    continue
                }

                let value = row[x]
                guard (value == 0 || value == 255), row[x + 1] == value, row[x + 2] == value,
                    ink == nil || ink == value
                else { return false }

                ink = value
            }
        }

        return transparent && ink != nil
    }

    static func validPNG(_ data: Data) -> Bool {
        guard data.count <= 100_000, let source = source(data, type: .png, limit: 128) else { return false }

        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
            && CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    }

    private static func source(_ data: Data, type: UTType, limit: Int) -> CGImageSource? {
        guard data.starts(with: type == .png ? [137, 80, 78, 71, 13, 10, 26, 10] : [255, 216, 255]),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetType(source) as String? == type.identifier, CGImageSourceGetCount(source) == 1,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            (1...limit).contains(width), (1...limit).contains(height)
        else { return nil }

        return source
    }
}

// Only static shapes and solid colours reach AppKit. No entities, references or active elements.
private final class SVG: NSObject, XMLParserDelegate {
    private var stack: [String] = []
    private var shapes = 0
    private var style = ""

    static func render(_ data: Data) throws -> NSBitmapImageRep {
        guard data.count <= 512_000, var text = String(data: data, encoding: .utf8) else {
            throw ProjectError.logo
        }

        if text.hasPrefix("<?xml "), let end = text.firstRange(of: "?>") {
            text.removeSubrange(..<end.upperBound)
        }

        guard !text.unicodeScalars.contains("\0"), !text.unicodeScalars.contains("&"),
            !text.contains("<!"), !text.contains("<?")
        else {
            throw ProjectError.logo
        }

        let bytes = Data(text.utf8)
        let parser = XMLParser(data: bytes)
        let validator = SVG()
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = validator

        guard parser.parse(), parser.parserError == nil, validator.stack.isEmpty, validator.shapes > 0,
            let image = NSImage(data: bytes), (0.01...4096).contains(image.size.width),
            (0.01...4096).contains(image.size.height)
        else { throw ProjectError.logo }

        let scale = 128 / max(image.size.width, image.size.height)
        let width = max(1, Int((image.size.width * scale).rounded()))
        let height = max(1, Int((image.size.height * scale).rounded()))

        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { throw ProjectError.logo }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let bounds = NSRect(origin: .zero, size: bitmap.size)
        context.cgContext.clear(bounds)
        image.draw(in: bounds)

        guard let pixels = bitmap.bitmapData,
            stride(from: 3, to: bitmap.bytesPerRow * height, by: 4).contains(where: { pixels[$0] > 0 })
        else { throw ProjectError.logo }

        return bitmap
    }

    func parser(
        _ parser: XMLParser,
        didStartElement element: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        let shapes = ["path", "rect", "circle", "ellipse", "line", "polyline", "polygon"]
        let allowed = stack.isEmpty ? ["svg"] : shapes + ["defs", "g", "style", "title", "desc"]

        guard stack.last.map({ ["svg", "defs", "g"].contains($0) }) != false,
            stack.count < 32, allowed.contains(element), attributes.allSatisfy(safe), self.shapes < 4096
        else {
            parser.abortParsing()
            return
        }

        if shapes.contains(element) { self.shapes += 1 }

        stack.append(element)
    }

    private func safe(_ key: String, _ value: String) -> Bool {
        switch key {
        case "xmlns": return value == "http://www.w3.org/2000/svg"
        case "width", "height":
            guard let number = Double(value.replacing(/px$/, with: "")) else { return false }

            return (0...4096).contains(number)
        case "viewBox":
            let parts = value.split { $0.isWhitespace || $0 == "," }
            let numbers = parts.compactMap { Double($0) }
            return parts.count == 4 && numbers.count == 4
                && numbers.suffix(2).allSatisfy { (0.01...4096).contains($0) }
        case "fill", "stroke", "color": return value.wholeMatch(of: /#[0-9a-fA-F]{3,8}|[A-Za-z]+/) != nil
        case "id", "class", "data-name", "version", "d", "x", "y", "r", "rx", "ry", "cx", "cy", "x1", "y1", "x2",
            "y2",
            "points", "opacity", "fill-rule", "fill-opacity", "stroke-width", "stroke-linecap", "stroke-linejoin",
            "stroke-opacity", "transform", "preserveAspectRatio":
            return !value.lowercased().contains("url") && value.wholeMatch(of: /[a-zA-Z0-9\s.,+_()\-]+/) != nil
        default: return false
        }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if stack.last == "style" {
            style += text
        } else if stack.last != "title" && stack.last != "desc" && !text.allSatisfy(\.isWhitespace) {
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?)
    {
        if element == "style" {
            let css = style.filter { !$0.isWhitespace }
            let rule = /\.[a-zA-Z0-9_\-]+\{fill:#[0-9a-fA-F]{3,8};?\}/
            let plain = css.replacing(rule, with: "")

            guard plain.isEmpty || plain == "@media(prefers-color-scheme:dark){}" else {
                parser.abortParsing()
                return
            }

            style = ""
        }

        _ = stack.popLast()
    }
}
