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

@MainActor @Test func firstLaunchCreatesAPrivateProfileAndReopensIt() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let support = root.appending(path: "Upkeep")
    let model = Dashboard(root: support)
    let profile = try #require(model.profile)

    #expect(profile.folder.path == support.appending(path: "Profile").path)
    #expect(profile.preferences == Preferences())
    #expect(model.firstLaunch && !Dashboard(root: support).firstLaunch)
    #expect(model.mark == .idle && model.canStart)
    #expect(try FileManager.default.contentsOfDirectory(atPath: support.path) == ["Profile"])

    for directory in [support, profile.folder, profile.reports] {
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)
    }

    let project = Project(name: "Sample", path: root.path)
    model.draft = project
    #expect(!model.canStart)
    try model.save(project)
    model.draft = nil
    #expect(model.canStart)
    #expect(Dashboard(root: support).projects == [project])
}

@MainActor @Test func inheritedRunModesRespectProjectOverridesAndOlderProfiles() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    let file = profile.folder.appending(path: "Upkeep.json")
    let original = Data(
        #"{"format":"Upkeep-1","projects":[{"id":"old","name":"Old","preset":"react","repository":"app"}]}"#.utf8
    )
    try original.write(to: file)

    let model = Dashboard(root: root)
    let older = try #require(model.projects.first)
    #expect(older.runMode == nil && model.runMode(for: older) == .manualReview)
    #expect(try Data(contentsOf: file) == original)

    var project = Project(name: "New", preset: .node, repository: "new")
    try model.save(project)
    let reopened = Dashboard(root: root)
    #expect(reopened.projects.allSatisfy { $0.runMode == nil })
    #expect(reopened.runMode(for: project) == .manualReview)

    project.runMode = .reportOnly
    try reopened.save(project)
    try reopened.saveDefaultRunMode(.mergePullRequest)
    let changed = Dashboard(root: root)
    #expect(changed.runMode(for: older) == .mergePullRequest)
    #expect(changed.runMode(for: try #require(changed.projects.last)) == .reportOnly)

    project.runMode = nil
    try changed.save(project)
    let restored = Dashboard(root: root)
    #expect(restored.runMode(for: try #require(restored.projects.last)) == .mergePullRequest)
}

@MainActor @Test func legacySelectionAndOtherProfilesStayUntouched() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let project = Project(name: "Other", path: root.path)
    let old = try Profile.create(at: root.appending(path: "Other")).saving(Preferences(projects: [project]))
    let selection = root.appending(path: "active-profile.json")
    let data = try JSONEncoder().encode(["format": "Upkeep-selection-1", "folder": old.folder.path])
    try data.write(to: selection)

    let model = Dashboard(root: root)
    #expect(model.preferences == Preferences())
    try model.save(Project(name: "New", path: root.path))

    #expect(try Data(contentsOf: selection) == data)
    #expect(try Profile.open(old.folder).preferences == old.preferences)
    #expect(Dashboard(root: root).projects == model.projects)
}

@MainActor @Test func invalidProjectsAndExternalEditsCannotOverwriteTheProfile() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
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
    #expect(reopened.profile == nil && reopened.mark == .issue && !reopened.canStart)
    #expect(try Data(contentsOf: file) == fake)
}

@MainActor @Test func folderlessProjectsNeedPreviewSettingsOnlyWhenAddedOrEdited() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    var project = Project(name: "Shop", repository: "shop")
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    _ = try profile.saving(Preferences(projects: [project]))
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

@MainActor @Test func incompleteProfileNeedsRepairBeforeRetry() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appending(path: "Profile")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)

    let model = Dashboard(root: root)
    #expect(model.profile == nil && !model.canStart && model.mark == .issue)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)

    let project = Project(name: "Restored", path: root.path)
    let data = try JSONEncoder().encode(Preferences(projects: [project]))
    try data.write(to: folder.appending(path: "Upkeep.json"))
    await model.retryProfile()
    #expect(model.profile == nil)

    let reports = folder.appending(path: "reports")
    try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: false)
    await model.retryProfile()
    #expect(model.projects == [project] && model.canStart && model.mark == .idle)
}

@MainActor @Test func refusesLinkedSupportProfileAndReportsFolders() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let manager = FileManager.default
    let other = root.appending(path: "Other")
    let link = root.appending(path: "Link")
    try manager.createDirectory(at: other, withIntermediateDirectories: false)
    try manager.createSymbolicLink(at: link, withDestinationURL: other)

    #expect(Dashboard(root: link).profile == nil)
    #expect(try manager.contentsOfDirectory(atPath: other.path).isEmpty)

    let profile = try Profile.create(at: other.appending(path: "Profile"))
    try manager.createSymbolicLink(at: root.appending(path: "Profile"), withDestinationURL: profile.folder)
    #expect(Dashboard(root: root).profile == nil)

    let reports = root.appending(path: "Reports")
    try manager.moveItem(at: profile.reports, to: reports)
    try manager.createSymbolicLink(at: profile.reports, withDestinationURL: reports)
    #expect(Dashboard(root: other).profile == nil)
}

@MainActor @Test func changingTheEditorOutsideUpkeepRequiresFreshApproval() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let editor = Editor(path: "/Applications/Example.app", bundleID: "example.editor")
    try model.setEditor(editor)
    let reopened = Dashboard(root: root)
    #expect(!reopened.needsEditorApproval)
    #expect(await Editor.preferred(for: root, override: reopened.preferences?.editor) == editor)

    let other = Editor(path: "/Applications/Other.app", bundleID: "other.editor")
    let profile = try #require(reopened.profile)
    _ = try profile.saving(Preferences(editor: other))
    let changed = Dashboard(root: root)
    #expect(changed.needsEditorApproval)

    try changed.setEditor(other)
    #expect(!Dashboard(root: root).needsEditorApproval)
    try changed.setEditor(nil)
    #expect(Dashboard(root: root).preferences?.editor == nil)
}

@MainActor @Test func staleEditorApprovalCannotOverwriteANewerChoice() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let stale = Dashboard(root: root)
    let editor = Editor(path: "/Applications/Example.app", bundleID: "example.editor")
    try Dashboard(root: root).setEditor(editor)

    #expect(throws: ProjectError.save) { try stale.setEditor(nil) }
    let reopened = Dashboard(root: root)
    #expect(reopened.preferences?.editor == editor && !reopened.needsEditorApproval)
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
