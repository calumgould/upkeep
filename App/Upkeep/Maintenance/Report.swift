import Foundation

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

    var hasProposedChanges: Bool { outcome == .preview && summary == "Changes proposed" }

    var title: String {
        if hasProposedChanges { return summary }

        return switch (outcome, summary) {
        case (.blocked, _): "Preview failed"
        case (.preview, "No changes found"), (.preview, "No changes made"): "No changes made"
        default: outcome.title
        }
    }

    var timestamp: Date { Date(timeIntervalSince1970: Double(date) / 1000) }

    static func validID(_ id: String) -> Bool { id.wholeMatch(of: /[a-f0-9]{64}/) != nil }

    var valid: Bool {
        Self.validID(id) && Project.validID(project) && validOwner(owner)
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
