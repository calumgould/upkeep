import SwiftUI

enum Page: Hashable {
    case history
    case project(Project)
    case preview(Project)
    case maintenance(ReportSummary)
    case settings
    case checkSetup
    case prompts
    case piModels

    var title: String {
        switch self {
        case .history: "History"
        case .project(let project): project.name
        case .preview: "Preview Updates"
        case .maintenance: "Maintenance Report"
        case .settings: "Settings"
        case .checkSetup: "Check Setup"
        case .prompts: "Maintenance Prompts"
        case .piModels: "Pi Model"
        }
    }
}

struct Panel: View {
    let model: Dashboard
    @Binding var path: [Page]
    let close: () -> Void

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

                if model.profile != nil && (path.isEmpty || path.last == .history) {
                    if model.refreshing {
                        ActivityIndicator("Refreshing reports")
                    } else {
                        IconButton(title: "Refresh Reports", symbol: "arrow.clockwise") {
                            Task { await model.refresh() }
                        }
                        .disabled(!model.canStart)
                    }
                }

                if !path.isEmpty {
                    IconButton(title: "Dashboard", symbol: "square.grid.2x2") { path = [] }
                        .keyboardShortcut("1")
                } else if model.profile != nil {
                    IconButton(title: "History", symbol: "clock") { path.append(.history) }
                    IconButton(title: "Settings", symbol: "gearshape") { path.append(.settings) }
                        .disabled(!model.canStart)
                }
            }
            .disabled(model.previewing)

            Group {
                switch path.last {
                case nil where model.profile == nil: ProfileSetup(model: model)
                case nil: DashboardView(model: model, path: $path)
                case .history: RunHistoryView(model: model, path: $path)
                case .maintenance(let report):
                    MaintenanceReportView(model: model, report: report).id(report)
                case .project(let project):
                    ProjectReview(model: model, project: project, path: $path)
                case .preview(let project):
                    if let target = model.target(for: project) {
                        PreviewView(
                            model: model,
                            project: project,
                            target: target,
                            path: $path,
                            prompt: target.prompt
                        )
                    }
                case .settings: SettingsView(model: model, path: $path)
                case .checkSetup: CheckSetupView(model: model)
                case .piModels: PiModelSettings(model: model)
                case .prompts:
                    PromptEditor(model: model, prompts: model.preferences?.prompts ?? MaintenancePrompts()) {
                        path.removeLast()
                    }
                }
            }
            .disabled(model.previewing)

            if model.previewing {
                HStack {
                    ActivityIndicator(model.status)
                    Text(model.status).accessibilityHidden(true)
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
            case .project(let project), .preview(let project):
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
            if path.isEmpty || model.previewing {
                close()
            } else {
                path.removeLast()
            }
        }
    }
}
