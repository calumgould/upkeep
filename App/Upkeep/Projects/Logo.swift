import AppKit
import UniformTypeIdentifiers

enum Logo {
    static func load(_ url: URL) throws -> Data {
        let ext = url.pathExtension.lowercased()

        guard ["png", "jpg", "jpeg"].contains(ext),
            let data = try? LocalFile.read(url, limit: 4_000_000),
            let source = source(data, type: ext == "png" ? .png : .jpeg, limit: 4096),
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

        let bitmap = NSBitmapImageRep(cgImage: image)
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
