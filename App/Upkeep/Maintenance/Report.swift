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

    var title: String {
        switch (outcome, summary) {
        case (.blocked, _): "Preview failed"
        case (.preview, "Changes proposed"): summary
        case (.preview, "No changes found"), (.preview, "No changes made"): "No changes made"
        default: outcome.title
        }
    }

    var timestamp: Date { Date(timeIntervalSince1970: Double(date) / 1000) }

    var valid: Bool {
        id.wholeMatch(of: /[a-f0-9]{64}/) != nil && Project.validID(project) && validOwner(owner)
            && Project.validRepository(repo) && (1...253_402_300_799_999).contains(date) && validText(summary)
    }
}

struct ReportDetails: Codable {
    let report: ReportSummary
    let markdown: String
    let diff: String?
}

func validOwner(_ value: String) -> Bool {
    value.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9-]{0,38}/) != nil && !value.hasSuffix("-") && !value.contains("--")
}

func validText(_ value: String) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !value.unicodeScalars.contains { $0.properties.isBidiControl || $0.value == 0 }
}
