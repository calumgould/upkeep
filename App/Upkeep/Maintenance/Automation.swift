import Foundation

enum Frequency: String, Codable, CaseIterable {
    case weekly, monthly, quarterly

    var days: String {
        switch self {
        case .weekly: "Every Monday"
        case .monthly: "First day of each month"
        case .quarterly: "1 January, 1 April, 1 July and 1 October"
        }
    }
}

enum PublicationPolicy: String, Codable, CaseIterable {
    case reports, review, automatic

    var title: String {
        switch self {
        case .reports: "Reports only"
        case .review: "Review before publishing"
        case .automatic: "Automatic"
        }
    }

    var explanation: String {
        switch self {
        case .reports: "Save reports without pushing changes."
        case .review: "Ask before every push to main. A push may deploy the app."
        case .automatic: "Push to main after checks and independent approval. This may deploy the app."
        }
    }
}

struct AutomationSchedule: Codable, Equatable {
    var frequency = Frequency.quarterly
    var hour = 18
    var minute = 0

    var valid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }

    var time: Date {
        get { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now }
        set {
            hour = Calendar.current.component(.hour, from: newValue)
            minute = Calendar.current.component(.minute, from: newValue)
        }
    }

    var summary: String {
        "\(frequency.rawValue.capitalized) at \(String(format: "%02d:%02d", hour, minute))"
    }
}

struct ServiceIdentity: Codable, Equatable {
    let owner: String
    let account: String
}

struct AutomationGrant: Codable, Identifiable, Equatable {
    let project: String
    let repo: String
    let preset: Preset
    let owner: String
    let policy: PublicationPolicy
    let grant: String
    var problem: String?
    var blocked: String?

    var id: String { grant }

    var valid: Bool {
        Project.validID(project) && Project.validRepository(repo) && preset != .local
            && validOwner(owner) && validToken(grant)
            && problem.map(validText) != false && blocked.map(validToken) != false
    }
}

struct ReportSummary: Codable, Hashable, Identifiable {
    enum Outcome: String, Codable {
        case updated, review, blocked, current, skipped, preview, reported

        var title: String {
            switch self {
            case .updated: "Updated"
            case .review: "Needs review"
            case .blocked: "Blocked"
            case .current: "Up to date"
            case .skipped: "Skipped"
            case .preview: "Preview"
            case .reported: "Report only"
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
    var grant: String?
    var hash: String?

    var timestamp: Date { Date(timeIntervalSince1970: Double(date) / 1000) }

    var valid: Bool {
        guard validToken(id), Project.validID(project), validOwner(owner), Project.validRepository(repo),
            validDate(date), validText(summary)
        else { return false }

        if outcome != .review { return grant == nil && hash == nil }

        return grant.map(validToken) == true && hash.map(validToken) == true
    }
}

struct AutomationStatus: Codable {
    var schedule = AutomationSchedule()
    var next: Int64?
    var grants: [AutomationGrant] = []
    var reports: [ReportSummary] = []

    var valid: Bool {
        guard schedule.valid, next.map(validDate) != false,
            grants.allSatisfy(\.valid), reports.allSatisfy(\.valid),
            Set(grants.map(\.id)).count == grants.count, Set(grants.map(\.project)).count == grants.count,
            Set(reports.map(\.id)).count == reports.count
        else { return false }

        return grants.allSatisfy { grant in
            guard let blocked = grant.blocked else { return true }

            return reports.contains {
                $0.id == blocked && $0.outcome == .blocked && $0.project == grant.project
                    && $0.owner == grant.owner && $0.repo == grant.repo
            }
        }
    }

    var pending: [ReportSummary] { reports.filter { $0.outcome == .review } }

    var blocked: ReportSummary? {
        let unresolved = Set(grants.compactMap(\.blocked))
        var seen = Set<String>()
        return reports.first { report in
            let latest = seen.insert(report.project).inserted
            return report.outcome == .blocked && (latest || unresolved.contains(report.id))
        }
    }

    func latest(for project: Project) -> ReportSummary? {
        reports.first { $0.project == project.id && $0.repo == project.repository }
    }

    func canDecide(_ report: ReportSummary, in profile: Profile, skipping: Bool = false) -> Bool {
        guard report.outcome == .review, reports.contains(report),
            let grant = grants.first(where: { $0.grant == report.grant }),
            grant.policy != .reports, grant.owner == report.owner, grant.repo == report.repo,
            grant.project == report.project, skipping || grant.problem == nil
        else { return false }

        return profile.preferences.projects.contains {
            $0.id == report.project && $0.repository == report.repo && $0.preset == grant.preset
        }
    }
}

struct ReportDetails: Codable {
    let report: ReportSummary
    let markdown: String
    var diff: String?
}

func validToken(_ value: String) -> Bool {
    value.wholeMatch(of: /[a-f0-9]{64}/) != nil
}

func validOwner(_ value: String) -> Bool {
    value.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9-]{0,38}/) != nil && !value.hasSuffix("-") && !value.contains("--")
}

func validText(_ value: String) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !value.unicodeScalars.contains { $0.properties.isBidiControl || $0.value == 0 }
}

private func validDate(_ value: Int64) -> Bool {
    (1...253_402_300_799_999).contains(value)
}
