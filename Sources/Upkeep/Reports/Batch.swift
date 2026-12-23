import Foundation

struct ResultRow: Identifiable {
    let id: String
    let status: Status
    var report: Report?
    var file: URL?

    var priority: Int {
        if status.isProblem { return 0 }

        switch status {
        case .review, .pullRequest, .waiting, .running, .deploying: return 1
        case .missing: return 3
        default: return 2
        }
    }

    var summary: String {
        switch status {
        case .missing: return "No results in this run"
        case .unreadable: return file == nil ? "Can’t read the report" : "Check the report in Finder"
        case .invalid: return "Missing or conflicting results"
        case .unknown:
            return report?.live == false ? "Check the run before you retry" : "Check GitHub before any retry"
        case .deploying: return "Awaiting deployment result"
        case .deployment: return "Check deployment on GitHub"
        case .stale: return "No report update for over two hours"
        case .waiting: return report?.failure ?? "Waiting for Docker or GitHub"
        default: return report?.summary ?? "No details"
        }
    }
}

struct Batch: Identifiable {
    let id: String
    let date: Date
    let live: Bool
    let rows: [ResultRow]

    var mode: String { live ? "Live" : "Dry run" }
    var hasProblem: Bool { rows.contains { $0.status.isProblem } }
    var isRunning: Bool { rows.contains { $0.status == .running || $0.status == .deploying } }
    var needsAttention: Bool {
        hasProblem || isRunning || rows.contains { [.waiting, .pullRequest, .review].contains($0.status) }
            || incomplete
    }

    var incomplete: Bool {
        rows.contains { $0.status == .missing && Maintenance.targets.contains($0.id) }
    }

    var summary: String {
        let blocked = rows.filter { $0.status == .blocked }.count
        let problems = rows.filter { $0.status.isProblem }.count - blocked
        let reviews = rows.filter { live ? $0.report?.pullRequestURL != nil : $0.status == .review }.count
        let waiting = rows.filter { $0.status == .waiting }.count
        var parts: [String] = []

        if rows.contains(where: { $0.status == .deploying }) {
            parts.append("Checking deployment")
        } else if isRunning {
            parts.append("Running")
        }

        if blocked > 0 { parts.append("\(blocked) blocked") }

        if problems > 0 { parts.append(problems == 1 ? "1 issue" : "\(problems) issues") }

        if reviews > 0 {
            let published = reviews == 1 ? "1 PR created" : "\(reviews) PRs created"
            parts.append(live ? published : "\(reviews) to review")
        }

        if waiting > 0 { parts.append("\(waiting) waiting") }

        if incomplete && !isRunning { parts.append("Incomplete") }

        return parts.isEmpty ? "No action needed" : parts.joined(separator: " · ")
    }
}
