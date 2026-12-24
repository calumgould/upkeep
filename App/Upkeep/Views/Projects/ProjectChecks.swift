import SwiftUI

struct ProjectChecks: View {
    let model: Dashboard
    @Binding var project: Project
    @Binding var error: String?
    @State private var loading = false
    @State private var browseError: String?
    @State private var repositories: RepositoryBrowser.Results?
    @State private var preview = false

    private var preset: Preset { project.preset ?? .local }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Project type", selection: Binding(get: { preset }, set: { project.preset = $0 })) {
                    ForEach(Preset.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)

                if let path = project.path {
                    Button("Detect") {
                        guard let folder = Project.directory(at: path) else {
                            error = ProjectError.folder.localizedDescription
                            return
                        }

                        project.preset = Preset.detect(in: folder)
                        error = nil
                    }
                    .help("Detect the project type from package.json")
                }
            }

            HStack {
                Text("GitHub")
                TextField(
                    "Repository name (optional)",
                    text: Binding(
                        get: { project.repository ?? "" },
                        set: { project.repository = $0.isEmpty ? nil : $0 }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .help("Enter the repository name without the owner or .git suffix.")

                if loading {
                    ActivityIndicator("Loading repositories").task { await loadRepositories() }
                    Button("Cancel loading repositories", systemImage: "xmark.circle.fill") { loading = false }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Cancel loading repositories")
                } else {
                    Button(browseError == nil ? "Browse…" : "Try Again") { loading = true }
                }
            }
            .sheet(item: $repositories) { results in
                RepositoryBrowser(results: results) { project.repository = $0 }
            }
            .onChange(of: project.repository) { browseError = nil }

            if let browseError {
                Label(browseError, systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }

            if preset != .local {
                DisclosureGroup("Review guidance") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Guidance", selection: $preview) {
                            Text("Project notes").tag(false)
                            Text("Preview").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        if preview {
                            GuidancePreview(
                                preset: preset,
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

                        Text("The reviewer receives these notes. Don’t include secrets.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 6)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func loadRepositories() async {
        browseError = nil

        do {
            let owner = try await model.service.githubOwner()
            guard loading, !Task.isCancelled else { return }

            let names = try await model.service.repositories(for: owner)
            guard loading, !Task.isCancelled else { return }

            repositories = RepositoryBrowser.Results(owner: owner, names: names)
        } catch {
            guard loading, !Task.isCancelled else { return }

            browseError = (error as? ServiceError ?? .response).localizedDescription
        }

        loading = false
    }
}
