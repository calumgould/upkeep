import Foundation

struct ResultRow: Identifiable {
    let project: Project
    let status: Status
    var report: Report?
    var file: URL?

    var id: String { project.id }

    var summary: String {
        switch status {
        case .missing: return "No results in this run"
        case .invalid: return "Check the report in Finder"
        case .unknown:
            return report?.live == false
                ? "Check the run before you retry" : "Check GitHub to see what was published"
        case .deployment: return "Pushed · check deployment on GitHub"
        case .stale: return "No progress for over two hours"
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
    var isRunning: Bool { rows.contains { $0.status == .running } }
    var needsAttention: Bool {
        hasProblem || isRunning || rows.contains { [.waiting, .pullRequest, .review].contains($0.status) }
            || incomplete
    }

    var incomplete: Bool {
        rows.contains { $0.status == .missing && Maintenance.targets.contains($0.id) }
    }

    var summary: String {
        let problems = rows.filter { $0.status.isProblem }.count
        let reviews = rows.filter { live ? $0.report?.pullRequestURL != nil : $0.status == .review }.count
        let waiting = rows.filter { $0.status == .waiting }.count
        var parts: [String] = []

        if isRunning { parts.append("Running") }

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
