import Foundation
import Observation

@Observable @MainActor
final class Dashboard {
    var history = History()
    var schedule = Schedule.checking
    var nextRun = Schedule.next(after: .now)
    private(set) var running = false
    var notice: String?

    @ObservationIgnored private var monitor: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    var refreshing: Bool { refreshTask != nil }

    deinit {
        monitor?.cancel()
    }

    var busy: Bool {
        running || schedule == .active || history.latest?.isRunning == true || history.liveAlert?.isRunning == true
    }

    var canRun: Bool { schedule == .loaded && !busy && !history.unavailable }

    var status: String {
        if busy { return "Maintenance running" }

        if history.unavailable { return "Reports unavailable" }

        if let message = schedule.message { return message }

        if history.liveAlert != nil { return "Live run needs attention" }

        return history.latest?.summary ?? "No reports yet"
    }

    var mark: MenuMark {
        if busy { return .running }

        if schedule.message != nil || history.unavailable || history.latest?.hasProblem == true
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

                    if self?.busy == true { break }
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
            async let reports = History.load()
            async let state = Maintenance.schedule()
            (history, schedule) = await (reports, state)
            nextRun = Schedule.next(after: .now)
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    func confirmDryRun() {
        guard canRun else { return }

        running = true
        notice = nil

        Task {
            let result = await Maintenance.runDryCheck()

            // A refresh that started before the runner finished may still show it as running.
            await refreshTask?.value
            await refresh()
            notice = result
            running = false
        }
    }
}
