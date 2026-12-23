import Foundation

enum Status: String {
    case review = "Review"
    case failed = "Failed"
    case blocked = "Blocked"
    case waiting = "Waiting"
    case running = "Running"
    case stale = "Interrupted"
    case unknown = "Check run"
    case unreadable = "Unreadable"
    case invalid = "Incomplete"
    case missing = "No report"
    case current = "Current"
    case deferred = "Deferred"
    case ready = "Ready"
    case checked = "Checked"
    case pushed = "Pushed"
    case pullRequest = "PR created"
    case deploying = "Checking"
    case deployment = "Deployment"

    var isProblem: Bool {
        switch self {
        case .failed, .blocked, .stale, .unknown, .unreadable, .invalid, .deployment: true
        default: false
        }
    }
}

struct Report: Codable {
    struct Update: Codable {
        let name: String
        let current: String
        let latest: String
        let major: Bool
        let path: String?
        let reason: String?
    }

    struct Finding: Codable {
        let name: String
        let severity: String
        let id: Int
        let versions: [String]
    }

    struct Review: Codable {
        let verdict: String?
        let reason: String?

        var approved: Bool { verdict == "approve" && reason == "clear" }
    }

    struct Snapshot: Codable {
        struct Checks: Codable {
            struct Tests: Codable {
                let passed: Int
                let total: Int
                let skipped: Int?
                let files: Int?
                let suite: String?

                var summary: String {
                    var text = "\(passed)/\(total) passed"

                    if let skipped, skipped > 0 {
                        text += " · \(skipped) skipped"
                    }

                    return text
                }
            }

            let passed: [String]
            let failed: [String]
            let warnings: [String]?
            let tests: Tests?

            var hasInvalidTestCounts: Bool {
                guard let tests else { return passed.contains("test") }

                guard tests.total > 0, (0...tests.total).contains(tests.passed) else { return true }

                if let skipped = tests.skipped {
                    return skipped != tests.total - tests.passed
                }

                return false
            }

            var hasFailures: Bool {
                !failed.isEmpty || tests.map { $0.passed < $0.total } == true
            }

            func matchesSuite(in baseline: Checks, minimumFiles: Int) -> Bool {
                guard passed.contains("test"), baseline.passed.contains("test"),
                    let before = baseline.tests, let tests, tests.passed == before.passed,
                    tests.skipped == 0, before.skipped == 0,
                    let files = tests.files, files > 0, files >= minimumFiles, before.files == files,
                    let suite = tests.suite, suite.wholeMatch(of: /[a-f0-9]{64}/) != nil
                else { return false }

                return before.suite == suite
            }

            func testSummary(single: Bool) -> String {
                if failed.contains("test") { return "Tests failed" }

                if single && tests == nil && passed.contains("test") { return "Test script passed" }

                if hasInvalidTestCounts { return "Check test counts" }

                return tests?.summary ?? "No test results recorded"
            }
        }

        let checks: Checks
        let warnings: [String]?

        var warningCount: Int { (warnings?.count ?? 0) + (checks.warnings?.count ?? 0) }
    }

    let repo: String
    let live: Bool
    let quarter: String?
    let preset: Preset?
    let outcome: String
    var failure: String?
    let reasons: [String]?
    let review: Review?
    let deployment: String?
    let changes: [Update]?
    let refresh: [String]?
    let deferred: [Update]?
    let dependenciesChecked: Int?
    let baseline: Snapshot?
    let updated: Snapshot?
    let unresolved: [Finding]?
    private let url: String?
    private let sha: String?

    var auditFindings: [Finding]? {
        if baseline == nil && updated == nil && unresolved?.isEmpty == true { return nil }

        return unresolved
    }

    var hasOversizedChecks: Bool {
        [baseline, updated].compactMap { $0?.checks }.contains { $0.passed.count + $0.failed.count > 64 }
    }

    private enum CodingKeys: String, CodingKey {
        case repo, live, quarter, outcome, failure, reasons, review, deployment, changes, refresh, deferred
        case dependenciesChecked, baseline, updated, unresolved, url, sha, preset
    }

    // Reports must not supply their own approval rules or GitHub owner.
    private var runner: RunnerInfo?
    var target: RunnerInfo.Target? { runner?.targets.first { $0.id == repo } }

    static func decode(_ data: Data, runner: RunnerInfo?) throws -> Self {
        var report = try JSONDecoder().decode(Self.self, from: data)
        report.runner = runner
        return report
    }

