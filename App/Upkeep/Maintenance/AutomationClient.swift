import Foundation

enum ServiceError: LocalizedError, Equatable {
    case bundle, node, response, changed, message(String)

    var errorDescription: String? {
        switch self {
        case .bundle: "Upkeep couldn’t verify the maintenance tools. Reinstall the signed app."
        case .node:
            "Upkeep couldn’t verify Node. Check your Homebrew, Node installer or nvm installation. Use Node 24.12 or later in 24.x, or Node 26.x."
        case .response: "Upkeep couldn’t confirm the result. Refresh before you try again."
        case .changed: "The selection changed. Refresh and check the project again."
        case .message(let text): text
        }
    }
}

struct VerifiedTrial {
    fileprivate let profile: Profile
    let project: Project
    let identity: ServiceIdentity
    let policy: PublicationPolicy
    let schedule: AutomationSchedule
    fileprivate let token: String
    let summary: String
}

struct AutomationClient: Sendable {
    private struct Request: Encodable {
        enum Action: String, Encodable {
            case githubOwner, repositories
            case status, setSchedule, identity, trial, enable, preview, disable, details, approve, skip
        }

        let action: Action
        var profile: String?
        var project: String?
        var repo: String?
        var preset: Preset?
        var owner: String?
        var page: Int?
        var account: String?
        var frequency: Frequency?
        var hour: Int?
        var minute: Int?
        var policy: PublicationPolicy?
        var trial: String?
        var id: String?
        var grant: String?
        var hash: String?
    }

    private struct Trial: Codable {
        let trial: String
        let summary: String
        let schedule: AutomationSchedule
    }

    private struct Preview: Codable { let report: ReportSummary }
    private struct Confirmation: Codable { let ok: Bool }

    var hasState: @Sendable () throws -> Bool = { true }
    var revocation: LocalRevocation?
    let exchange: @Sendable (_ request: Data, _ cancellable: Bool) async throws -> (Data, Int32)

    private static let serviceDirectory = Maintenance.home.appending(
        path: "Library/Application Support/Upkeep Service"
    )

    static let bundled = Self(
        hasState: {
            do {
                _ = try LocalFile.directory(serviceDirectory)
                return true
            } catch POSIXError.ENOENT {
                return false
            }
        },
        revocation: LocalRevocation(directory: serviceDirectory),
        exchange: Maintenance.service
    )

    func status(in profile: Profile) async throws -> AutomationStatus {
        guard try hasState() else { return AutomationStatus() }

        let status: AutomationStatus = try await send(Request(action: .status, profile: profile.folder.path))

        guard status.valid else { throw ServiceError.response }

        return status
    }

    func setSchedule(_ schedule: AutomationSchedule) async throws {
        guard schedule.valid else { throw ServiceError.changed }

        try await confirm(
            Request(
                action: .setSchedule,
                frequency: schedule.frequency,
                hour: schedule.hour,
                minute: schedule.minute
            )
        )
    }

    func githubOwner() async throws -> String {
        struct Account: Codable { let owner: String }
        let account: Account = try await send(Request(action: .githubOwner))

        guard validOwner(account.owner) else { throw ServiceError.response }

        return account.owner
    }

    func repositories(for owner: String) async throws -> [String] {
        struct Page: Codable {
            let owner: String
            let repositories: [String]
            let more: Bool
        }

        guard validOwner(owner) else { throw ServiceError.changed }

        var names: [String] = []
        var seen = Set<String>()

        for page in 1...20 {
            try Task.checkCancellation()
            let result: Page = try await send(Request(action: .repositories, owner: owner, page: page))
            try Task.checkCancellation()

            guard result.owner == owner, result.repositories.count <= 100 else { throw ServiceError.response }

            for name in result.repositories {
                guard Project.validRepository(name), seen.insert(name.lowercased()).inserted else {
                    throw ServiceError.response
                }

                names.append(name)
            }

            if !result.more { return names }
        }

        throw ServiceError.message("Too many repositories to browse. Enter the name instead.")
    }

    func identity() async throws -> ServiceIdentity {
        let identity: ServiceIdentity = try await send(Request(action: .identity))

        guard validOwner(identity.owner), identity.account.wholeMatch(of: /[a-f0-9]{16}/) != nil else {
            throw ServiceError.response
        }

        return identity
    }

