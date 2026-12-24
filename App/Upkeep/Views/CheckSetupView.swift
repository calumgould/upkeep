import SwiftUI

struct CheckSetupView: View {
    let model: Dashboard
    @State private var started = false
    @State private var checks: SetupChecks?
    @State private var error: ServiceError?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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

                row("node:26-bookworm", checks.image, imageStatus(checks))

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

                Text("Upkeep checks the local Pi catalog. It doesn’t test your credentials with the provider.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if let error {
                if error == .node {
                    row("Node.js", false, error.localizedDescription)
                    Text("The other checks need Node 26.").foregroundStyle(.secondary)
                } else {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                }
            } else {
                HStack {
                    ActivityIndicator("Checking setup")
                    Text("Checking setup…")
                }
                .onAppear {
                    guard !started else { return }

                    started = true
                    Task { await check() }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()

        if checks != nil || error != nil {
            Button("Check Again") {
                started = false
                checks = nil
                error = nil
            }
        }
    }

    private func imageStatus(_ checks: SetupChecks) -> String {
        if checks.image { return "Available locally" }

        return checks.container ? "Run container image pull node:26-bookworm." : "Start Apple Container and retry."
    }

    private func row(_ title: String, _ ready: Bool, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ready ? Color.green : Color.orange)
                .accessibilityLabel(ready ? "Ready" : "Needs attention")

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(verbatim: detail).font(.callout).lineLimit(3).help(detail)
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
