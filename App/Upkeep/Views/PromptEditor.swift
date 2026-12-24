import SwiftUI

struct PromptEditor: View {
    let model: Dashboard
    @State var prompts: ReviewPrompts
    let dismiss: () -> Void
    @State private var preset = Preset.react
    @State private var error: String?

    var body: some View {
        Picker("Project type", selection: $preset) {
            ForEach(Preset.reviewable, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel("Base prompt")
                Spacer()
                Button("Reset to Default") { prompts[preset] = nil }
                    .disabled(prompts[preset] == nil)
            }

            GuidanceField(text: Binding(get: { prompts[preset] ?? preset.prompt }, set: { prompts[preset] = $0 }))
                .id(preset)

            Text("The reviewer receives this prompt. Don’t include secrets.")
            Text(
                "Upkeep adds checks for the tools found on GitHub. Your edits can’t change publishing permissions."
            )
            .font(.callout).foregroundStyle(.secondary)

            if !model.automation.grants.isEmpty {
                Text("Scheduled checks also use these prompts.").foregroundStyle(.secondary)
            }

            if let error { Text(error).foregroundStyle(.red) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .card()

        HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: dismiss)
            Button("Save Prompts") {
                do {
                    try model.savePrompts(prompts)
                    dismiss()
                } catch {
                    self.error = error.localizedDescription
                }
            }
            .disabled(
                Preset.reviewable.compactMap { prompts[$0] }.contains {
                    !$0.isEmpty && !ReviewPrompts.valid($0)
                }
            )
            .buttonStyle(.borderedProminent)
        }
    }
}

struct GuidanceField: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(5)
            .frame(height: 122)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.16)))
            .accessibilityLabel("Review guidance")

        Text("\(text.utf8.count) / 2,000 UTF-8 bytes")
            .monospacedDigit().font(.caption)
            .foregroundStyle(text.isEmpty || ReviewPrompts.valid(text) ? Color.secondary : .red)
    }
}

struct GuidancePreview: View {
    let preset: Preset
    let prompts: ReviewPrompts?
    let notes: String?

    var body: some View {
        let text = [prompts?[preset] ?? preset.prompt, notes].compactMap { $0 }.joined(separator: "\n\n")
        let content = Text(verbatim: text)
            .font(.callout).lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(maxHeight: 136)

        Text(
            preset == .expo
                ? "Upkeep adds relevant checks for tools like Expo Router and Jest."
                : "Upkeep adds relevant checks for tools like Vite and Vitest."
        )
        .font(.callout).foregroundStyle(.secondary)
    }
}
