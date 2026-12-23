import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: Dashboard
    let editPrompts: () -> Void
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel("Local profile")
                Spacer()
                Button("New…") { choose(.new) }
                Button("Open…") { choose(.open) }
            }

            if let profile = model.profile {
                Text(profile.folder.path).lineLimit(1).truncationMode(.middle).help(profile.folder.path)
                Divider()

                HStack {
                    SectionLabel("Reports")
                    Spacer()

                    if profile.preferences.reportsPath != nil {
                        Button("Reset") { choose(.reset) }.help("Use the profile’s reports folder")
                    }

                    Button("Choose…") { choose(.reports) }
                }

                Text(profile.reports.path).lineLimit(1).truncationMode(.middle).help(profile.reports.path)
            }

            if let error = model.locationError { Text(error).foregroundStyle(.red) }
        }
        .disabled(!model.canSwitch || model.choosingLocation)
        .padding(14)
        .card()

        Button(action: editPrompts) {
            HStack {
                Label("Review prompts", systemImage: "text.bubble").font(.headline)
                Spacer()
                Text("React & Expo").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .card()
        }
        .buttonStyle(HoverStyle())
        .disabled(model.preferences == nil || !model.canSwitch || model.choosingLocation)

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
            .disabled(model.choosingEditor || model.choosingLocation || model.preferences == nil)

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

            Text("This only starts Upkeep. It doesn’t start any checks.")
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

    private enum Location { case new, open, reports, reset }

    private func choose(_ location: Location) {
        guard model.canSwitch, !model.choosingLocation else { return }

        model.choosingLocation = true
        model.locationError = nil

        Task {
            defer { model.choosingLocation = false }

            do {
                if location == .reset {
                    try await model.changeReports(to: nil)
                    return
                }

                NSApp.activate()

                if location == .new {
                    let panel = NSSavePanel()
                    panel.title = "New Profile"
                    panel.prompt = "Create"
                    panel.nameFieldStringValue = "Upkeep Profile"

                    guard await panel.begin() == .OK, let url = panel.url else { return }

                    try await model.select(Profile.create(at: url))
                    return
                }

                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = false
                panel.resolvesAliases = false
                panel.prompt = location == .open ? "Open Profile" : "Choose Reports"

                guard await panel.begin() == .OK, let url = panel.url else { return }

                if location == .reports {
                    try await model.changeReports(to: url)
                } else {
                    let next = try Profile.open(url)
                    let paths = [next.preferences.reportsPath, next.preferences.editor?.path].compactMap { $0 }

                    if !paths.isEmpty {
                        let alert = NSAlert()
                        alert.messageText = "Use this profile’s reports or editor?"
                        alert.informativeText = paths.joined(separator: "\n")
                        alert.addButton(withTitle: "Open Profile")
                        alert.addButton(withTitle: "Cancel")

                        guard alert.runModal() == .alertFirstButtonReturn else { return }
                    }

                    try await model.select(next)
                }
            } catch {
                model.locationError = error.localizedDescription
            }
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
