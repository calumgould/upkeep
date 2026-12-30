import SwiftUI

struct CheckSetupView: View {
    let model: Dashboard
    @Binding var path: [Page]
    @State private var checks: SetupChecks?
    @State private var error: ServiceError?
    @State private var confirmingBuild = false
    @State private var checking = false

    var body: some View {
        PanelHeader(path: $path) {
            IconButton(title: "Check Again", symbol: "arrow.clockwise") { Task { await check() } }
                .disabled(checking || model.buildingImage)
        }

        VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
            if model.firstLaunch {
                Text("Welcome to Upkeep").font(Typography.pageTitle)
                Text("Open Upkeep from the menu bar. Check the tools below before adding a project.")
                Divider()
            }

            if checking {
                ActivityIndicator("Checking setup").panelStatus()
            } else if let checks {
                row("Node.js", true, checks.node)
                row(
                    "GitHub CLI",
                    checks.github,
                    checks.github ? "Signed in" : "After installing, run gh auth login in Terminal."
                )
                if !checks.githubInstalled, let url = URL(string: "https://cli.github.com/") {
                    Link("Install GitHub CLI", destination: url)
                }

                row(
                    "Apple Container",
                    checks.container,
                    checks.container ? "Running" : "After installing, run container system start in Terminal."
                )
                if !checks.containerInstalled,
                    let url = URL(string: "https://github.com/apple/container/releases/latest")
                {
                    Link("Install Apple Container", destination: url)
                }

                if let version = checks.piVersion {
                    row("Pi CLI", true, version)
                    if let preferences = model.preferences, let option = checks.catalog?.option(for: preferences) {
                        row("Pi model", true, option.identity.name)
                    } else {
                        row("Pi model", false, checks.piError ?? "In Pi, use /login and /model.")
                        if checks.catalog != nil {
                            Button("Choose Model…") { path.append(.piModels) }
                        } else {
                            Text("Start pi in Terminal, then use /login and /model.").font(Typography.detail)
                        }
                    }
                } else {
                    row("Pi CLI", false, "npm install -g @earendil-works/pi-coding-agent@1")
                    Text("Start pi in Terminal, then use /login and /model.").font(Typography.detail)
                }

                if model.buildingImage {
                    HStack {
                        ActivityIndicator("Building image")
                        Text("Building the container image…")
                    }
                } else if checks.image {
                    row("Node.js and PostgreSQL image", true, "Available locally")
                } else {
                    row("Node.js and PostgreSQL image", false, "Build the disposable workspace image on this Mac.")
                    if let issue = model.imageBuildError {
                        Text(issue).foregroundStyle(.red)
                    }
                    Button("Build Image…") { confirmingBuild = true }
                        .disabled(!checks.container || !model.canStart || !model.runningProjects.isEmpty)
                }
            } else if let error {
                if error == .node {
                    row("Node.js", false, error.localizedDescription)
                    if let url = URL(string: "https://nodejs.org/en/download") {
                        Link("Install Node.js 26", destination: url)
                    }
                } else {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Dimens.Spacing.cardInset)
        .card()
        .task { await check() }
        .alert("Build the Upkeep image?", isPresented: $confirmingBuild) {
            Button("Cancel", role: .cancel) {}
            Button("Build Image") {
                Task {
                    await model.buildImage()
                    await check()
                }
            }
        } message: {
            Text(
                "Apple Container will download Node.js and PostgreSQL packages and store the image on this Mac. PostgreSQL won’t be installed on macOS."
            )
        }

        if checks?.image == true && model.firstLaunch {
            Button("Go to Dashboard") { path = [] }.buttonStyle(.glassProminent)
        }
    }

    private func row(_ title: String, _ ready: Bool, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ready ? Color.green : Color.orange)
                .accessibilityLabel(ready ? "Ready" : "Needs attention")

            VStack(alignment: .leading, spacing: Dimens.Spacing.tight) {
                Text(title).font(Typography.heading)
                Text(verbatim: detail).font(Typography.detail).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func check() async {
        guard !checking else { return }

        checking = true
        error = nil
        defer { checking = false }

        do {
            checks = try await model.service.checkSetup()
        } catch {
            checks = nil
            self.error = (error as? ServiceError) ?? .response
        }
    }
}
