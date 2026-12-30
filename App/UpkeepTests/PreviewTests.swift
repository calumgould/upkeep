import Foundation
import Testing

private let project = Project(
    id: "sample",
    name: "Sample",
    preset: .react,
    repository: "app",
    notes: "Check forms."
)
private let pi = PiSelection(model: PiModel(provider: "example", model: "vendor/chat"), thinking: .high)
private let reportID = String(repeating: "c", count: 64)
private let report =
    #"{"id":"\#(reportID)","project":"sample","repo":"app","owner":"example","date":1800000000000,"outcome":"preview","summary":"Check forms.","runMode":"manualReview"}"#
private let status = #"{"reports":[\#(report)]}"#
private let details = #"{"report":\#(report),"markdown":"Check forms.","diff":"-old\n+new"}"#

private actor Fixture {
    private var responses: [String]
    private(set) var requests: [Data] = []

    init(_ responses: [String]) { self.responses = responses }

    func exchange(_ data: Data, cancellable: Bool) async throws -> (Data, Int32) {
        let request = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(cancellable == (request?["action"] as? String == "repositories"))

        guard !responses.isEmpty else {
            Issue.record("Unexpected maintenance request")
            throw ServiceError.response
        }

        requests.append(data)
        return (Data(responses.removeFirst().utf8), 0)
    }
}

private func runFixture(_ script: String, input: Data = Data()) async throws -> (Data, Int32) {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let node = root.appending(path: "fixture node")
    try Data("#!/bin/sh\nset -eu\n\(script)\n".utf8).write(to: node)
    try #require(chmod(node.path, 0o700) == 0)

    return try await Maintenance.callService(input, node: node)
}

