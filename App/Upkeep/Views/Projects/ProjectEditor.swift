import SwiftUI
import UniformTypeIdentifiers

struct ProjectButton: View {
    let model: Dashboard
    var project: Project?

    private var available: Bool {
        guard let project else { return model.canStart }

        return model.canStart && !model.runningProjects.contains(project.id)
    }

    var body: some View {
        IconButton(
            title: project == nil ? "Add Project…" : "Edit Project…",
            symbol: project == nil ? "plus" : "pencil"
        ) {
            guard available else { return }

            model.draft = project ?? Project()
        }
        .keyboardShortcut(project == nil ? "n" : "e")
        .disabled(!available)
    }
}

struct ProjectEditor: View {
    let model: Dashboard
    let adding: Bool
    @State var project: Project
    @State private var error: String?
    @State private var presetChosen = false
    @State private var folderToDetect: URL?
    @State private var logoFolder: URL?
    @State private var logoChosen = false
    @State private var choosingFolder = false
    @State private var choosingLogo = false
    @State private var confirmingRemoval = false
    @State private var saving = false
    @Environment(\.dismissWindow) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.large) {
            VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
                HStack {
                    Label("Project folder", systemImage: "folder").font(Typography.heading)
                    Spacer()
                    Button("Choose Folder…") { choosingFolder = true }
                        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                            useSelection(result) {
                                folderToDetect = try project.chooseFolder(
                                    $0,
                                    adding: adding,
                                    presetChosen: presetChosen
                                )

                                if adding && !logoChosen {
                                    project.logo = nil
                                    logoFolder = $0
                                }
                            }
                        }
                        .fileDialogImportsUnresolvedAliases(true)
                        .fileDialogConfirmationLabel("Choose Folder")
                }

                Text(project.path ?? "No folder selected")
                    .foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    .help(project.path ?? "Choose a folder to open this project in your editor.")
            }

            ProjectChecks(
                model: model,
                project: $project,
                presetChosen: $presetChosen,
                folderToDetect: $folderToDetect,
                error: $error
            )

            HStack {
                ProjectIcon(project: project)
                Button(project.logo == nil ? "Choose Logo…" : "Replace Logo…") { choosingLogo = true }
                    .fileImporter(isPresented: $choosingLogo, allowedContentTypes: [.png, .jpeg, .svg]) { result in
                        useSelection(result) { chooseLogo(try Logo.load($0)) }
                    }
                    .fileDialogImportsUnresolvedAliases(true)
                    .fileDialogConfirmationLabel("Choose Logo")
                    .fileDialogMessage("PNG, JPEG or static SVG, up to 4 MB")

                if project.logo != nil {
                    Button("Remove Logo") {
                        chooseLogo(nil)
                        error = nil
                    }
                }
            }
            .task(id: logoFolder) {
                guard let folder = logoFolder else { return }

                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                let suggestion = await Logo.detect(in: folder)

                guard !Task.isCancelled, logoFolder == folder else { return }

                project.logo = suggestion
                logoFolder = nil
            }

            if let preset = project.preset, preset != .local {
                VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
                    SectionLabel("Project notes")
                    PromptField(
                        text: Binding(
                            get: { project.notes ?? "" },
                            set: { project.notes = $0.isEmpty ? nil : $0 }
                        ),
                        label: "Project notes"
                    )
                    Text("Pi receives these notes with the prompt. Don’t include secrets.")
                        .foregroundStyle(.secondary)
                }
            }

            if model.schedules.defaultSchedule.frequency != .manual, model.schedules.usesDefault(project.id),
                project.repository != nil, let preset = project.preset, preset != .local
            {
                Text(
                    "App schedule: \(model.schedules.defaultSchedule.frequency.rawValue.capitalized) · \(model.runMode(for: project).title)"
                )
                .font(Typography.detail).foregroundStyle(.secondary)
            }

            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }

            Divider()

            HStack {
                if !adding {
                    Button("Remove Project…", role: .destructive) { confirmingRemoval = true }
                }

                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if saving { ActivityIndicator("Checking repository") }
                Button(adding ? "Add Project" : "Save") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await model.saveEditedProject(project)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    folderToDetect != nil || logoFolder != nil || !project.hasSource
                        || project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        }
        .disabled(saving)
        .padding(Dimens.Spacing.extraLarge)
        .frame(width: Dimens.Layout.editorWidth)
        .navigationTitle(adding ? "Add Project" : "Edit Project")
        .alert("Remove this project from Upkeep?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove Project", role: .destructive) { commit { try model.remove(project) } }
        } message: {
            Text("This also removes your notes. Your files and reports won’t change.")
        }
    }

    private func chooseLogo(_ logo: Data?) {
        project.logo = logo
        logoChosen = true
        logoFolder = nil
    }

    private func useSelection(_ result: Result<URL, Error>, apply: (URL) throws -> Void) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            try apply(url)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func commit(_ action: () throws -> Void) {
        guard model.draft?.id == project.id else { return }

        do {
            try action()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
