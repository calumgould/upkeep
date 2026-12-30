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
    let githubInstalled: Bool
    let github: Bool
    let containerInstalled: Bool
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
            case pullRequestTarget, prepareReview, confirmReview, buildImage
        }

        let action: Action
        var profile: String?
        var project: String?
        var repo: String?
        var preset: Preset?
        var runMode: RunMode?
        var approval: PullRequestTarget?
        var scheduledTarget: PullRequestTarget?
        var owner: String?
        var prompt: String?
        var provider: String?
        var model: String?
        var thinking: ThinkingLevel?
        var id: String?
        var baseSHA: String?
        var patchSHA256: String?
        var destination: ReviewDestination?
        var confirmation: String?
    }

    private enum Reply<Value: Decodable>: Decodable {
        case success(Value)
        case failure(String)

        private enum Key: String, CodingKey {
            case error, owner, repo, ownerID, repositoryID, repositories, report, reports, markdown, diff,
                validation
            case models, defaultModel, defaultThinkingLevel, plan, confirmation, delivery
            case node, githubInstalled, github, containerInstalled, container, image, piVersion, catalog, piError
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

    func pullRequestTarget(owner: String, repo: String) async throws -> PullRequestTarget {
        let target: PullRequestTarget = try await send(
            Request(action: .pullRequestTarget, repo: repo, owner: owner)
        )
        guard target.owner == owner, target.repo == repo, target.ownerID > 0, target.repositoryID > 0 else {
            throw ServiceError.response
        }

        return target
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

    func buildImage() async throws {
        struct Build: Decodable { let image: Bool }
        let result: Build = try await send(Request(action: .buildImage))
        guard result.image else { throw ServiceError.response }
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
        runMode: RunMode,
        approval: PullRequestTarget? = nil,
        scheduledTarget: PullRequestTarget? = nil
    ) async throws -> ReportSummary {
        struct Preview: Decodable { let report: ReportSummary }

        guard validOwner(owner), MaintenancePrompts.validPreview(prompt),
            let target = ProjectTarget(project, preferences: profile.preferences),
            try Profile.open(profile.folder).preferences == profile.preferences
        else { throw ServiceError.changed }

        if runMode.publishes {
            guard let approval, approval.owner == owner, approval.repo == target.repo else {
                throw ServiceError.changed
            }
        } else if approval != nil {
            throw ServiceError.changed
        }

        let request = Request(
            action: .preview,
            profile: profile.folder.path,
            project: project.id,
            repo: target.repo,
            preset: target.preset,
            runMode: runMode,
            approval: approval,
            scheduledTarget: scheduledTarget,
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

    private func reviewRequest(
        _ details: ReportDetails,
        in profile: Profile,
        destination: ReviewDestination,
        confirmation: String? = nil
    ) throws -> (Request, Project) {
        let report = details.report
        guard report.isReviewRun, report.hasProposedChanges, report.delivery == nil,
            report.validationStatus == .passed, let validation = details.validation, validation.status == .passed,
            validation.valid, let digest = details.patchSHA256, ReportSummary.validID(digest),
            let project = profile.preferences.projects.first(where: { $0.id == report.project }),
            project.repository == report.repo, profile.preferences.dismissedReviewIDs?.contains(report.id) != true,
            try Profile.open(profile.folder).preferences == profile.preferences
        else { throw ServiceError.changed }

        if destination == .local {
            guard report.effectiveRunMode == .manualReview, let path = project.path,
                Project.directory(at: path) != nil
            else { throw ServiceError.message("Check the linked project folder.") }
        }

        let request = Request(
            action: confirmation == nil ? .prepareReview : .confirmReview,
            profile: profile.folder.path,
            project: report.project,
            repo: report.repo,
            owner: report.owner,
            id: report.id,
            baseSHA: validation.baseSHA,
            patchSHA256: digest,
            destination: destination,
            confirmation: confirmation
        )
        return (request, project)
    }

    func prepareReview(_ details: ReportDetails, in profile: Profile, destination: ReviewDestination) async throws
        -> PreparedReview
    {
        let (request, project) = try reviewRequest(details, in: profile, destination: destination)
        let result: PreparedReview = try await send(request)

        guard result.matches(details, destination: destination, project: project) else {
            throw ServiceError.response
        }

        return result
    }

    func confirmReview(_ prepared: PreparedReview, details: ReportDetails, in profile: Profile) async throws
        -> Delivery
    {
        struct Result: Decodable { let delivery: Delivery }
        let destination = prepared.plan.destination
        let (request, project) = try reviewRequest(
            details,
            in: profile,
            destination: destination,
            confirmation: prepared.confirmation
        )
        guard prepared.matches(details, destination: destination, project: project) else {
            throw ServiceError.changed
        }

        let result: Result = try await send(request)
        guard result.delivery.valid,
            !result.delivery.completed || result.delivery.state == (destination == .local ? .applied : .opened)
        else { throw ServiceError.response }

        return result.delivery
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
