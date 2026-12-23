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
    // Only a successful refresh can distinguish an empty first project list from a missing one.
    private var discoveredProjects: [Project]?
    var history = History() {
        didSet {
            guard preferences?.projects == nil, !history.unavailable else { return }

            let previous = discoveredProjects ?? []
            discoveredProjects = previous + history.availableProjects.filter { !previous.contains($0) }
        }
    }

    var schedule = Schedule.checking
    var nextRun = Schedule.next(after: .now)
    private(set) var running = false
    var notice: String?
    var draft: Project?
    var editorError: String?
    var choosingEditor = false

    private let preferencesFile: URL
    private(set) var preferences: Preferences?

    init(preferencesFile: URL = Preferences.file) {
        self.preferencesFile = preferencesFile
        preferences = try? Preferences.read(from: preferencesFile)
    }

    private var projectList: [Project]? { preferences?.projects ?? discoveredProjects }
    var projects: [Project] { projectList ?? [] }

    private func editableProjects() throws -> [Project] {
        guard preferences != nil else { throw ProjectError.invalid }

        guard let projectList else { throw ProjectError.discovery }

        return projectList
    }

    func save(_ project: Project) throws {
        var list = try editableProjects()
        var updated = project
        updated.name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)

        if let index = list.firstIndex(where: { $0.id == updated.id }) {
            list[index] = updated
        } else if let index = list.firstIndex(where: { $0.path == nil && $0.reportID == updated.reportID }) {
            updated.id = list[index].id
            updated.icon = list[index].icon
            list[index] = updated
        } else {
            list.append(updated)
        }

        try update { $0.projects = list }
    }

    func remove(_ project: Project) throws {
        let remaining = try editableProjects().filter { $0.id != project.id }
        try update { $0.projects = remaining }
    }

    func setEditor(_ editor: Editor?) throws {
        try update { $0.editor = editor }
        editorError = nil
    }

    private func update(_ change: (inout Preferences) -> Void) throws {
        guard var next = preferences else { throw ProjectError.invalid }

        change(&next)
        try next.write(to: preferencesFile)
        preferences = next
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
        history.latest?.isRunning == true || history.liveAlert?.isRunning == true
    }

    var dryRunUnavailable: String? {
        if running { return "A dry run is in progress." }

        if schedule == .checking { return "Upkeep is checking the schedule." }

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

        return history.latest?.summary ?? "No reports yet"
    }

    var mark: MenuMark {
        if busy { return .running }

        if preferences == nil || notice != nil || schedule.message != nil || history.unavailable
            || history.latest?.hasProblem == true
            || history.liveAlert != nil
        {
            return .issue
        }

        guard let latest = history.latest else { return .idle }

        return latest.needsAttention ? .review : .clear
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

        let task = Task(priority: .utility) {
            let state = await Maintenance.schedule()
            let reports = await History.load(schedule: state)

            history = reports
            schedule = state
            nextRun = Schedule.next(after: .now)
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    func confirmDryRun() {
        guard canRun else { return }

        let previous = Set(history.runs.map(\.id))
        running = true
        notice = nil

        Task {
            let result = await Maintenance.runDryCheck()

            // A refresh that started before the runner finished may still show it as running.
            await refreshTask?.value
            await refresh()

            notice = result.notice(in: history, previous: previous)
            running = false
        }
    }
}
