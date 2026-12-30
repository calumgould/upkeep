import Foundation

enum ValidationStatus: String, Codable {
    case notValidated, failed, passed

    var title: String {
        switch self {
        case .notValidated: "Not validated"
        case .failed: "Validation failed"
        case .passed: "Validation passed"
        }
    }
}

struct ValidationResult: Codable {
    enum Step: String, Codable { case skipped, failed, passed }
    enum Manager: String, Codable { case npm, yarn, pnpm }
    struct Check: Codable {
        let name: String
        let status: Step
    }

    let baseSHA: String
    let status: ValidationStatus
    let manager: Manager?
    let install: Step
    let checks: [Check]
    let reason: String?

    var valid: Bool {
        guard baseSHA.wholeMatch(of: /[a-f0-9]{40}/) != nil, checks.count <= 20,
            checks.allSatisfy({ $0.name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9:._-]{0,63}/) != nil }),
            Set(checks.map(\.name)).count == checks.count
        else { return false }

        if status != .passed { return reason.map(validText) == true }

        return manager != nil && install == .passed && !checks.isEmpty
            && checks.allSatisfy { $0.status == .passed }
            && reason == nil
    }
}

struct ReportSummary: Codable, Hashable, Identifiable {
    enum Outcome: String, Codable {
        case blocked, preview, archived

        var title: String {
            switch self {
            case .preview: "Preview"
            case .blocked: "Blocked"
            case .archived: "Archived"
            }
        }
    }

    let id: String
    let project: String
    let owner: String
    let repo: String
    let date: Int64
    let outcome: Outcome
    let summary: String
    var validationStatus: ValidationStatus?
    var runMode: RunMode?
    var delivery: Delivery?

    var effectiveRunMode: RunMode { runMode ?? .manualReview }
    var isReviewRun: Bool { outcome != .archived && effectiveRunMode != .reportOnly }

    var validationTitle: String { (validationStatus ?? .notValidated).title }

    var hasProposedChanges: Bool { outcome == .preview && summary == "Changes proposed" }

    var displaySummary: String {
        if let delivery { return delivery.title }

        return hasProposedChanges && effectiveRunMode == .reportOnly ? "Diff saved" : summary
    }

    var title: String {
        if hasProposedChanges { return displaySummary }

        return switch (outcome, summary) {
        case (.blocked, "Run skipped"): "Run skipped"
        case (.blocked, _): runMode == nil ? "Preview failed" : "Run failed"
        case (.preview, "No changes found"), (.preview, "No changes made"): "No changes made"
        default: outcome.title
        }
    }

    var notificationSummary: String {
        if let delivery { return delivery.title }
        if outcome == .blocked { return title }
        if !hasProposedChanges { return "No changes made" }
        if validationStatus == .failed { return "Validation failed" }
        if validationStatus != .passed { return "Changes not validated" }

        return effectiveRunMode == .reportOnly ? "Validated diff saved" : "Changes ready for review"
    }

    var timestamp: Date { Date(timeIntervalSince1970: Double(date) / 1000) }

    static func validID(_ id: String) -> Bool { id.wholeMatch(of: /[a-f0-9]{64}/) != nil }

    var valid: Bool {
        (delivery == nil || (isReviewRun && hasProposedChanges && delivery?.valid == true))
            && (validationStatus == nil || hasProposedChanges) && Self.validID(id) && Project.validID(project)
            && validOwner(owner)
            && Project.validRepository(repo) && (1...253_402_300_799_999).contains(date) && validText(summary)
    }
}

struct ReportDetails: Codable {
    enum File: String {
        case report = "report.md"
        case diff = "change.diff"
    }

    let report: ReportSummary
    let markdown: String
    let diff: String?
    var validation: ValidationResult?
    var patchSHA256: String?

    func filesForEditor(in profile: Profile) -> [URL]? {
        guard let markdown = savedFile(.report, in: profile) else { return nil }

        guard diff != nil else { return [markdown] }

        guard let patch = savedFile(.diff, in: profile) else { return nil }

        return [markdown, patch]
    }

    func savedFile(_ item: File, in profile: Profile) -> URL? {
        guard report.valid, item != .diff || diff != nil else { return nil }

        let prefix = report.outcome == .archived ? "maintenance" : "preview"
        let folder = profile.reports.appending(path: "\(prefix)-\(report.id)", directoryHint: .isDirectory)
        let file = folder.appending(path: item.rawValue, directoryHint: .notDirectory)

        guard LocalFile.isRegular(file),
            (try? file.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == false
        else { return nil }

        return file
    }
}

func validOwner(_ value: String) -> Bool {
    value.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9-]{0,38}/) != nil && !value.hasSuffix("-") && !value.contains("--")
}

func validText(_ value: String) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !value.unicodeScalars.contains { $0.properties.isBidiControl || $0.value == 0 }
}
