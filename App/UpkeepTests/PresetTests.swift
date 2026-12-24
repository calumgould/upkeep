import Foundation
import Testing

@Test func suggestsOnlySupportedPresetsFromAnExplicitLocalManifest() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "package.json")

    for (json, preset) in [
        (#"{"dependencies":{"react":"19"},"scripts":{"build":"ignored"}}"#, Preset.react),
        (#"{"dependencies":{"expo":"57","react-native":"1"},"devDependencies":{"react":"19"}}"#, .expo),
        (#"{"dependencies":{"react":"19","react-native":"1"}}"#, .local),
        ("not JSON", .local),
        (#"{"dependencies":{"react":"19"}}"# + String(repeating: " ", count: 524_288), .local),
    ] {
        var project = Project()
        try Data(json.utf8).write(to: file)
        try project.chooseFolder(root, adding: true)
        #expect(project.preset == preset)
        #expect(project.repository == nil)
    }

    let other = root.appending(path: "other.json")
    try FileManager.default.moveItem(at: file, to: other)
    try Data(#"{"dependencies":{"react":"19"}}"#.utf8).write(to: other)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
    #expect(Preset.detect(in: root) == .local)
}

@Test func replacingTheFolderUpdatesOnlyAutomaticPresetsForNewProjects() throws {
    let react = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: react) }
    let expo = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: expo) }
    try Data(#"{"dependencies":{"react":"19"}}"#.utf8).write(to: react.appending(path: "package.json"))
    try Data(#"{"dependencies":{"react":"19","react-native":"1","expo":"57"}}"#.utf8)
        .write(to: expo.appending(path: "package.json"))

    var project = Project()
    try project.chooseFolder(react, adding: true)
    #expect(project.preset == .react)
    try project.chooseFolder(expo, adding: true)
    #expect(project.preset == .expo)

    for choice in [Preset.local, .expo] {
        project.preset = choice
        try project.chooseFolder(react, adding: true, presetChosen: true)
        #expect(project.preset == choice)
        try project.chooseFolder(react, adding: false)
        #expect(project.preset == choice)
    }
}

@MainActor @Test func previewUsesTheSavedPromptOrDefaultWithProjectNotes() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = try dashboardWithProfile(root: root)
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

    let second = try Profile.create(at: root.appending(path: "Second"))
    try await model.select(second)
    #expect(model.preferences?.prompts == nil && model.projects.isEmpty)
}
