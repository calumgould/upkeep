import Foundation

enum ReviewDestination: String, Codable, Identifiable {
    case local, pullRequest

    var id: Self { self }
    var title: String { self == .local ? "Apply Locally" : "Open Pull Request" }
}

struct Delivery: Hashable, Codable {
    enum State: String, Codable { case pending, failed, applied, opened, merged, pushed }

    let state: State
    var number: Int?
    var message: String?
    var sha: String?

    var completed: Bool { state != .failed && state != .pending }
    var valid: Bool {
        switch state {
        case .opened: (number ?? 0) > 0
        case .applied: true
        case .failed, .pending: message.map(validText) == true && (number ?? 1) > 0
        case .merged, .pushed:
            sha?.wholeMatch(of: /[a-f0-9]{40}/) != nil && (state == .merged ? (number ?? 0) > 0 : number == nil)
        }
    }

    var title: String {
        switch state {
        case .applied: "Applied locally"
        case .opened: "Pull request #\(number ?? 0)"
        case .merged: "Merged PR #\(number ?? 0)"
        case .pushed: "Pushed to main"
        case .pending: "Check outcome"
        case .failed: "Action failed"
        }
    }
}

struct PreparedReview: Decodable {
    struct Plan: Decodable {
        struct Change: Decodable {
            let path: String
            let kind: String
        }

        let id: String
        let project: String
        let owner: String
        let repo: String
        let baseSHA: String
        let patchSHA256: String
        let destination: ReviewDestination
        let checkout: String?
        let branch: String
        let title: String
        let changes: [Change]
        let validation: ValidationResult
    }

    let plan: Plan
    let confirmation: String

    func matches(_ details: ReportDetails, destination: ReviewDestination, project: Project) -> Bool {
        let report = details.report
        return plan.id == report.id && plan.project == project.id && plan.owner == report.owner
            && plan.repo == report.repo && plan.destination == destination
            && plan.checkout == (destination == .local ? project.path : nil)
            && plan.baseSHA == details.validation?.baseSHA && plan.patchSHA256 == details.patchSHA256
            && plan.validation.baseSHA == plan.baseSHA && plan.validation.valid
            && plan.validation.status == .passed
            && !plan.changes.isEmpty && plan.changes.allSatisfy { validText($0.path) }
            && ReportSummary.validID(confirmation)
    }
}
