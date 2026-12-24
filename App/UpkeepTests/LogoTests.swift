import AppKit
import Testing

@Test func importsStaticImagesAsSmallPNGs() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "image.svg")
    let svg = #"""
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 150">
            <rect fill="red" width="300" height="150"/>
        </svg>
        """#
    try Data(svg.utf8).write(to: file)
    let png = try Logo.load(file)
    let bitmap = try #require(NSBitmapImageRep(data: png))

    #expect(bitmap.pixelsWide == 128)
    #expect(bitmap.pixelsHigh == 64)
    #expect(bitmap.colorAt(x: 30, y: 30)?.redComponent == 1)

    for (ext, type) in [("png", NSBitmapImageRep.FileType.png), ("jpg", .jpeg), ("jpeg", .jpeg)] {
        let image = root.appending(path: "image." + ext)
        let data = try #require(bitmap.representation(using: type, properties: [:]))
        try data.write(to: image)

        #expect(try Logo.validPNG(Logo.load(image)))
    }

    let profile = try Profile.create(at: root.appending(path: "Sample"))
    var draft = Project(name: "Sample", path: root.path, logo: png)
    _ = try profile.saving(Preferences(projects: [draft]))
    draft.logo = nil

    #expect(try Profile.open(profile.folder).preferences.projects.first?.logo == png)
}

@Test func onlyTransparentBlackOrWhiteMarksUseTheSystemColour() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "mark.svg")

    for (colour, expected) in [("white", true), ("black", true), ("teal", false)] {
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32">
                <circle cx="16" cy="16" r="10" fill="\(colour)"/>
            </svg>
            """
        try Data(svg.utf8).write(to: file)
        let png = try Logo.load(file)
        let image = try #require(NSImage(data: png))
        #expect(Logo.isSilhouette(image) == expected)
    }
}

@Test func rejectsUnsafeSVGAndInvalidImages() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let svg = root.appending(path: "unsafe.svg")

    for element in [
        "<script/>", "<image href='file:///tmp/file'/>", "<path onload='alert()'/>", "<use href='#x'/>",
        "<style>@import 'https://example.org';</style>", "<path fill='url(https://example.org)'/>",
        "<!DOCTYPE a>", "<rect width='5000'/>",
    ] {
        let text = "<svg viewBox='0 0 40 40'><circle r='20'/>\(element)</svg>"
        try Data(text.utf8).write(to: svg)

        #expect(throws: ProjectError.logo) { try Logo.load(svg) }
    }

    let image = root.appending(path: "image.png")

    for data in [Data("bad".utf8), Data(count: 4_000_001)] {
        try data.write(to: image)

        #expect(throws: ProjectError.logo) { try Logo.load(image) }
        #expect(!Logo.validPNG(data))
    }
}
