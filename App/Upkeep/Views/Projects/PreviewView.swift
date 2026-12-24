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
                guard let owner, let pi,
                    model.startRun(project, owner: owner, prompt: prompt, pi: pi, runMode: runMode) != nil
                else { return }

                model.hasPromptEdits = false
                path = []
            }
            .buttonStyle(.glassProminent)
            .disabled(
                owner == nil || pi == nil || !model.canRun(project) || !MaintenancePrompts.validPreview(prompt)
            )
        }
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
