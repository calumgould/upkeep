import Foundation

enum ProjectCheckError: String, Error {
    case unavailable = "The check didn’t start. Check the profile, schedule and runner."
    case response = "Upkeep didn’t receive a valid report. Check the runner and Docker."
    case save = "Upkeep couldn’t save the report. Check the profile’s local reports folder."
}

struct ProjectReport {
    let report: Report
    var status: Status { report.status }

    private init(report: Report, status: Status) {
        var checked = report
        checked.projectStatus = status
        self.report = checked
    }

    static func validate(_ data: Data, repo: String, preset: Preset? = nil, exit: Int32? = nil) throws -> Self {
        guard data.count < 4_194_304, Project.validRepository(repo),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            object.keys.allSatisfy(fields.contains), uniqueKeys(in: data, object: object),
            var report = try? Report.decode(data, runner: nil), report.repo == repo,
            let kind = report.preset, kind != .local, preset == nil || kind == preset,
            !report.hasPublicationFields, !report.hasOversizedChecks, safeDetails(report)
        else { throw ProjectCheckError.response }

        if report.outcome == "blocked" {
            guard exit == nil || exit == 1, let failure = report.failure, !failure.isEmpty else {
                throw ProjectCheckError.response
            }

            report.failure =
                report.review?.verdict == "block"
                ? "Independent review flagged unsafe content." : safeFailure(failure)
            return Self(report: report, status: .blocked)
        }

        guard exit == nil || exit == 0, report.failure == nil, let status = completedStatus(report) else {
            throw ProjectCheckError.response
        }

        return Self(report: report, status: status)
    }

    private static let fields: Set<String> = [
        "repo", "preset", "live", "outcome", "failure", "base", "hash", "lock", "baseline", "updated",
        "changes", "deferred", "refresh", "dependenciesChecked", "unresolved", "review", "reasons",
    ]

    // JSON decoders can disagree about which value wins when a key occurs twice.
    private static func uniqueKeys(in data: Data, object: [String: Any]) -> Bool {
        var expected = 0
        var pending: [Any] = [object]

        while let item = pending.popLast() {
            if let values = item as? [String: Any] {
                expected += values.count
                pending.append(contentsOf: values.values)
            } else if let values = item as? [Any] {
                pending.append(contentsOf: values)
            }
        }

        var quoted = false
        var escaped = false

        for byte in data {
            if escaped {
                escaped = false
            } else if byte == UInt8(ascii: "\\") {
                escaped = true
            } else if byte == UInt8(ascii: "\"") {
                quoted.toggle()
            } else if byte == UInt8(ascii: ":") && !quoted {
                expected -= 1
            }
        }

        return expected == 0
    }

    private static func completedStatus(_ report: Report) -> Status? {
        guard let baseline = report.baseline, let total = report.dependenciesChecked, total > 0,
            let changes = report.changes, let deferred = report.deferred, let unresolved = report.unresolved
        else { return nil }

        let failed = baseline.checks.hasFailures || report.updated?.checks.hasFailures == true
        let reasons = report.reasons ?? []

        guard let updated = report.updated else {
            guard changes.isEmpty, report.review == nil else { return nil }

            if report.outcome == "review", !reasons.isEmpty, failed || !unresolved.isEmpty {
                return failed ? .failed : .review
            }

            guard !failed, unresolved.isEmpty, reasons.isEmpty else { return nil }

            if report.outcome == "up to date", deferred.isEmpty { return .current }

            if report.outcome == "updates deferred", !deferred.isEmpty { return .deferred }

            return nil
        }

        guard !changes.isEmpty || report.refresh?.isEmpty == false, let review = report.review,
            review.approved || review.verdict == "pr"
        else { return nil }

        if report.outcome == "review", !reasons.isEmpty { return failed ? .failed : .review }

        guard report.outcome == "checked", !failed, review.approved, report.reasons?.isEmpty == true,
            report.refresh?.isEmpty == true, updated.warningCount == 0,
            unresolved.allSatisfy({ ["low", "moderate"].contains($0.severity) }),
            updated.checks.matchesSuite(in: baseline.checks, minimumFiles: 1)
        else { return nil }

        return .checked
    }

