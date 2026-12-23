import Foundation

enum Status: String {
    case review = "Review"
    case failed = "Failed"
    case blocked = "Blocked"
    case waiting = "Waiting"
    case running = "Running"
    case stale = "Interrupted"
    case unknown = "Check run"
    case invalid = "Unreadable"
    case missing = "No report"
    case current = "Current"
    case deferred = "Deferred"
    case ready = "Ready"
    case pushed = "Pushed"
    case pullRequest = "PR created"
    case deployment = "Deployment"

    var isProblem: Bool {
        switch self {
        case .failed, .blocked, .stale, .unknown, .invalid, .deployment: true
        default: false
        }
    }
}

struct Report: Decodable {
    struct Update: Decodable {
        let name: String
        let current: String
        let latest: String
        let major: Bool
        let path: String?
        let reason: String?
    }

    struct Finding: Decodable {
        let name: String
        let severity: String
        let id: Int
        let versions: [String]
    }

    struct Snapshot: Decodable {
        struct Checks: Decodable {
            struct Tests: Decodable {
                let passed: Int
                let total: Int
                let skipped: Int?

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

            var testSummary: String {
                if failed.contains("test") { return "Tests failed" }

                if hasInvalidTestCounts { return "Check test counts" }

                return tests?.summary ?? "No test suite"
            }
        }

        let checks: Checks
        let warnings: [String]?

        var warningCount: Int { (warnings?.count ?? 0) + (checks.warnings?.count ?? 0) }
    }

    let repo: String
    let live: Bool
    let quarter: String?
    let outcome: String
    let failure: String?
    let reasons: [String]?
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

    var hasOversizedChecks: Bool {
        [baseline, updated].compactMap { $0?.checks }.contains { $0.passed.count + $0.failed.count > 64 }
    }

    private var deploymentConfirmed: Bool {
        switch repo {
        case "canasta-stats": deployment == "Production workflow succeeded"
        case "calumgould.com": deployment == "All Vercel checks succeeded"
        default: deployment == "No release expected"
        }
    }

    var status: Status {
        switch outcome {
        case "pushed" where live && !deploymentConfirmed: return .deployment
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
            guard changes.isEmpty, unresolved?.isEmpty == true, deferred.isEmpty == (result == .current) else {
                return .invalid
            }

            return result
        }

        guard let updated, !updated.checks.passed.isEmpty, let reasons,
            !changes.isEmpty || refresh?.isEmpty == false
        else { return .invalid }

        if result == .review || result == .pullRequest {
            guard !reasons.isEmpty, !live || (pullRequestURL != nil && commitURL != nil) else { return .invalid }

            return result
        }

        guard let unresolved, let refresh else { return .unknown }

        guard reasons.isEmpty, refresh.isEmpty, updated.warningCount == 0,
            unresolved.allSatisfy({ ["low", "moderate"].contains($0.severity) }),
            let tests = baseline.checks.tests, tests.passed > 0,
            updated.checks.tests?.passed == tests.passed, !live || commitURL != nil
        else { return .invalid }

        return result
    }

    private var testSummary: String? {
        if updated?.checks.hasFailures == true {
            return updated?.checks.failed.contains("test") == true ? "Tests failed" : "Check failed"
        }

        if baseline?.checks.hasFailures == true {
            return "Baseline failed"
        }

        if let snapshot = updated ?? baseline {
            if snapshot.checks.hasInvalidTestCounts { return "Check test counts" }

            if let tests = snapshot.checks.tests {
                return tests.passed == 1 ? "1 test" : "\(tests.passed) tests"
            }

            return "No test suite"
        }

        return nil
    }

    var summary: String {
        if let failure { return failure }

        guard let changes else { return outcome.capitalized }

        let updates = changes.count == 1 ? "1 update" : "\(changes.count) updates"
        return [updates, testSummary].compactMap { $0 }.joined(separator: "  ·  ")
    }

    var pullRequestURL: URL? {
        let prefix = "https://github.com/calumgould/\(repo)/pull/"

        guard live, outcome == "opened PR", let url, url.hasPrefix(prefix),
            let number = Int(url.dropFirst(prefix.count)), number > 0, url == "\(prefix)\(number)"
        else {
            return nil
        }

        return URL(string: url)
    }

    var commitURL: URL? {
        guard live, ["pushed", "pushed; check deployment", "opened PR"].contains(outcome),
            let sha, sha.wholeMatch(of: /[a-f0-9]{40}/) != nil
        else { return nil }

        return URL(string: "https://github.com/calumgould/\(repo)/commit/\(sha)")
    }
}
