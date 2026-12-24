import AppKit
import UniformTypeIdentifiers

enum Logo {
    private static let extensions = ["png", "svg", "jpg", "jpeg"]

    @concurrent static func detect(in folder: URL) async -> Data? {
        let paths = [
            "assets", "assets/images", "public", "src/assets", "app", "src/app", "public/images",
            "apps/web/public", "apps/web/app", "apps/web/src/app",
            "apps/mobile/assets", "apps/mobile/assets/images",
            "web/public", "mobile/assets", "mobile/assets/images",
        ]
        let directories = [folder] + paths.map { folder.appending(path: $0, directoryHint: .isDirectory) }
        let available = directories.filter { (try? LocalFile.directory($0)) != nil }

        for name in ["icon", "app-icon", "appicon", "apple-touch-icon", "favicon", "logo"] {
            for directory in available {
                for ext in extensions {
                    guard !Task.isCancelled else { return nil }

                    let file = directory.appending(path: "\(name).\(ext)", directoryHint: .notDirectory)

                    if let logo = try? load(file, automatic: true) { return logo }
                }
            }
        }

        return nil
    }

    static func load(_ url: URL, automatic: Bool = false) throws -> Data {
        let ext = url.pathExtension.lowercased()

        guard extensions.contains(ext), let data = try? LocalFile.read(url, limit: 4_000_000)
        else { throw ProjectError.logo }

        let image =
            try ext == "svg"
            ? svgThumbnail(data, automatic: automatic) : thumbnail(data, type: ext == "png" ? .png : .jpeg)
        let bitmap = NSBitmapImageRep(cgImage: image)

        guard let png = bitmap.representation(using: .png, properties: [:]), validPNG(png) else {
            throw ProjectError.logo
        }

        return png
    }

    private static func thumbnail(_ data: Data, type: UTType) throws -> CGImage {
        guard let source = source(data, type: type, limit: 4096),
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

        return image
    }

    private static func hasExternalReferences(_ text: String) -> Bool {
        text.contains(/(?i)xml-stylesheet|xml:base|@import|&#|\\/)
            || text.contains(/(?i)(?:href|src)\s*=\s*["'](?!#)|url\((?!\s*["']?#)/)
    }

    private static func svgThumbnail(_ data: Data, automatic: Bool) throws -> CGImage {
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0"), !text.contains("<!DOCTYPE"),
            !automatic || !hasExternalReferences(text),
            let type = NSImageRep.class(for: data), type === NSImageRep.class(forType: UTType.svg.identifier),
            let vector = NSImage(data: data)?.representations.first,
            (1...4096).contains(vector.size.width), (1...4096).contains(vector.size.height)
        else { throw ProjectError.logo }

        let scale = 128 / max(vector.size.width, vector.size.height)
        let width = max(1, Int((vector.size.width * scale).rounded()))
        let height = max(1, Int((vector.size.height * scale).rounded()))

        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { throw ProjectError.logo }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        guard vector.draw(in: CGRect(x: 0, y: 0, width: width, height: height)), let image = context.makeImage()
        else { throw ProjectError.logo }

        return image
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
