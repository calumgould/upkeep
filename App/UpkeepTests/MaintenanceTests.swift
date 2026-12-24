import Foundation
import Testing

@Test func requiresTheExactBundledScriptSetWithoutLinks() throws {
    let manager = FileManager.default
    let root = try temporaryFolder()
    defer { try? manager.removeItem(at: root) }

    let service = root.appending(path: "index.mjs")
    try Data("entry".utf8).write(to: service)
    #expect(!Maintenance.validScripts(in: root))
    try Data("tool".utf8).write(to: root.appending(path: "workspace.mjs"))
    #expect(Maintenance.validScripts(in: root))

    let extra = root.appending(path: "extra.mjs")
    try Data().write(to: extra)
    #expect(!Maintenance.validScripts(in: root))

    try manager.removeItem(at: extra)
    try #require(chmod(service.path, 0o664) == 0)
    #expect(!Maintenance.validScripts(in: root))

    try manager.removeItem(at: service)
    #expect(!Maintenance.validScripts(in: root))

    try manager.createSymbolicLink(at: service, withDestinationURL: URL(filePath: #filePath))
    #expect(!Maintenance.validScripts(in: root))
}

@Test func nodeMustBeACompatibleStableRelease() {
    for version in ["v26.0.0", "v26.15.1"] {
        #expect(NodeDiscovery.supported(version))
    }

    for version in ["v24.21.0", "v25.1.0", "v27.0.0", "v26", "v26.1.0-rc.1", "v26.01.0", "v26.1.0\nlog"] {
        #expect(!NodeDiscovery.supported(version))
    }
}

private func fixtureNode(_ file: URL) throws {
    try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try Data().write(to: file)
    try #require(chmod(file.path, 0o755) == 0)
}

@Test func nodeSearchResolvesCellarLinksAndFallsBackToTheLatestStableNvmRelease() async throws {
    let root = try temporaryFolder().resolvingSymlinksInPath()
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appending(path: "Home")
    let discovery = NodeDiscovery(home: home, root: root)
    let prefix = root.appending(path: "opt/homebrew")
    let cellar = prefix.appending(path: "Cellar/node@26/26.15.1_1/bin/node")
    let nvm = home.appending(path: ".nvm/versions/node")
    try fixtureNode(cellar)

    for version in ["v26.9.1", "v26.15.1", "v26.17.0-rc.1", "v27.1.0"] {
        try fixtureNode(nvm.appending(path: "\(version)/bin/node"))
    }

    let opt = prefix.appending(path: "opt")
    try FileManager.default.createDirectory(at: opt, withIntermediateDirectories: false)
    try FileManager.default.createSymbolicLink(
        atPath: opt.appending(path: "node@26").path,
        withDestinationPath: "../Cellar/node@26/26.15.1_1"
    )

    let first = try await discovery.find { _ in "v26.15.1" }
    #expect(first.path == cellar.path)
    let fallback = try await discovery.find { $0.path == cellar.path ? "v22.0.0" : "v26.15.1" }
    #expect(fallback.path == nvm.appending(path: "v26.15.1/bin/node").path)
    await #expect(throws: ServiceError.node) { try await discovery.find { _ in "v27.0.0" } }
}
