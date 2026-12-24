import SwiftUI

struct PreviewView: View {
    let model: Dashboard
    let project: Project
    let target: ProjectTarget
    @Binding var path: [Page]
    @State var prompt: String
    @State var runMode: RunMode
    @State private var owner: String?
    @State private var pi: PiSelection?
    @State private var error: String?
    @State private var repository: PullRequestTarget?
    @State private var askingForApproval = false
    @State private var approvalError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.row) {
            if let owner {
                Text(verbatim: "\(owner)/\(target.repo) · main").font(Typography.heading).textSelection(.enabled)

                if let pi {
                    Text(verbatim: "Pi: \(pi.model.name) · Requested thinking: \(pi.thinking.rawValue)")
                        .textSelection(.enabled)
                } else {
                    Label(
                        model.preferences?.piModel == nil ? "No default Pi model" : "Pi model unavailable",
                        systemImage: "exclamationmark.triangle"
                    )
                }
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            } else {
                HStack {
                    ActivityIndicator("Checking GitHub account and Pi model")
                    Text("Checking GitHub account and Pi model…")
                }
                .panelStatus()
                .task { await load() }
            }

            RunModePicker(selection: $runMode)
                .help("Change the mode for this run only.")

            if runMode == .pullRequest, let owner {
                if let approvalError {
                    Text(verbatim: approvalError).foregroundStyle(.red)
                    Button("Try Again") { self.approvalError = nil }
                } else if repository == nil {
                    ActivityIndicator("Checking repository")
                        .task {
                            do {
                                let result = try await model.service.pullRequestTarget(
                                    owner: owner,
                                    repo: target.repo
                                )
                                if !Task.isCancelled { repository = result }
                            } catch {
                                if !Task.isCancelled { approvalError = error.localizedDescription }
                            }
                        }
                } else {
                    Text("Upkeep will open a pull request automatically if validation passes. It won’t merge it.")
                        .foregroundStyle(.secondary)
                }
            }

            SectionLabel("Prompt for this run only")
            PromptField(
                text: Binding(
                    get: { prompt },
                    set: {
                        prompt = $0
                        model.hasPromptEdits = $0 != target.prompt
                    }
                ),
                label: "Run prompt",
                limit: 8192
            )

            if prompt.unicodeScalars.contains(where: { $0.properties.isBidiControl }) {
                Text("Remove text direction controls from the prompt.").foregroundStyle(.red)
            }

            Text(
                "Only run checks on trusted repositories. Project code runs with network access. Pi may send your prompt, code, commands and output to the model."
            )
        }
        .font(Typography.detail)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Dimens.Spacing.cardInset)
        .card()

        if error != nil {
            Button("Try Again") { error = nil }
        } else if owner != nil && pi == nil {
            Button("Choose Model…") { path = [.settings, .piModels] }
        } else {
            Button("Start Run") {
                do {
                    if runMode == .pullRequest, let repository, try !model.allowsPullRequests(for: repository) {
                        askingForApproval = true
                    } else {
                        start()
                    }
                } catch {
                    approvalError = error.localizedDescription
                }
            }
            .buttonStyle(.glassProminent)
            .disabled(
                owner == nil || pi == nil || !model.canRun(project) || !MaintenancePrompts.validPreview(prompt)
                    || (runMode == .pullRequest && (repository == nil || approvalError != nil))
            )
            .alert("Allow automatic pull requests?", isPresented: $askingForApproval, presenting: repository) {
                repo in
                Button("Cancel", role: .cancel) {}
                Button("Allow and Start Run") {
                    do {
                        guard runMode == .pullRequest, model.canRun(project), repository == repo else { return }

                        try model.approvePullRequests(for: repo)
                        start()
                    } catch {
                        approvalError = error.localizedDescription
                    }
                }
            } message: { repo in
                Text(
                    "For \(repo.owner)/\(repo.repo) on this Mac, Open Pull Request runs can publish validated changes, including source repairs, without asking again. This can trigger GitHub workflows. Upkeep won’t merge the pull request."
                )
            }
        }
    }

    private func start() {
        guard let owner, let pi else { return }

        let run = model.startRun(
            project,
            owner: owner,
            prompt: prompt,
            pi: pi,
            runMode: runMode,
            approval: runMode == .pullRequest ? repository : nil
        )
        guard run != nil else { return }

        model.hasPromptEdits = false
        path = []
    }

    private func load() async {
        do {
            async let account = model.service.githubOwner()
            async let catalog = model.service.piModels()
            let (login, models) = try await (account, catalog)

            guard !Task.isCancelled, let preferences = model.preferences else { return }

            pi = models.selection(for: preferences)
            owner = login
        } catch {
            if !Task.isCancelled { self.error = (error as? ServiceError ?? .response).localizedDescription }
        }
    }
}