@Test func serviceUsesOnlyBundledArgumentsAndClosedJSONInput() async throws {
    let input = Data(#"{"action":"githubOwner"}"#.utf8)
    let (output, status) = try await runFixture(
        #"""
        [ "$#" = 2 ] && [ "$2" = --app ] || exit 2
        [ "$PWD" = / ] && [ "$LANG" = en_US.UTF-8 ] && [ "$PATH" = /usr/bin:/bin:/usr/sbin:/sbin ] || exit 2
        if env | cut -d= -f1 | grep -Evq '^(HOME|LANG|PATH|PWD|SHLVL|_)$'; then exit 2; fi
        echo 'diagnostic' >&2
        printf '%s\n' "$1" "$HOME"
        cat
        exit 1
        """#,
        input: input
    )

    let script = Bundle.main.bundleURL.appending(path: "Contents/Resources/Maintenance/index.mjs")
    #expect(output == Data("\(script.path)\n\(Maintenance.home.path)\n".utf8) + input)
    #expect(status == 1)
}

@Test func serviceRejectsOversizedOutputAndEarlyInputClosure() async throws {
    await #expect(throws: ServiceError.response) {
        try await runFixture("head -c 8388609 /dev/zero")
    }

    await #expect(throws: ServiceError.response) {
        try await runFixture("exit 0", input: Data(repeating: 1, count: 1_048_576))
    }
}

@Test func repositoryDiscoveryUsesOneCancellableRequest() async throws {
    let fixture = Fixture([#"{"owner":"example","repositories":["app","auth"]}"#])
    let client = MaintenanceClient(exchange: fixture.exchange)
    let result = try await client.repositories()

    #expect(result.owner == "example")
    #expect(result.names == ["app", "auth"])
    let requests = try await fixture.requests.map { try JSONDecoder().decode([String: String].self, from: $0) }
    #expect(requests == [["action": "repositories"]])
}

@Test func repositoryDiscoveryRejectsAnInvalidOwner() async throws {
    let response = #"{"owner":"bad/owner","repositories":["valid"]}"#
    let client = MaintenanceClient(exchange: Fixture([response]).exchange)
    await #expect(throws: ServiceError.response) { try await client.repositories() }
}

@Test func cancellationDiscardsLateRepositoryResults() async throws {
    let client = MaintenanceClient { _, cancellable in
        #expect(cancellable)
        withUnsafeCurrentTask { $0?.cancel() }
        return (Data(#"{"owner":"example","repositories":["app"]}"#.utf8), 0)
    }
    let reading = Task { try await client.repositories() }
    await #expect(throws: CancellationError.self) { try await reading.value }
}

@MainActor @Test func profileOverridesPiDefaultsWithoutFallingBackWhenTheSelectionDisappears() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let dashboard = Dashboard(root: root)
    let response = #"""
        {"models":[{"provider":"example","model":"vendor/chat","thinkingLevels":["low","high"]},
                   {"provider":"other","model":"vendor/chat","thinkingLevels":["off"]}],
         "defaultModel":{"provider":"other","model":"vendor/chat"},"defaultThinkingLevel":"medium"}
        """#
    let fixture = Fixture([response])
    let catalog = try await MaintenanceClient(exchange: fixture.exchange).piModels()
    let preferences = try #require(dashboard.preferences)
    let selected = try #require(catalog.selection(for: preferences))
    #expect(selected.model.provider == "other" && selected.thinking == .off)
    let missing = PiModels(models: catalog.models, defaultModel: nil, defaultThinkingLevel: .medium)
    #expect(missing.selection(for: preferences) == nil)

    try dashboard.savePi(model: pi.model, thinking: .max)

    let saved = try #require(Dashboard(root: root).preferences)
    #expect(saved.piThinking == .max)
    #expect(missing.selection(for: saved) == pi)
    #expect(catalog.selection(for: Preferences(piModel: pi.model)) == pi)

    let changed = PiModels(
        models: catalog.models.filter { $0.identity == selected.model },
        defaultModel: selected.model,
        defaultThinkingLevel: .low
    )
    #expect(changed.selection(for: saved) == nil)

    try dashboard.savePi(model: nil, thinking: nil)
    #expect(Dashboard(root: root).preferences == preferences)
}

@MainActor @Test func runSendsTheConfirmedOverrideWithoutChangingTheProjectDefault() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let fixture = Fixture([#"{"reports":[]}"#, #"{"report":\#(report)}"#, status, details])
    let model = Dashboard(root: root, service: MaintenanceClient(exchange: fixture.exchange))
    await model.refresh()
    let prompt = String(repeating: "é", count: 4096)

    let result = try #require(
        await model.startRun(project, owner: "example", prompt: prompt, pi: pi, runMode: .manualReview)?.value
    )
    #expect(result.runMode == .manualReview)
    #expect(model.runMode(for: project) == .reportOnly && model.projects.first?.runMode == nil)
    #expect(model.latest(for: project) == result)
    #expect(try Profile.open(profile.folder).preferences == profile.preferences)
    let loaded = try await model.service.details(profile, report: result)
    #expect(loaded.diff == "-old\n+new")

    let requests = try await fixture.requests.map { try JSONDecoder().decode([String: String].self, from: $0) }
    let refresh = ["action": "status", "profile": profile.folder.path]
    #expect(
        requests == [
            refresh,
            [
                "action": "preview", "profile": profile.folder.path, "project": "sample", "repo": "app",
                "preset": "react", "owner": "example", "prompt": prompt, "runMode": "manualReview",
                "provider": "example", "model": "vendor/chat", "thinking": "high",
            ],
            refresh,
            ["action": "details", "profile": profile.folder.path, "id": reportID],
        ]
    )
}

@MainActor @Test func automaticPullRequestsNeedLocalApprovalAndOnlyApplyToTheSelectedRun() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let target = PullRequestTarget(owner: "example", repo: "app", ownerID: 7, repositoryID: 12)
    var opened = result(1, runMode: .pullRequest)
    opened.validationStatus = .passed
    opened.delivery = Delivery(state: .opened, number: 71)
    let reply = String(decoding: try JSONEncoder().encode(["report": opened]), as: UTF8.self)
    let fixture = try Fixture([reply, history(opened)])
    let client = MaintenanceClient(exchange: fixture.exchange)
    let model = Dashboard(root: root, service: client)
    try model.save(project)

    func run(_ dashboard: Dashboard) -> Task<ReportSummary?, Never>? {
        dashboard.startRun(
            project,
            owner: "example",
            prompt: "Check",
            pi: pi,
            runMode: .pullRequest,
            approval: target
        )
    }

    #expect(run(model) == nil)
    try model.approve(.pullRequest, for: target)
    let reopened = Dashboard(root: root, service: client)
    #expect(try !reopened.allows(.mergePullRequest, for: target))
    try reopened.approve(.mergePullRequest, for: target)
    #expect(try reopened.allows(.mergePullRequest, for: target))

    let task = try #require(run(reopened))
    let completed = await task.value
    #expect(completed == opened && reopened.changesToReview.isEmpty)
    #expect(reopened.runMode(for: project) == .reportOnly && reopened.projects.first?.runMode == nil)
    let bytes = try #require(await fixture.requests.first)
    let input = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
    #expect((input?["approval"] as? [String: Any])?["repositoryID"] as? Int == 12)
}

@Test func savedValidationAcceptsOtherScriptNamesButRejectsUnsafeNames() {
    func passed(_ name: String) -> ValidationResult {
        ValidationResult(
            baseSHA: String(repeating: "a", count: 40),
            status: .passed,
            manager: .npm,
            install: .passed,
            checks: [.init(name: name, status: .passed)],
            reason: nil
        )
    }

    #expect(passed("test:unit").valid)
    #expect(!passed("test && deploy").valid)
}

@Test func previewRejectsInvalidPromptsChangedProfilesAndMismatchedResults() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let reply = #"{"report":\#(report)}"#
    let fixture = Fixture([reply, reply])
    let client = MaintenanceClient(exchange: fixture.exchange)

    func run(owner: String = "example", prompt: String = "Test", mode: RunMode = .manualReview) async throws {
        _ = try await client.preview(
            profile,
            project: project,
            owner: owner,
            prompt: prompt,
            pi: pi,
            runMode: mode
        )
    }

    for prompt in ["   ", String(repeating: "é", count: 4097), "bad\0text", "bad\u{200E}text"] {
        await #expect(throws: ServiceError.changed) { try await run(prompt: prompt) }
    }

    await #expect(throws: ServiceError.response) { try await run(owner: "another") }
    await #expect(throws: ServiceError.response) { try await run(mode: .reportOnly) }

    var changed = project
    changed.runMode = .manualReview
    _ = try profile.saving(Preferences(projects: [changed]))
    await #expect(throws: ServiceError.changed) { try await run() }
    #expect(await fixture.requests.count == 2)
}

@MainActor @Test func historyMatchesTheProjectAndSurvivesRefreshFailuresAndRemoval() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = Fixture([status, "{}", status.replacing("preview", with: "blocked")])
    let model = Dashboard(root: root, service: MaintenanceClient(exchange: fixture.exchange))
    try model.save(project)
    await model.refresh()
    let latest = try #require(model.latest(for: project))
    var changed = project
    changed.repository = "other"
    #expect(model.latest(for: changed) == nil)

    await model.refresh()
    #expect(model.statusIssue != nil && model.reports == [latest])
    try model.save(changed)
    try model.remove(changed)
    #expect(model.projects.isEmpty && model.reports == [latest])

    await model.refresh()
    #expect(model.statusIssue == nil && model.reports.first?.outcome == .blocked)
}

private func result(
    _ date: Int64,
    project: String = "sample",
    repo: String = "app",
    outcome: ReportSummary.Outcome = .preview,
    summary: String = "Changes proposed",
    runMode: RunMode? = nil
) -> ReportSummary {
    ReportSummary(
        id: String(format: "%064lld", date),
        project: project,
        owner: "example",
        repo: repo,
        date: date,
        outcome: outcome,
        summary: summary,
        runMode: runMode
    )
}

private func history(_ reports: ReportSummary...) throws -> String {
    String(decoding: try JSONEncoder().encode(["reports": reports]), as: UTF8.self)
}

@MainActor @Test func parallelRunsKeepBothResultsWhenAnOlderRefreshFinishesLate() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let mobile = Project(id: "mobile", name: "Mobile", preset: .expo, repository: "mobile")
    let site = Project(id: "site", name: "Site", preset: .react, repository: "site")
    let older = result(1, runMode: .manualReview)
    let newer = result(2, project: mobile.id, repo: "mobile", runMode: .reportOnly)
    let started = AsyncStream<Void>.makeStream()
    let replies = AsyncStream<Data>.makeStream()
    let service = MaintenanceClient { data, _ in
        let request = try JSONDecoder().decode([String: String].self, from: data)

        if request["action"] == "status" {
            started.continuation.yield(())
            var iterator = replies.stream.makeAsyncIterator()
            return (await iterator.next() ?? Data(), 0)
        }

        let report = request["project"] == mobile.id ? newer : older
        return (try JSONEncoder().encode(["report": report]), 0)
    }
    let model = Dashboard(root: root, service: service)
    try model.save(project)
    try model.save(mobile)
    try model.save(site)

    let refresh = Task { await model.refresh() }
    var requests = started.stream.makeAsyncIterator()
    await requests.next()

    func start(_ item: Project, mode: RunMode = .manualReview) -> Task<ReportSummary?, Never>? {
        model.startRun(item, owner: "example", prompt: "Check", pi: pi, runMode: mode)
    }

    let first = try #require(start(project))
    #expect(start(project) == nil && model.canRun(mobile))
    let second = try #require(start(mobile, mode: .reportOnly))
    #expect(start(site) == nil && model.mark == .running)
    #expect(model.runningProjects == [project.id, mobile.id])

    #expect(await first.value == older)
    #expect(await second.value == newer)
    replies.continuation.yield(Data(#"{"reports":[]}"#.utf8))
    replies.continuation.finish()
    await refresh.value

    #expect(model.statusIssue != nil && model.reports == [newer, older])
    #expect(model.changesToReview == [older])
    #expect(model.runningProjects.isEmpty && model.canRun(site))
}

@MainActor @Test func reviewsFollowTheLastSuccessfulPreviewForEachLinkedRepository() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let other = Project(id: "other", name: "Other", preset: .expo, repository: "mobile")
    var proposal = result(2)
    proposal.validationStatus = .failed
    let mobile = result(3, project: other.id, repo: "mobile")
    #expect(mobile.validationTitle == "Not validated")
    let failure = result(4, outcome: .blocked, summary: "Preview failed")
    let diff = result(5, runMode: .reportOnly)
    let fixture = try Fixture([
        history(result(7, repo: "old"), result(6, outcome: .archived), diff, failure, mobile, proposal, result(1)),
        history(result(7, summary: "No changes made"), failure, mobile, proposal),
    ])
    let model = Dashboard(root: root, service: MaintenanceClient(exchange: fixture.exchange))
    try model.save(project)
    try model.save(other)
    await model.refresh()

    #expect(model.changesToReview == [mobile, proposal])
    #expect(model.latest(for: project) == failure)

    await model.refresh()
    #expect(model.changesToReview == [mobile])

    try model.remove(other)
    #expect(model.changesToReview.isEmpty)
    #expect(model.reports.contains(mobile))
}

@MainActor @Test func reportOnlyRunsStayInHistoryWithoutReplacingOrRestoringManualReviews() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let proposal = result(1)
    var diff = result(2, runMode: .reportOnly)
    diff.validationStatus = .passed
    let clean = result(3, summary: "No changes made", runMode: .reportOnly)
    let failure = result(4, outcome: .blocked, summary: "Run failed", runMode: .reportOnly)
    let fixture = try Fixture([
        history(diff), history(diff, proposal), history(clean, diff, proposal),
        history(failure, clean, diff, proposal),
    ])
    let model = Dashboard(root: root, service: MaintenanceClient(exchange: fixture.exchange))
    try model.save(project)
    await model.refresh()

    #expect(model.reports == [diff] && model.currentProposals.isEmpty)
    #expect(model.latest(for: project) == nil && model.status == "Diff saved · app")
    model.setReviewDismissed(true, for: diff)
    #expect(model.preferences?.dismissedReviewIDs == nil)

    await model.refresh()
    #expect(proposal.effectiveRunMode == .manualReview && model.changesToReview == [proposal])
    model.setReviewDismissed(true, for: proposal)
    await model.refresh()
    #expect(model.currentProposals == [proposal] && model.changesToReview.isEmpty)
    #expect(model.latest(for: project) == proposal)

    model.setReviewDismissed(false, for: proposal)
    await model.refresh()
    #expect(model.changesToReview == [proposal] && model.mark == .issue)
    #expect(model.latestReviewRun == proposal && model.status == "Run failed · app")
}

@MainActor @Test func activePublishingNeedsNoReviewButAnInterruptedWriteStillDoes() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root, service: MaintenanceClient(exchange: Fixture(["{}"]).exchange))
    try model.save(project)
    let target = PullRequestTarget(owner: "example", repo: "app", ownerID: 7, repositoryID: 12)
    try model.approve(.mergePullRequest, for: target)
    var older = result(1, runMode: .mergePullRequest)
    older.validationStatus = .passed
    older.delivery = Delivery(state: .pending, number: 1, message: "Check GitHub.")
    model.record(older)

    let run = try #require(
        model.startRun(
            project,
            owner: "example",
            prompt: "Check",
            pi: pi,
            runMode: .mergePullRequest,
            approval: target
        )
    )
    #expect(model.changesToReview == [older] && model.publishingStage(for: older) == nil)

    var current = result(Int64(Date.now.timeIntervalSince1970 * 1000) + 1, runMode: .mergePullRequest)
    current.validationStatus = .passed
    model.record(current)
    #expect(model.currentProposals.isEmpty && model.needsPublishingRefresh)
    #expect(model.publishingStage(for: current) == "Publishing…")

    current.delivery = Delivery(state: .pending, number: 2, message: "Check GitHub.")
    model.record(current)
    #expect(model.publishingStage(for: current) == "Waiting for GitHub…")
    #expect(model.currentProposals.isEmpty && !model.needsPublishingRefresh)
    model.setReviewDismissed(true, for: current)
    #expect(!model.isDismissed(current))

    _ = await run.value
    #expect(model.publishingStage(for: current) == nil && model.changesToReview == [current])
}

@MainActor @Test func completingAPullRequestDoesNotRestoreAnOlderManualProposal() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root, service: .bundled)
    try model.save(project)
    model.record(result(1, runMode: .manualReview))
    var proposal = result(2, runMode: .pullRequest)
    proposal.validationStatus = .passed
    model.record(proposal)
    #expect(model.changesToReview == [proposal])

    proposal.delivery = Delivery(state: .pending, message: "Check GitHub.")
    model.record(proposal)
    #expect(model.changesToReview == [proposal])

    proposal.delivery = Delivery(state: .opened, number: 71)
    model.record(proposal)
    #expect(model.currentProposals.isEmpty && model.recentReports.isEmpty)
    #expect(model.reports.count == 2 && model.reports.first == proposal)
}

@MainActor @Test func blockedMergesStayLinkedAndSuccessfulUpdatesLeaveTheQueue() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Dashboard(root: root, service: .bundled)
    try model.save(project)
    var proposal = result(1, runMode: .mergePullRequest)
    proposal.validationStatus = .passed
    proposal.delivery = Delivery(state: .failed, number: 71, message: "Checks failed.")
    model.record(proposal)
    #expect(model.changesToReview.first?.delivery?.number == 71)

    let sha = String(repeating: "a", count: 40)
    proposal.delivery = Delivery(state: .merged, number: 71, sha: sha)
    model.record(proposal)
    #expect(proposal.valid && model.changesToReview.isEmpty)
}

@MainActor @Test func recentReportsStaySeparateFromReviewsAndOnlyDismissTheLatestResult() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let mobile = Project(id: "mobile", name: "Mobile", preset: .expo, repository: "mobile")
    let review = result(1)
    let first = result(2, runMode: .reportOnly)
    let other = result(3, project: mobile.id, repo: "mobile", runMode: .reportOnly)
    let latest = result(4, summary: "No changes made", runMode: .reportOnly)
    let failed = result(5, outcome: .blocked, summary: "Run failed", runMode: .reportOnly)
    let initial = try history(result(6, repo: "old", runMode: .reportOnly), latest, other, first, review)
    let fixture = try Fixture([initial, initial, history(failed, latest, other, first, review)])
    let client = MaintenanceClient(exchange: fixture.exchange)
    let model = Dashboard(root: root, service: client)
    try model.save(project)
    try model.save(mobile)
    await model.refresh()
    #expect(model.recentReports == [latest, other])

    model.dismissReport(latest)
    let reopened = Dashboard(root: root, service: client)
    await reopened.refresh()
    #expect(reopened.recentReports == [other] && reopened.reports.contains(latest))
    #expect(reopened.changesToReview == [review])

    await reopened.refresh()
    #expect(reopened.recentReports == [failed, other])
    try reopened.remove(mobile)
    #expect(reopened.recentReports == [failed])
}

@Test func projectHistoryRequestsOnlyTheSelectedProject() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    let fixture = try Fixture([history(result(1)), history(result(2, project: "other"))])
    let client = MaintenanceClient(exchange: fixture.exchange)

    let reports = try await client.reports(in: profile, project: project.id)
    #expect(reports == [result(1)])
    let request = try #require(await fixture.requests.first)
    #expect(try JSONDecoder().decode([String: String].self, from: request)["project"] == project.id)

    await #expect(throws: ServiceError.response) { try await client.reports(in: profile, project: project.id) }
}

@MainActor @Test func aConfirmedNoChangePreviewClearsTheQueueEvenIfHistoryFails() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let proposal = result(1)
    let clean = result(2, summary: "No changes made", runMode: .manualReview)
    let reply = try JSONEncoder().encode(["report": clean])
    let fixture = try Fixture([history(proposal), String(decoding: reply, as: UTF8.self), "{}"])
    let model = Dashboard(root: root, service: MaintenanceClient(exchange: fixture.exchange))
    try model.save(project)
    await model.refresh()
    #expect(model.changesToReview == [proposal])

    let task = model.startRun(project, owner: "example", prompt: "Check", pi: pi, runMode: .manualReview)
    let preview = await task?.value

    #expect(preview == clean && model.statusIssue != nil)
    #expect(model.changesToReview.isEmpty && model.reports == [clean, proposal])
}

@MainActor @Test func dismissingAReviewPersistsOnlyForThatReportAndRespectsExternalEdits() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = result(1)
    let second = result(2)
    let fixture = try Fixture([history(first), history(first), history(second, first)])
    let client = MaintenanceClient(exchange: fixture.exchange)
    let model = Dashboard(root: root, service: client)
    try model.save(project)
    await model.refresh()
    model.setReviewDismissed(true, for: first)

    let restored = Dashboard(root: root, service: client)
    await restored.refresh()
    #expect(restored.changesToReview.isEmpty && restored.reports == [first])

    restored.setReviewDismissed(false, for: first)
    #expect(restored.changesToReview == [first])
    #expect(Dashboard(root: root).preferences?.dismissedReviewIDs == nil)

    model.setReviewDismissed(false, for: first)
    #expect(model.actionError != nil && model.changesToReview.isEmpty)

    restored.setReviewDismissed(true, for: first)
    await restored.refresh()
    #expect(restored.changesToReview == [second])
    #expect(restored.currentProposals == [second])
}

@Test func editorOpensTheReportWithItsOptionalDiffAndRejectsLinks() throws {
    let manager = FileManager.default
    let root = try temporaryFolder()
    defer { try? manager.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    let preview = try JSONDecoder().decode(ReportDetails.self, from: Data(details.utf8))
    let archivedJSON = details.replacing("preview", with: "archived")
    let archived = try JSONDecoder().decode(ReportDetails.self, from: Data(archivedJSON.utf8))

    let folder = profile.reports.appending(path: "preview-\(reportID)")
    let archive = profile.reports.appending(path: "maintenance-\(reportID)")
    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    try manager.createDirectory(at: archive, withIntermediateDirectories: false)
    let markdown = folder.appending(path: "report.md")
    let diff = folder.appending(path: "change.diff")
    let archivedDiff = archive.appending(path: "change.diff")
    try Data().write(to: markdown)
    try Data().write(to: diff)
    try Data().write(to: archivedDiff)

    let reportOnly = ReportDetails(report: preview.report, markdown: preview.markdown, diff: nil)
    #expect(reportOnly.filesForEditor(in: profile) == [markdown])
    #expect(preview.filesForEditor(in: profile) == [markdown, diff])
    #expect(archived.filesForEditor(in: profile) == nil)

    let archivedReport = archive.appending(path: "report.md")
    try Data().write(to: archivedReport)
    #expect(archived.filesForEditor(in: profile) == [archivedReport, archivedDiff])

    try manager.removeItem(at: diff)
    #expect(preview.filesForEditor(in: profile) == nil)

    try manager.createSymbolicLink(at: diff, withDestinationURL: markdown)
    #expect(preview.filesForEditor(in: profile) == nil)

    try manager.removeItem(at: diff)
    let bookmark = try markdown.bookmarkData(options: .suitableForBookmarkFile)
    try URL.writeBookmarkData(bookmark, to: diff)
    #expect(preview.filesForEditor(in: profile) == nil)
}

@Test func serviceRejectsAmbiguousOrMismatchedReports() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))

    for reply in [
        #"{"reports":[],"error":"failed"}"#, #"{"reports":[],"error":null}"#,
        #"{"reports":[\#(report),\#(report)]}"#, status.replacing(reportID, with: "../other"),
        status.replacing("preview", with: "review"), status + "log",
        status.replacing("manualReview", with: "publish"),
    ] {
        let client = MaintenanceClient { _, _ in (Data(reply.utf8), 0) }
        await #expect(throws: ServiceError.response) { try await client.reports(in: profile) }
    }

    let fixture = Fixture([
        status, details.replacing("example", with: "other"), #"{"report":\#(report),"markdown":"Done"}"#,
    ])
    let client = MaintenanceClient(exchange: fixture.exchange)
    let summary = try #require(try await client.reports(in: profile).first)
    await #expect(throws: ServiceError.response) { try await client.details(profile, report: summary) }
    #expect(try await client.details(profile, report: summary).diff == nil)

    for (body, code) in [
        (#"{"owner":"example","error":"Failed"}"#, Int32(1)), (#"{"owner":"example"}"#, 1),
        (#"{"error":"Failed"}"#, 0), (#"{"error":"Failed"}"#, 2), (#"{"error":"\u0000"}"#, 1),
        (#"{"error":"\#(String(repeating: "é", count: 513))"}"#, 1),
    ] {
        let invalid = MaintenanceClient { _, _ in (Data(body.utf8), code) }
        await #expect(throws: ServiceError.response) { try await invalid.githubOwner() }
    }

    let failed = MaintenanceClient { _, _ in (Data(#"{"error":"Check GitHub CLI."}"#.utf8), 1) }
    await #expect(throws: ServiceError.message("Check GitHub CLI.")) { try await failed.githubOwner() }
}
