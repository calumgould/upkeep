import SwiftUI

struct ProjectChecks: View {
    let model: Dashboard
    @Binding var project: Project
    @State private var preview = false

    private var preset: Preset { project.preset ?? .local }
    private var target: RunnerInfo.Target? { model.target(for: project.repository ?? "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Check preset", selection: Binding(get: { preset }, set: { project.preset = $0 })) {
                ForEach(Preset.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(preset.checks).foregroundStyle(.secondary)

            if preset != .local || project.repository != nil {
                HStack {
                    Text(model.scheduledInfo.map { "\($0.owner) /" } ?? "GitHub")
                    TextField(
                        "Repository name",
                        text: Binding(
                            get: { project.repository ?? "" },
                            set: { project.repository = $0.isEmpty ? nil : $0 }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    Text("main").foregroundStyle(.secondary)
                }

                if let target {
                    Text(
                        "Scheduled: \(target.preset.title) with your notes. Preset changes apply only to manual checks."
                    )
                } else if model.integration == nil {
                    Text("No verified runner in this profile. You can still save the preset.")
                }

                if preset != .local || target != nil {
                    DisclosureGroup("Review guidance") {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Guidance", selection: $preview) {
                                Text("Project notes").tag(false)
                                Text("Effective prompt").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()

                            if preview {
                                GuidancePreview(
                                    preset: preset == .local ? target?.preset ?? .local : preset,
                                    prompts: model.preferences?.prompts,
                                    notes: project.notes
                                )
                            } else {
                                GuidanceField(
                                    text: Binding(
                                        get: { project.notes ?? "" },
                                        set: { project.notes = $0.isEmpty ? nil : $0 }
                                    )
                                )
                            }

                            Text(
                                "Only request extra checks. Personal Codex receives notes, not GitHub. Don’t include secrets."
                            )
                            .foregroundStyle(.secondary)
                        }
                        .padding(.top, 6)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