    private static func safeDetails(_ report: Report) -> Bool {
        for snapshot in [report.baseline, report.updated].compactMap({ $0 }) {
            let checks = snapshot.checks
            let names = checks.passed + checks.failed
            let warnings = (snapshot.warnings ?? []) + (checks.warnings ?? [])
            let expo = ["offline Expo compatibility", "live Expo SDK 57 compatibility"]

            if report.preset == .expo && !expo.allSatisfy(names.contains) { return false }

            if report.preset == .react && expo.contains(where: names.contains) { return false }

            guard checks.passed.contains("immutable install"), names.count > 1, names.count == Set(names).count,
                names.allSatisfy({ ReportText.checkName($0) != $0 }),
                checks.tests == nil || (checks.passed.contains("test") && !checks.hasInvalidTestCounts),
                checks.tests?.suite.map({ $0.wholeMatch(of: /[a-f0-9]{64}/) != nil }) != false,
                warnings.allSatisfy({ warning in
                    guard let match = warning.wholeMatch(of: /(?:(.+):)?(YN[0-9]{4}|warning):[a-f0-9]{64}/) else {
                        return false
                    }

                    return match.1.map { ReportText.checkName(String($0)) != $0 } ?? true
                })
            else { return false }
        }

        let packages = /(?:@[a-zA-Z0-9._-]+\/)?[a-zA-Z0-9._-]+/
        let version = /[a-zA-Z0-9.+_-]+/

        for item in (report.changes ?? []) + (report.deferred ?? []) {
            guard item.name.wholeMatch(of: packages) != nil, item.current.wholeMatch(of: version) != nil,
                item.latest.wholeMatch(of: version) != nil,
                item.path.map({ $0.wholeMatch(of: /(?:[A-Za-z0-9._-]+\/)*package\.json/) != nil }) != false,
                item.reason.map({ ReportText.deferral($0) != $0 }) != false
            else { return false }
        }

        for finding in report.unresolved ?? [] {
            guard finding.name.wholeMatch(of: packages) != nil, !finding.versions.isEmpty,
                finding.versions.allSatisfy({ $0.wholeMatch(of: version) != nil }),
                ["low", "moderate", "high", "critical"].contains(finding.severity)
            else { return false }
        }

        if report.review?.verdict == "block" {
            guard report.outcome == "blocked", report.review?.reason == "unsafe" else { return false }
        } else if let review = report.review, !review.approved {
            guard review.verdict == "pr", let reason = review.reason,
                ["coverage", "compatibility", "security", "validation", "uncertain"].contains(reason)
            else { return false }
        }

        return (report.refresh ?? []).allSatisfy { $0.wholeMatch(of: packages) != nil }
            && (report.reasons ?? []).allSatisfy(ReportText.knownReason)
    }

    private static func safeFailure(_ failure: String) -> String {
        switch failure {
        case "Unexpected workspaces", "Unreviewed dependency controls", "Non-registry dependency",
            "Use a standalone app with a plain manifest and public npm dependencies.":
            "Use a standalone app with a plain manifest and public npm dependencies."
        case "Expected .nvmrc, package.json and yarn.lock", "Expected a supported Node 24 or 26 pin",
            "Expected a supported Yarn 4.18.1 or 4.19.0 pin", "Set nodeLinker: node-modules in .yarnrc.yml",
            "No supported project checks", "Missing project check result",
            "Incomplete Expo compatibility metadata",
            "Expected a standalone app on Expo SDK 57", "The repository does not match this React or Expo preset",
            "Expected local Docker Desktop", "Offline immutable install failed", "Personal Codex account changed",
            "Expected the exact personal repository with main as its default branch",
            "Unsupported Yarn configuration. Use public npm and no plugins.",
            "Additional checks flagged unsafe content":
            failure
        default: "Check repository access, supported project settings and the runner."
        }
    }
}

extension Profile {
    var localReports: URL { folder.appending(path: "reports", directoryHint: .isDirectory) }

    func saveProjectReport(_ result: ProjectReport) throws -> String {
        let name = "project-\(Int64(Date.now.timeIntervalSince1970 * 1000))"
        let file = localReports.appending(path: name).appending(path: result.report.repo + ".json")

        do {
            let data = try JSONEncoder().encode(result.report)
            let directory = try LocalFile.directory(localReports)

            guard data.count < 4_194_304, mkdirat(directory.fileDescriptor, name, 0o700) == 0 else {
                throw ProjectCheckError.save
            }

            try LocalFile.write(data, to: file, replacing: nil)
            return name
        } catch {
            throw ProjectCheckError.save
        }
    }
}
