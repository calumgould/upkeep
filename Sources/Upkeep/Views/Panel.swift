import SwiftUI

enum Page: Hashable {
    case history
    case batch(String)
    case project(Project, String?)
    case settings
    case prompts
    case check(Project)
    case confirm

    var title: String {
        switch self {
        case .history: "Run history"
        case .batch: "Run details"
        case .project(let project, _): project.name
        case .settings: "Settings"
        case .prompts: "Review prompts"
        case .check: "Check this project?"
        case .confirm: "Check scheduled projects?"
        }
    }
}

struct Panel: View {
    let model: Dashboard
    @State var path: [Page] = []

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                if let page = path.last {
                    IconButton(title: "Back", symbol: "chevron.left") { path.removeLast() }
                        .keyboardShortcut("[", modifiers: .command)

                    Text(page.title).font(.system(size: 17, weight: .semibold))
                        .lineLimit(1).help(page.title).accessibilityAddTraits(.isHeader)
                } else {
                    if let icon = NSImage(named: "Upkeep.icns") {
                        Image(nsImage: icon).resizable().frame(width: 38, height: 38).accessibilityHidden(true)
                    }

                    Text("Upkeep").font(.system(size: 20, weight: .bold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                }

                Spacer()

                IconButton(title: "Refresh reports", symbol: "arrow.clockwise") {
                    Task { await model.refresh() }
                }
                .keyboardShortcut("r")
                .disabled(model.refreshing)
                .opacity(model.refreshing ? 0.45 : 1)

                if path.isEmpty {
                    IconButton(title: "Settings", symbol: "gearshape") { path.append(.settings) }
                        .keyboardShortcut(",")
                } else {
                    IconButton(title: "Dashboard", symbol: "square.grid.2x2") { path = [] }
                        .keyboardShortcut("1")
                }
            }

            switch path.last {
            case nil: DashboardView(model: model, path: $path)
            case .history:
                RunHistoryView(history: model.history, directory: model.profile?.reports) {
                    path.append(.batch($0.id))
                }
            case .batch(let id):
                if let batch = run(id) {
                    VStack(alignment: .leading, spacing: 4) {
                        RunLabel(batch: batch)
                        Text(batch.summary).font(.callout).foregroundStyle(.secondary)
                    }

                    let projects = batch.rows.map { row in
                        batch.single
                            ? Project(id: row.id, name: row.id, repository: row.id) : Project.reportOnly(row.id)
                    }
                    ProjectList(projects: projects, history: History(runs: [batch]), historical: true, path: $path)
                } else {
                    Text("This run is no longer available.")
                }
            case .project(let project, let id):
                let batch = id == nil ? model.history.latest(for: project) : run(id)
                let linked = model.projects.first {
                    batch?.single == true ? $0.repository == project.repository : $0.reportID == project.reportID
                }
                let selected = id == nil ? project : linked ?? project
                ProjectReview(model: model, project: selected, batch: batch) { path.append(.check(selected)) }
            case .settings: SettingsView(model: model) { path.append(.prompts) }
            case .prompts:
                PromptEditor(model: model, prompts: model.preferences?.prompts ?? ReviewPrompts()) {
                    path.removeLast()
                }
            case .check(let project):
                DryRunConfirmation(model: model, project: project) { path = [] }
            case .confirm: DryRunConfirmation(model: model) { path = [] }
            }
        }
        .padding(16)
        .frame(width: 396)
        .background(.regularMaterial)
        .onChange(of: model.projects, initial: true) {
            switch path.last {
            case .project(let project, nil), .check(let project):
                if !model.projects.contains(project) { path = [] }
            default: break
            }
        }
        .onChange(of: path) { model.editorError = nil }
        .onExitCommand {
            if path.isEmpty {
                NSApp.keyWindow?.orderOut(nil)
            } else {
                path.removeLast()
            }
        }
    }

    private func run(_ id: String?) -> Batch? {
        model.history.runs.first { $0.id == id }
    }
}