    private func target(
        _ action: Request.Action,
        _ profile: Profile,
        _ project: Project,
        _ identity: ServiceIdentity,
        policy: PublicationPolicy? = nil
    ) throws -> Request {
        guard let target = ProjectTarget(project, preferences: profile.preferences),
            try Profile.open(profile.folder).preferences == profile.preferences
        else { throw ServiceError.changed }

        return Request(
            action: action,
            profile: profile.folder.path,
            project: project.id,
            repo: target.repo,
            preset: target.preset,
            owner: identity.owner,
            account: identity.account,
            policy: policy
        )
    }

    func preview(_ profile: Profile, project: Project, identity: ServiceIdentity) async throws -> ReportSummary {
        let request = try target(.preview, profile, project, identity)
        let preview: Preview = try await send(request)
        let report = preview.report

        guard report.valid, report.owner == identity.owner, report.repo == project.repository,
            report.project == project.id, [.preview, .blocked].contains(report.outcome)
        else { throw ServiceError.response }

        return report
    }

    func trial(_ profile: Profile, project: Project, identity: ServiceIdentity, policy: PublicationPolicy)
        async throws
        -> VerifiedTrial
    {
        let trial: Trial = try await send(target(.trial, profile, project, identity, policy: policy))

        guard validToken(trial.trial), validText(trial.summary), trial.schedule.valid else {
            throw ServiceError.response
        }

        return VerifiedTrial(
            profile: profile,
            project: project,
            identity: identity,
            policy: policy,
            schedule: trial.schedule,
            token: trial.trial,
            summary: trial.summary
        )
    }

    func enable(_ profile: Profile, trial: VerifiedTrial) async throws {
        guard profile.folder.path == trial.profile.folder.path, profile.preferences == trial.profile.preferences
        else {
            throw ServiceError.changed
        }

        var request = try target(.enable, profile, trial.project, trial.identity, policy: trial.policy)
        request.trial = trial.token
        try await confirm(request)
    }

    func disable(_ profile: Profile, grant: AutomationGrant) async throws {
        try await confirm(
            Request(action: .disable, profile: profile.folder.path, project: grant.project, grant: grant.grant)
        )
    }

    func details(_ profile: Profile, report: ReportSummary) async throws -> ReportDetails {
        let details: ReportDetails = try await send(
            Request(action: .details, profile: profile.folder.path, id: report.id)
        )

        guard details.report == report, report.valid, validText(details.markdown),
            details.diff.map(validText) != false, report.outcome != .review || details.diff != nil
        else { throw ServiceError.response }

        return details
    }

    func approve(_ profile: Profile, status: AutomationStatus, details: ReportDetails) async throws {
        guard validText(details.markdown), let diff = details.diff, validText(diff) else {
            throw ServiceError.changed
        }

        try await decide(.approve, profile, status, details.report)
    }

    func skip(_ profile: Profile, status: AutomationStatus, report: ReportSummary) async throws {
        try await decide(.skip, profile, status, report)
    }

    private func decide(
        _ action: Request.Action,
        _ profile: Profile,
        _ status: AutomationStatus,
        _ report: ReportSummary
    ) async throws {
        guard report.valid, status.canDecide(report, in: profile, skipping: action == .skip),
            try Profile.open(profile.folder).preferences == profile.preferences
        else { throw ServiceError.changed }

        try await confirm(
            Request(
                action: action,
                profile: profile.folder.path,
                id: report.id,
                grant: report.grant,
                hash: report.hash
            )
        )
    }

    private func confirm(_ request: Request) async throws {
        let confirmation: Confirmation = try await send(request)

        guard confirmation.ok else { throw ServiceError.response }
    }

    @concurrent private func send<Response: Codable & Sendable>(_ request: Request) async throws -> Response {
        let (data, status) = try await exchange(JSONEncoder().encode(request), request.action == .repositories)

        guard data.count <= 8_388_608, !data.contains(0),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            Self.uniqueKeys(in: data, object: object)
        else { throw ServiceError.response }

        if status == 1, object.count == 1, let message = object["error"] as? String,
            message.utf8.count <= 1024, validText(message)
        {
            throw ServiceError.message(message)
        }

        guard status == 0, let response = try? JSONDecoder().decode(Response.self, from: data),
            let encoded = try? JSONEncoder().encode(response),
            let expected = try? JSONSerialization.jsonObject(with: encoded) as? NSDictionary,
            expected.isEqual(to: object)
        else { throw ServiceError.response }

        return response
    }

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
        var afterComma = false

        for byte in data {
            if !quoted && byte > 32 {
                if afterComma && (byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]")) { return false }

                afterComma = byte == UInt8(ascii: ",")
            }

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
}
