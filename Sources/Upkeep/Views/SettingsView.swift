import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: Dashboard
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel("Editor")
                    Text(model.preferences?.editor?.name ?? "macOS default").font(.headline).lineLimit(1)
                }

                Spacer()

                if model.preferences?.editor != nil {
                    Button("Reset") { model.remember(nil) }.help("Use the macOS default")
                }

                Button("Choose…") { Task { await model.chooseEditor() } }
            }
            .disabled(model.choosingEditor || model.preferences == nil)

            Text(
                model.preferences?.editor == nil
                    ? "Upkeep uses the default app for a source file. You can choose a different editor here."
                    : "Upkeep opens all project folders in this editor. Reset to use the macOS default."
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if let error = model.editorError { Text(error).foregroundStyle(.red) }
        }
        .padding(14)
        .card()

        VStack(alignment: .leading, spacing: 12) {
            Toggle(
                "Open Upkeep at login",
                isOn: Binding(
                    get: { status == .enabled },
                    set: setLogin
                )
            )
            .toggleStyle(.switch)
            .disabled(status == .requiresApproval || status == .notFound)
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("This only starts Upkeep. It doesn’t change the quarterly schedule.")
                .foregroundStyle(.secondary)

            if status == .requiresApproval {
                Text("Upkeep needs your approval to open at login.")
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            } else if status == .notFound {
                Text("macOS couldn’t find the login item for Upkeep.")
            }

            if let error { Text(error).foregroundStyle(.red) }
        }
        .padding(14)
        .card()
        .onAppear { status = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }

            error = nil
        } catch {
            self.error = "Upkeep couldn’t change this setting. Check Login Items in System Settings."
        }

        status = SMAppService.mainApp.status
    }
}
