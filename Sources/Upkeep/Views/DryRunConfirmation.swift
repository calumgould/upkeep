import SwiftUI

struct DryRunConfirmation: View {
    let model: Dashboard
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Projects the runner checks", systemImage: "square.stack.3d.up").font(.headline)

            Text(Maintenance.targets.formatted(.list(type: .and)))
            Text("Your dashboard choices don’t change this list.").foregroundStyle(.secondary)

            Text(
                """
                The runner reads GitHub and package data. It runs checks in Docker and saves private reports. \
                It won’t edit your projects, push changes or open pull requests.
                """
            )

            Text(
                """
                Start Docker Desktop. Check that Pi uses your enrolled personal Codex account. \
                The runner may refresh your sign-in.
                """
            )
            .foregroundStyle(.secondary)

            if let reason = model.dryRunUnavailable {
                Text(reason).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .card()

        HStack {
            Button("Cancel", action: dismiss)

            Spacer()

            Button("Confirm dry run") {
                model.confirmDryRun()
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canRun)
        }
        .controlSize(.large)
    }
}
