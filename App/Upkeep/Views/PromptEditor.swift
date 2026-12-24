import SwiftUI

struct PromptEditor: View {
    let model: Dashboard
    @State var prompts: MaintenancePrompts
    let dismiss: () -> Void
    @State private var preset = Preset.react
    @State private var error: String?

    var body: some View {
        Picker("Project type", selection: $preset) {
            ForEach(Preset.previewable, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)

        VStack(alignment: .leading, spacing: Dimens.Spacing.row) {
            HStack {
                SectionLabel("Base prompt")
                Spacer()
                Button("Reset to Default") { setPrompt(nil) }
                    .disabled(prompts[preset] == nil)
            }

            PromptField(
                text: Binding(get: { prompts[preset] ?? preset.prompt }, set: setPrompt),
                label: "Base prompt"
            )
            .id(preset)

            Text("Project notes follow this prompt. Don’t include secrets.")
                .font(Typography.detail).foregroundStyle(.secondary)

            if let error { Text(error).foregroundStyle(.red) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Dimens.Spacing.cardInset)
        .card()

        Button("Save Prompts") {
            do {
                try model.savePrompts(prompts)
                model.hasPromptEdits = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
        .disabled(
            Preset.previewable.compactMap { prompts[$0] }.contains {
                !$0.isEmpty && !MaintenancePrompts.valid($0)
            }
        )
        .buttonStyle(.glassProminent)
    }

    private func setPrompt(_ text: String?) {
        prompts[preset] = text
        model.hasPromptEdits = Preset.previewable.contains { preset in
            (prompts[preset] ?? preset.prompt) != (model.preferences?.prompts?[preset] ?? preset.prompt)
        }
    }
}

struct PromptField: View {
    @Binding var text: String
    let label: String
    var limit = 2000

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Dimens.Radius.small)
        TextEditor(text: $text)
            .font(Typography.body)
            .scrollContentBackground(.hidden)
            .padding(Dimens.Spacing.textInset)
            .frame(height: Dimens.Control.promptHeight)
            .background(.background, in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.16)))
            .accessibilityLabel(label)

        Text("\(text.utf8.count) / \(limit) UTF-8 bytes")
            .font(Typography.counter)
            .foregroundStyle(text.isEmpty || MaintenancePrompts.valid(text, limit: limit) ? Color.secondary : .red)
    }
}
