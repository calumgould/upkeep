import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: Dashboard
    @Binding var path: [Page]
    @State private var status = SMAppService.mainApp.status
    @State private var activationObserver: NotificationCenter.ObservationToken?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel("Profile")
                Spacer()
                Button("Create Profile…") { model.choose(.new) }
                Button("Open Profile…") { model.choose(.open) }
            }

            if let profile = model.profile {
                Text(profile.folder.path).lineLimit(1).truncationMode(.middle).help(profile.folder.path)
            }

            if let error = model.locationError { Text(error).foregroundStyle(.red) }
        }
        .disabled(!model.canSwitch || model.choosingLocation)
        .padding(14)
        .card()

        VStack(spacing: 0) {
            settingsButton(.piModels, symbol: "cpu")
            Divider()
            settingsButton(.prompts, symbol: "text.bubble")
        }
        .card()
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
                    .accessibilityLabel("Choose Editor…")
            }
            .disabled(model.choosingEditor || model.choosingLocation || model.preferences == nil)

            Text(
                model.preferences?.editor == nil
                    ? "Upkeep uses the default app for a source file in each project."
                    : "This editor opens all project folders in this profile."
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if let error = model.editorError { Text(error).foregroundStyle(.red) }
        }
        .padding(14)
        .card()

        VStack(alignment: .leading, spacing: 0) {
            settingsButton(.checkSetup, symbol: "checkmark.circle")
                .disabled(!model.canStart)

            Text("Checks your GitHub sign-in online. All other checks run locally.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding([.horizontal, .bottom], 12)
        }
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

            Text("Opening Upkeep doesn’t start any checks.")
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
        .onAppear {
            status = SMAppService.mainApp.status
            activationObserver = NotificationCenter.default.addObserver(
                for: NSApplication.DidBecomeActiveMessage.self
            ) { [status = $status] _ in
                status.wrappedValue = SMAppService.mainApp.status
            }
        }
        .onDisappear { activationObserver = nil }
    }

    private func settingsButton(_ page: Page, symbol: String) -> some View {
        Button {
            path.append(page)
        } label: {
            HStack {
                Label(page.title, systemImage: symbol).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(12)
        }
        .buttonStyle(HoverStyle())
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

struct ProfileSetup: View {
    let model: Dashboard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.profileUnavailable ? "Can’t open the saved profile" : "Choose a profile")
                .font(.headline)

            Text(
                model.profileUnavailable
                    ? "Open the profile again or choose another folder."
                    : "Choose where to save your project list, settings and reports on this Mac."
            )
            .foregroundStyle(.secondary)

            if let error = model.locationError { Text(error).foregroundStyle(.red) }

            HStack {
                Spacer()
                let create = Button("Create Profile…") { model.choose(.new) }
                let open = Button("Open Profile…") { model.choose(.open) }

                if model.profileUnavailable {
                    create
                    open.buttonStyle(.borderedProminent)
                } else {
                    open
                    create.buttonStyle(.borderedProminent)
                }
            }
            .disabled(!model.canSwitch || model.choosingLocation)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()
    }
}

fileprivate extension Dashboard {
    enum Location { case new, open }

    func choose(_ location: Location) {
        guard canSwitch, !choosingLocation else { return }

        choosingLocation = true
        locationError = nil

        Task {
            defer { choosingLocation = false }

            do {
                NSApp.activate()

                if location == .new {
                    let panel = NSSavePanel()
                    panel.title = "New Profile"
                    panel.prompt = "Create"
                    panel.message = "Name a new folder for your profile."
                    panel.nameFieldStringValue = "Upkeep"

                    guard await panel.begin() == .OK, let url = panel.url else { return }

                    try await select(Profile.create(at: url))
                    return
                }

                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = false
                panel.resolvesAliases = false
                panel.prompt = "Open Profile"
                panel.message = "Choose the folder that contains Upkeep.json."

                guard await panel.begin() == .OK, let url = panel.url else { return }

                let next = try Profile.open(url)

                if let editor = next.preferences.editor {
                    let alert = NSAlert()
                    alert.messageText = "Use this editor for the profile?"
                    alert.informativeText = editor.path
                    alert.addButton(withTitle: "Open Profile")
                    alert.addButton(withTitle: "Cancel")

                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                }

                try await select(next)
            } catch {
                locationError = error.localizedDescription
            }
        }
    }
}
