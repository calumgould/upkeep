import SwiftUI

struct PiModelSettings: View {
    let model: Dashboard
    @State private var catalog: PiModels?
    @State private var search = ""
    @State private var error: String?

    var body: some View {
        if let preferences = model.preferences {
            VStack(alignment: .leading, spacing: Dimens.Spacing.row) {
                HStack {
                    SectionLabel(preferences.piModel == nil ? "Pi default" : "Selected model")
                    Spacer()
                    Button("Follow Pi") { save(nil, thinking: nil) }
                        .disabled(preferences.piModel == nil && preferences.piThinking == nil)
                        .help("Use Pi’s default model and thinking level")
                }

                if let catalog {
                    if let option = catalog.option(for: preferences) {
                        Text(verbatim: option.identity.name).font(Typography.heading)

                        let level = option.clamped(catalog.defaultThinkingLevel)

                        Picker(
                            "Thinking",
                            selection: Binding(
                                get: { preferences.piThinking.map(option.clamped) },
                                set: { save(preferences.piModel, thinking: $0) }
                            )
                        ) {
                            Text("Pi default (\(level.rawValue))").tag(ThinkingLevel?.none)

                            ForEach(option.thinkingLevels, id: \.self) { level in
                                Text(level.rawValue).tag(Optional(level))
                            }
                        }
                        .pickerStyle(.menu)
                    } else if let saved = preferences.piModel {
                        Text("\(saved.name) is unavailable. Choose a model or follow Pi.")
                    } else {
                        Text("Pi has no available default. Choose a model.")
                    }
                } else if error == nil {
                    ActivityIndicator("Loading Pi models").panelStatus().task { await load() }
                }

                if let error {
                    Text(error).foregroundStyle(.red)
                    if catalog == nil { Button("Try Again") { self.error = nil } }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(Dimens.Spacing.cardInset)
            .card()

            if let catalog {
                if catalog.models.isEmpty {
                    Text("Sign in to a built-in provider in Pi, then reopen these settings.")
                        .fixedSize(horizontal: false, vertical: true).panelStatus()
                } else {
                    TextField("Search providers and models", text: $search).textFieldStyle(.roundedBorder)
                    let matches = catalog.models.filter {
                        search.isEmpty || $0.identity.name.localizedCaseInsensitiveContains(search)
                    }

                    ScrollView {
                        LazyVStack(spacing: Dimens.Spacing.tight) {
                            if matches.isEmpty {
                                Text("No matching models").foregroundStyle(.secondary).panelStatus()
                            }

                            ForEach(matches, id: \.identity) { option in
                                let choice = option.identity

                                Button {
                                    save(choice, thinking: preferences.piThinking)
                                } label: {
                                    HStack {
                                        Text(verbatim: choice.name).multilineTextAlignment(.leading)
                                        Spacer()
                                        if choice == preferences.piModel { Image(systemName: "checkmark") }
                                    }
                                    .padding(Dimens.Spacing.small)
                                }
                                .buttonStyle(HoverStyle())
                            }
                        }
                    }
                    .frame(height: Dimens.Layout.modelListHeight)
                    .card()
                }
            }
        }
    }

    private func load() async {
        do {
            let result = try await model.service.piModels()
            if !Task.isCancelled { catalog = result }
        } catch {
            if !Task.isCancelled { self.error = (error as? ServiceError ?? .response).localizedDescription }
        }
    }

    private func save(_ choice: PiModel?, thinking: ThinkingLevel?) {
        do {
            try model.savePi(model: choice, thinking: thinking)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
