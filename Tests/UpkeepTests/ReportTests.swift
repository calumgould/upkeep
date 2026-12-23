import Foundation
import Testing
@testable import Upkeep

private let runner = RunnerInfo(
    owner: "example",
    label: "org.example.maintenance",
    targets: [
        .init(id: "server", minimumFiles: 3, preset: .react, deployment: "Online"),
        .init(id: "client", minimumFiles: 12, preset: .react),
        .init(id: "docs.example", minimumFiles: 1, preset: .react),
        .init(id: "widget", minimumFiles: 2, preset: .expo),
    ]
)

private func report(_ fields: String) throws -> Report {
    try Report.decode(Data("{\"repo\":\"client\",\(fields)}".utf8), runner: runner)
}

@Test func proposalFailureTakesPriorityOverDryRunReview() throws {
    let result = try report(
        #"""
        "live": false, "outcome": "would open PR",
        "changes": [{"name":"react-router","current":"8.4.0","latest":"8.5.5","major":false}],
        "baseline": {"checks":{"passed":["test"],"failed":[],"tests":{"passed":27,"total":27}}},
        "updated": {"checks":{"passed":["lint"],"failed":["test"]}}
        """#
    )

    #expect(result.status == .failed)
    #expect(result.summary == "1 update  ·  Tests failed")
    #expect(result.baseline?.checks.tests?.passed == 27)
    #expect(result.updated?.checks.tests == nil)
    #expect(result.changes?.first?.latest == "8.5.5")
}

@Test func mapsPartialRunnerOutcomes() throws {
    for (outcome, live, expected) in [
        ("would open PR", false, Status.invalid), ("would push", false, .invalid),
        ("opened PR", true, .invalid), ("pushed; check deployment", true, .deployment),
        ("waiting for prerequisites", true, .waiting), ("blocked", false, .blocked),
        ("updates deferred", false, .invalid), ("up to date", true, .invalid),
        ("pushed", false, .unknown), ("not recognised", true, .unknown),
    ] {
        let result = try report("\"live\":\(live),\"outcome\":\"\(outcome)\"")
        #expect(result.status == expected)
    }
}

private let update = #"{"name":"lint","current":"1","latest":"2","major":true}"#
private let suite = String(repeating: "b", count: 64)
private let baseline = #"""
    {"warnings":[],"checks":{"passed":["test"],"failed":[],"warnings":[],
    "tests":{"passed":80,"total":80,"skipped":0,"files":12,"suite":"\#(suite)"}}}
    """#
private let proposal = #"""
    "dependenciesChecked":12,"changes":[\#(update)],"deferred":[],"baseline":\#(baseline),"updated":\#(baseline),
    "unresolved":[],"refresh":[],"review":{"verdict":"approve","reason":"clear"}
    """#
private let publication = #"""
    "live":true,"sha":"\#(String(repeating: "a", count: 40))"
    """#

@Test func emptyAuditNeedsASnapshot() throws {
    let fields = #""live":false,"outcome":"blocked","unresolved":[]"#

    #expect(try report(fields).auditFindings == nil)
    #expect(try report(fields + #","baseline":\#(baseline)"#).auditFindings?.isEmpty == true)
}

@Test func checksEvidenceForCompletedReports() throws {
    let unchanged = #"""
        "live":false,"dependenciesChecked":12,"changes":[],"baseline":\#(baseline),"unresolved":[]
        """#

    #expect(try report(#"\#(unchanged),"deferred":[],"outcome":"up to date""#).status == .current)
    #expect(try report(#"\#(unchanged),"deferred":[\#(update)],"outcome":"updates deferred""#).status == .deferred)
    #expect(try report(#"\#(unchanged),"deferred":[],"outcome":"would push""#).status == .invalid)
    #expect(try report(#"\#(proposal),"live":false,"outcome":"would push","reasons":[]"#).status == .ready)
    #expect(
        try report(#"\#(proposal),"live":false,"outcome":"would open PR","reasons":["Review"]"#).status == .review
    )
}

@Test func rejectsMissingAndContradictoryTestCounts() throws {
    let current = #"""
        "live":false,"dependenciesChecked":12,"changes":[],"deferred":[],"unresolved":[],"outcome":"up to date"
        """#
    let checks = #"""
        "baseline":{"checks":{"passed":["test"],"failed":[]}}
        """#
    let noSuite = checks.replacing("test", with: "check")

    #expect(try report(#"\#(current),\#(checks)"#).status == .invalid)
    #expect(try report(#"\#(current),\#(noSuite)"#).status == .current)

    let ready = #"\#(proposal),"live":false,"outcome":"would push","reasons":[]"#

    for counts in [#""total":79,"skipped":0"#, #""total":80,"skipped":1"#] {
        let inconsistent = ready.replacing(#""total":80,"skipped":0"#, with: counts)

        #expect(try report(inconsistent).status == .invalid)
    }
}

@Test func mainRequiresTheSamePassingSuiteAndIndependentApproval() throws {
    let dry = #"\#(proposal),"live":false,"outcome":"would push","reasons":[]"#
    let live = #"""
        \#(publication),\#(proposal),"outcome":"pushed","deployment":"No release expected","reasons":[]
        """#

    for fields in [dry, live] {
        for candidate in [
            baseline.replacing(suite, with: String(repeating: "c", count: 64)),
            baseline.replacing(#""test""#, with: #""lint""#),
            baseline.replacing(#""files":12,"#, with: ""),
            baseline.replacing(#""skipped":0,"#, with: ""),
        ] {
            let changed = fields.replacing(#""updated":\#(baseline)"#, with: #""updated":\#(candidate)"#)

            #expect(try report(changed).status == .invalid)
        }

        #expect(try report(fields.replacing(#""files":12"#, with: #""files":11"#)).status == .invalid)
        #expect(try report(fields.replacing(suite, with: "")).status == .invalid)
        #expect(try report(fields.replacing("approve", with: "pr")).status == .invalid)
        #expect(try report(fields.replacing("clear", with: "unsafe")).status == .invalid)
    }
}

@Test func warningsShowOnlyKnownChecksAndCodes() {
    #expect(ReportText.warning("YN0066:\(suite)") == "YN0066")
    #expect(ReportText.warning("format:check:warning:\(suite)") == "Formatting")
    #expect(ReportText.warning("refresh:YN0060:\(suite)") == "Indirect updates: YN0060")
    #expect(ReportText.warning(suite) == nil)
}

@Test func missingOrConflictingSecurityResultsCannotGiveTheAllClear() throws {
    let current = #"""
        "live":false,"dependenciesChecked":12,"changes":[],"deferred":[],"baseline":\#(baseline),"outcome":"up to date"
        """#
    let ready = #"\#(proposal),"live":false,"outcome":"would push","reasons":[]"#
    let critical = #"""
        "unresolved":[{"name":"example","severity":"critical","id":1,"versions":["1.0.0"]}]
        """#

    #expect(try report(current).status == .invalid)
    #expect(try report(ready.replacing(#""unresolved":[],"#, with: "")).status == .invalid)
    #expect(try report(ready.replacing(#""unresolved":[]"#, with: critical)).status == .invalid)
    #expect(try report(ready.replacing(#""refresh":[]"#, with: #""refresh":["example"]"#)).status == .invalid)
}

@Test func pushedNeedsDeploymentConfirmation() throws {
    let fields = #"\#(publication),\#(proposal),"outcome":"pushed","reasons":[]"#
    let interrupted = try report(fields)

    #expect(interrupted.status == .deployment)
    #expect(interrupted.status.isProblem)
    #expect(try report(#"\#(fields),"deployment":"No release expected""#).status == .pushed)
}

@Test func onlyAnActiveQuarterCanAwaitDeployment() throws {
    let manager = FileManager.default
    let root = try temporaryFolder()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let quarter = try #require(Schedule.dueQuarter(at: now))
    let live = root.appending(path: quarter)
    try manager.createDirectory(at: live, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }

    let json = #"""
        {"repo":"server","quarter":"\#(quarter)",\#(publication),\#(proposal),"outcome":"pushed","reasons":[]}
        """#
    let file = live.appending(path: "server.json")
    try Data(json.utf8).write(to: file)
    try manager.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    try Data().write(to: live.appending(path: "server.claimed"))

    let active = History.read(at: root, runner: runner, now: now, schedule: .active)

    #expect(active.latest?.isRunning == true)
    #expect(active.latest?.hasProblem == false)
    #expect(
        History.read(at: root, runner: runner, now: now, schedule: .loaded).latest?.rows.first?.status
            == .deployment
    )

    let later = History.read(at: root, runner: runner, now: now.addingTimeInterval(7200), schedule: .active)

    #expect(later.latest?.hasProblem == true)

    try Data(json.replacing("pushed", with: "pushed; check deployment").utf8).write(to: file)
    try manager.setAttributes([.modificationDate: now], ofItemAtPath: file.path)

    #expect(
        History.read(at: root, runner: runner, now: now, schedule: .active).latest?.rows.first?.status
            == .deployment
    )
}

@Test func countsCreatedPullRequestEvenWhenChecksFailed() throws {
    let fields = #"""
        \#(publication),\#(proposal),"outcome":"opened PR","reasons":["Review"],
        "url":"https://github.com/example/client/pull/34"
        """#
    let failed = try report(fields.replacing(#""failed":[]"#, with: #""failed":["lint"]"#))
    let row = ResultRow(id: failed.repo, status: failed.status, report: failed)
    let batch = Batch(id: "2026-Q4", date: .now, live: true, rows: [row])

    #expect(try report(fields).status == .pullRequest)
    #expect(failed.status == .failed)
    #expect(batch.summary == "1 issue · 1 PR created")
}

@Test func onlyOffersCanonicalPublishedLinks() throws {
    let sha = String(repeating: "a", count: 40)
    let prefix = "https://github.com/example/client/"
    let result = try report(
        #"""
        "live":true,"outcome":"opened PR","url":"\#(prefix)pull/34","sha":"\#(sha)"
        """#
    )

    #expect(result.pullRequestURL?.absoluteString == prefix + "pull/34")
    #expect(result.commitURL?.absoluteString == prefix + "commit/" + sha)

    for invalid in [
        "https://github.com@other.test/example/client/pull/34", "file:///tmp/x",
        prefix + "pull/0", prefix + "pull/4?url=x", prefix + "pull/8/../4",
        "https://github.com/example/widget/pull/4", "https://github.com/other/client/pull/34",
    ] {
        let bad = try report(
            #"""
            "live":true,"outcome":"opened PR","url":"\#(invalid)","sha":"\#(sha)/../"
            """#
        )

        #expect(bad.pullRequestURL == nil)
        #expect(bad.commitURL == nil)
    }

    let dry = try report(
        #"""
        "live":false,"outcome":"would open PR","url":"\#(prefix)pull/34","sha":"\#(sha)"
        """#
    )

    #expect(dry.pullRequestURL == nil)
    #expect(dry.commitURL == nil)

    let otherRepo = #"""
        {"repo":"other","live":true,"outcome":"opened PR","sha":"\#(sha)",
        "url":"https://github.com/example/other/pull/1"}
        """#
    let untrusted = try Report.decode(Data(otherRepo.utf8), runner: runner)

    #expect(untrusted.pullRequestURL == nil)
    #expect(untrusted.commitURL == nil)
}

@Test func reportsCannotAuthorizeTheirOwnLinksOrPushes() throws {
    let json = #"""
        {"repo":"client",\#(publication),\#(proposal),"outcome":"pushed","reasons":[],
        "deployment":"No release expected","runner":{"owner":"example","label":"org.example",
        "targets":[{"id":"client","minimumFiles":1}]}}
        """#
    let report = try Report.decode(Data(json.utf8), runner: nil)

    #expect(report.commitURL == nil)
    #expect(report.status == .invalid)
}

@Test func readsMixedHistoryWithoutHidingLiveProblems() throws {
    let manager = FileManager.default
    let root = try temporaryFolder()
    let live = root.appending(path: "2026-Q4")
    let trial = root.appending(path: "trial-1800000000000")

    #expect(!History.read(at: root).unavailable)
    try manager.createDirectory(at: live, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    try manager.createDirectory(at: trial, withIntermediateDirectories: true)
    try manager.createDirectory(at: root.appending(path: "2026-Q5"), withIntermediateDirectories: false)
    try manager.createSymbolicLink(at: root.appending(path: "2026-Q3"), withDestinationURL: live)

    try Data(
        #"{"repo":"client","live":true,"quarter":"2026-Q4","outcome":"blocked","failure":"PR assignment failed"}"#
            .utf8
    )
    .write(to: live.appending(path: "client.json"))
    try Data().write(to: live.appending(path: "client.claimed"))
    try Data().write(to: live.appending(path: "widget.claimed"))
    try manager.setAttributes(
        [.modificationDate: Date(timeIntervalSince1970: 1791000000)],
        ofItemAtPath: live.path
    )

    let file = trial.appending(path: "server.json")
    try Data(#"{"repo":"server","live":false,"outcome":"running"}"#.utf8).write(to: file)
    try Data("{".utf8).write(to: trial.appending(path: "docs.example.json"))
    try manager.createSymbolicLink(at: trial.appending(path: "client.json"), withDestinationURL: file)
    try Data(#"{"repo":"wrong","live":false,"outcome":"up to date"}"#.utf8)
        .write(to: trial.appending(path: "widget.json"))

    let history = History.read(at: root, runner: runner)
    #expect(history.runs.map(\.id) == [trial.lastPathComponent, "2026-Q4"])
    #expect(history.latest?.rows.first { $0.id == "server" }?.status == .running)
    #expect(history.latest?.rows.filter { $0.status == .unreadable }.count == 3)
    let blocked = try #require(history.liveAlert?.rows.first { $0.id == "client" })
    #expect(blocked.status == .unknown)
    #expect(blocked.summary.contains("Check GitHub"))
    #expect(blocked.report?.failure == "PR assignment failed")
    #expect(history.liveAlert?.rows.first { $0.id == "widget" }?.status == .unknown)
    #expect(history.liveAlert?.incomplete == true)

    let later = History.read(at: root, runner: runner, now: Date.now.addingTimeInterval(7300))
    #expect(later.latest?.rows.first { $0.id == "server" }?.status == .stale)
}

@Test func rejectsOversizedCheckListsBeforeReview() throws {
    let manager = FileManager.default
    let root = try temporaryFolder()
    let trial = root.appending(path: "trial-1800000000000")
    try manager.createDirectory(at: trial, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }

    let checks = (1...65).map { "\"check\($0)\"" }.joined(separator: ",")
    let json = #"""
        {"repo":"client","live":false,"outcome":"running","updated":{"checks":{"passed":[],"failed":[\#(checks)]}}}
        """#
    try Data(json.utf8).write(to: trial.appending(path: "client.json"))

    let row = try #require(History.read(at: root, linked: ["client"]).latest?.rows.first)
    #expect(row.status == .unreadable)
    #expect(row.report == nil)
}
