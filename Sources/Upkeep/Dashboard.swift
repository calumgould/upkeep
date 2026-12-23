import Foundation
import Observation

enum DryRunResult {
    case notStarted
    case launchFailed
    case finished(success: Bool, trialID: String?)

    func notice(in history: History, previous: Set<String>) -> String? {
        switch self {
        case .notStarted: return "The dry run didn’t start. Check the schedule, Node and the runner."
        case .launchFailed: return "Upkeep couldn’t start the maintenance runner."
        case .finished(let success, let trialID):
            let outcome = success ? "The dry run finished." : "The dry run failed."

            guard let trialID, !previous.contains(trialID),
                let batch = history.runs.first(where: { $0.id == trialID && !$0.live }),
                batch.rows.contains(where: { $0.file != nil })
            else { return "\(outcome) Upkeep couldn’t identify a new report." }

            let date = batch.date.formatted(date: .abbreviated, time: .shortened)

            if batch.incomplete || batch.isRunning || batch.rows.contains(where: { $0.status == .stale }) {
                return "\(outcome) The reports for \(date) are incomplete."
            }

            return success ? nil : "\(outcome) Check the reports for \(date)."
        }
    }
}

@Observable @MainActor
final class Dashboard {
    var history = History()
    var schedule = Schedule.checking
    var nextRun = Schedule.next(after: .now)
    private(set) var running = false
    var notice: String?
    var draft: Project?
    var editorError: String?
    var choosingEditor = false

