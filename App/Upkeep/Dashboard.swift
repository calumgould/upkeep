import Foundation
import Observation

@Observable @MainActor
final class Dashboard {
    let service: MaintenanceClient
    private(set) var reports: [ReportSummary] = []
    private(set) var refreshing = false
    private(set) var statusIssue: String?
    private var activeRuns: [Project.ID: (mode: RunMode, started: Date)] = [:]
    var runningProjects: Set<Project.ID> { Set(activeRuns.keys) }
    private(set) var runErrors: [Project.ID: String] = [:]
    @ObservationIgnored private var refreshPending = false
    var actionError: String?
    var draft: Project?
    var hasPromptEdits = false
    var editorError: String?
    var choosingEditor = false
    var reviewing = false
    private(set) var buildingImage = false
    private(set) var imageBuildError: String?

    @ObservationIgnored var notify: (String, String) -> Void = { _, _ in }
    @ObservationIgnored private var store: ProfileStore
    private(set) var schedules: ScheduleStore
    private(set) var profile: Profile?
    var profileFolder: URL { store.folder }
    var preferences: Preferences? { profile?.preferences }
    var projects: [Project] { preferences?.projects ?? [] }
    var firstLaunch: Bool { store.createdProfile }
    var isBusy: Bool { draft != nil || choosingEditor || reviewing || buildingImage }
    var canStart: Bool { profile != nil && !isBusy }
    var runLimitReached: Bool { runningProjects.count >= 2 }
    var needsEditorApproval: Bool { preferences?.editor != nil && preferences?.editor != store.approvedEditor }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Upkeep"), service: MaintenanceClient) {
        self.service = service
        store = ProfileStore(root: root)
        schedules = ScheduleStore(root: root)
        profile = try? store.load()
    }

    func buildImage() async {
        guard canStart, runningProjects.isEmpty else { return }

        buildingImage = true
        imageBuildError = nil
        defer { buildingImage = false }

        do {
            try await service.buildImage()
        } catch {
            imageBuildError = (error as? ServiceError ?? .response).localizedDescription
        }
    }

    func retryProfile() async {
        guard profile == nil else { return }

        actionError = nil
        profile = try? store.load()
        await refresh()
    }

    func saveEditedProject(_ project: Project) async throws {
        let repo = project.repository?.trimmingCharacters(in: .whitespacesAndNewlines)
        var inheritedTarget: PullRequestTarget?
        if schedules.defaultSchedule.frequency != .manual, schedules.usesDefault(project.id),
            let preset = project.preset, preset != .local, let repo, Project.validRepository(repo),
            schedules.entries[project.id]?.target.repo != repo
        {
            let owner = try await service.githubOwner()
            inheritedTarget = try await service.pullRequestTarget(owner: owner, repo: repo)
        }

        guard draft?.id == project.id else { throw ServiceError.changed }
        try save(project, inheritedTarget: inheritedTarget)
    }

    func save(_ project: Project, inheritedTarget: PullRequestTarget? = nil) throws {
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
        if let inheritedTarget, target(for: updated)?.repo == inheritedTarget.repo {
            let entry = ScheduledRun(
                schedule: schedules.defaultSchedule,
                target: inheritedTarget,
                lastAttempt: .now
            )
            try schedules.save(entry, for: project.id, useDefault: true)
        } else if let entry = schedules.entries[project.id], target(for: updated)?.repo != entry.target.repo {
            try schedules.save(nil, for: project.id, useDefault: schedules.usesDefault(project.id))
        }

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
        try schedules.save(nil, for: project.id, useDefault: true)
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

    func publishingStage(for report: ReportSummary) -> String? {
        guard let run = activeRuns[report.project], run.mode.publishes, report.runMode == run.mode,
            report.timestamp >= run.started, report.hasProposedChanges, report.validationStatus == .passed,
            report.delivery == nil || report.delivery?.state == .pending
        else { return nil }

        return report.delivery?.number == nil ? "Publishing…" : "Waiting for GitHub…"
    }

    var needsPublishingRefresh: Bool {
        activeRuns.contains { project, run in
            run.mode.publishes
                && !reports.contains {
                    $0.project == project && $0.timestamp >= run.started && $0.delivery?.number != nil
                }
        }
    }

    var currentProposals: [ReportSummary] {
        latestPerProject { $0.isReviewRun && $0.outcome == .preview }
            .filter { $0.hasProposedChanges && $0.delivery?.completed != true && publishingStage(for: $0) == nil }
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
        if buildingImage { return "Building the container image…" }

        if !runningProjects.isEmpty {
            let names = projects.filter { runningProjects.contains($0.id) }.map(\.name)
            return "Running: \(names.joined(separator: ", "))"
        }

        if profile == nil { return "Profile unavailable" }

        if let issue = schedules.issue ?? statusIssue { return issue }

        if let failed = projects.first(where: { runErrors[$0.id] != nil }) { return "Run failed · \(failed.name)" }

        if let report = latestPreview { return "\(report.title) · \(report.repo)" }

        return "Ready"
    }

    var mark: MenuMark {
        if buildingImage || !runningProjects.isEmpty { return .running }

        if profile == nil || schedules.issue != nil || statusIssue != nil || !runErrors.isEmpty
            || latestPreview?.outcome == .blocked
        {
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

    func allows(_ mode: RunMode, for target: PullRequestTarget) throws -> Bool {
        try store.allows(mode, for: target)
    }

    func approve(_ mode: RunMode, for target: PullRequestTarget) throws {
        try store.approve(mode, for: target)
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

        if runMode.publishes {
            guard let approval, approval.owner == owner, approval.repo == project.repository,
                (try? allows(runMode, for: approval)) == true
            else { return nil }
        }

        return launch(project, mode: runMode) {
            try await self.service.preview(
                profile,
                project: project,
                owner: owner,
                prompt: prompt,
                pi: pi,
                runMode: runMode,
                approval: approval
            )
        }
    }

    private func launch(
        _ project: Project,
        mode: RunMode,
        work: @escaping @MainActor () async throws -> ReportSummary?
    ) -> Task<ReportSummary?, Never> {
        activeRuns[project.id] = (mode, .now)
        runErrors[project.id] = nil

        return Task {
            defer { activeRuns[project.id] = nil }

            do {
                guard let report = try await work() else { return nil }

                record(report)
                notify(project.name, report.notificationSummary)
                await refresh()

                return report
            } catch {
                runErrors[project.id] = (error as? ServiceError ?? .response).localizedDescription
                notify(project.name, "Run failed. Check the project in Upkeep.")
                return nil
            }
        }
    }

    var defaultRunMode: RunMode { preferences?.defaultRunMode ?? .manualReview }

    func runMode(for project: Project) -> RunMode { project.runMode ?? defaultRunMode }

    func saveDefaultRunMode(_ mode: RunMode) throws {
        guard runningProjects.isEmpty else { throw ServiceError.message("Wait for active runs to finish.") }

        try update { $0.defaultRunMode = mode }
    }

    func needsApproval(_ mode: RunMode, for project: Project) -> Bool {
        guard mode.publishes, let entry = schedules.entries[project.id] else { return false }

        return (try? allows(mode, for: entry.target)) != true
    }

    var defaultScheduleProjects: [Project] {
        projects.filter { schedules.usesDefault($0.id) && target(for: $0) != nil }
    }

    private func checkSchedule(_ project: Project, repository: PullRequestTarget) throws {
        guard target(for: project)?.repo == repository.repo else { throw ServiceError.changed }

        let mode = runMode(for: project)
        if mode.publishes, try !allows(mode, for: repository) {
            throw ServiceError.message("Approve \(mode.title) in New Run for \(project.name) first.")
        }
    }

    func saveDefaultSchedule(_ schedule: Schedule, targets: [Project.ID: PullRequestTarget]) throws {
        guard schedule.valid else { throw ServiceError.changed }
        let affected = defaultScheduleProjects
        for project in affected {
            guard !runningProjects.contains(project.id) else { throw ServiceError.changed }
            if schedule.frequency != .manual {
                guard let repository = targets[project.id] else { throw ServiceError.changed }
                try checkSchedule(project, repository: repository)
            }
        }

        try schedules.setDefault(schedule, targets: targets)
    }

    func saveSchedule(_ schedule: Schedule?, for project: Project, repository: PullRequestTarget?) throws {
        let effective = schedule ?? schedules.defaultSchedule
        guard effective.valid, !runningProjects.contains(project.id), projects.contains(project) else {
            throw ServiceError.changed
        }

        var entry: ScheduledRun?
        if effective.frequency != .manual {
            guard let repository else { throw ServiceError.changed }
            try checkSchedule(project, repository: repository)
            entry = ScheduledRun(schedule: effective, target: repository, lastAttempt: .now)
        }

        try schedules.save(entry, for: project.id, useDefault: schedule == nil)
        runErrors[project.id] = nil
    }

    func checkSchedules(now: Date = .now) {
        guard canStart, schedules.issue == nil else { return }

        let due = schedules.entries.compactMap { id, entry -> (Project.ID, Date)? in
            guard let next = entry.next, next <= now else { return nil }
            return (id, next)
        }.sorted { $0.1 < $1.1 }

        for (id, _) in due {
            if runLimitReached { break }

            guard let project = projects.first(where: { $0.id == id }), canRun(project),
                var entry = schedules.entries[id], project.repository == entry.target.repo
            else { continue }

            do {
                entry.claim(at: now)
                try schedules.save(entry, for: id, useDefault: schedules.usesDefault(id))
            } catch {
                actionError = error.localizedDescription
                return
            }

            _ = launch(project, mode: runMode(for: project)) { try await self.scheduledRun(project, entry: entry) }
        }
    }

    private func scheduledRun(_ project: Project, entry: ScheduledRun) async throws -> ReportSummary? {
        let mode = runMode(for: project)
        let repository = entry.target
        if mode.publishes, try !allows(mode, for: repository) {
            throw ServiceError.message("Approve this publishing mode in New Run before scheduling it.")
        }

        let setup = try await service.checkSetup()
        if !setup.github || !setup.container {
            var retry = entry
            guard retry.retry(after: max(.now, entry.lastAttempt)) else {
                throw ServiceError.message("Scheduled run failed. Check GitHub and Apple Container in Settings.")
            }

            try schedules.save(retry, for: project.id, useDefault: schedules.usesDefault(project.id))
            return nil
        }

        guard let profile, let target = target(for: project), schedules.issue == nil,
            schedules.entries[project.id] == entry
        else {
            throw ServiceError.changed
        }

        guard setup.image, let pi = setup.catalog?.selection(for: profile.preferences) else {
            throw ServiceError.message(
                "Scheduled run unavailable. Check the container image and Pi model in Settings."
            )
        }

        return try await service.preview(
            profile,
            project: project,
            owner: repository.owner,
            prompt: target.prompt,
            pi: pi,
            runMode: mode,
            approval: mode.publishes ? repository : nil,
            scheduledTarget: repository
        )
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
