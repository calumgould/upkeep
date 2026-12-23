import SwiftUI

enum Page: Hashable {
    case history
    case batch(String)
    case project(Project, String?)
    case settings
    case confirm

    var title: String {
        switch self {
        case .history: "Run history"
        case .batch: "Run details"
        case .project(let project, _): project.name
        case .settings: "Settings"
        case .confirm: "Start a dry run?"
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
                } else {
                    if let icon = NSImage(named: "Upkeep.icns") {
                        Image(nsImage: icon).resizable().frame(width: 38, height: 38).accessibilityHidden(true)
                    }

                    Text("Upkeep").font(.system(size: 20, weight: .bold, design: .rounded))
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
                RunHistoryView(history: model.history) { path.append(.batch($0.id)) }
            case .batch(let id):
                if let batch = run(id) {
                    RunLabel(batch: batch)
                    ProjectList(batch: batch, path: $path)
                } else {
                    Text("This run is no longer available.")
                }
            case .project(let project, let id):
                ProjectReview(project: project, batch: run(id))
            case .settings: SettingsView()
            case .confirm: DryRunConfirmation(model: model) { path = [] }
            }
        }
        .padding(16)
        .frame(width: 396)
        .background(.regularMaterial)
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
