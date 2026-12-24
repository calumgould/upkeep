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
    var profileFolder: URL { store.folder }
    var preferences: Preferences? { profile?.preferences }
    var projects: [Project] { preferences?.projects ?? [] }
    var isBusy: Bool { draft != nil || previewing || choosingEditor }
    var canStart: Bool { profile != nil && !isBusy }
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

    var latestPreview: ReportSummary? { reports.first { $0.outcome != .archived } }

    var currentProposals: [ReportSummary] {
        var linked = Dictionary(
            uniqueKeysWithValues: projects.compactMap { project in
                project.repository.map { (project.id, $0) }
            }
        )

        return reports.filter { report in
            guard report.outcome == .preview, linked[report.project] == report.repo else { return false }

            // History is newest first. A successful preview supersedes all earlier proposals, even with no diff.
            linked.removeValue(forKey: report.project)
            return report.hasProposedChanges
        }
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
        if previewing { return "Previewing updates…" }

        if profile == nil { return "Profile unavailable" }

        if let statusIssue { return statusIssue }

        if let report = latestPreview { return "\(report.title) · \(report.repo)" }

        return "Ready"
    }

    var mark: MenuMark {
        if previewing { return .running }

        if profile == nil || statusIssue != nil || latestPreview?.outcome == .blocked { return .issue }

        return .idle
    }

    func latest(for project: Project) -> ReportSummary? {
        reports.first { $0.outcome != .archived && $0.project == project.id && $0.repo == project.repository }
    }

    func refresh() async {
        guard let profile, !refreshing else { return }

        refreshing = true
        defer { refreshing = false }

        do {
            reports = try await service.reports(in: profile)
            statusIssue = nil
        } catch {
            statusIssue = (error as? ServiceError ?? .response).localizedDescription
        }
    }

    func preview(_ project: Project, owner: String, prompt: String, pi: PiSelection) async -> ReportSummary? {
        guard canStart, !refreshing, let profile else { return nil }

        previewing = true
        actionError = nil
        defer { previewing = false }

        do {
            let report = try await service.preview(profile, project: project, owner: owner, prompt: prompt, pi: pi)

            // Keep the confirmed result even if the history refresh fails.
            reports.removeAll { $0.id == report.id }
            reports.insert(report, at: 0)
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
