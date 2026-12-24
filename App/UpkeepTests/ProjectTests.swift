import Foundation
import Testing

extension Dashboard {
    convenience init(root: URL) {
        self.init(
            root: root,
            service: MaintenanceClient { data, _ in
                let request = try JSONDecoder().decode([String: String].self, from: data)
                #expect(request["action"] == "status")
                return (Data(#"{"reports":[]}"#.utf8), 0)
            }
        )
    }
}

func temporaryFolder() throws -> URL {
    let manager = FileManager.default
    let temp = ProcessInfo.processInfo.environment["TMPDIR"] ?? manager.temporaryDirectory.path
    let resolved = try #require(realpath(temp, nil))
    defer { free(resolved) }
    let root = URL(filePath: String(cString: resolved)).appending(path: UUID().uuidString)
    try manager.createDirectory(at: root, withIntermediateDirectories: false)
    return root
}

@MainActor func dashboardWithProfile(root: URL) throws -> Dashboard {
    var store = ProfileStore(root: root)
    try store.remember(Profile.create(at: root.appending(path: "First")))
    return Dashboard(root: root)
}

@MainActor @Test func firstLaunchWaitsForAProfileAndRemembersTheChoice() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let support = root.appending(path: "Support")
    let model = Dashboard(root: support)
    await model.refresh()

    #expect(model.profile == nil && !model.profileUnavailable)
    #expect(model.mark == .idle && !model.canStart)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

    let folder = root.appending(path: "Upkeep")
    try await model.select(Profile.create(at: folder))

    #expect(model.preferences == Preferences())
    #expect(try FileManager.default.contentsOfDirectory(atPath: support.path) == ["active-profile.json"])
    #expect(Dashboard(root: support).profile?.folder.path == folder.path)

    try FileManager.default.removeItem(at: folder)
    let reopened = Dashboard(root: support)

    #expect(reopened.profileUnavailable && reopened.mark == .issue)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}

@MainActor @Test func profileSwitchIsolatesProjectsAndEditorAndBlocksStaleDrafts() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = try dashboardWithProfile(root: root)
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

@MainActor @Test func invalidProjectsAndExternalEditsCannotOverwriteTheProfile() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = try dashboardWithProfile(root: root)
    let profile = try #require(model.profile)
    let fake = Data(#"{"format":"unknown"}"#.utf8)
    let project = Project(name: "Other", path: root.path)
    try model.save(project)

    #expect(throws: ProjectError.duplicateFolder) { try model.save(Project(name: "Duplicate", path: root.path)) }
    #expect(throws: ProjectError.source) { try model.save(Project(name: "Empty")) }
    #expect(throws: ProjectError.folder) { try model.save(Project(name: "Bad", path: "/tmp/../bad")) }

    for id in ["../other", "a/b", "personal", "CREDENTIALS", "--option", "a\0b", "foo?bar"] {
        #expect(throws: ProjectError.invalid) {
            try model.save(Project(id: id, name: "Unsafe", preset: .react, repository: "sample"))
        }
    }

    let file = profile.folder.appending(path: "Upkeep.json")
    try fake.write(to: file)

    #expect(throws: ProjectError.save) { try model.remove(project) }
    let reopened = Dashboard(root: root)
    #expect(reopened.profile == nil && reopened.profileUnavailable)
    #expect(try Data(contentsOf: file) == fake)
}

@MainActor @Test func folderlessProjectsNeedPreviewSettingsOnlyWhenAddedOrEdited() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    var project = Project(name: "Shop", repository: "shop")
    let profile = try Profile.create(at: root.appending(path: "Sample"))
    var store = ProfileStore(root: root)
    try store.remember(profile.saving(Preferences(projects: [project])))
    let model = Dashboard(root: root)

    #expect(model.projects == [project])
    #expect(throws: ProjectError.source) { try model.save(project) }
    #expect(throws: ProjectError.source) {
        try model.save(Project(name: "Other", preset: .local, repository: "other"))
    }
    #expect(throws: ProjectError.source) {
        try model.save(Project(name: "Other", preset: .expo, repository: "  "))
    }

    project.preset = .react
    try model.save(project)
    #expect(Dashboard(root: root).projects == [project])
}

@MainActor @Test func neverAdoptsExistingFoldersOrUnapprovedExternalLocations() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Default"))

    let model = Dashboard(root: root)
    #expect(model.profile == nil && !model.profileUnavailable)
    #expect(throws: ProjectError.create) { try Profile.create(at: profile.folder) }

    var store = ProfileStore(root: root)
    try store.remember(profile)
    let editor = Editor(path: "/Applications/Example.app", bundleID: "example.editor")
    _ = try profile.saving(Preferences(editor: editor))

    let reopened = Dashboard(root: root)
    #expect(reopened.profile == nil && reopened.profileUnavailable)

    let link = root.appending(path: "Alias")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: profile.folder)

    #expect(throws: ProjectError.folder) { try Profile.open(link) }
}

@MainActor @Test func explicitSelectionCanReplaceOnlyUnchangedMalformedSettings() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "active-profile.json")
    try Data("{".utf8).write(to: file)
    let model = Dashboard(root: root)
    #expect(model.profile == nil && model.profileUnavailable)
    #expect(model.mark == .issue)

    let profile = try Profile.create(at: root.appending(path: "Example"))
    try Data("changed".utf8).write(to: file)
    await #expect(throws: ProjectError.save) { try await model.select(profile) }
    #expect(try Data(contentsOf: file) == Data("changed".utf8))

    let reopened = Dashboard(root: root)
    try await reopened.select(profile)
    #expect(!reopened.profileUnavailable && reopened.mark == .idle)
    #expect(Dashboard(root: root).profile?.folder.path == profile.folder.path)
}

@MainActor @Test func selectionConflictDoesNotLeaveAnUnapprovedEditorInTheProfile() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = try dashboardWithProfile(root: root)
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

    for name in ["Package.swift", "src/App.tsx", "App.tsx", "src/main.tsx"] {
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
