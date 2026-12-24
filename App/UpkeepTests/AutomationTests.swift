import Foundation
import Testing

private let project = Project(
    id: "sample",
    name: "Sample",
    preset: .react,
    repository: "app",
    notes: "Check forms."
)
private let account = ServiceIdentity(owner: "example", account: "abcdef0123456789")
private let token = String(repeating: "a", count: 64)
private let proposal = String(repeating: "b", count: 64)
private let reportID = String(repeating: "c", count: 64)
private let schedule = #"{"frequency":"quarterly","hour":18,"minute":0}"#
private let emptyStatus = #"{"schedule":\#(schedule),"grants":[],"reports":[]}"#
private let grant =
    #"{"project":"sample","repo":"app","owner":"example","grant":"\#(token)","preset":"react","policy":"review"}"#
private let report =
    #"{"id":"\#(reportID)","project":"sample","repo":"app","owner":"example","date":1800000000000,"outcome":"review","summary":"Check forms.","grant":"\#(token)","hash":"\#(proposal)"}"#
private let status = #"{"schedule":\#(schedule),"grants":[\#(grant)],"reports":[\#(report)]}"#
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

@Test func serviceUsesOnlyBundledArgumentsAndClosedJSONInput() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let node = root.appending(path: "node")
    let client = AutomationClient { data, _ in
        try await Maintenance.callService(data, node: node) { child in
            #expect(child.executableURL == node)
            #expect(
                child.arguments == [
                    Bundle.main.bundleURL.appending(path: "Contents/Resources/Maintenance/index.mjs").path,
                    "--app",
                ]
            )
            #expect(child.currentDirectoryURL?.path == "/")
            #expect(Set(child.environment?.keys.map { $0 } ?? []) == ["HOME", "LANG", "PATH"])
            #expect(child.environment?["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")
            let input = try #require(child.standardInput as? Pipe)
            let output = try #require(child.standardOutput as? Pipe)
            let bytes = try #require(try input.fileHandleForReading.readToEnd())
            #expect(try JSONDecoder().decode([String: String].self, from: bytes) == ["action": "identity"])
            try output.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(account))
            return 0
        }
    }

    #expect(try await client.identity() == account)
}

@Test func repositoryDiscoveryUsesOnlyTheActiveOwnerAndPage() async throws {
    let first = (1...100).map { "app-\($0)" }
    let names = String(decoding: try JSONEncoder().encode(first), as: UTF8.self)
    let fixture = Fixture([
        #"{"owner":"example"}"#,
        #"{"owner":"example","repositories":\#(names),"more":true}"#,
        #"{"owner":"example","repositories":["Last"],"more":false}"#,
    ])
    let client = AutomationClient(exchange: fixture.exchange)
    let owner = try await client.githubOwner()
    #expect(owner == "example")
    #expect(await fixture.requests.count == 1)

    let repositories = try await client.repositories(for: owner)
    #expect(repositories == first + ["Last"])
    let requests = try await fixture.requests.map { try JSONSerialization.jsonObject(with: $0) as? NSDictionary }
    #expect(requests[0] == ["action": "githubOwner"])

    for page in 1...2 {
        #expect(requests[page] == ["action": "repositories", "owner": owner, "page": page])
    }
}

