import Foundation
import Testing
@testable import Upkeep

func temporaryFolder() throws -> URL {
    let manager = FileManager.default
    let temp = ProcessInfo.processInfo.environment["TMPDIR"] ?? manager.temporaryDirectory.path
    let resolved = try #require(realpath(temp, nil))
    defer { free(resolved) }
    let root = URL(filePath: String(cString: resolved)).appending(path: UUID().uuidString)
    try manager.createDirectory(at: root, withIntermediateDirectories: false)
    return root
}

@MainActor @Test func reportsNeedAnExplicitLinkAndSurviveRemovalOnlyInTheirOwnFolder() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let trial = root.appending(path: "trial-1800000000000")
    try FileManager.default.createDirectory(at: trial, withIntermediateDirectories: false)
    let report = Data(#"{"repo":"sample.app","live":false,"outcome":"blocked"}"#.utf8)
    try report.write(to: trial.appending(path: "sample.app.json"))
    try report.write(to: trial.appending(path: "personal.json"))

    let model = Dashboard(root: root)
    await model.refresh()

    #expect(model.projects.isEmpty)
    #expect(model.history.availableIDs.isEmpty)
    #expect(model.integration == nil)
    #expect(model.mark == .idle)

    try await model.changeReports(to: root)

    #expect(model.history.availableIDs == ["sample.app"])
    #expect(model.history.runs.isEmpty)
    #expect(model.projects.isEmpty)

    var draft = Project()
    try draft.chooseFolder(root, adding: true)
    #expect(draft.reportID == nil)

    draft.reportID = "sample.app"
    try model.save(draft)
    await model.refresh()
    #expect(model.history.latest?.summary == "1 blocked")

    try await model.changeReports(to: nil)
    #expect(model.projects.first?.reportID == nil)
    #expect(model.history.runs.isEmpty)

    try await model.changeReports(to: root)
    #expect(model.projects == [draft])

    try model.remove(draft)
    let reopened = Dashboard(root: root)
    await reopened.refresh()

    #expect(reopened.projects.isEmpty)
    #expect(reopened.history.latest?.summary == "1 blocked")
    #expect(try Data(contentsOf: trial.appending(path: "sample.app.json")) == report)
}

@MainActor @Test func profileSwitchIsolatesProjectsAndEditorAndBlocksStaleDrafts() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let editor = Editor(path: "/Applications/Example.app", bundleID: "example.editor")
    let project = Project(name: "Sample", path: root.path)
    try model.setEditor(editor)
    try model.save(project)
    let original = try #require(model.profile)
    let second = try Profile.create(at: root.appending(path: "Second"))
    model.draft = project

    await #expect(throws: ProjectError.busy) { try await model.select(second) }

    model.draft = nil
    try await model.select(second)
    let reopened = Dashboard(root: root)

    #expect(reopened.projects.isEmpty)
    #expect(reopened.preferences?.editor == nil)
    #expect(reopened.profile?.folder.path == second.folder.path)

    try await reopened.select(original)
    #expect(reopened.projects == [project])
    #expect(await Editor.preferred(for: root, override: reopened.preferences?.editor) == editor)

    try reopened.setEditor(nil)
    #expect(Dashboard(root: root).preferences?.editor == nil)
}

@MainActor @Test func customSettingsCannotEnableDryRunsOrOverrideFiles() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let profile = try #require(model.profile)
    let fake = Data(#"{"label":"test","owner":"example","targets":[{"id":"other","minimumFiles":1}]}"#.utf8)
    try fake.write(to: profile.folder.appending(path: "integration.json"))
    let project = Project(name: "Other", path: root.path, reportID: "other")
    try model.save(project)
    await model.refresh()
    model.schedule = .loaded
    model.confirmDryRun()

    #expect(!model.running)
    #expect(!model.canRun)
    #expect(Maintenance.verified(in: profile.folder, reports: Maintenance.reports) == nil)
    #expect(throws: ProjectError.duplicateFolder) { try model.save(Project(name: "Duplicate", path: root.path)) }
    #expect(throws: ProjectError.duplicateReport) { try model.save(Project(name: "Duplicate", reportID: "other")) }
    #expect(throws: ProjectError.folder) { try model.save(Project(name: "Bad", path: "/tmp/../bad")) }

    for id in ["../other", "a/b", "personal", "CREDENTIALS", "--dry", "a\0b", "foo?bar"] {
        #expect(throws: ProjectError.invalid) { try model.save(Project(name: "Unsafe", reportID: id)) }
    }

    let file = profile.folder.appending(path: "Upkeep.json")
    try fake.write(to: file)

    #expect(throws: ProjectError.save) { try model.remove(project) }
    #expect(Dashboard(root: root).profile == nil)
    #expect(try Data(contentsOf: file) == fake)
}

@MainActor @Test func neverAdoptsExistingFoldersOrUnapprovedExternalLocations() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Default"))

    #expect(Dashboard(root: root).profile == nil)
    #expect(throws: ProjectError.create) { try Profile.create(at: profile.folder) }

    var store = ProfileStore(root: root)
    try store.remember(profile)
    _ = try profile.saving(Preferences(reportsPath: root.path))

    #expect(Dashboard(root: root).profile == nil)

    let link = root.appending(path: "Alias")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: profile.folder)

    #expect(throws: ProjectError.folder) { try Profile.open(link) }
    #expect(History.read(at: link.appending(path: "reports")).unavailable)
}

@MainActor @Test func explicitSelectionCanReplaceOnlyUnchangedMalformedSettings() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "active-profile.json")
    try Data("{".utf8).write(to: file)
    let model = Dashboard(root: root)
    #expect(model.profile == nil)

    let profile = try Profile.create(at: root.appending(path: "Example"))
    try Data("changed".utf8).write(to: file)
    await #expect(throws: ProjectError.save) { try await model.select(profile) }
    #expect(try Data(contentsOf: file) == Data("changed".utf8))

    let reopened = Dashboard(root: root)
    try await reopened.select(profile)
    #expect(Dashboard(root: root).profile?.folder.path == profile.folder.path)
}

@MainActor @Test func selectionConflictDoesNotLeaveAnUnapprovedEditorInTheProfile() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let folder = try #require(model.profile?.folder)
    let selection = root.appending(path: "active-profile.json")
    let other = Data("unrelated".utf8)
    try other.write(to: selection)

    #expect(throws: ProjectError.save) {
        try model.setEditor(Editor(path: "/Applications/Example.app", bundleID: "example.editor"))
    }
    #expect(try Profile.open(folder).preferences.editor == nil)
    #expect(try Data(contentsOf: selection) == other)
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
}