    var projectStatus: Status?
    var single: Bool { projectStatus != nil }
    var hasPublicationFields: Bool { live || quarter != nil || url != nil || sha != nil || deployment != nil }

    var status: Status {
        if let projectStatus { return projectStatus }

        if let preset, let target, preset != target.preset { return .invalid }

        switch outcome {
        case "pushed; check deployment": return live ? .deployment : .invalid
        case "waiting for prerequisites": return live ? .waiting : .invalid
        case "blocked": return .blocked
        case "running": return .running
        default: break
        }

        if failure != nil || updated?.checks.hasFailures == true || baseline?.checks.hasFailures == true {
            return .failed
        }

        if baseline?.checks.hasInvalidTestCounts == true || updated?.checks.hasInvalidTestCounts == true {
            return .invalid
        }

        if let review, !review.approved && review.verdict != "pr" { return .invalid }

        let result: Status

        switch (live, outcome) {
        case (false, "would open PR"): result = .review
        case (false, "would push"): result = .ready
        case (true, "opened PR"): result = .pullRequest
        case (true, "pushed"): result = .pushed
        case (_, "updates deferred"): result = .deferred
        case (_, "up to date"): result = .current
        default: return .unknown
        }

        guard let baseline, !baseline.checks.passed.isEmpty, let dependenciesChecked, dependenciesChecked > 0,
            let changes, let deferred
        else { return .invalid }

        if result == .deferred || result == .current {
            guard review == nil, changes.isEmpty, unresolved?.isEmpty == true,
                deferred.isEmpty == (result == .current)
            else { return .invalid }

            return result
        }

        guard let updated, !updated.checks.passed.isEmpty, let reasons,
            !changes.isEmpty || refresh?.isEmpty == false
        else { return .invalid }

        if result == .review || result == .pullRequest {
            guard !reasons.isEmpty, !live || (pullRequestURL != nil && commitURL != nil) else { return .invalid }

            return result
        }

        guard let target, review?.approved == true, reasons.isEmpty,
            refresh?.isEmpty == true, updated.warningCount == 0,
            unresolved?.allSatisfy({ ["low", "moderate"].contains($0.severity) }) == true,
            updated.checks.matchesSuite(in: baseline.checks, minimumFiles: target.minimumFiles),
            !live || commitURL != nil
        else { return .invalid }

        return live && deployment != (target.deployment ?? "No release expected") ? .deployment : result
    }

    private var testSummary: String? {
        if updated?.checks.hasFailures == true {
            return updated?.checks.failed.contains("test") == true ? "Tests failed" : "Check failed"
        }

        if baseline?.checks.hasFailures == true {
            return "Baseline failed"
        }

        if let snapshot = updated ?? baseline {
            if single && snapshot.checks.tests == nil && snapshot.checks.passed.contains("test") {
                return "Test script passed"
            }

            if snapshot.checks.hasInvalidTestCounts { return "Check test counts" }

            if let tests = snapshot.checks.tests {
                return tests.passed == 1 ? "1 test" : "\(tests.passed) tests"
            }

            return "No test results"
        }

        return nil
    }

    var decision: String {
        switch outcome {
        case "would open PR": "Would open a pull request"
        case "would push": "Would push to main"
        case "opened PR": "Opened a pull request"
        case "waiting for prerequisites": "Waiting for Docker or GitHub"
        case "pushed": "Pushed to main"
        default: outcome.prefix(1).uppercased() + outcome.dropFirst()
        }
    }

    var summary: String {
        if let failure { return failure }

        guard let changes else { return decision }

        let updates = changes.count == 1 ? "1 update" : "\(changes.count) updates"
        return [updates, testSummary].compactMap { $0 }.joined(separator: "  ·  ")
    }

    var pullRequestURL: URL? {
        guard live, target != nil, let runner else { return nil }

        let prefix = "https://github.com/\(runner.owner)/\(repo)/pull/"

        guard outcome == "opened PR", let url, url.hasPrefix(prefix),
            let number = Int(url.dropFirst(prefix.count)), number > 0, url == "\(prefix)\(number)"
        else {
            return nil
        }

        return URL(string: url)
    }

    var commitURL: URL? {
        guard live, target != nil, let runner,
            ["pushed", "pushed; check deployment", "opened PR"].contains(outcome),
            let sha, sha.wholeMatch(of: /[a-f0-9]{40}/) != nil
        else { return nil }

        return URL(string: "https://github.com/\(runner.owner)/\(repo)/commit/\(sha)")
    }
}
