import SwiftUI

@main
struct UpkeepApp: App {
    @NSApplicationDelegateAdaptor(StatusMenu.self) private var menu
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        let model = menu.model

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
        .onChange(of: model.draft?.id) {
            guard model.draft != nil else { return }

            menu.closePanel()
            NSApp.activate()
            openWindow(id: "project")
        }
        .onChange(of: model.generation) { menu.navigate([]) }
        .onChange(of: model.status, initial: true) { menu.updateStatus() }
        .onChange(of: model.mark) { menu.updateStatus() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                shortcut(.settings)
            }
            CommandGroup(after: .newItem) {
                shortcut(.history)
                shortcut(.refresh)
            }
            CommandGroup(replacing: .appTermination) {
                shortcut(.quit)
            }
        }
    }

    private func shortcut(_ command: StatusMenu.Command) -> some View {
        Button(command.title) { menu.perform(command) }
            .keyboardShortcut(KeyEquivalent(command.rawValue))
    }
}
