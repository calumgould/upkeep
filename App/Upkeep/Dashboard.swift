import Foundation
import Observation

@Observable @MainActor
final class Dashboard {
    let service: MaintenanceClient
    private(set) var reports: [ReportSummary] = []
    private(set) var refreshing = false
    private(set) var statusIssue: String?
    private(set) var previewing = false
    var actionError: String?
    var draft: Project?
    var hasPromptEdits = false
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
    var canSwitch: Bool { draft == nil && !previewing && !choosingEditor }
    var canStart: Bool { profile != nil && canSwitch && !choosingLocation }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Upkeep"), service: MaintenanceClient) {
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
        generation = UUID()
        reports = []
        refreshing = false
        statusIssue = nil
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

        guard updated.hasSource else { throw ProjectError.source }

        if let index = list.firstIndex(where: { $0.id == updated.id }) {
            list[index] = updated
        } else {
            list.append(updated)
        }

        try update { $0.projects = list }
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

    var latestPreview: ReportSummary? { reports.first { $0.outcome != .archived } }

    var status: String {
        if previewing { return "Previewing updates…" }

        if profileUnavailable { return "Profile unavailable" }

        if profile == nil { return "Choose a profile" }

        if let statusIssue { return statusIssue }

        if let report = latestPreview { return "\(report.title) · \(report.repo)" }

        return "Ready"
    }

    var mark: MenuMark {
        if previewing { return .running }

        if profileUnavailable || statusIssue != nil || latestPreview?.outcome == .blocked { return .issue }

        return .idle
    }

    func latest(for project: Project) -> ReportSummary? {
        reports.first { $0.outcome != .archived && $0.project == project.id && $0.repo == project.repository }
    }

    func refresh() async {
        guard let profile, !refreshing else { return }

        refreshing = true
        let current = generation

        do {
            let results = try await service.reports(in: profile)

            guard generation == current else { return }

            reports = results
            statusIssue = nil
        } catch {
            guard generation == current else { return }

            statusIssue = (error as? ServiceError ?? .response).localizedDescription
        }

        refreshing = false
    }

    func preview(_ project: Project, owner: String, prompt: String, pi: PiSelection) async -> ReportSummary? {
        guard canStart, !refreshing, let profile else { return nil }

        previewing = true
        actionError = nil
        defer { previewing = false }

        do {
            let report = try await service.preview(profile, project: project, owner: owner, prompt: prompt, pi: pi)
            await refresh()
            return report
        } catch {
            actionError = (error as? ServiceError ?? .response).localizedDescription
            return nil
        }
    }

    func target(for project: Project) -> ProjectTarget? {
        guard let preferences else { return nil }

        return ProjectTarget(project, preferences: preferences)
    }
}