@Test func repositoryDiscoveryRejectsMixedOwnersUnsafeNamesAndRepeatedPages() async throws {
    for response in [
        #"{"owner":"other","repositories":["valid"],"more":false}"#,
        #"{"owner":"example","repositories":["owner/name"],"more":false}"#,
        #"{"owner":"example","repositories":["APP"],"more":false}"#,
    ] {
        let fixture = Fixture([#"{"owner":"example","repositories":["app"],"more":true}"#, response])
        let client = AutomationClient(exchange: fixture.exchange)
        await #expect(throws: ServiceError.response) { try await client.repositories(for: "example") }
    }
}

@Test func cancellationStopsRepositoryPaginationWithoutReturningPartialResults() async throws {
    let client = AutomationClient { data, cancellable in
        #expect(cancellable)
        let request = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(request?["page"] as? Int == 1)
        withUnsafeCurrentTask { $0?.cancel() }
        return (Data(#"{"owner":"example","repositories":["app"],"more":true}"#.utf8), 0)
    }
    let reading = Task { try await client.repositories(for: "example") }
    await #expect(throws: CancellationError.self) { try await reading.value }
}

@Test func changingTheMacScheduleSendsOnlyTheIntervalAndTime() async throws {
    let fixture = Fixture([#"{"ok":true}"#])
    let client = AutomationClient(exchange: fixture.exchange)
    try await client.setSchedule(AutomationSchedule(frequency: .monthly, hour: 9, minute: 30))
    let request = try #require(await fixture.requests.first)
    let fields = try JSONSerialization.jsonObject(with: request) as? NSDictionary
    #expect(fields == ["action": "setSchedule", "frequency": "monthly", "hour": 9, "minute": 30] as NSDictionary)
    await #expect(throws: ServiceError.changed) {
        try await client.setSchedule(AutomationSchedule(hour: 24))
    }
    #expect(await fixture.requests.count == 1)
}

@Test func trialAndEnableBindTheSamePolicyWithoutTimingOverrides() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let fixture = Fixture([
        #"{"trial":"\#(token)","summary":"Checks passed.","schedule":\#(schedule)}"#, #"{"ok":true}"#,
    ])
    let client = AutomationClient(exchange: fixture.exchange)
    let trial = try await client.trial(profile, project: project, identity: account, policy: .reports)
    #expect(trial.schedule == AutomationSchedule())
    #expect(await fixture.requests.count == 1)

    try await client.enable(profile, trial: trial)
    let requests = await fixture.requests
    var expected: [String: Any] = [
        "profile": profile.folder.path, "project": "sample", "repo": "app", "owner": "example",
        "account": account.account, "preset": "react",
        "policy": "reports", "action": "trial",
    ]
    #expect(try JSONSerialization.jsonObject(with: requests[0]) as? NSDictionary == expected as NSDictionary)

    expected["action"] = "enable"
    expected["trial"] = token
    #expect(try JSONSerialization.jsonObject(with: requests[1]) as? NSDictionary == expected as NSDictionary)

    _ = try profile.saving(Preferences(projects: [project], prompts: ReviewPrompts(react: "Check more.")))
    await #expect(throws: ServiceError.changed) { try await client.enable(profile, trial: trial) }
}

@Test func manualPreviewCannotCreateOrReturnAnApproval() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let preview =
        #"{"report":{"id":"\#(reportID)","project":"sample","repo":"app","owner":"example","date":1800000000000,"outcome":"preview","summary":"Check forms."}}"#
    let fixture = Fixture([preview, #"{"report":\#(report)}"#])
    let client = AutomationClient(exchange: fixture.exchange)
    let result = try await client.preview(profile, project: project, identity: account)
    let data = try #require(await fixture.requests.first)

    #expect(result.outcome == .preview)
    #expect(
        try JSONDecoder().decode([String: String].self, from: data) == [
            "action": "preview", "profile": profile.folder.path, "project": "sample", "repo": "app",
            "preset": "react", "owner": "example", "account": account.account,
        ]
    )
    await #expect(throws: ServiceError.response) {
        try await client.preview(profile, project: project, identity: account)
    }
}

@MainActor @Test func importedReportsCannotAuthorizeDecisionsForAMissingProject() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    let folder = profile.reports.appending(path: "maintenance-" + reportID)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    try Data(report.utf8).write(to: folder.appending(path: "report.json"))
    let fixture = Fixture([emptyStatus, status])
    let model = Dashboard(root: root, service: AutomationClient(exchange: fixture.exchange))
    try await model.select(profile)

    #expect(model.automation.reports.isEmpty && model.mark == .idle)

    await model.refresh()
    let stale = try #require(model.automation.pending.first)
    #expect(!model.canDecide(stale))
    #expect(model.automation.grants.first?.repo == "app")
}

@MainActor @Test func aRestoredProfileHasNoEmptyResultUntilStatusSucceeds() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    var store = ProfileStore(root: root)
    try store.remember(Profile.create(at: root.appending(path: "Profile")))
    let fixture = Fixture(["{}", emptyStatus])
    let model = Dashboard(root: root, service: AutomationClient(exchange: fixture.exchange))
    #expect(model.loadingStatus && model.statusIssue == nil)

    await model.refresh()
    #expect(!model.refreshing && !model.loadingStatus && model.statusIssue != nil)

    await model.refresh()
    #expect(model.statusIssue == nil && model.automation.reports.isEmpty)
    #expect(!model.loadingStatus && !model.showingRefresh)
}

@MainActor @Test func historyMatchesTheProjectAndClearsOnProfileSwitchEvenWhenStatusFails() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = Fixture([status, "{}"])
    let model = Dashboard(root: root, service: AutomationClient(exchange: fixture.exchange))
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    try await model.select(profile)
    let pending = try #require(model.automation.latest(for: project))
    #expect(model.latestMaintenance == pending && model.canDecide(pending))

    var changed = project
    changed.repository = "other"
    #expect(model.automation.latest(for: changed) == nil)

    let other = try Profile.create(at: root.appending(path: "Other")).saving(profile.preferences)
    try await model.select(other)
    #expect(model.statusIssue != nil && model.automation.reports.isEmpty && model.automation.grants.isEmpty)
    #expect(!model.canDecide(pending) && !model.canDecide(pending, skipping: true))
}

