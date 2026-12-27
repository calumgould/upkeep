import SwiftUI

struct CheckSetupView: View {
    let model: Dashboard
    @Binding var path: [Page]
    @State private var started = false
    @State private var checks: SetupChecks?
    @State private var error: ServiceError?

    var body: some View {
        PanelHeader(path: $path) {
            IconButton(title: "Check Again", symbol: "arrow.clockwise") {
                started = false
                checks = nil
                error = nil
            }
            .disabled(checks == nil && error == nil)
        }

        VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
            if let checks {
                row("Node.js", NodeDiscovery.supported(checks.node), checks.node)

                row(
                    "GitHub CLI",
                    checks.github,
                    checks.github ? "Signed in" : "Check your connection and run gh auth login."
                )

                row(
                    "Apple Container",
                    checks.container,
                    checks.container ? "Running" : "Run container system start."
                )

                row("Node.js and PostgreSQL image", checks.image, imageStatus(checks))

                if let version = checks.piVersion {
                    row("Pi CLI", true, version)
                } else {
                    row("Pi CLI", false, "Install a stable Pi 1.x release, version 1.11.0 or later.")
                }

                if let preferences = model.preferences, let option = checks.catalog?.option(for: preferences) {
                    row("Pi model", true, option.identity.name)
                } else {
                    row("Pi model", false, checks.piError ?? "Choose an available model in Settings → Pi Model.")
                }
            } else if let error {
                if error == .node {
                    row("Node.js", false, error.localizedDescription)
                } else {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                }
            } else {
                HStack {
                    ActivityIndicator("Checking setup")
                    Text("Checking setup…")
                }
                .panelStatus()
                .onAppear {
                    guard !started else { return }

                    started = true
                    Task { await check() }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Dimens.Spacing.cardInset)
        .card()
    }

    private func imageStatus(_ checks: SetupChecks) -> String {
        if checks.image { return "upkeep:node26-pg15 is available locally" }

        return checks.container
            ? "Build upkeep:node26-pg15 using the setup steps in Upkeep’s README."
            : "Start Apple Container and retry."
    }

    private func row(_ title: String, _ ready: Bool, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ready ? Color.green : Color.orange)
                .accessibilityLabel(ready ? "Ready" : "Needs attention")

            VStack(alignment: .leading, spacing: Dimens.Spacing.tight) {
                Text(title).font(Typography.heading)
                Text(verbatim: detail).font(Typography.detail).lineLimit(3).help(detail)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func check() async {
        do {
            checks = try await model.service.checkSetup()
        } catch {
            self.error = error as? ServiceError ?? .response
        }
    }
}
