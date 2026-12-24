import SwiftUI

struct ProjectChecks: View {
    let model: Dashboard
    @Binding var project: Project
    @Binding var presetChosen: Bool
    @Binding var error: String?
    @State private var loading = false
    @State private var browseError: String?
    @State private var repositories: RepositoryBrowser.Results?

    private var preset: Binding<Preset> {
        Binding(
            get: { project.preset ?? .local },
            set: {
                project.preset = $0
                presetChosen = true
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.row) {
            HStack {
                Text("GitHub")
                TextField(
                    "Repository name",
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
                    .font(Typography.detail).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Picker("Project type", selection: preset) {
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
                        presetChosen = false
                        error = nil
                    }
                    .help("Detect the project type from package.json")
                }
            }

            if !project.hasSource && project.repository != nil {
                Text("Choose React or Expo, or link a local folder.")
                    .font(Typography.detail).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func loadRepositories() async {
        browseError = nil

        do {
            let (owner, names) = try await model.service.repositories()
            guard loading, !Task.isCancelled else { return }

            repositories = RepositoryBrowser.Results(owner: owner, names: names)
        } catch {
            guard loading, !Task.isCancelled else { return }

            browseError = (error as? ServiceError ?? .response).localizedDescription
        }

        loading = false
    }
}
