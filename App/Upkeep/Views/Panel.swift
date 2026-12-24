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
                case .maintenance(let report):
                    MaintenanceReportView(model: model, report: report, path: $path).id(report)
                case .project(let project):
                    ProjectReview(model: model, project: project, path: $path)
                case .preview(let project):
                    PanelHeader(path: $path) {}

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
            .disabled(model.previewing)

            if model.previewing {
                HStack {
                    ActivityIndicator(model.status)
                    Text(model.status).accessibilityHidden(true)
                }
                .frame(minHeight: Dimens.Control.minimumHeight)
            } else if let error = model.actionError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Dimens.Spacing.large)
        .frame(width: Dimens.Layout.panelWidth)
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
