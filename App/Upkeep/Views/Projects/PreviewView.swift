import SwiftUI

struct PreviewView: View {
    let model: Dashboard
    let project: Project
    let target: ProjectTarget
    @Binding var path: [Page]
    @State var prompt: String
    @State private var owner: String?
    @State private var pi: PiSelection?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let owner {
                Text(verbatim: "\(owner)/\(target.repo) · main").font(.headline).textSelection(.enabled)

                if let pi {
                    Text(verbatim: "Pi: \(pi.model.name) · Requested thinking: \(pi.thinking.rawValue)")
                        .textSelection(.enabled)
                } else {
                    Label("Choose an available Pi model in Settings.", systemImage: "exclamationmark.triangle")
                }
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            } else {
                HStack {
                    ActivityIndicator("Checking GitHub account and Pi model")
                    Text("Checking GitHub account and Pi model…")
                }
                .task { await load() }
            }

            SectionLabel("Prompt for this preview only")
            PromptField(
                text: Binding(
                    get: { prompt },
                    set: {
                        prompt = $0
                        model.hasPromptEdits = $0 != target.prompt
                    }
                ),
                label: "Preview prompt",
                limit: 8192
            )

            if prompt.unicodeScalars.contains(where: { $0.properties.isBidiControl }) {
                Text("Remove text direction controls from the prompt.").foregroundStyle(.red)
            }

            Text(
                "Only preview repositories you trust. Apple Container runs project code with network access but no host credentials."
            )
            Text(
                "Pi may send your prompt, source code, commands and their output to the model. Upkeep never pushes changes."
            )
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()

        HStack {
            Spacer()
            Button("Cancel", role: .cancel) { path.removeLast() }

            if error != nil {
                Button("Try Again") { error = nil }
            } else if owner != nil && pi == nil {
                Button("Choose Model…") { path = [.settings, .piModels] }
            } else {
                Button("Start Preview") {
                    guard let owner, let pi else { return }

                    Task {
                        if let report = await model.preview(project, owner: owner, prompt: prompt, pi: pi) {
                            model.hasPromptEdits = false
                            path = [.history, .maintenance(report)]
                        }
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(
                    owner == nil || pi == nil || !model.canStart || model.refreshing
                        || !MaintenancePrompts.validPreview(prompt)
                )
            }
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
