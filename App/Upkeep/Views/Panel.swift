import SwiftUI

enum Page: Hashable {
    case history
    case project(Project)
    case automation
    case schedule
    case setup(Project)
    case maintenance(ReportSummary)
    case settings
    case prompts
    case check(Project)

    var title: String {
        switch self {
        case .history: "History"
        case .project(let project): project.name
        case .automation: "Automation"
        case .schedule: "Schedule"
        case .setup: "Set Up Automation"
        case .maintenance: "Maintenance Report"
        case .settings: "Settings"
        case .prompts: "Review Prompts"
        case .check: "Preview updates?"
        }
    }
}

struct Panel: View {
    let model: Dashboard
    @Binding var path: [Page]
    let close: () -> Void

    private var showsRefresh: Bool {
        guard model.activity == nil, !model.choosingEditor, model.showingRefresh else { return false }

        switch path.last {
        case nil, .project, .history, .automation: return true
        default: return false
        }
    }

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

                if showsRefresh {
                    ActivityIndicator("Checking reports and automation")
                }

                if !path.isEmpty {
                    IconButton(title: "Dashboard", symbol: "square.grid.2x2") { path = [] }
                        .keyboardShortcut("1")
                }
            }
            .disabled(model.activity != nil)

            Group {
                switch path.last {
                case nil where model.profile == nil: ProfileSetup(model: model)
                case nil: DashboardView(model: model, path: $path)
                case .history:
                    RunHistoryView(model: model, path: $path)
                case .maintenance(let report):
                    MaintenanceReportView(model: model, report: report, path: $path).id(report)
                case .project(let project):
                    ProjectReview(model: model, project: project, path: $path)
                case .automation: AutomationView(model: model, path: $path)
                case .schedule:
                    ScheduleEditor(model: model, schedule: model.automation.schedule) { path.removeLast() }
                case .setup(let project):
                    AutomationSetup(model: model, project: project, preview: false, path: $path)
                case .settings: SettingsView(model: model) { path.append(.prompts) }
                case .prompts:
                    PromptEditor(model: model, prompts: model.preferences?.prompts ?? ReviewPrompts()) {
                        path.removeLast()
                    }
                case .check(let project):
                    AutomationSetup(model: model, project: project, preview: true, path: $path)
                }
            }
            .disabled(model.activity != nil)

            if let activity = model.activity {
                HStack {
                    ActivityIndicator(activity)
                    Text(activity).accessibilityHidden(true)
                }
            } else if let error = model.actionError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 396)
        .background(.regularMaterial)
        .onChange(of: model.projects, initial: true) {
            switch path.last {
            case .project(let project), .check(let project), .setup(let project):
                if !model.projects.contains(project) { path = [] }
            default: break
            }
        }
        .onChange(of: path) {
            model.editorError = nil
            model.actionError = nil
        }
        .focusable()
        .focusEffectDisabled()
        .onExitCommand {
            if path.isEmpty || model.activity != nil {
                close()
            } else {
                path.removeLast()
            }
        }
    }
}