    @ObservationIgnored private var store: ProfileStore
    private(set) var profile: Profile?
    private(set) var integration: Maintenance?
    private(set) var scheduledInfo: RunnerInfo?
    private(set) var generation = UUID()
    var choosingLocation = false
    var locationError: String?
    var preferences: Preferences? { profile?.preferences }
    var projects: [Project] { preferences?.projects ?? [] }
    var canSwitch: Bool { draft == nil && !running && !choosingEditor }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Upkeep")) {
        store = ProfileStore(root: root)
        profile = try? store.restore()
    }

    func select(_ next: Profile) async throws {
        guard canSwitch else { throw ProjectError.busy }

        try store.remember(next)
        profile = next
        clearReports()
        await refresh()
    }

    func changeReports(to directory: URL?) async throws {
        guard canSwitch else { throw ProjectError.busy }

        if let directory {
            guard directory.isFileURL, Project.directory(at: directory.path) != nil else {
                throw ProjectError.folder
            }
        }

        let local = profile?.folder.appending(path: "reports").path
        let path = directory?.path == local ? nil : directory?.path

        guard path != preferences?.reportsPath else { return }

        try update { $0.changeReports(to: path) }
        clearReports()
        await refresh()
    }

    private func clearReports() {
        refreshTask?.cancel()
        refreshTask = nil
        generation = UUID()
        history = History()
        schedule = .checking
        integration = nil
        scheduledInfo = nil
        notice = nil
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

        if let repo = updated.repository, let target = target(for: repo) { updated.repository = target.id }

        if let index = list.firstIndex(where: { $0.id == updated.id }) {
            list[index] = updated
        } else {
            list.append(updated)
        }

        try update { $0.projects = list }
    }

    func target(for repository: String) -> RunnerInfo.Target? {
        scheduledInfo?.targets.first { $0.id.lowercased() == repository.lowercased() }
    }

    func savePrompts(_ prompts: ReviewPrompts) throws {
        var changes = prompts

        for preset in [Preset.react, .expo] {
            guard let text = changes[preset] else { continue }

            if text == preset.prompt || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                changes[preset] = nil
            }
        }

        try update { $0.prompts = changes == ReviewPrompts() ? nil : changes }
    }

    func remove(_ project: Project) throws {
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
        settings.history[settings.reportsPath ?? "reports"] = settings.reportIDs
        change(&settings)
        let next = try profile.saving(settings)

        if ProfileSelection(profile) != ProfileSelection(next) {
            do {
                try store.remember(next)
            } catch {
                self.profile = try? next.saving(profile.preferences)

                if self.profile == nil { clearReports() }

                throw error
            }
        }

        self.profile = next

        if settings.reportsPath == profile.preferences.reportsPath,
            settings.reportIDs != profile.preferences.reportIDs
        {
            refreshTask?.cancel()
            refreshTask = nil
            Task { await refresh() }
        }
    }

    @ObservationIgnored private var monitor: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    var refreshing: Bool { refreshTask != nil }

    deinit {
        monitor?.cancel()
    }

    var busy: Bool {
        running || schedule == .active
    }

    private var reportedRunning: Bool {
        history.latestBatch?.isRunning == true || history.liveAlert?.isRunning == true
    }

    var dryRunUnavailable: String? {
        if running { return "A dry run is in progress." }

        if integration == nil { return "This profile has no verified runner. You can still use local features." }

        if draft != nil || choosingLocation || choosingEditor { return "Finish the current edit first." }

        if schedule == .checking || refreshing { return "Upkeep is checking the schedule." }

        if history.unavailable { return "Upkeep can’t read the reports folder." }

        if let message = schedule.message { return message }

        return reportedRunning
            ? "A recent report still says Running. Wait for an update before you start a dry run." : nil
    }

    var canRun: Bool { dryRunUnavailable == nil }

    var status: String {
        if busy { return "Maintenance running" }

        if let notice { return notice }

        if preferences == nil { return ProjectError.invalid.rawValue }

        if history.unavailable { return "Reports unavailable" }

        if let message = schedule.message { return message }

        if let live = history.liveAlert { return "Live run · \(live.summary)" }

        if let batch = history.batchAlert { return "Batch · \(batch.summary)" }

        return history.latest?.summary ?? "No reports yet"
    }

    var mark: MenuMark {
        if busy { return .running }

        if preferences == nil || notice != nil || schedule.message != nil || history.unavailable
            || history.latest?.hasProblem == true
            || history.liveAlert != nil || history.batchAlert?.hasProblem == true
        {
            return .issue
        }

        guard let latest = history.latest else { return .idle }

        return latest.needsAttention || history.batchAlert != nil ? .review : .clear
    }

    func startMonitoring() {
        guard monitor == nil else { return }

        monitor = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()

                for _ in 0..<15 {
                    do {
                        try await Task.sleep(for: .seconds(4))
                    } catch {
                        return
                    }

                    if self?.busy == true || self?.reportedRunning == true { break }
                }
            }
        }
    }

    func refresh() async {
        if let refreshTask {
            await refreshTask.value

            return
        }

        guard let profile else { return }

        let task = Task(priority: .utility) {
            let runner =
                profile.preferences.reportsPath == nil
                ? nil : Maintenance.verified(in: profile.folder, reports: profile.reports)
            let state = await runner?.schedule() ?? .checking
            let reports = await History.load(profile, runner: runner?.info, schedule: state)

            guard !Task.isCancelled else { return }

            integration = runner
            scheduledInfo = runner?.info ?? Maintenance.scheduledInfo(in: profile.folder)
            history = reports
            schedule = state
            nextRun = Schedule.next(after: .now)
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    func request(for project: Project) -> ProjectRequest? {
        guard let preferences else { return nil }

        return ProjectRequest(project, preferences: preferences)
    }

    func confirmProject(_ project: Project) {
        guard canRun, let integration, let profile, let request = request(for: project) else { return }

        running = true
        notice = nil

        Task {
            defer { running = false }

            do {
                let id = try await integration.runProject(request, in: profile)
                await refreshTask?.value
                await refresh()

                if !history.runs.contains(where: { $0.id == id && $0.rows.first?.report != nil }) {
                    notice = "Upkeep couldn’t read the new project report."
                }
            } catch {
                notice = (error as? ProjectCheckError ?? .response).rawValue
            }
        }
    }

    func confirmDryRun() {
        guard canRun, let integration, let profile else { return }

        let previous = Set(history.runs.map(\.id))
        running = true
        notice = nil

        Task {
            let result = await integration.runDryCheck(in: profile)

            // A refresh that started before the runner finished may still show it as running.
            await refreshTask?.value
            await refresh()

            notice = result.notice(in: history, previous: previous)
            running = false
        }
    }
}
