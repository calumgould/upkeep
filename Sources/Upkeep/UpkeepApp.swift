import SwiftUI

@main
struct UpkeepApp: App {
    @State private var model: Dashboard

    init() {
        let dashboard = Dashboard()
        _model = State(initialValue: dashboard)
        dashboard.startMonitoring()
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(model: model)
                .id(model.generation)
                .task { await model.refresh() }
        } label: {
            Image(nsImage: model.mark.image)
                .renderingMode(.template)
                .accessibilityLabel("Upkeep: \(model.status)")
                .help("Upkeep · \(model.status)")
        }
        .menuBarExtraStyle(.window)

        Window("Project", id: "project") {
            if let draft = model.draft {
                ProjectEditor(model: model, adding: draft.name.isEmpty, project: draft)
                    .id(draft.id)
                    .onDisappear { model.draft = nil }
            }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}
