import SwiftUI

enum Page: Hashable {
    case history
    case projectHistory(Project)
    case project(Project)
    case preview(Project)
    case schedule(Project)
    case defaultSchedule
    case defaultRunMode
    case maintenance(ReportSummary)
    case settings
    case checkSetup
    case prompts
    case piModels

    var title: String {
        switch self {
        case .history: "History"
        case .projectHistory: "Project History"
        case .project(let project): project.name
        case .preview: "New Run"
        case .schedule: "Schedule"
        case .defaultSchedule: "Default Schedule"
        case .defaultRunMode: "Default Run Mode"
        case .maintenance: "Maintenance Report"
        case .settings: "Settings"
        case .checkSetup: "Check Setup"
        case .prompts: "Maintenance Prompts"
        case .piModels: "Pi Model"
        }
    }
}

struct PanelHeader<Actions: View>: View {
    @Binding var path: [Page]
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: Dimens.Spacing.compact) {
            if let page = path.last {
                IconButton(title: "Back", symbol: "chevron.left") { path.removeLast() }
                    .keyboardShortcut("[", modifiers: .command)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(page.title).font(Typography.pageTitle)
                    .lineLimit(1).help(page.title).accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)

                HStack(spacing: Dimens.Spacing.compact) {
                    actions()

                    IconButton(title: "Dashboard", symbol: "square.grid.2x2") { path = [] }
                        .keyboardShortcut("1")
                }
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                if let icon = NSImage(named: "Upkeep.icns") {
                    Image(nsImage: icon).resizable()
                        .frame(width: Dimens.Control.appIcon, height: Dimens.Control.appIcon)
                        .accessibilityHidden(true)
                }

                Text("Upkeep").font(Typography.appTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                actions()
            }
        }
    }
}

struct Panel: View {
    let model: Dashboard
    @Binding var path: [Page]
    let close: () -> Void

    var body: some View {
        VStack(spacing: Dimens.Spacing.cardInset) {
            Group {
                switch path.last {
                case nil where model.profile == nil:
                    PanelHeader(path: $path) {}
                    ProfileRecovery(model: model)
                case nil:
                    DashboardView(model: model, path: $path)
                case .history:
                    RunHistoryView(model: model, path: $path)
                case .projectHistory(let project):
                    RunHistoryView(model: model, path: $path, project: project).id(project.id)
                case .maintenance(let report):
                    let current = model.reports.first { $0.id == report.id } ?? report
                    MaintenanceReportView(model: model, report: current, path: $path).id(current)
                case .project(let project):
                    ProjectReview(model: model, project: project, path: $path)
                case .schedule(let project):
                    PanelHeader(path: $path) {}
                    ScheduleView(
                        model: model,
                        project: project,
                        path: $path,
                        schedule: model.schedules.entries[project.id]?.schedule ?? Schedule(),
                        useDefault: model.schedules.usesDefault(project.id)
                    )
                    .id(project.id)
                case .defaultRunMode:
                    PanelHeader(path: $path) {}
                    DefaultRunModeView(model: model, path: $path, mode: model.defaultRunMode)
                case .defaultSchedule:
                    PanelHeader(path: $path) {}
                    ScheduleView(
                        model: model,
                        project: nil,
                        path: $path,
                        schedule: model.schedules.defaultSchedule,
                        useDefault: false
                    )
                case .preview(let project):
                    PanelHeader(path: $path) {}

                    if let target = model.target(for: project) {
                        PreviewView(
                            model: model,
                            project: project,
                            target: target,
                            path: $path,
                            prompt: target.prompt,
                            runMode: model.runMode(for: project)
                        )
                    }
                case .settings: SettingsView(model: model, path: $path)
                case .checkSetup: CheckSetupView(model: model, path: $path)
                case .piModels:
                    PanelHeader(path: $path) {}
                    PiModelSettings(model: model)
                case .prompts:
                    PanelHeader(path: $path) {}
                    PromptEditor(model: model, prompts: model.preferences?.prompts ?? MaintenancePrompts()) {
                        path.removeLast()
                    }
                }
            }

            if let error = model.actionError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Dimens.Spacing.large)
        .frame(width: Dimens.Layout.panelWidth)
        .background(.regularMaterial)
        .onChange(of: model.projects, initial: true) {
            switch path.last {
            case .project(let project), .preview(let project), .projectHistory(let project),
                .schedule(let project):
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
            if path.isEmpty {
                close()
            } else {
                path.removeLast()
            }
        }
    }
}
