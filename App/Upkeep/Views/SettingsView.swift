import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: Dashboard
    @Binding var path: [Page]
    @State private var status = SMAppService.mainApp.status
    @State private var activationObserver: NotificationCenter.ObservationToken?
    @State private var error: String?

    var body: some View {
        PanelHeader(path: $path) {
            OpenFolderButton(title: "Open Profile Folder", folder: model.profileFolder, model: model)
                .panelIcon("Open Profile Folder")
                .disabled(!model.canStart)
        }

        VStack(spacing: 0) {
            settingsButton(.piModels, symbol: "cpu")
            Divider()
            settingsButton(.prompts, symbol: "text.bubble")
        }
        .card()
        .disabled(!model.canStart)

        VStack(alignment: .leading, spacing: Dimens.Spacing.row) {
            HStack {
                VStack(alignment: .leading, spacing: Dimens.Spacing.compact) {
                    SectionLabel("Editor")
                    Text(model.preferences?.editor?.name ?? "macOS default").font(Typography.heading).lineLimit(1)
                }

                Spacer()

                if model.preferences?.editor != nil {
                    Button("Reset") { model.remember(nil) }.help("Use the macOS default")
                }

                Button("Choose…") { Task { await model.chooseEditor() } }
                    .accessibilityLabel("Choose Editor…")
            }
            .disabled(!model.canStart)

            if let error = model.editorError { Text(error).foregroundStyle(.red) }
        }
        .padding(Dimens.Spacing.cardInset)
        .card()

        settingsButton(.checkSetup, symbol: "checkmark.circle")
            .disabled(!model.canStart)
            .help("Contacts GitHub to check your sign-in")
            .card()

        VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
            Toggle(
                "Open Upkeep at login",
                isOn: Binding(
                    get: { status == .enabled },
                    set: setLogin
                )
            )
            .toggleStyle(.switch)
            .disabled(status == .requiresApproval)
            .frame(maxWidth: .infinity, alignment: .leading)

            if status == .requiresApproval {
                Text("Upkeep needs your approval to open at login.")
            } else if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }

            if status == .requiresApproval || error != nil {
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        .padding(Dimens.Spacing.cardInset)
        .card()
        .onAppear {
            status = SMAppService.mainApp.status
            activationObserver = NotificationCenter.default.addObserver(
                for: NSApplication.DidBecomeActiveMessage.self
            ) { [status = $status, error = $error] _ in
                let current = SMAppService.mainApp.status
                if current != status.wrappedValue { error.wrappedValue = nil }

                status.wrappedValue = current
            }
        }
        .onDisappear { activationObserver = nil }
    }

    private func settingsButton(_ page: Page, symbol: String) -> some View {
        Button {
            path.append(page)
        } label: {
            HStack {
                Label(page.title, systemImage: symbol).font(Typography.heading)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(Dimens.Spacing.medium)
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

            status = SMAppService.mainApp.status
            error = nil

            if enabled && status != .enabled && status != .requiresApproval {
                error = "macOS couldn’t confirm that Upkeep will open at login."
            }
        } catch {
            status = SMAppService.mainApp.status
            self.error = error.localizedDescription
        }
    }
}

struct ProfileRecovery: View {
    let model: Dashboard

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.row) {
            Text("Can’t open the profile").font(Typography.heading)
            Text("Check Upkeep.json and the reports folder.")

            HStack {
                if Project.directory(at: model.profileFolder.path) != nil {
                    OpenFolderButton(title: "Open Profile Folder", folder: model.profileFolder, model: model)
                } else {
                    OpenFolderButton(
                        title: "Open Upkeep Folder",
                        folder: model.profileFolder.deletingLastPathComponent(),
                        model: model
                    )
                }

                Spacer()
                Button("Try Again") { Task { await model.retryProfile() } }
                    .buttonStyle(.borderedProminent)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Dimens.Spacing.cardInset)
        .card()
    }
}
