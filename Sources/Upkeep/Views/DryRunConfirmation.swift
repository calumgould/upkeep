import SwiftUI

struct DryRunConfirmation: View {
    let model: Dashboard
    var project: Project?
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let project, let request = model.request(for: project), let owner = model.integration?.info.owner {
                Label(request.preset.title, systemImage: "checklist").font(.headline)
                Text(verbatim: "github.com/\(owner)/\(request.repo) · main").fontWeight(.medium)
                Text("Check GitHub only, not your local folder. This dry run won’t publish or schedule changes.")
                Text(request.preset.checks).foregroundStyle(.secondary)
                Text("Requires Node 24 or 26 and Yarn 4.18.1 or 4.19.0.").foregroundStyle(.secondary)

                DisclosureGroup("Review guidance") {
                    GuidancePreview(
                        preset: request.preset,
                        prompts: model.preferences?.prompts,
                        notes: request.notes
                    )
                }
            } else if project == nil {
                Label("Scheduled projects", systemImage: "square.stack.3d.up").font(.headline)
                Text((model.integration?.info.targets.map(\.id) ?? []).formatted(.list(type: .and)))
                Text("Your dashboard choices don’t change this list.").foregroundStyle(.secondary)
                Text(
                    "The runner reads GitHub main. It won’t edit your projects, push changes or open pull requests."
                )
            }

            Divider()
            Text("Start Docker Desktop. Check that Pi uses your enrolled personal Codex account.")
            Text(
                "The runner reads public package data and saves private reports. Personal Codex receives review guidance, not GitHub. Your sign-in may refresh."
            )
            .foregroundStyle(.secondary)

            if let reason = model.dryRunUnavailable { Text(reason).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .card()

        HStack {
            Button("Cancel", action: dismiss)
            Spacer()
            Button("Confirm dry run") {
                if let project {
                    model.confirmProject(project)
                } else {
                    model.confirmDryRun()
                }

                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canRun || project.map({ model.request(for: $0) == nil }) == true)
        }
        .controlSize(.large)
    }
}
