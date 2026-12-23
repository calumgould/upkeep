import SwiftUI

struct PromptEditor: View {
    let model: Dashboard
    @State var prompts: ReviewPrompts
    let dismiss: () -> Void
    @State private var preset = Preset.react
    @State private var error: String?

    var body: some View {
        Picker("App type", selection: $preset) {
            ForEach([Preset.react, .expo], id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel("Base prompt")
                Spacer()
                Button("Reset to Default") { prompts[preset] = nil }
                    .disabled(prompts[preset] == nil)
            }

            GuidanceField(text: Binding(get: { prompts[preset] ?? preset.prompt }, set: { prompts[preset] = $0 }))
                .id(preset)

            Text("Personal Codex receives your guidance, not GitHub. Don’t include secrets.")
            Text("Your changes add a review. They can’t replace required checks or allow publishing.")
                .foregroundStyle(.secondary)

            if model.profile?.folder.path == Maintenance.personal.path {
                Text("This profile also supplies prompts for scheduled projects.").foregroundStyle(.secondary)
            }

            if let error { Text(error).foregroundStyle(.red) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .card()

        HStack {
            Button("Cancel", action: dismiss)
            Spacer()
            Button("Save Prompts") {
                do {
                    try model.savePrompts(prompts)
                    dismiss()
                } catch {
                    self.error = error.localizedDescription
                }
            }
            .disabled(
                [prompts.react, prompts.expo].compactMap({ $0 }).contains {
                    !$0.isEmpty && !ReviewPrompts.valid($0)
                }
            )
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
    }
}

struct GuidanceField: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(5)
            .frame(height: 94)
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
        ScrollView {
            Text(verbatim: [prompts?[preset] ?? preset.prompt, notes].compactMap { $0 }.joined(separator: "\n\n"))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .frame(height: 94)
    }
}
