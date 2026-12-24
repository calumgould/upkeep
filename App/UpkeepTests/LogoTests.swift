import AppKit
import Testing

private func logoBitmap(_ color: NSColor) throws -> NSBitmapImageRep {
    let bitmap = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 300,
            pixelsHigh: 150,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
    )
    let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext
    context.clear(CGRect(x: 0, y: 0, width: 300, height: 150))
    context.setFillColor(color.cgColor)
    context.fill(CGRect(x: 20, y: 20, width: 260, height: 110))
    return bitmap
}

@Test func importsStaticImagesAsSmallPNGs() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let bitmap = try logoBitmap(.red)

    for (ext, type) in [("png", NSBitmapImageRep.FileType.png), ("jpg", .jpeg), ("jpeg", .jpeg)] {
        let image = root.appending(path: "image." + ext)
        let data = try #require(bitmap.representation(using: type, properties: [:]))
        try data.write(to: image)
        let png = try Logo.load(image)
        let thumbnail = try #require(NSBitmapImageRep(data: png))

        #expect(Logo.validPNG(png))
        #expect(thumbnail.pixelsWide == 128)
        #expect(thumbnail.pixelsHigh == 64)
    }

    let png = try Logo.load(root.appending(path: "image.png"))
    let profile = try Profile.create(at: root.appending(path: "Sample"))
    let draft = Project(name: "Sample", path: root.path, logo: png)
    _ = try profile.saving(Preferences(projects: [draft]))

    #expect(try Profile.open(profile.folder).preferences.projects.first?.logo == png)
}

@Test func importsViewBoxOnlySVGsAsTransparentThumbnails() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let image = root.appending(path: "image.svg")
    let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 150">
          <rect x="20" y="20" width="260" height="110" fill="black"/>
        </svg>
        """
    try Data(svg.utf8).write(to: image)

    let png = try Logo.load(image)
    let thumbnail = try #require(NSImage(data: png))
    let bitmap = try #require(thumbnail.representations.first as? NSBitmapImageRep)

    #expect(Logo.validPNG(png))
    #expect(bitmap.pixelsWide == 128 && bitmap.pixelsHigh == 64)
    #expect(Logo.isSilhouette(thumbnail))
}

@Test func rejectsRenamedImagesAndUnsafeSVGs() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let image = root.appending(path: "image.svg")
    let png = try #require(logoBitmap(.red).representation(using: .png, properties: [:]))

    for data in [
        png, Data("<svg>".utf8), Data("<svg width='4097' height='100'/>".utf8),
        Data("<!DOCTYPE svg><svg width='100' height='100'/>".utf8),
    ] {
        try data.write(to: image)

        #expect(throws: ProjectError.logo) { try Logo.load(image) }
    }
}

@Test func onlyTransparentBlackOrWhiteMarksUseTheSystemColour() throws {
    for (colour, expected) in [(NSColor.white, true), (.black, true), (.systemTeal, false)] {
        let bitmap = try logoBitmap(colour)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        let image = try #require(NSImage(data: png))

        #expect(Logo.isSilhouette(image) == expected)
    }
}

@Test func rejectsInvalidImages() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let image = root.appending(path: "image.png")

    for data in [Data("bad".utf8), Data(count: 4_000_001)] {
        try data.write(to: image)

        #expect(throws: ProjectError.logo) { try Logo.load(image) }
        #expect(!Logo.validPNG(data))
    }
}
