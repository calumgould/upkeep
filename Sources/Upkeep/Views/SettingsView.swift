import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(
                "Open Upkeep at login",
                isOn: Binding(
                    get: {
                        status == .enabled || status == .requiresApproval
                    },
                    set: setLogin
                )
            )
            .toggleStyle(.switch)
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("This only starts Upkeep. It doesn’t change the quarterly schedule.")
                .foregroundStyle(.secondary)

            if status == .requiresApproval {
                Button("Allow Upkeep in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }

            if let error { Text(error).foregroundStyle(.red) }
        }
        .padding(14)
        .card()
        .onAppear { status = SMAppService.mainApp.status }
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
            self.error = "Upkeep couldn’t change the login item. Check System Settings."
        }

        status = SMAppService.mainApp.status
    }
}
