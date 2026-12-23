import SwiftUI

struct DryRunConfirmation: View {
    let model: Dashboard
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Canasta Stats, Portfolio, Chessy and Daybook", systemImage: "square.stack.3d.up")
                .font(.headline)

            Text(
                """
                The runner reads GitHub and package data, runs checks in Docker and saves private reports. \
                It won’t edit your projects, push changes or open pull requests.
                """
            )

            Text(
                """
                Check that Docker is running and Pi uses your personal Codex account. \
                The runner may refresh your sign-in.
                """
            )
            .foregroundStyle(.secondary)

            if !model.canRun {
                Text(model.schedule.message ?? "Maintenance is busy or reports are unavailable.")
                    .foregroundStyle(.orange)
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
