import Foundation
import Observation

@Observable @MainActor
final class Dashboard {
    let service: MaintenanceClient
    private(set) var reports: [ReportSummary] = []
    private(set) var refreshing = false
    private(set) var statusIssue: String?
    private(set) var runningProjects: Set<Project.ID> = []
    private(set) var runErrors: [Project.ID: String] = [:]
    @ObservationIgnored private var refreshPending = false
    var actionError: String?
    var draft: Project?
    var hasPromptEdits = false
    var editorError: String?
    var choosingEditor = false
    var reviewing = false

    @ObservationIgnored private var store: ProfileStore
    private(set) var profile: Profile?
    var profileFolder: URL { store.folder }
    var preferences: Preferences? { profile?.preferences }
    var projects: [Project] { preferences?.projects ?? [] }
    var isBusy: Bool { draft != nil || choosingEditor || reviewing }
    var canStart: Bool { profile != nil && !isBusy }
    var runLimitReached: Bool { runningProjects.count >= 2 }
    var needsEditorApproval: Bool { preferences?.editor != nil && preferences?.editor != store.approvedEditor }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Upkeep"), service: MaintenanceClient) {
        self.service = service
        store = ProfileStore(root: root)
        profile = try? store.load()
    }

    func retryProfile() async {
        guard profile == nil else { return }

        actionError = nil
        profile = try? store.load()
        await refresh()
    }

    func save(_ project: Project) throws {
        var list = projects
        var updated = project
        updated.name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.repository = project.repository?.trimmingCharacters(in: .whitespacesAndNewlines)

        if updated.repository == "" { updated.repository = nil }

        if updated.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { updated.notes = nil }

        guard updated.hasSource else { throw ProjectError.source }

        if let index = list.firstIndex(where: { $0.id == updated.id }) {
            list[index] = updated
        } else {
            list.append(updated)
        }

        try update { $0.projects = list }
        runErrors[project.id] = nil
    }

    func savePrompts(_ prompts: MaintenancePrompts) throws {
        var changes = prompts

        for preset in Preset.previewable {
            guard let text = changes[preset] else { continue }

            if text == preset.prompt || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                changes[preset] = nil
            }
        }

        try update { $0.prompts = changes == MaintenancePrompts() ? nil : changes }
    }

    func savePi(model: PiModel?, thinking: ThinkingLevel?) throws {
        try update {
            $0.piModel = model
            $0.piThinking = thinking
        }
    }

    func remove(_ project: Project) throws {
        try update { $0.projects.removeAll { $0.id == project.id } }
        runErrors[project.id] = nil
    }

    func setEditor(_ editor: Editor?) throws {
        guard let preferences else { throw ProjectError.invalid }

        try store.approve(editor)

        if preferences.editor != editor { try update { $0.editor = editor } }

        editorError = nil
    }

    private func update(_ change: (inout Preferences) -> Void) throws {
        guard let profile else { throw ProjectError.invalid }

        var settings = profile.preferences
        change(&settings)
        self.profile = try profile.saving(settings)
    }

    private var latestPreview: ReportSummary? { reports.first { $0.outcome != .archived } }

    var latestReviewRun: ReportSummary? { reports.first(where: \.isReviewRun) }

    private func latestPerProject(where include: (ReportSummary) -> Bool) -> [ReportSummary] {
        var linked = Dictionary(
            uniqueKeysWithValues: projects.compactMap { project in
                project.repository.map { (project.id, $0) }
            }
        )

        return reports.filter { report in
            guard include(report), linked[report.project] == report.repo else { return false }

            linked.removeValue(forKey: report.project)
            return true
        }
    }

    var recentReports: [ReportSummary] {
        latestPerProject { $0.runMode == .reportOnly && $0.outcome != .archived }
            .filter { preferences?.dismissedReportIDs?[$0.project] != $0.id }
    }

    func dismissReport(_ report: ReportSummary) {
        guard recentReports.contains(report) else { return }

        do {
            try update { settings in
                var ids = settings.dismissedReportIDs ?? [:]
                ids[report.project] = report.id
                settings.dismissedReportIDs = ids
            }
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    var currentProposals: [ReportSummary] {
        latestPerProject { $0.isReviewRun && $0.outcome == .preview }
            .filter { $0.hasProposedChanges && $0.delivery?.completed != true }
    }

    var changesToReview: [ReportSummary] {
        currentProposals.filter { !isDismissed($0) }
    }

    func isDismissed(_ report: ReportSummary) -> Bool {
        preferences?.dismissedReviewIDs?.contains(report.id) == true
    }

    func setReviewDismissed(_ dismissed: Bool, for report: ReportSummary) {
        guard currentProposals.contains(report) else { return }

        do {
            try update { settings in
                var ids = settings.dismissedReviewIDs ?? []

                if dismissed {
                    ids.insert(report.id)
                } else {
                    ids.remove(report.id)
                }

                settings.dismissedReviewIDs = ids.isEmpty ? nil : ids
            }
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    var status: String {
        if !runningProjects.isEmpty {
            let names = projects.filter { runningProjects.contains($0.id) }.map(\.name)
            return "Running: \(names.joined(separator: ", "))"
        }

        if profile == nil { return "Profile unavailable" }

        if let statusIssue { return statusIssue }

        if let failed = projects.first(where: { runErrors[$0.id] != nil }) { return "Run failed · \(failed.name)" }

        if let report = latestPreview { return "\(report.title) · \(report.repo)" }

        return "Ready"
    }

    var mark: MenuMark {
        if !runningProjects.isEmpty { return .running }

        if profile == nil || statusIssue != nil || !runErrors.isEmpty || latestPreview?.outcome == .blocked {
            return .issue
        }

        return .idle
    }

    func latest(for project: Project) -> ReportSummary? {
        reports.first { $0.isReviewRun && $0.project == project.id && $0.repo == project.repository }
    }

    func refresh() async {
        guard let profile else { return }

        if refreshing {
            refreshPending = true
            return
        }

        refreshing = true
        defer { refreshing = false }

        repeat {
            refreshPending = false

            do {
                let history = try await service.reports(in: profile)

                // A run may have finished after this history request started.
                if refreshPending { continue }

                reports = history
                statusIssue = nil
            } catch {
                statusIssue = (error as? ServiceError ?? .response).localizedDescription
            }
        } while refreshPending
    }

    func canRun(_ project: Project) -> Bool {
        canStart && !runLimitReached && !runningProjects.contains(project.id) && target(for: project) != nil
    }

    func allowsPullRequests(for target: PullRequestTarget) throws -> Bool {
        try store.allowsPullRequests(for: target)
    }

    func approvePullRequests(for target: PullRequestTarget) throws {
        try store.approvePullRequests(for: target)
    }

    func startRun(
        _ project: Project,
        owner: String,
        prompt: String,
        pi: PiSelection,
        runMode: RunMode,
        approval: PullRequestTarget? = nil
    ) -> Task<ReportSummary?, Never>? {
        guard canRun(project), let profile else { return nil }

        if runMode == .pullRequest {
            guard let approval, approval.owner == owner, approval.repo == project.repository,
                (try? allowsPullRequests(for: approval)) == true
            else { return nil }
        }

        runningProjects.insert(project.id)
        runErrors[project.id] = nil

        return Task {
            defer { runningProjects.remove(project.id) }

            do {
                let report = try await service.preview(
                    profile,
                    project: project,
                    owner: owner,
                    prompt: prompt,
                    pi: pi,
                    runMode: runMode,
                    approval: approval
                )

                record(report)
                await refresh()

                return report
            } catch {
                runErrors[project.id] = (error as? ServiceError ?? .response).localizedDescription
                return nil
            }
        }
    }

    // Keep confirmed outcomes even if history fails or runs finish out of order.
    func record(_ report: ReportSummary) {
        reports.removeAll { $0.id == report.id }
        reports.insert(report, at: reports.firstIndex { $0.date <= report.date } ?? reports.endIndex)
    }

    func target(for project: Project) -> ProjectTarget? {
        guard let preferences else { return nil }

        return ProjectTarget(project, preferences: preferences)
    }
}
