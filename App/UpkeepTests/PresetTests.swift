import Foundation
import Testing

@Test func suggestsOnlySupportedPresetsFromAnExplicitLocalManifest() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: "package.json")
    var project = Project()

    for (json, preset) in [
        (#"{"dependencies":{"react":"19"},"scripts":{"build":"ignored"}}"#, Preset.react),
        (#"{"dependencies":{"expo":"57","react-native":"1"},"devDependencies":{"react":"19"}}"#, .expo),
        (#"{"dependencies":{"react":"19","react-native":"1"}}"#, .local),
        ("not JSON", .local),
        (#"{"dependencies":{"react":"19"}}"# + String(repeating: " ", count: 524_288), .local),
    ] {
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

    project.preset = .expo
    try project.chooseFolder(root, adding: false)
    #expect(project.preset == .expo)
}

@MainActor @Test func reviewPromptsStayInTheProfileWithoutEnablingAutomation() async throws {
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
    try model.savePrompts(ReviewPrompts(react: "Check routing.", expo: limit))
    let restored = Dashboard(root: root)
    await restored.refresh()
    let target = try #require(restored.target(for: project))
    #expect(restored.preferences?.prompts?[target.preset] == limit)
    #expect(restored.projects.first?.notes == project.notes)
    #expect(restored.automation.grants.isEmpty)

    #expect(throws: ProjectError.guidance) { try restored.savePrompts(ReviewPrompts(expo: limit + "x")) }
    #expect(throws: ProjectError.guidance) { try restored.savePrompts(ReviewPrompts(react: "bad\0text")) }
    #expect(throws: ProjectError.duplicateRepository) {
        try restored.save(Project(name: "Other", preset: .react, repository: "SAMPLE"))
    }

    for repo in ["owner/project", "..", "../outside", "app.GIT", "-c", "test..app", "app\nname", "auth"] {
        #expect(throws: ProjectError.repository) { try restored.save(Project(name: "Unsafe", repository: repo)) }
    }

    try restored.savePrompts(ReviewPrompts(react: Preset.react.prompt, expo: Preset.expo.prompt))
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