@MainActor @Test func statusLossPreservesRevocationButBlocksApprovalAndRepositoryEdits() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = Fixture([status, "{}", #"{"ok":true}"#, emptyStatus])
    let model = Dashboard(root: root, service: AutomationClient(exchange: fixture.exchange))
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    try await model.select(profile)
    let grant = try #require(model.automation.grants.first)
    let review = try #require(model.automation.pending.first)
    #expect(model.mark == .review && model.canDecide(review))

    await model.refresh()
    #expect(model.statusIssue != nil && model.mark == .issue)
    #expect(model.automation.grants == [grant] && !model.canDecide(review))
    var changed = project
    changed.repository = "other"
    #expect(throws: ServiceError.self) { try model.save(changed) }
    #expect(throws: ServiceError.self) { try model.remove(project) }

    await model.disable(grant)
    let requests = await fixture.requests
    #expect(model.actionError == nil && model.automation.grants.isEmpty && model.statusIssue == nil)
    #expect(
        try JSONDecoder().decode([String: String].self, from: requests[2]) == [
            "action": "disable", "profile": profile.folder.path, "project": "sample", "grant": token,
        ]
    )
    try model.remove(project)
}

private func privateState(_ profile: Profile) -> String {
    let plan = #"""
        {"profile":"\#(profile.folder.path)","project":"sample","owner":"example","repo":"app"}
        """#
    let other = plan.replacing(profile.folder.path, with: profile.folder.path + "-other")
    return #"""
        {"state":{"grants":[
            {"grant":"\#(token)","plan":\#(plan),"pin":"ignored"},
            {"grant":"\#(proposal)","plan":\#(other)}
        ]}}
        """#
}

@MainActor @Test func localStopWithoutStatusRechecksTheExactTargetAndWritesOnlyItsMarker() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    let folder = root.appending(path: "Service")
    let file = folder.appending(path: "state.json")
    let marker = folder.appending(path: "revoked-" + token)
    let revocation = LocalRevocation(directory: folder)
    let client = AutomationClient(revocation: revocation) { data, _ in
        #expect(try JSONDecoder().decode([String: String].self, from: data)["action"] == "status")
        throw ServiceError.node
    }
    let model = Dashboard(root: root, service: client)
    try await model.select(profile)
    #expect(!FileManager.default.fileExists(atPath: folder.path))

    try #require(mkdir(folder.path, 0o700) == 0)
    let state = Data(privateState(profile).utf8)
    try LocalFile.write(state, to: file, replacing: nil)
    await model.refresh()
    let item = try #require(model.localStops.first)
    #expect(model.statusIssue != nil && model.automation.grants.isEmpty)
    #expect(model.localStops.count == 1 && item.target == "example/app" && item.request == .none)
    #expect(!FileManager.default.fileExists(atPath: marker.path))

    let changed = Data(privateState(profile).replacing("example", with: "another").utf8)
    try LocalFile.write(changed, to: file, replacing: state)
    await model.stopLocally(item)
    #expect(model.actionError != nil && !FileManager.default.fileExists(atPath: marker.path))

    try LocalFile.write(state, to: file, replacing: changed)
    await model.stopLocally(item)
    #expect(model.actionError == nil && model.localStops.first?.request == .saved)
    #expect(try Data(contentsOf: marker) == Data("revoked\n".utf8))
    #expect(try Data(contentsOf: file) == state)
    let attributes = try FileManager.default.attributesOfItem(atPath: marker.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "revoked-" + proposal).path))
    await #expect(throws: ServiceError.changed) { try await revocation.request(item, in: profile) }
}

@MainActor @Test func failedDisableOffersLocalStopWithoutTrustingCachedDecisions() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let folder = root.appending(path: "Service")
    try #require(mkdir(folder.path, 0o700) == 0)
    try LocalFile.write(Data(privateState(profile).utf8), to: folder.appending(path: "state.json"), replacing: nil)
    let fixture = Fixture([status, "{}", status, emptyStatus])
    let client = AutomationClient(revocation: LocalRevocation(directory: folder), exchange: fixture.exchange)
    let model = Dashboard(root: root, service: client)
    try await model.select(profile)
    let grant = try #require(model.automation.grants.first)
    let pending = try #require(model.automation.pending.first)
    #expect(model.canDecide(pending) && model.localStops.isEmpty)

    await model.disable(grant)
    let item = try #require(model.localStops.first)
    #expect(item.matches(grant) && model.statusIssue == nil && !model.canDecide(pending))

    await model.stopLocally(item)
    #expect(await fixture.requests.count == 3)
    #expect(model.localStops.first?.request == .saved)

    await model.refresh()
    #expect(model.localStops.isEmpty && model.automation.grants.isEmpty)
}

@Test func localStopsRejectUnsafeStateAndNeverFollowOrReplaceLinks() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    let folder = root.appending(path: "Service")
    let file = folder.appending(path: "state.json")
    let marker = folder.appending(path: "revoked-" + token)
    let revocation = LocalRevocation(directory: folder)
    let state = privateState(profile)
    try #require(mkdir(folder.path, 0o700) == 0)

    for invalid in [
        state.replacing(token, with: token.uppercased()), state.replacing(proposal, with: token),
        state.replacing("example", with: "-invalid"), state.replacing("sample", with: ".."),
        state.replacing("\"app\"", with: "\"../app\""),
        state.replacing("\"app\"", with: "\"app\",\"repo\":\"other\""),
    ] {
        try Data(invalid.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        await #expect(throws: ServiceError.response) { try await revocation.options(in: profile) }
    }

    let bytes = Data(state.utf8)
    try bytes.write(to: file)
    let item = try #require(try await revocation.options(in: profile).first)
    try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: file)
    await #expect(throws: ServiceError.changed) { try await revocation.request(item, in: profile) }
    #expect(try Data(contentsOf: file) == bytes)
    #expect(try await revocation.options(in: profile).first?.request == .present)

    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    await #expect(throws: ProjectError.invalid) { try await revocation.options(in: profile) }

    let linked = root.appending(path: "linked")
    try FileManager.default.moveItem(at: file, to: linked)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: linked.path)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: linked)
    await #expect(throws: POSIXError.self) { try await revocation.options(in: profile) }
}

@MainActor @Test func aBlockedFamilyDoesNotHideOrCancelAnIndependentReview() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let blocked =
        #"{"id":"\#(proposal)","project":"sample","repo":"app","owner":"example","date":1799999999999,"outcome":"blocked","summary":"Fix the build."}"#
    let mixed = status.replacing(#""policy":"review""#, with: #""policy":"review","blocked":"\#(proposal)""#)
        .replacing(report, with: report + "," + blocked)
    let fixture = Fixture([mixed])
    let model = Dashboard(root: root, service: AutomationClient(exchange: fixture.exchange))
    try await model.select(profile)
    let pending = try #require(model.automation.pending.first)

    #expect(model.mark == .issue)
    #expect(model.automation.blocked?.id == proposal)
    #expect(model.canDecide(pending))
}

@Test func decisionsNeedMatchingStatusDetailsAndCurrentProfile() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let fixture = Fixture([status, details, #"{"ok":true}"#, #"{"ok":true}"#])
    let client = AutomationClient(exchange: fixture.exchange)
    let state = try await client.status(in: profile)
    let pending = try #require(state.pending.first)
    let review = try await client.details(profile, report: pending)

    for approve in [false, true] {
        if approve {
            try await client.approve(profile, status: state, details: review)
        } else {
            try await client.skip(profile, status: state, report: pending)
        }

        let data = try #require(await fixture.requests.last)
        #expect(
            try JSONDecoder().decode([String: String].self, from: data) == [
                "action": approve ? "approve" : "skip", "profile": profile.folder.path,
                "id": reportID, "grant": token, "hash": proposal,
            ]
        )
    }

    for stale in [
        status.replacing(token, with: proposal), status.replacing(proposal, with: token),
        status.replacing("\"policy\":\"review\"", with: "\"policy\":\"reports\""),
        status.replacing("\"outcome\":\"review\"", with: "\"outcome\":\"blocked\""),
    ] {
        let changed = try JSONDecoder().decode(AutomationStatus.self, from: Data(stale.utf8))
        await #expect(throws: ServiceError.changed) {
            try await client.approve(profile, status: changed, details: review)
        }
        await #expect(throws: ServiceError.changed) {
            try await client.skip(profile, status: changed, report: pending)
        }
    }

    _ = try profile.saving(Preferences())
    await #expect(throws: ServiceError.changed) {
        try await client.approve(profile, status: state, details: review)
    }
    await #expect(throws: ServiceError.changed) {
        try await client.skip(profile, status: state, report: pending)
    }
}

@Test func unreadableDetailsAllowOnlySkipForTheMatchingProtectedReview() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let damaged = #"{"report":\#(report),"markdown":"Missing changes."}"#
    let fixture = Fixture([status, damaged, #"{"ok":true}"#])
    let client = AutomationClient(exchange: fixture.exchange)
    let state = try await client.status(in: profile)
    let pending = try #require(state.pending.first)

    await #expect(throws: ServiceError.response) { try await client.details(profile, report: pending) }
    let incomplete = try JSONDecoder().decode(ReportDetails.self, from: Data(damaged.utf8))
    await #expect(throws: ServiceError.changed) {
        try await client.approve(profile, status: state, details: incomplete)
    }

    try await client.skip(profile, status: state, report: pending)
    let request = try #require(await fixture.requests.last)
    #expect(try JSONDecoder().decode([String: String].self, from: request)["action"] == "skip")
}

@MainActor @Test func aToolProblemAllowsSkipButNeverApproval() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile")).saving(Preferences(projects: [project]))
    let issue = status.replacing(#""policy":"review""#, with: #""policy":"review","problem":"Check Docker.""#)
    let fixture = Fixture([issue, details, #"{"ok":true}"#])
    let client = AutomationClient(exchange: fixture.exchange)
    let model = Dashboard(root: root, service: client)
    try await model.select(profile)
    let pending = try #require(model.automation.pending.first)
    let review = try await client.details(profile, report: pending)

    #expect(!model.canDecide(pending) && model.canDecide(pending, skipping: true))
    await #expect(throws: ServiceError.changed) {
        try await client.approve(profile, status: model.automation, details: review)
    }

    try await client.skip(profile, status: model.automation, report: pending)
    let request = try #require(await fixture.requests.last)
    #expect(try JSONDecoder().decode([String: String].self, from: request)["action"] == "skip")
}

@Test func serviceRejectsAmbiguousOrIncompleteReplies() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let profile = try Profile.create(at: root.appending(path: "Profile"))
    let state = try JSONDecoder().decode(AutomationStatus.self, from: Data(status.utf8))
    let grant = try #require(state.grants.first)
    let pending = try #require(state.pending.first)

    for reply in [
        #"{"ok":true,"ok":false}"#, #"{"ok":true,"error":"failed"}"#, #"{"ok":false}"#,
        #"{"ok":true}log"#, #"{"ok":true}{"ok":true}"#, #"{"ok":true,}"#,
    ] {
        let client = AutomationClient { _, _ in (Data(reply.utf8), 0) }
        await #expect(throws: ServiceError.response) { try await client.disable(profile, grant: grant) }
    }

    for invalid in [
        details.replacing(proposal, with: token), details.replacing("\"diff\"", with: "\"partial\""),
        #"{"report":\#(report),"markdown":"Missing changes."}"#,
    ] {
        let client = AutomationClient { _, _ in (Data(invalid.utf8), 0) }
        await #expect(throws: ServiceError.response) { try await client.details(profile, report: pending) }
    }

    let wrongAccount = AutomationClient { _, _ in
        (Data(#"{"owner":"example","account":"abcdef012345"}"#.utf8), 0)
    }
    await #expect(throws: ServiceError.response) { try await wrongAccount.identity() }

    let failed = AutomationClient { _, _ in (Data(#"{"ok":true}"#.utf8), 1) }
    await #expect(throws: ServiceError.response) { try await failed.disable(profile, grant: grant) }
}
