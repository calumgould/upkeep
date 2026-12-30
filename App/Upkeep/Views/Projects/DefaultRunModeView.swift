import SwiftUI

struct DefaultRunModeView: View {
    let model: Dashboard
    @Binding var path: [Page]
    @State var mode: RunMode
    @State private var error: String?

    var body: some View {
        let projects = model.projects.filter { $0.runMode == nil && model.target(for: $0) != nil }
        let missing = projects.filter { model.needsApproval(mode, for: $0) }

        VStack(alignment: .leading, spacing: Dimens.Spacing.medium) {
            RunModePicker(selection: $mode)
            Text("Applies to scheduled and manual runs unless the project has its own run mode.")
            Text("Projects using this default: \(projects.count)")
                .font(Typography.detail).foregroundStyle(.secondary)

            if mode.publishes {
                Text(mode.publishingNotice)
                if !missing.isEmpty {
                    Text("Scheduled runs need approval in New Run for:")
                    ForEach(missing) { project in
                        Text(verbatim: project.name).font(Typography.heading)
                    }
                }
            }

            if !model.runningProjects.isEmpty {
                Text("Wait for active runs to finish before saving.").font(Typography.detail)
            } else if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(Dimens.Spacing.cardInset)
        .card()

        Button("Save Run Mode") {
            do {
                try model.saveDefaultRunMode(mode)
                path.removeLast()
            } catch {
                self.error = error.localizedDescription
            }
        }
        .buttonStyle(.glassProminent)
        .disabled(!model.runningProjects.isEmpty || mode == model.defaultRunMode)
    }
}
