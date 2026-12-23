import Foundation
import Testing
@testable import Upkeep

private func temporaryFolder() throws -> URL {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
    try manager.createDirectory(at: root, withIntermediateDirectories: false)
    return root
}

@MainActor @Test func linksExistingReportsAndKeepsAnEmptyDashboardAcrossRestarts() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "Upkeep/projects.json")
    let folder = root.appending(path: "Chessy")
    let trial = root.appending(path: "trial-1797969609390")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: trial, withIntermediateDirectories: false)
    try Data(#"{"repo":"chessy","live":false,"outcome":"blocked"}"#.utf8)
        .write(to: trial.appending(path: "chessy.json"))

    let model = Dashboard(preferencesFile: file)
    model.history = History.read(at: root)

    #expect(model.projects == [.reportOnly("chessy")])

    var draft = Project()
    try draft.chooseFolder(folder, adding: true)

    #expect(draft.reportID == "chessy")
    #expect(draft.name == "Chessy")
    #expect(!FileManager.default.fileExists(atPath: file.path))

    try model.save(draft)

    #expect(model.projects.count == 1)

    var linked = try #require(model.projects.first)

    #expect(linked.path == folder.path)

    try FileManager.default.moveItem(at: folder, to: root.appending(path: "Moved"))

    #expect(Project.directory(at: folder.path) == nil)

    linked.name = "My app"
    try linked.chooseFolder(root.appending(path: "Moved"), adding: false)
    try model.save(linked)
    model.history = History.read(at: root)

    #expect(linked.reportID == "chessy")
    #expect(Dashboard(preferencesFile: file).projects == [linked])

    try model.remove(linked)
    let reopened = Dashboard(preferencesFile: file)
    reopened.history = History.read(at: root)

    #expect(reopened.projects.isEmpty)
    #expect(reopened.history.latest?.summary == "1 blocked · Incomplete")
    #expect(reopened.history.latest?.rows.map(\.id) == Maintenance.targets)
    #expect(FileManager.default.fileExists(atPath: root.appending(path: "Moved").path))
}

@MainActor @Test func firstEditWaitsForDiscoveryAndPreservesProjectsAcrossRefreshFailures() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "projects.json")
    let model = Dashboard(preferencesFile: file)
    let local = Project(name: "Local", path: root.path)

    #expect(throws: ProjectError.discovery) { try model.save(local) }

    model.history = History(unavailable: true)

    #expect(throws: ProjectError.discovery) { try model.save(local) }
    #expect(!FileManager.default.fileExists(atPath: file.path))

    let rows = Maintenance.targets.map { ResultRow(id: $0, status: .current) }
    model.history = History(runs: [Batch(id: "trial", date: .now, live: false, rows: rows)])
    let draft = try #require(model.projects.first)

    model.history = History(unavailable: true)
    try model.remove(draft)

    #expect(Dashboard(preferencesFile: file).projects == Maintenance.targets.dropFirst().map(Project.reportOnly))
}

@MainActor @Test func recentRunningReportsBlockDryRunsWithoutConfirmingActivity() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(preferencesFile: root.appending(path: "projects.json"))
    model.schedule = .loaded
    let running = ResultRow(id: "chessy", status: .running)
    let trial = Batch(id: "trial", date: .now, live: false, rows: [running])
    let live = Batch(id: "live", date: .now, live: true, rows: [running])
    let stale = Batch(id: "old", date: .now, live: false, rows: [ResultRow(id: "chessy", status: .stale)])

    for runs in [[trial], [stale, live]] {
        model.history = History(runs: runs)

        #expect(!model.busy)
        #expect(!model.canRun)
        #expect(model.dryRunUnavailable != nil)
    }

    model.history = History(runs: [stale])

    #expect(model.canRun)
}

@MainActor @Test func localProjectsCannotChangeTheRunnerOrDuplicateOtherLinks() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "projects.json")
    let model = Dashboard(preferencesFile: file)
    model.schedule = .loaded
    model.history = History()

    var project = Project()
    try project.chooseFolder(root, adding: true)
    try model.save(project)

    #expect(project.reportID == nil)
    #expect(model.mark == .idle)
    #expect(model.history.runs.isEmpty)
    #expect(Maintenance.targets == ["canasta-stats", "calumgould.com", "chessy", "invoice-app"])
    #expect(Maintenance.dryArguments == [Maintenance.runner.path, "--dry"])

    project.reportID = "invoice-app"
    try model.save(project)

    #expect(throws: ProjectError.duplicateFolder) {
        try model.save(Project(name: "Duplicate", path: root.path))
    }

    #expect(throws: ProjectError.duplicateReport) {
        try model.save(Project(name: "Duplicate", path: root.path + "/other", reportID: "invoice-app"))
    }

    #expect(throws: ProjectError.invalid) {
        try model.save(Project(name: "Unknown", path: root.path + "/other", reportID: "../other"))
    }

    #expect(throws: ProjectError.name) { try model.save(Project(name: "  ", path: root.path + "/other")) }
    #expect(Dashboard(preferencesFile: file).projects == [project])

    project.reportID = nil
    try model.save(project)

    #expect(model.projects == [project])
}

@MainActor @Test func corruptPreferencesAreNotOverwritten() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "projects.json")
    let invalid = Data(#"{"projects":[{"id":"demo","name":"Demo","path":"../demo"}]}"#.utf8)
    try invalid.write(to: file)

    let model = Dashboard(preferencesFile: file)

    #expect(model.preferences == nil)
    #expect(throws: ProjectError.invalid) { try model.save(Project(name: "Test", path: root.path)) }
    #expect(try Data(contentsOf: file) == invalid)
}

@Test func editorUsesRealSourceFilesBeforeManifestsAndSkipsLinks() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let package = root.appending(path: "package.json")
    try Data().write(to: package)

    #expect(Project.directory(at: package.path) == nil)
    #expect(Editor.application(at: package) == nil)

    for name in ["Package.swift", "apps/web/src/main.tsx", "App.tsx", "src/main.tsx"] {
        let source = root.appending(path: name)
        try FileManager.default.createDirectory(
            at: source.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data().write(to: source)

        #expect(Editor.representativeFile(in: root)?.path == source.path)
    }

    let source = root.appending(path: "src/main.tsx")
    try FileManager.default.removeItem(at: source)
    try FileManager.default.createSymbolicLink(at: source, withDestinationURL: package)

    #expect(Editor.representativeFile(in: root)?.lastPathComponent == "App.tsx")

    let alias = root.appending(path: "alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)

    #expect(Project.directory(at: alias.path) == nil)
}

@MainActor @Test func editorOverrideSurvivesProjectChangesAndResetsToDefaults() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "projects.json")
    let model = Dashboard(preferencesFile: file)
    let editor = Editor(path: "/Applications/Example.app", bundleID: "example.editor")

    #expect(await Editor.preferred(for: root, override: nil) == nil)

    model.history = History()
    try model.setEditor(editor)

    let project = Project(name: "Example", path: root.path)
    try model.save(project)
    let reopened = Dashboard(preferencesFile: file)

    #expect(await Editor.preferred(for: root, override: reopened.preferences?.editor) == editor)

    try reopened.setEditor(nil)
    let reset = Dashboard(preferencesFile: file)

    #expect(reset.preferences?.editor == nil)
    #expect(reset.projects == [project])
}
