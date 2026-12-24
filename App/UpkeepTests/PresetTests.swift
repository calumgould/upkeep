import Foundation
import Testing

@Test func suggestsSupportedPresetsFromTheRootManifest() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "package.json")

    for (json, preset) in [
        (#"{"dependencies":{"react":"19"},"scripts":{"build":"ignored"}}"#, Preset.react),
        (#"{"dependencies":{"expo":"57","react-native":"1"},"devDependencies":{"react":"19"}}"#, .expo),
        (#"{"dependencies":{"react":"19","react-native":"1"}}"#, .local),
        (#"{"dependencies":{"react":"19","typescript":"6"}}"#, .react),
        (#"{"engines":{"node":">=24"}}"#, .node),
        (#"{"devDependencies":{"@types/node":"26"}}"#, .node),
        (#"{"dependencies":{"typescript":"6"}}"#, .node),
        (#"{"workspaces":["services/*","tools"]}"#, .monorepo),
        (#"{"workspaces":{"packages":["modules/*"]},"dependencies":{"react":"19"}}"#, .monorepo),
        (#"{"workspaces":[""],"engines":{"node":">=24"}}"#, .node),
        (#"{"workspaces":{"packages":[]}}"#, .local),
        (#"{"workspaces":"invalid"}"#, .local),
        ("not JSON", .local),
        (#"{"dependencies":{"react":"19"}}"# + String(repeating: " ", count: 524_288), .local),
    ] {
        try Data(json.utf8).write(to: file)

        #expect(await Preset.detect(in: root) == preset)
    }

    let other = root.appending(path: "other.json")
    try FileManager.default.moveItem(at: file, to: other)
    try Data(#"{"dependencies":{"react":"19"}}"#.utf8).write(to: other)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
    #expect(await Preset.detect(in: root) == .local)
}

@Test func detectsMultiplePackagesWithoutAssumingALayoutOrRootManifest() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let manager = FileManager.default

    func addPackage(_ path: String) throws {
        let folder = root.appending(path: path)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"name":"sample"}"#.utf8).write(to: folder.appending(path: "package.json"))
    }

    try addPackage("products/client/ui")
    try addPackage("products/client/node_modules/dependency")
    try addPackage("dist/library")
    try addPackage(".git/example")
    try addPackage("one/two/three/four/five/six/seven/eight")
    try manager.createSymbolicLink(
        at: root.appending(path: "link"),
        withDestinationURL: root.appending(path: "dist")
    )
    try Data("bad".utf8).write(to: root.appending(path: "products/package.json"))

    #expect(await Preset.detect(in: root) == .local)

    try addPackage("one/two/three/four/five/six/seven")
    #expect(await Preset.detect(in: root) == .monorepo)

    let client = root.appending(path: "products/client")
    try Data(#"{"dependencies":{"react":"19"}}"#.utf8).write(to: client.appending(path: "package.json"))
    #expect(await Preset.detect(in: client) == .monorepo)
}

@Test func nestedModuleSettingsDoNotTurnAnExpoAppIntoAMonorepo() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let app = #"{"dependencies":{"react":"19","react-native":"0.86","expo":"57"}}"#
    try Data(app.utf8).write(to: root.appending(path: "package.json"))
    let nested = root.appending(path: "tooling/eslint")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    let file = nested.appending(path: "package.json")

    for json in ["{}", #"{"private":true,"type":"module"}"#, #"{"scripts":{},"dependencies":{}}"#] {
        try Data(json.utf8).write(to: file)
        #expect(await Preset.detect(in: root) == .expo)
    }

    for json in [
        #"{"scripts":{"build":"tsc"}}"#, #"{"dependencies":{"zod":"4"}}"#,
        #"{"main":"index.js"}"#, #"{"exports":{".":"./index.js"}}"#,
    ] {
        try Data(json.utf8).write(to: file)
        #expect(await Preset.detect(in: root) == .monorepo)
    }
}

@Test func replacingTheFolderRequestsDetectionOnlyForAutomaticPresetsOnNewProjects() throws {
    let react = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: react) }
    let expo = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: expo) }
    var project = Project()

    #expect(try project.chooseFolder(react, adding: true) == react)
    project.preset = .react
    #expect(try project.chooseFolder(expo, adding: true) == expo)
    #expect(project.repository == nil)

    for choice in Preset.allCases {
        project.preset = choice

        #expect(try project.chooseFolder(react, adding: true, presetChosen: true) == nil)
        #expect(try project.chooseFolder(react, adding: false) == nil)
        #expect(project.preset == choice)
    }
}

@MainActor @Test(arguments: [Preset.node, .monorepo])
func repositoryOnlyProjectsCanOverrideAndResetTheirPrompt(preset: Preset) throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let project = Project(name: "Sample", preset: preset, repository: "sample", notes: "Check the API.")
    try model.save(project)
    try model.savePrompts(MaintenancePrompts(node: "Check Node.", monorepo: "Check workspaces."))

    let restored = Dashboard(root: root)
    let base = preset == .node ? "Check Node." : "Check workspaces."
    #expect(restored.target(for: project)?.prompt == base + "\n\nCheck the API.")

    var prompts = try #require(restored.preferences?.prompts)
    prompts[preset] = preset.prompt
    try restored.savePrompts(prompts)
    #expect(restored.preferences?.prompts?[preset] == nil)
    #expect(restored.target(for: project)?.prompt == preset.prompt + "\n\nCheck the API.")
}

@MainActor @Test func previewUsesTheSavedPromptOrDefaultWithProjectNotes() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let project = Project(
        name: "Sample",
        path: root.path,
        preset: .expo,
        repository: "sample",
        notes: "Check forms."
    )
    let limit = String(repeating: "é", count: 1000)
    try model.save(project)
    #expect(model.target(for: project)?.prompt == Preset.expo.prompt + "\n\nCheck forms.")

    try model.savePrompts(MaintenancePrompts(react: "Check routing.", expo: limit))
    let restored = Dashboard(root: root)
    let target = try #require(restored.target(for: project))
    #expect(restored.preferences?.prompts?[target.preset] == limit)
    #expect(restored.projects.first?.notes == project.notes)
    #expect(target.prompt == limit + "\n\nCheck forms.")

    #expect(throws: ProjectError.guidance) { try restored.savePrompts(MaintenancePrompts(expo: limit + "x")) }
    #expect(throws: ProjectError.guidance) { try restored.savePrompts(MaintenancePrompts(react: "bad\0text")) }
    #expect(throws: ProjectError.duplicateRepository) {
        try restored.save(Project(name: "Other", preset: .react, repository: "SAMPLE"))
    }

    for repo in ["owner/project", ".", "..", "../outside", "app.GIT", "app\\name", "app\nname"] {
        #expect(throws: ProjectError.repository) {
            try restored.save(Project(name: "Unsafe", preset: .react, repository: repo))
        }
    }

    for name in ["personal", "Credentials", "auth", "secrets", "enabled", ".github", "-c", "_app", "test..app"] {
        #expect(Project.validRepository(name))
        #expect(!Project.validID(name))
    }

    try restored.savePrompts(MaintenancePrompts(react: Preset.react.prompt, expo: Preset.expo.prompt))
    var local = project
    local.preset = .local
    local.notes = "    "
    try restored.save(local)
    let saved = try #require(Dashboard(root: root).preferences)
    #expect(saved.prompts == nil && saved.projects.first?.notes == nil)
    let savedLocal = try #require(saved.projects.first)
    #expect(restored.target(for: savedLocal) == nil)
    #expect(restored.target(for: project) == nil)
}
