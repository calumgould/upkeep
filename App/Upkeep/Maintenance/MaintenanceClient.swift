import Foundation

enum ServiceError: LocalizedError, Equatable {
    case bundle, node, response, changed, message(String)

    var errorDescription: String? {
        switch self {
        case .bundle: "Upkeep couldn’t verify the maintenance tools. Reinstall the signed app."
        case .node:
            "Upkeep couldn’t find a stable Node 26.x release. Install it with Homebrew, the Node installer or nvm."
        case .response: "Upkeep couldn’t confirm the result. Refresh before you try again."
        case .changed: "The selection changed. Restart Upkeep and check the project again."
        case .message(let text): text
        }
    }
}

struct SetupChecks: Decodable {
    let node: String
    let github: Bool
    let container: Bool
    let image: Bool
    let piVersion: String?
    let catalog: PiModels?
    let piError: String?
}

struct MaintenanceClient: Sendable {
    private struct Request: Encodable {
        enum Action: String, Encodable {
            case githubOwner, repositories, piModels, checkSetup, preview, status, details
        }

        let action: Action
        var profile: String?
        var project: String?
        var repo: String?
        var preset: Preset?
        var runMode: RunMode?
        var owner: String?
        var prompt: String?
        var provider: String?
        var model: String?
        var thinking: ThinkingLevel?
        var id: String?
    }

    private enum Reply<Value: Decodable>: Decodable {
        case success(Value)
        case failure(String)

        private enum Key: String, CodingKey {
            case error, owner, repositories, report, reports, markdown, diff, validation
            case models, defaultModel, defaultThinkingLevel
            case node, github, container, image, piVersion, catalog, piError
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)

            if fields.contains(.error) {
                guard fields.allKeys.count == 1 else { throw ServiceError.response }

                self = .failure(try fields.decode(String.self, forKey: .error))
            } else {
                self = .success(try Value(from: decoder))
            }
        }
    }

    let exchange: @Sendable (_ request: Data, _ cancellable: Bool) async throws -> (Data, Int32)
    static let bundled = Self(exchange: Maintenance.service)

    func githubOwner() async throws -> String {
        struct Account: Decodable { let owner: String }
        let account: Account = try await send(Request(action: .githubOwner))

        guard validOwner(account.owner) else { throw ServiceError.response }

        return account.owner
    }

    func repositories() async throws -> (owner: String, names: [String]) {
        struct Listing: Decodable {
            let owner: String
            let repositories: [String]
        }

        try Task.checkCancellation()
        let result: Listing = try await send(Request(action: .repositories))
        try Task.checkCancellation()

        guard validOwner(result.owner) else { throw ServiceError.response }

        return (result.owner, result.repositories)
    }

    func checkSetup() async throws -> SetupChecks {
        try await send(Request(action: .checkSetup))
    }

    func piModels() async throws -> PiModels {
        try await send(Request(action: .piModels))
    }

    func preview(
        _ profile: Profile,
        project: Project,
        owner: String,
        prompt: String,
        pi: PiSelection,
        runMode: RunMode
    ) async throws -> ReportSummary {
        struct Preview: Decodable { let report: ReportSummary }

        guard validOwner(owner), MaintenancePrompts.validPreview(prompt),
            let target = ProjectTarget(project, preferences: profile.preferences),
            try Profile.open(profile.folder).preferences == profile.preferences
        else { throw ServiceError.changed }

        let request = Request(
            action: .preview,
            profile: profile.folder.path,
            project: project.id,
            repo: target.repo,
            preset: target.preset,
            runMode: runMode,
            owner: owner,
            prompt: prompt,
            provider: pi.model.provider,
            model: pi.model.model,
            thinking: pi.thinking
        )
        let preview: Preview = try await send(request)
        let report = preview.report

        guard report.valid, report.owner == owner, report.repo == target.repo, report.project == project.id,
            report.runMode == runMode, report.outcome != .archived
        else { throw ServiceError.response }

        return report
    }

    func reports(in profile: Profile, project: Project.ID? = nil) async throws -> [ReportSummary] {
        struct History: Decodable { let reports: [ReportSummary] }
        let request = Request(action: .status, profile: profile.folder.path, project: project)
        let history: History = try await send(request)
        let reports = history.reports

        guard reports.allSatisfy({ $0.valid && (project == nil || $0.project == project) }),
            Set(reports.map(\.id)).count == reports.count
        else {
            throw ServiceError.response
        }

        return reports
    }

    func details(_ profile: Profile, report: ReportSummary) async throws -> ReportDetails {
        let details: ReportDetails = try await send(
            Request(action: .details, profile: profile.folder.path, id: report.id)
        )

        guard details.report == report, validText(details.markdown), details.diff.map(validText) != false,
            details.validation?.status == report.validationStatus, details.validation?.valid != false
        else { throw ServiceError.response }

        return details
    }

    @concurrent private func send<Response: Decodable & Sendable>(_ request: Request) async throws -> Response {
        let (data, status) = try await exchange(JSONEncoder().encode(request), request.action == .repositories)

        guard !data.contains(0), let reply = try? JSONDecoder().decode(Reply<Response>.self, from: data)
        else { throw ServiceError.response }

        switch reply {
        case .success(let value) where status == 0:
            return value
        case .failure(let message) where status == 1 && message.utf8.count <= 1024 && validText(message):
            throw ServiceError.message(message)
        default:
            throw ServiceError.response
        }
    }
}
