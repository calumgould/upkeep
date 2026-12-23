import Foundation
import Testing
@testable import Upkeep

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

@MainActor @Test func reviewPromptsStayInTheProfileAndDoNotConnectIt() async throws {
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
    try model.savePrompts(ReviewPrompts(react: "Check routing.", expo: limit))
    let restored = Dashboard(root: root)
    await restored.refresh()
    let request = try #require(restored.request(for: project))
    #expect(request.prompt == limit)
    #expect(request.notes == project.notes)
    restored.confirmProject(project)
    #expect(!restored.running && restored.integration == nil)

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
    #expect(restored.request(for: savedLocal) == nil)

    let second = try Profile.create(at: root.appending(path: "Second"))
    try await model.select(second)
    #expect(model.preferences?.prompts == nil && model.projects.isEmpty)
}

private let baseline = #"{"checks":{"passed":["immutable install","test"],"failed":[]}}"#
private let current = #"""
    {"repo":"sample","preset":"react","live":false,"outcome":"up to date","dependenciesChecked":12,
    "changes":[],"deferred":[],"refresh":[],"unresolved":[],"baseline":\#(baseline)}
    """#

@Test func manualReportsAllowScriptOnlyTestsAndReviewWithoutAProposal() throws {
    func validate(_ json: String, exit: Int32 = 0) throws -> ProjectReport {
        try ProjectReport.validate(Data(json.utf8), repo: "sample", preset: .react, exit: exit)
    }

    let result = try validate(current)
    #expect(result.status == .current)
    #expect(result.report.summary.contains("Test script passed"))
    #expect(try Report.decode(Data(current.utf8), runner: nil).status == .invalid)

    let concern = current.replacing("up to date", with: "review")
        .replacing(
            #""unresolved":[]"#,
            with:
                #""unresolved":[{"name":"a","severity":"high","versions":["1"],"id":1}],"reasons":["Check the baseline tests and unresolved security findings."]"#
        )
    #expect(try validate(concern).status == .review)

    let proposal = #"""
        {"repo":"sample","preset":"react","live":false,"outcome":"review","dependenciesChecked":12,
        "changes":[{"name":"lint","major":false,"current":"1","latest":"2"}],"deferred":[],"unresolved":[],
        "review":{"verdict":"approve","reason":"clear"},"reasons":["Additional checks flagged coverage."],
        "baseline":\#(baseline),"updated":{"checks":{"passed":["immutable install"],"failed":["test"]}}}
        """#
    #expect(try validate(proposal).status == .failed)

    let checked = proposal.replacing(#""outcome":"review""#, with: #""outcome":"checked""#)
        .replacing(#"["Additional checks flagged coverage."]"#, with: "[]")
        .replacing(
            #""passed":["immutable install"],"failed":["test"]"#,
            with: #""passed":["immutable install","test"],"failed":[]"#
        )
    let suite = String(repeating: "a", count: 64)
    let counts = #""tests":{"passed":4,"total":4,"skipped":0,"files":1,"suite":"\#(suite)"}"#
    let verified = checked.replacing(#""failed":[]"#, with: #""failed":[],\#(counts)"#)
        .replacing(#""deferred":[]"#, with: #""deferred":[],"refresh":[]"#)
    #expect(try validate(verified).status == .checked)
    #expect(throws: ProjectCheckError.response) { try validate(checked) }

    for bad in [
        verified.replacing("approve", with: "block").replacing("clear", with: "unsafe"),
        "prefix" + current, current + current, current.replacing("sample", with: "another"),
        current.replacing("react", with: "expo"), current.replacing("false", with: "true"),
        current.replacing("false", with: #"false,"live":true"#),
        current.replacing("false", with: #"false,"url":"x""#),
        current.replacing("up to date", with: "checked"), current.replacing("up to date", with: "would push"),
        current.replacing("test", with: "untrusted output"), concern.replacing("review", with: "up to date"),
        proposal.replacing("review", with: "checked"), proposal.replacing("coverage", with: "untrusted output"),
    ] {
        #expect(throws: ProjectCheckError.response) { try validate(bad) }
    }

    #expect(throws: ProjectCheckError.response) { try validate(current, exit: 1) }
}

@Test func projectProcessUsesOnlyFixedArgumentsAndSavesInLocalHistory() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let project = Project(
        name: "Example",
        path: root.path,
        preset: .react,
        repository: "sample",
        notes: "Extra checks"
    )
    let profile = try Profile.create(at: root.appending(path: "Example")).saving(
        Preferences(projects: [project], reportsPath: root.path, prompts: ReviewPrompts(react: "Browser tests"))
    )
    let request = try #require(ProjectRequest(project, preferences: profile.preferences))
    let id = try await Maintenance.check(request, in: profile) { process in
        #expect(process.executableURL == Maintenance.node)
        #expect(process.arguments == [Maintenance.runner.path, "--dry-project"])
        #expect(process.currentDirectoryURL?.path == "/")
        let input = try #require(process.standardInput as? Pipe)
        let output = try #require(process.standardOutput as? Pipe)
        let data = try #require(try input.fileHandleForReading.readToEnd())
        let fields = try JSONDecoder().decode([String: String].self, from: data)
        #expect(
            fields == ["repo": "sample", "preset": "react", "prompt": "Browser tests", "notes": "Extra checks"]
        )
        try output.fileHandleForWriting.write(contentsOf: Data(current.utf8))
        return 0
    }

    let history = await History.load(profile, runner: nil, schedule: .checking)
    let run = try #require(history.latest(for: project))
    #expect(run.id == id && run.single && !run.live && !run.incomplete)
    #expect(run.rows.first?.status == .current && run.rows.first?.report?.status == .current)
    #expect(run.rows.first?.file?.path == profile.localReports.appending(path: id + "/sample.json").path)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: id).path))

    await #expect(throws: ProjectCheckError.response) {
        try await Maintenance.check(request, in: profile) { process in
            let input = try #require(process.standardInput as? Pipe)
            _ = try input.fileHandleForReading.readToEnd()
            let output = try #require(process.standardOutput as? Pipe)
            try output.fileHandleForWriting.write(contentsOf: Data((current + "\nlog").utf8))
            return 0
        }
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: profile.localReports.path) == [id])
}

@Test func independentReviewBlocksSurviveLocalHistory() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Example"))
    let project = Project(name: "Sample", path: root.path, repository: "sample")
    let json = #"""
        {"repo":"sample","preset":"react","live":false,"outcome":"blocked",
        "review":{"verdict":"block","reason":"unsafe"},"failure":"Independent review blocked publication"}
        """#
    let result = try ProjectReport.validate(Data(json.utf8), repo: "sample", exit: 1)
    let id = try profile.saveProjectReport(result)
    let history = await History.load(profile, runner: nil, schedule: .checking)
    let row = try #require(history.latest(for: project)?.row(for: project))
    #expect(row.status == .blocked)
    #expect(row.report?.failure == "Independent review flagged unsafe content.")
    #expect(row.report?.review?.reason == "unsafe")

    let invalid = json.replacing("unsafe", with: "clear")
    #expect(throws: ProjectCheckError.response) {
        try ProjectReport.validate(Data(invalid.utf8), repo: "sample", exit: 1)
    }

    try Data(invalid.utf8).write(to: profile.localReports.appending(path: id + "/sample.json"))
    let corrupt = await History.load(profile, runner: nil, schedule: .checking)
    #expect(corrupt.latest(for: project)?.row(for: project)?.status == .unreadable)
}

@Test func blockedReportsNeverExposeUnknownFailuresOrFollowLinks() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Example"))
    let json = #"{"repo":"demo","live":false,"preset":"expo","outcome":"blocked","failure":"private input"}"#
    let blocked = try ProjectReport.validate(Data(json.utf8), repo: "demo", exit: 1)
    #expect(blocked.status == .blocked && blocked.report.failure?.contains("private") == false)
    #expect(throws: ProjectCheckError.response) {
        try ProjectReport.validate(Data(json.utf8), repo: "demo", exit: 0)
    }

    try FileManager.default.removeItem(at: profile.localReports)
    try FileManager.default.createSymbolicLink(at: profile.localReports, withDestinationURL: root)
    #expect(throws: ProjectCheckError.save) { try profile.saveProjectReport(blocked) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Example"])
}

@MainActor @Test func aNewerSingleRunDoesNotHideAnOlderBatchOrOtherProjects() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root)
    let first = Project(name: "First", reportID: "one", repository: "first")
    let second = Project(name: "Second", reportID: "two", repository: "second")
    let live = Batch(id: "2026-Q4", date: .now, live: true, rows: [ResultRow(id: "one", status: .failed)])
    let batch = Batch(id: "trial-1", date: .now, live: false, rows: [ResultRow(id: "two", status: .running)])
    let single = Batch(id: "project-2", date: .now, live: false, rows: [ResultRow(id: "first", status: .current)])
    model.history = History(runs: [single, batch, live])

    #expect(model.history.liveAlert?.id == live.id && model.history.batchAlert?.id == batch.id)
    #expect(model.history.latest(for: first)?.id == single.id)
    #expect(model.history.latest(for: second)?.id == batch.id)
    #expect(model.mark == .issue)
}
