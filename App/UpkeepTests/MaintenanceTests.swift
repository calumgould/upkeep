import Foundation
import Testing

@Test func requiresTheExactBundledScriptSetWithoutLinks() throws {
    let manager = FileManager.default
    let root = try temporaryFolder()
    defer { try? manager.removeItem(at: root) }

    for name in ["codex.mjs", "index.mjs"] {
        try Data(name.utf8).write(to: root.appending(path: name))
    }

    #expect(Maintenance.validScripts(in: root))
    let extra = root.appending(path: "extra.mjs")
    let service = root.appending(path: "index.mjs")
    try Data().write(to: extra)
    #expect(!Maintenance.validScripts(in: root))

    try manager.removeItem(at: extra)
    try #require(chmod(service.path, 0o664) == 0)
    #expect(!Maintenance.validScripts(in: root))

    try manager.removeItem(at: service)
    #expect(!Maintenance.validScripts(in: root))

    try manager.createSymbolicLink(at: service, withDestinationURL: root.appending(path: "codex.mjs"))
    #expect(!Maintenance.validScripts(in: root))
}

@Test func nodeMustBeACompatibleStableRelease() {
    for version in ["v24.12.0", "v24.21.0", "v26.0.0", "v26.15.1"] {
        #expect(NodeDiscovery.supported(version))
    }

    for version in ["v24.11.9", "v25.1.0", "v27.0.0", "v26", "v26.1.0-rc.1", "v26.01.0", "v24.12.0\nlog"] {
        #expect(!NodeDiscovery.supported(version))
    }
}

private func fixtureNode(_ file: URL) throws {
    try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try Data([0xcf, 0xfa, 0xed, 0xfe]).write(to: file)
    try #require(chmod(file.path, 0o755) == 0)
}

@Test func nodeSearchResolvesCellarLinksAndFallsBackToVersionedLocalInstalls() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appending(path: "Home")
    let discovery = NodeDiscovery(home: home, root: root)
    let prefix = root.appending(path: "opt/homebrew")
    let cellar = prefix.appending(path: "Cellar/node@24/24.12.1_1/bin/node")
    let nvm = home.appending(path: ".nvm/versions/node/v26.1.0/bin/node")
    try fixtureNode(cellar)
    try fixtureNode(nvm)
    let opt = prefix.appending(path: "opt")
    try FileManager.default.createDirectory(at: opt, withIntermediateDirectories: false)
    try FileManager.default.createSymbolicLink(
        atPath: opt.appending(path: "node@24").path,
        withDestinationPath: "../Cellar/node@24/24.12.1_1"
    )

    let first = try await discovery.find { _ in "v24.12.1" }
    #expect(first.path == cellar.path)
    let fallback = try await discovery.find { $0.path == nvm.path ? "v26.1.0" : "v22.0.0" }
    #expect(fallback.path == nvm.path)
}

@Test func nodeSearchFollowsOnlyTheExpectedHomebrewBinaryLink() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let discovery = NodeDiscovery(home: root, root: root)
    let prefix = root.appending(path: "usr/local")
    let node = prefix.appending(path: "Cellar/node/26.1.0/bin/node")
    try fixtureNode(node)
    let bin = prefix.appending(path: "bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: false)
    try FileManager.default.createSymbolicLink(
        atPath: bin.appending(path: "node").path,
        withDestinationPath: "../Cellar/node/26.1.0/bin/node"
    )

    let resolved = try await discovery.find { _ in "v26.1.0" }
    #expect(resolved.path == node.path)

    try Data("#!/bin/sh".utf8).write(to: node)
    await #expect(throws: ServiceError.node) { try await discovery.find { _ in "v26.1.0" } }
}

@Test func unsafeNodesNeverReachTheVersionProbe() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appending(path: "Home")
    let discovery = NodeDiscovery(home: home, root: root)
    let outside = root.appending(path: "project/bin/node")
    let bin = root.appending(path: "usr/local/bin")
    try fixtureNode(outside)
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: bin.appending(path: "node"), withDestinationURL: outside)
    let versions = home.appending(path: ".nvm/versions/node")
    let node = versions.appending(path: "v24.20.1/bin/node")
    try fixtureNode(node)

    for mode: mode_t in [0o777, 0o775, 0o644, 0o4755] {
        try #require(chmod(node.path, mode) == 0)
        await #expect(throws: ServiceError.node) {
            try await discovery.find { _ in
                Issue.record("Unsafe executable reached the version check")
                return "v24.20.1"
            }
        }
    }

    try #require(chmod(node.path, 0o755) == 0)
    try #require(chmod(versions.path, 0o777) == 0)
    await #expect(throws: ServiceError.node) { try await discovery.find { _ in "v24.20.1" } }
}

@Test func nodeCannotChangeDuringTheVersionProbe() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let discovery = NodeDiscovery(home: root, root: root)
    let node = root.appending(path: "usr/local/bin/node")
    try fixtureNode(node)

    await #expect(throws: ServiceError.node) {
        try await discovery.find { url in
            try FileManager.default.moveItem(at: url, to: root.appending(path: "original"))
            try fixtureNode(url)
            return "v24.21.0"
        }
    }
}
