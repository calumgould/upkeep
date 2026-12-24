import Foundation
import Observation

@Observable @MainActor
final class Dashboard {
    let service: AutomationClient
    private var loadedStatus: AutomationStatus?
    var automation: AutomationStatus { loadedStatus ?? AutomationStatus() }
    var loadingStatus: Bool { profile != nil && loadedStatus == nil && statusIssue == nil }
    private(set) var statusIssue: String?
    private(set) var localStops: [LocalStop] = []
    private var failedDisables = Set<String>()
    private(set) var activity: String?
    var actionError: String?
    var draft: Project?
    var editorError: String?
    var choosingEditor = false

    @ObservationIgnored private var store: ProfileStore
    private(set) var profile: Profile?
    private(set) var profileUnavailable = false
    private(set) var generation = UUID()
    var choosingLocation = false
    var locationError: String?
    var preferences: Preferences? { profile?.preferences }
    var projects: [Project] { preferences?.projects ?? [] }
    var canSwitch: Bool { draft == nil && activity == nil && !choosingEditor }
    var canStart: Bool { profile != nil && canSwitch && !choosingLocation }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Upkeep"), service: AutomationClient) {
        self.service = service
        store = ProfileStore(root: root)

        do {
            profile = try store.restore()
        } catch {
            profileUnavailable = true
        }
    }

    func select(_ next: Profile) async throws {
        guard canSwitch else { throw ProjectError.busy }

        try store.remember(next)
        profile = next
        profileUnavailable = false
        clearReports()
        await refresh()
    }

    private func clearReports() {
        refreshTask?.cancel()
        refreshTask = nil
        showingRefresh = false
        generation = UUID()
        loadedStatus = nil
        statusIssue = nil
        localStops = []
        failedDisables = []
        actionError = nil
        editorError = nil
        locationError = nil
    }

    func save(_ project: Project) throws {
        var list = projects
        var updated = project
        updated.name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.repository = project.repository?.trimmingCharacters(in: .whitespacesAndNewlines)

        if updated.repository == "" { updated.repository = nil }

        if updated.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { updated.notes = nil }

        if let index = list.firstIndex(where: { $0.id == updated.id }) {
            if list[index].repository != updated.repository || list[index].preset != updated.preset {
                try requireDisabled(updated)
            }

            list[index] = updated
        } else {
            list.append(updated)
        }

        try update { $0.projects = list }
    }

    func savePrompts(_ prompts: ReviewPrompts) throws {
        var changes = prompts

        for preset in Preset.reviewable {
            guard let text = changes[preset] else { continue }

            if text == preset.prompt || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                changes[preset] = nil
            }
        }

        try update { $0.prompts = changes == ReviewPrompts() ? nil : changes }
    }

    private func requireDisabled(_ project: Project) throws {
        if automation.grants.contains(where: { $0.project == project.id })
            || localStops.contains(where: { $0.plan.project == project.id })
        {
            throw ServiceError.message("Disable this project in Automation first.")
        }
    }

    func remove(_ project: Project) throws {
        try requireDisabled(project)
        let remaining = projects.filter { $0.id != project.id }
        try update { $0.projects = remaining }
    }

    func setEditor(_ editor: Editor?) throws {
        try update { $0.editor = editor }
        editorError = nil
    }

    private func update(_ change: (inout Preferences) -> Void) throws {
        guard let profile else { throw ProjectError.invalid }

        var settings = profile.preferences
        change(&settings)
        let next = try profile.saving(settings)

        if ProfileSelection(profile) != ProfileSelection(next) {
            do {
                try store.remember(next)
            } catch {
                self.profile = try? next.saving(profile.preferences)

                if self.profile == nil {
                    profileUnavailable = true
                    clearReports()
                }

                throw error
            }
        }

        self.profile = next
    }

    @ObservationIgnored private var monitor: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private(set) var showingRefresh = false
    var refreshing: Bool { refreshTask != nil }

    deinit {
        monitor?.cancel()
    }

    var status: String {
        if let activity { return activity }

        if profileUnavailable { return "Profile unavailable" }

        if profile == nil { return "Choose a profile" }

        if loadingStatus || showingRefresh { return "Checking reports and automation…" }

        if let statusIssue { return statusIssue }

        if automation.grants.contains(where: { $0.problem != nil }) { return "Check automation" }

        if let report = automation.blocked { return "Blocked · \(report.repo)" }

        if let report = automation.pending.first { return "Needs review · \(report.repo)" }

        if let report = latestMaintenance { return "\(report.outcome.title) · \(report.repo)" }

        return "No reports yet"
    }

    var latestMaintenance: ReportSummary? { statusIssue == nil ? automation.reports.first : nil }

    var mark: MenuMark {
        if activity != nil { return .running }

        if profileUnavailable || statusIssue != nil || automation.grants.contains(where: { $0.problem != nil })
            || automation.blocked != nil
        {
            return .issue
        }

        if !automation.pending.isEmpty { return .review }

        if showingRefresh { return .running }

        return automation.reports.isEmpty ? .idle : .clear
    }

    func startMonitoring() {
        guard monitor == nil else { return }

        monitor = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                if self?.activity == nil { await self?.refresh(background: true) }

                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    return
                }
            }
        }
    }

    func refresh(background: Bool = false) async {
        if let refreshTask {
            await refreshTask.value

            return
        }

        guard let profile else { return }

        let current = generation
        let task = Task(priority: .utility) {
            let indicator = Task {
                guard !background || loadingStatus else { return }

                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled && generation == current { showingRefresh = true }
            }
            defer {
                indicator.cancel()
                if !Task.isCancelled {
                    showingRefresh = false
                    refreshTask = nil
                }
            }

            do {
                let status = try await service.status(in: profile)

                guard !Task.isCancelled else { return }

                loadedStatus = status
                statusIssue = nil
                failedDisables.formIntersection(status.grants.map(\.id))
            } catch {
                guard !Task.isCancelled else { return }

                statusIssue =
                    (error as? ServiceError)?.localizedDescription
                    ?? "Can’t check automation. Refresh to try again."
            }

            if statusIssue != nil || !failedDisables.isEmpty {
                let options = try? await service.revocation?.options(in: profile)

                guard !Task.isCancelled else { return }

                localStops = (options ?? []).filter { option in
                    if statusIssue != nil { return true }

                    return failedDisables.contains(option.id) && automation.grants.contains(where: option.matches)
                }
            } else {
                localStops = []
            }
        }
        refreshTask = task
        await task.value
    }

    func perform<Result: Sendable>(
        _ title: String,
        refreshAfter: Bool = false,
        _ action: (Profile) async throws -> Result
    ) async -> Result? {
        guard canStart, let profile else { return nil }

        activity = title
        actionError = nil
        defer { activity = nil }
        let result: Result?

        do {
            result = try await action(profile)
        } catch {
            actionError = (error as? ServiceError ?? .response).localizedDescription
            result = nil
        }

        if refreshAfter {
            await refreshTask?.value
            await refresh()
        }

        return result
    }

    func disable(_ grant: AutomationGrant) async {
        _ = await perform("Disabling automation…", refreshAfter: true) { profile in
            do {
                try await service.disable(profile, grant: grant)
            } catch {
                failedDisables.insert(grant.id)
                throw error
            }
        }
    }

    func stopLocally(_ item: LocalStop) async {
        _ = await perform("Saving stop request…") { profile in
            await refreshTask?.value

            guard let revocation = service.revocation, localStops.contains(item) else {
                throw ServiceError.changed
            }

            do {
                let saved = try await revocation.request(item, in: profile)

                if let index = localStops.firstIndex(of: item) { localStops[index] = saved }
            } catch {
                throw ServiceError.message("Can’t confirm the stop request. Refresh and check Automation.")
            }
        }
    }

    func canDecide(_ report: ReportSummary, skipping: Bool = false) -> Bool {
        guard let profile, statusIssue == nil, let grant = report.grant, !failedDisables.contains(grant) else {
            return false
        }

        return automation.canDecide(report, in: profile, skipping: skipping)
    }

    func target(for project: Project) -> ProjectTarget? {
        guard let preferences else { return nil }

        return ProjectTarget(project, preferences: preferences)
    }
}
